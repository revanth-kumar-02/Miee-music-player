import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yte;
import '../../../core/storage/hive_boxes.dart';
import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../media/domain/models.dart';
import '../../youtube/domain/song_language_classifier.dart';
import '../domain/lyrics_model.dart';
import '../domain/lyrics_search_query_builder.dart';
import '../domain/lyrics_title_normalizer.dart';
import '../domain/lyrics_validator.dart';

/// Internal result wrapper distinguishing genuine "no lyrics found" misses
/// from transient network/timeout/5xx errors so errors are never cached as empty.
class _ResolvedLyricsResult {
  final LyricsData data;
  final bool hadTransientError;

  const _ResolvedLyricsResult(this.data, {this.hadTransientError = false});
}

/// Entry representing a cached lyrics result with timestamp for negative caching TTL.
class _CachedLyricsEntry {
  final LyricsData data;
  final DateTime timestamp;

  const _CachedLyricsEntry(this.data, this.timestamp);

  bool get isNegative => data.isEmpty;

  bool isExpired({required Duration negativeTtl}) {
    if (!isNegative) return false;
    return DateTime.now().difference(timestamp) > negativeTtl;
  }
}

/// Per-recording local persistence for manual lyrics sync offsets.
/// Never stores one global offset across different versions or uploads.
class LyricsSyncOffsetStore {
  static const String _prefix = 'lyrics_offset_v1:';

  static String buildKey({
    required String trackId,
    String? youtubeVideoId,
    int? lrclibId,
  }) {
    final cleanTrack = trackId.trim();
    final cleanYt = (youtubeVideoId ?? '').trim();
    final cleanLrc = lrclibId != null ? '$lrclibId' : '';
    return '$_prefix$cleanTrack|$cleanYt|$cleanLrc';
  }

  static Duration readOffset(String key) {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.preferences)) return Duration.zero;
      final raw = Hive.box<dynamic>(HiveBoxes.preferences).get(key);
      if (raw is num) {
        return Duration(milliseconds: raw.round());
      }
      return Duration.zero;
    } catch (_) {
      return Duration.zero;
    }
  }

  static Future<void> writeOffset(String key, Duration offset) async {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.preferences)) return;
      final box = Hive.box<dynamic>(HiveBoxes.preferences);
      if (offset == Duration.zero) {
        await box.delete(key);
      } else {
        await box.put(key, offset.inMilliseconds);
      }
    } catch (e) {
      debugPrint('[Lyrics] Failed to persist sync offset: $e');
    }
  }
}

abstract class LyricsRepository {
  Future<LyricsData> getLyrics(MusicItem track, {Duration? actualDuration});
  void clearCache();
}

class LrclibLyricsRepository implements LyricsRepository {
  final Dio _dio;
  yte.YoutubeExplode? _sharedYt;
  yte.YoutubeExplode get _yt => _sharedYt ??= yte.YoutubeExplode();

  /// In-memory cache for resolved lyrics keyed by stable track identity or normalized title+artist+version+lang.
  final Map<String, _CachedLyricsEntry> _cache = {};

  /// Tracks in-flight futures to prevent duplicate concurrent network requests for the same track.
  final Map<String, Future<LyricsData>> _inFlightRequests = {};

  /// TTL for negative results (unmatched tracks) to avoid hammering the provider while allowing retries later.
  final Duration _negativeCacheTtl;

  LrclibLyricsRepository({
    Dio? dio,
    yte.YoutubeExplode? ytClient,
    Duration negativeCacheTtl = const Duration(minutes: 3),
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 8),
                headers: {
                  'User-Agent':
                      'MieeMusic/3.0.0 (https://github.com/revanth-kumar-02/Miee-music-player)',
                },
              ),
            ),
        _sharedYt = ytClient,
        _negativeCacheTtl = negativeCacheTtl;

  @override
  void clearCache() {
    _cache.clear();
    _inFlightRequests.clear();
  }

  /// Resolves expected recording language strictly from recording/release evidence
  /// (never from artist identity). Returns `null` when language is unknown or ambiguous.
  static String? resolveExpectedRecordingLanguage(MusicItem track,
      {String? album}) {
    if (track is Track &&
        track.expectedLanguage != null &&
        track.expectedLanguage!.trim().isNotEmpty &&
        (track.languageCertainty == LanguageCertainty.known ||
            track.languageCertainty == LanguageCertainty.supporting)) {
      return track.expectedLanguage!.trim();
    }

    final rawTitle = track is Track ? track.rawTitle : null;
    final primaryTitle = (rawTitle != null && rawTitle.trim().isNotEmpty)
        ? rawTitle
        : track.title;
    final effectiveAlbum =
        album ?? (track is Track ? track.albumName : track.album);

    final classified = SongLanguageClassifier.classifyTextDetailed(
      title: primaryTitle,
      albumName: effectiveAlbum,
    );
    if (classified.certainty == LanguageCertainty.ambiguous) {
      return null;
    }
    if (classified.hasSupporting && classified.language != null) {
      return classified.language;
    }

    final titleTag = LyricsTitleNormalizer.extractLanguageTag(primaryTitle);
    final albumTag = effectiveAlbum != null
        ? LyricsTitleNormalizer.extractLanguageTag(effectiveAlbum)
        : null;
    if (titleTag != null && albumTag != null && titleTag != albumTag) {
      return null;
    }
    return titleTag ?? albumTag;
  }

  /// Builds a recording-specific cache key including source/video ID, expected language,
  /// language certainty, normalized title, artist, album, version, and actual duration bucket.
  String buildCacheKey(MusicItem track, {Duration? actualDuration}) =>
      _cacheKey(track, actualDuration: actualDuration);

  String _cacheKey(MusicItem track, {Duration? actualDuration}) {
    final normTitle =
        LyricsTitleNormalizer.normalize(track.title).toLowerCase();
    final primaryArtist = LyricsTitleNormalizer.splitArtists(track.artist)
            .firstOrNull
            ?.toLowerCase() ??
        track.artist.trim().toLowerCase();
    final version = (track is Track ? track.versionLabel : null) ??
        LyricsTitleNormalizer.extractVersionModifier(track.title) ??
        '';
    final album = (_extractAlbum(track) ?? '').toLowerCase().trim();
    final expectedLang =
        (resolveExpectedRecordingLanguage(track, album: album) ?? '')
            .toLowerCase();
    final certainty =
        (track is Track ? track.languageCertainty?.name : null) ?? '';
    final videoId = _extractYouTubeVideoId(track) ?? '';
    final durKey = (actualDuration != null && actualDuration.inSeconds > 0)
        ? 'dur:${actualDuration.inSeconds}'
        : '';
    final effectiveId = videoId.isNotEmpty
        ? 'yt:$videoId'
        : (track.id.trim().isNotEmpty ? track.id.trim() : '');

    if (effectiveId.isNotEmpty) {
      return '$effectiveId|$expectedLang|$certainty|$normTitle|$primaryArtist|$album|$version|$durKey';
    }
    return '$normTitle|$primaryArtist|$album|$version|$expectedLang|$certainty|$durKey';
  }

  @override
  Future<LyricsData> getLyrics(
    MusicItem track, {
    Duration? actualDuration,
  }) async {
    final effectiveActualDur =
        (actualDuration != null && actualDuration.inSeconds > 0)
            ? actualDuration
            : null;
    final key = _cacheKey(track, actualDuration: effectiveActualDur);

    // 1. Check in-memory cache
    if (_cache.containsKey(key)) {
      final entry = _cache[key]!;
      if (!entry.isExpired(negativeTtl: _negativeCacheTtl)) {
        debugPrint(
            '[LyricsDiag] CACHE_HIT mem key="$key" empty=${entry.data.isEmpty}');
        return entry.data;
      }
      _cache.remove(key);
    }

    // 1b. Check persistent Hive cache (if open) for non-empty resolved lyrics
    final persisted = _readPersistentCache(key);
    if (persisted != null) {
      debugPrint('[LyricsDiag] CACHE_HIT hive key="$key"');
      _cache[key] = _CachedLyricsEntry(persisted, DateTime.now());
      return persisted;
    }

    // 2. Prevent duplicate in-flight requests for the same track
    if (_inFlightRequests.containsKey(key)) {
      return await _inFlightRequests[key]!;
    }

    final future = _resolveLyrics(track, actualDuration: effectiveActualDur);
    _inFlightRequests[key] = future.then((r) => r.data);

    try {
      final resolved = await future;
      // Only cache genuine misses — never cache transient network/timeout/5xx errors
      if (!resolved.hadTransientError) {
        _cache[key] = _CachedLyricsEntry(resolved.data, DateTime.now());
        if (resolved.data.isNotEmpty) {
          _writePersistentCache(key, resolved.data);
        }
      }
      return resolved.data;
    } catch (e) {
      // Do NOT cache transient network errors permanently so user can retry
      rethrow;
    } finally {
      _inFlightRequests.remove(key); // ignore: unawaited_futures
    }
  }

  static const String _persistentCachePrefKey = 'lyrics_cache_v3';
  static const int _maxPersistentCacheEntries = 25;

  LyricsData? _readPersistentCache(String key) {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.preferences)) return null;
      final raw =
          Hive.box<dynamic>(HiveBoxes.preferences).get(_persistentCachePrefKey);
      if (raw is! String || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final entryRaw = decoded[key];
      if (entryRaw is! Map) return null;
      return LyricsData.fromJson(Map<String, dynamic>.from(entryRaw));
    } catch (_) {
      return null;
    }
  }

  void _writePersistentCache(String key, LyricsData data) {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.preferences)) return;
      final box = Hive.box<dynamic>(HiveBoxes.preferences);
      final raw = box.get(_persistentCachePrefKey);
      final Map<String, dynamic> map = {};
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is Map) {
              map[k] = Map<String, dynamic>.from(v);
            }
          });
        }
      }
      map.remove(key);
      map[key] = data.toJson();
      while (map.length > _maxPersistentCacheEntries) {
        map.remove(map.keys.first);
      }
      box.put(_persistentCachePrefKey,
          jsonEncode(map)); // ignore: unawaited_futures
    } catch (_) {
      // Ignore persistent cache errors silently
    }
  }

  Future<_ResolvedLyricsResult> _resolveLyrics(
    MusicItem track, {
    Duration? actualDuration,
  }) async {
    bool hadTransientError = false;
    final authoritativeDuration =
        (actualDuration != null && actualDuration.inSeconds > 0)
            ? actualDuration
            : _parseDuration(track.duration);
    // Step A: Local .lrc file check for offline tracks
    if (!track.isYoutube && track.filePath.isNotEmpty) {
      try {
        final songFile = File(track.filePath);
        if (await songFile.exists()) {
          final dotIndex = songFile.path.lastIndexOf('.');
          if (dotIndex != -1) {
            final baseName = songFile.path.substring(0, dotIndex);
            final lrcFile = File('$baseName.lrc');
            if (await lrcFile.exists()) {
              final content = await lrcFile.readAsString();
              final parsed = LyricParser.parseDetailed(
                content,
                trackDuration: authoritativeDuration,
                source: 'local_lrc',
              );
              if (parsed.isNotEmpty) {
                return _ResolvedLyricsResult(parsed);
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[Lyrics] Local .lrc read error: $e');
      }
    }

    String? plainFallback;
    final trackDuration = authoritativeDuration;
    final rawTitle = track is Track ? track.rawTitle : null;
    final album = _extractAlbum(track);
    final expectedLang = resolveExpectedRecordingLanguage(track, album: album);
    final expectedLangCode = _mapLanguageToCode(expectedLang);

    // Step B: Generate structured search candidates covering Stages 1-8
    final candidates = LyricsSearchQueryBuilder.buildCandidates(
      title: track.title,
      artist: track.artist,
      album: album,
      rawTitle: rawTitle,
    );

    // Step C: Try exact /api/get query using high-confidence candidates (normalized title + primary artist)
    for (final candidate in candidates.take(3)) {
      if (candidate.artistName.isNotEmpty) {
        try {
          final queryParams = <String, dynamic>{
            'track_name': candidate.trackName,
            'artist_name': candidate.artistName,
          };
          if (candidate.albumName != null && candidate.albumName!.isNotEmpty) {
            queryParams['album_name'] = candidate.albumName;
          }
          if (trackDuration != null && trackDuration.inSeconds > 0) {
            queryParams['duration'] = trackDuration.inSeconds;
          }

          final response = await _requestWithRetry(
            'https://lrclib.net/api/get',
            queryParams: queryParams,
          );

          if (response?.statusCode == 200 && response?.data is Map) {
            final data = response!.data as Map;
            final itemTrackName = data['trackName'] as String? ?? '';
            final itemArtistName = data['artistName'] as String? ?? '';
            final itemAlbumName = data['albumName'] as String?;
            final itemDurationSec = (data['duration'] as num?)?.round();
            final itemDuration = itemDurationSec != null
                ? Duration(seconds: itemDurationSec)
                : null;
            final isInstrumentalFlag = data['instrumental'] == true;
            final itemId = (data['id'] as num?)?.toInt();

            // Rigorously validate identity separately from duration alignment.
            final matchResult = LyricsValidator.evaluateMatch(
              queryTrackName: candidate.trackName,
              candidateTrackName: itemTrackName,
              queryArtistName: candidate.originalQueryArtist.isNotEmpty
                  ? candidate.originalQueryArtist
                  : candidate.artistName,
              candidateArtistName: itemArtistName,
              queryDuration: trackDuration,
              candidateDuration: itemDuration,
              queryAlbum: candidate.albumName ?? album,
              candidateAlbum: itemAlbumName,
              candidateIsInstrumental: isInstrumentalFlag,
            );

            if (matchResult.isValid) {
              final synced = data['syncedLyrics'] as String?;
              final plain = data['plainLyrics'] as String?;
              final sampleText = synced ?? plain ?? '';
              final hasStrongArtistMatch = matchResult.artistScore >= 0.85;
              final detectedScript = sampleText.isNotEmpty
                  ? LyricsValidator.detectCandidateScriptLanguage(sampleText)
                  : 'empty';
              if (expectedLangCode != null &&
                  sampleText.isNotEmpty &&
                  !LyricsValidator.isLyricLanguageCompatible(
                    text: sampleText,
                    expectedLangCode: expectedLangCode,
                    hasStrongArtistMatch: hasStrongArtistMatch,
                  )) {
                debugPrint(
                    '[LyricsDiag] REJECT get query="${candidate.trackName}" artist="${candidate.artistName}" cand="$itemTrackName" candArtist="$itemArtistName" durDiff=${matchResult.durationDiff?.inSeconds}s expected=$expectedLangCode detected=$detectedScript score=${matchResult.confidence.toStringAsFixed(2)} reason=language_incompatible');
              } else {
                debugPrint(
                    '[LyricsDiag] ACCEPT get query="${candidate.trackName}" cand="$itemTrackName" candArtist="$itemArtistName" durDiff=${matchResult.durationDiff?.inSeconds}s expected=${expectedLangCode ?? 'unknown'} detected=$detectedScript score=${matchResult.confidence.toStringAsFixed(2)}');
                // Preserve valid LRC timestamps even when durationDiff > 15s;
                // attach mismatch metadata so the UI can warn & offer manual offset.
                if (synced != null && synced.trim().isNotEmpty) {
                  final detailed = LyricParser.parseDetailed(
                    synced,
                    trackDuration: itemDuration ?? trackDuration,
                    source: 'lrclib_get_synced',
                    isInstrumentalTrack: isInstrumentalFlag,
                  );
                  if (detailed.isNotEmpty) {
                    return _ResolvedLyricsResult(
                      detailed.copyWith(
                        lrclibId: itemId,
                        lrclibDuration: itemDuration,
                        durationMismatch: matchResult.durationDiff,
                        needsSyncReview: matchResult.needsSyncReview,
                        resolvedActualDuration: trackDuration,
                      ),
                    );
                  }
                } else if (isInstrumentalFlag &&
                    (plain == null || plain.trim().isEmpty)) {
                  final dur = itemDuration ?? trackDuration;
                  if (dur != null && dur > const Duration(seconds: 5)) {
                    return _ResolvedLyricsResult(
                      LyricParser.parseDetailed(
                        '',
                        trackDuration: dur,
                        source: 'lrclib_get_instrumental',
                        isInstrumentalTrack: true,
                      ).copyWith(
                        lrclibId: itemId,
                        lrclibDuration: itemDuration,
                        durationMismatch: matchResult.durationDiff,
                        needsSyncReview: matchResult.needsSyncReview,
                        resolvedActualDuration: trackDuration,
                      ),
                    );
                  }
                }
                if (plain != null && plain.trim().isNotEmpty) {
                  plainFallback = plain;
                }
              }
            } else {
              debugPrint(
                  '[Lyrics] LRCLIB exact get candidate rejected: ${matchResult.reason}');
            }
          }
        } catch (e) {
          hadTransientError = true;
          debugPrint(
              '[Lyrics] LRCLIB get query failed for "${candidate.trackName}": $e. Continuing to search candidates...');
        }
      }
    }

    // Step D: Deterministic candidate search & full ranking via /api/search.
    // Evaluates ALL returned candidates and prefers strong identity + synced lyrics
    // over equivalent plain lyrics, never letting duration override identity mismatch.
    Map<dynamic, dynamic>? bestCandidateItem;
    LyricsMatchResult? bestMatchResult;
    double bestRankScore = -1.0;

    for (int i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      try {
        final queryParams = <String, dynamic>{};
        if (candidate.artistName.isNotEmpty) {
          queryParams['track_name'] = candidate.trackName;
          queryParams['artist_name'] = candidate.artistName;
          if (candidate.albumName != null && candidate.albumName!.isNotEmpty) {
            queryParams['album_name'] = candidate.albumName;
          }
        } else {
          queryParams['q'] = candidate.trackName;
        }

        final searchResp = await _requestWithRetry(
          'https://lrclib.net/api/search',
          queryParams: queryParams,
        );

        if (searchResp?.statusCode == 200 &&
            searchResp?.data is List &&
            (searchResp!.data as List).isNotEmpty) {
          final results = searchResp.data as List;

          for (final item in results) {
            if (item is! Map) continue;

            final itemTrackName = item['trackName'] as String? ?? '';
            final itemArtistName = item['artistName'] as String? ?? '';
            final itemAlbumName = item['albumName'] as String?;
            final itemDurationSec = (item['duration'] as num?)?.round();
            final itemDuration = itemDurationSec != null
                ? Duration(seconds: itemDurationSec)
                : null;
            final isInst = item['instrumental'] == true;

            final matchResult = LyricsValidator.evaluateMatch(
              queryTrackName: candidate.trackName,
              candidateTrackName: itemTrackName,
              queryArtistName: candidate.originalQueryArtist.isNotEmpty
                  ? candidate.originalQueryArtist
                  : candidate.artistName,
              candidateArtistName: itemArtistName,
              queryDuration: trackDuration,
              candidateDuration: itemDuration,
              queryAlbum: candidate.albumName ?? album,
              candidateAlbum: itemAlbumName,
              candidateIsInstrumental: isInst,
            );

            if (!matchResult.isValid) continue;

            final synced = item['syncedLyrics'] as String?;
            final plain = item['plainLyrics'] as String?;
            final hasSynced = synced != null && synced.trim().isNotEmpty;
            final hasPlain = plain != null && plain.trim().isNotEmpty;
            if (!hasSynced && !hasPlain && !isInst) continue;

            final sampleText = synced ?? plain ?? '';
            final hasStrongArtistMatch = matchResult.artistScore >= 0.85;
            final detectedScript = sampleText.isNotEmpty
                ? LyricsValidator.detectCandidateScriptLanguage(sampleText)
                : 'empty';
            if (expectedLangCode != null &&
                sampleText.isNotEmpty &&
                !LyricsValidator.isLyricLanguageCompatible(
                  text: sampleText,
                  expectedLangCode: expectedLangCode,
                  hasStrongArtistMatch: hasStrongArtistMatch,
                )) {
              debugPrint(
                  '[LyricsDiag] REJECT search query="${candidate.trackName}" artist="${candidate.artistName}" cand="$itemTrackName" candArtist="$itemArtistName" durDiff=${matchResult.durationDiff?.inSeconds}s expected=$expectedLangCode detected=$detectedScript score=${matchResult.confidence.toStringAsFixed(2)} reason=language_incompatible');
              continue;
            }

            // Deterministic rank score: identity + composite + synced preference + album bonus.
            var rankScore = (0.55 * matchResult.identityConfidence) +
                (0.45 * matchResult.confidence);
            if (hasSynced) {
              rankScore += 0.12;
            }
            if (album != null &&
                album.isNotEmpty &&
                itemAlbumName != null &&
                itemAlbumName.toLowerCase().contains(album.toLowerCase())) {
              rankScore += 0.04;
            }

            if (rankScore > bestRankScore) {
              bestRankScore = rankScore;
              bestCandidateItem = item;
              bestMatchResult = matchResult;
            }
          }
        }
      } catch (e) {
        hadTransientError = true;
        debugPrint(
            '[Lyrics] LRCLIB search failed for "${candidate.trackName}": $e');
      }
    }

    // Apply the highest-ranked valid candidate (preserving LRC timestamps even on >15s mismatch).
    if (bestCandidateItem != null && bestMatchResult != null) {
      final synced = bestCandidateItem['syncedLyrics'] as String?;
      final itemId = (bestCandidateItem['id'] as num?)?.toInt();
      final itemDurationSec = (bestCandidateItem['duration'] as num?)?.round();
      final itemDur =
          itemDurationSec != null ? Duration(seconds: itemDurationSec) : null;
      if (synced != null && synced.trim().isNotEmpty) {
        final isInst = bestCandidateItem['instrumental'] == true;
        final detailed = LyricParser.parseDetailed(
          synced,
          trackDuration: itemDur ?? trackDuration,
          source: 'lrclib_search_synced',
          isInstrumentalTrack: isInst,
        );
        if (detailed.isNotEmpty) {
          return _ResolvedLyricsResult(
            detailed.copyWith(
              lrclibId: itemId,
              lrclibDuration: itemDur,
              durationMismatch: bestMatchResult.durationDiff,
              needsSyncReview: bestMatchResult.needsSyncReview,
              resolvedActualDuration: trackDuration,
            ),
          );
        }
      }
      final plain = bestCandidateItem['plainLyrics'] as String?;
      if (plain != null && plain.trim().isNotEmpty) {
        plainFallback = plain;
      }
    }

    // Step E: Tier 4 Fallback — YouTube Timed Closed Captions
    if (track.isYoutube ||
        track.id.startsWith('youtube_') ||
        RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(track.id)) {
      final ytCaptions = await _fetchYouTubeClosedCaptions(track);
      if (ytCaptions != null && ytCaptions.isNotEmpty) {
        return _ResolvedLyricsResult(ytCaptions);
      }
    }

    // Step F: Unsynchronized plain lyrics fallback (Duration.zero, no fake timestamps)
    if (plainFallback != null && plainFallback.trim().isNotEmpty) {
      final plainLines = plainFallback
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .map((text) => LyricLine(time: Duration.zero, text: text))
          .toList();
      if (plainLines.isNotEmpty) {
        return _ResolvedLyricsResult(LyricsData(
            lines: plainLines, isSynced: false, source: 'plain_fallback'));
      }
    }

    return _ResolvedLyricsResult(
      LyricsData.empty,
      hadTransientError: hadTransientError,
    );
  }

  /// Fetches timed closed captions directly from YouTube for official video songs / lyric videos.
  Future<LyricsData?> _fetchYouTubeClosedCaptions(MusicItem track) async {
    try {
      final videoIdStr = _extractYouTubeVideoId(track);
      if (videoIdStr == null || videoIdStr.isEmpty) return null;

      final manifest = await _yt.videos.closedCaptions.getManifest(videoIdStr);
      if (manifest.tracks.isEmpty) return null;

      yte.ClosedCaptionTrackInfo? selectedTrack;
      final lang = resolveExpectedRecordingLanguage(track);
      final langCode = _mapLanguageToCode(lang);

      if (langCode != null) {
        // Only accept creator-uploaded captions; never fall back to YouTube auto-generated ASR
        // which hallucinates phonetic words during BGM/intros.
        selectedTrack = manifest
                .getByLanguage(langCode, autoGenerated: false)
                .firstOrNull ??
            manifest.getByLanguage('en', autoGenerated: false).firstOrNull;
      } else {
        selectedTrack =
            manifest.tracks.where((t) => !t.isAutoGenerated).firstOrNull;
      }

      if (selectedTrack == null) return null;

      final captionTrack = await _yt.videos.closedCaptions.get(selectedTrack);
      if (captionTrack.captions.isEmpty) return null;

      final lyricLines = <LyricLine>[];
      final captionSegments = <InstrumentalSegment>[];
      for (final caption in captionTrack.captions) {
        var text = caption.text.replaceAll('\n', ' ').trim();
        text = text
            .replaceAll(RegExp(r'>>\s*'), '')
            .replaceAll(
              RegExp(r'\[(பாடுதல்|singing|applause|laughter)\]',
                  caseSensitive: false),
              '',
            )
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (text.isEmpty) continue;

        final captionEnd = caption.duration > Duration.zero
            ? caption.offset + caption.duration
            : null;
        final cueType = LyricParser.classifyInstrumentalCue(text);
        if (cueType != null) {
          final segEnd =
              captionEnd ?? (caption.offset + const Duration(seconds: 6));
          if (segEnd > caption.offset) {
            captionSegments.add(
              InstrumentalSegment(
                startTime: caption.offset,
                endTime: segEnd,
                type: cueType,
                source: InstrumentalDetectionSource.captionMarker,
                confidence: SyncConfidence.medium,
              ),
            );
          }
          continue;
        }

        lyricLines.add(LyricLine(
          time: caption.offset,
          endTime: captionEnd,
          text: text,
          source: LyricsTimingSource.youtubeCaption,
          confidence: SyncConfidence.medium,
        ));
      }

      if (lyricLines.isNotEmpty || captionSegments.isNotEmpty) {
        // Enforce script compatibility: if track is Tamil, lyrics must NOT contain Kannada, Telugu, etc.
        if (langCode != null && lyricLines.isNotEmpty) {
          final sample = lyricLines.take(15).map((l) => l.text).join(' ');
          if (!_isScriptCompatible(sample, langCode)) {
            debugPrint(
                '[Lyrics] YouTube closed captions rejected: script incompatible with language $langCode');
            return null;
          }
        }

        final mergedSegments = LyricParser.mergeAndInferSegments(
          vocalLines: lyricLines,
          explicitSegments: captionSegments,
          trackDuration: _parseDuration(track.duration),
          isSynced: true,
        );

        debugPrint(
            '[Lyrics] Resolved ${lyricLines.length} timed lines and ${mergedSegments.length} segments from YouTube Closed Captions (${selectedTrack.language.name})');
        return LyricsData(
          lines: lyricLines,
          segments: mergedSegments,
          isSynced: true,
          source: 'youtube_timed_captions_${selectedTrack.language.code}',
          captionLanguage: selectedTrack.language.code,
        );
      }
    } catch (e) {
      debugPrint(
          '[Lyrics] YouTube closed captions lookup failed for "${track.title}": $e');
    }
    return null;
  }

  String? _extractYouTubeVideoId(MusicItem track) {
    if (track.id.startsWith('youtube_')) {
      return track.id.replaceFirst('youtube_', '').trim();
    }
    if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(track.id)) {
      return track.id;
    }
    if (track is Track &&
        track.sourceId != null &&
        track.sourceId!.isNotEmpty) {
      return track.sourceId!.replaceFirst('youtube_', '').trim();
    }
    if (track.filePath.contains('v=')) {
      final uri = Uri.tryParse(track.filePath);
      return uri?.queryParameters['v'];
    }
    return null;
  }

  String? _mapLanguageToCode(String? lang) {
    if (lang == null) return null;
    switch (lang.toLowerCase()) {
      case 'tamil':
        return 'ta';
      case 'telugu':
        return 'te';
      case 'hindi':
        return 'hi';
      case 'malayalam':
        return 'ml';
      case 'kannada':
        return 'kn';
      case 'punjabi':
        return 'pa';
      case 'bengali':
        return 'bn';
      case 'marathi':
        return 'mr';
      case 'english':
        return 'en';
      case 'spanish':
        return 'es';
      default:
        return null;
    }
  }

  bool _isScriptCompatible(String text, String langCode) {
    switch (langCode) {
      case 'ta': // Tamil
        // Reject if contains Kannada, Telugu, Devanagari, Malayalam, Bengali
        if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(text)) return false; // Kannada
        if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(text)) return false; // Telugu
        if (RegExp(r'[\u0900-\u097F]').hasMatch(text))
          return false; // Devanagari
        if (RegExp(r'[\u0D00-\u0D7F]').hasMatch(text))
          return false; // Malayalam
        return true;
      case 'te': // Telugu
        if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(text)) return false; // Tamil
        if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(text)) return false; // Kannada
        if (RegExp(r'[\u0900-\u097F]').hasMatch(text))
          return false; // Devanagari
        return true;
      case 'kn': // Kannada
        if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(text)) return false; // Tamil
        if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(text)) return false; // Telugu
        if (RegExp(r'[\u0900-\u097F]').hasMatch(text))
          return false; // Devanagari
        return true;
      case 'hi': // Hindi / Devanagari
        if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(text)) return false; // Tamil
        if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(text)) return false; // Kannada
        if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(text)) return false; // Telugu
        return true;
      case 'ml': // Malayalam
        if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(text)) return false; // Tamil
        if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(text)) return false; // Kannada
        return true;
      default:
        return true;
    }
  }

  Future<Response<dynamic>?> _requestWithRetry(
    String url, {
    required Map<String, dynamic> queryParams,
    int maxRetries = 2,
  }) async {
    for (int attempt = 0; attempt < maxRetries; attempt++) {
      try {
        final response =
            await _dio.get<dynamic>(url, queryParameters: queryParams);
        return response;
      } on DioException catch (e) {
        final statusCode = e.response?.statusCode;
        // Handle rate limiting (429), temporary unavailable (503), or transient timeouts/SSL handshakes
        final isTimeout = e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.sendTimeout;
        if ((statusCode == 429 || statusCode == 503 || isTimeout) &&
            attempt < maxRetries - 1) {
          final delayMs = 350 * (attempt + 1);
          await Future<void>.delayed(Duration(milliseconds: delayMs));
          continue;
        }
        if (statusCode == 404) {
          return null; // Normal missing result
        }
        rethrow;
      } catch (_) {
        rethrow;
      }
    }
    return null;
  }

  String? _extractAlbum(MusicItem track) {
    if (track is Track &&
        track.albumName != null &&
        track.albumName!.trim().isNotEmpty) {
      return track.albumName!.trim();
    }
    if (track is MediaSong && track.album.trim().isNotEmpty) {
      return track.album.trim();
    }
    return null;
  }

  Duration? _parseDuration(String durationStr) {
    final parts = durationStr.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]);
      final s = int.tryParse(parts[1]);
      if (m != null && s != null) return Duration(minutes: m, seconds: s);
    } else if (parts.length == 3) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final s = int.tryParse(parts[2]);
      if (h != null && m != null && s != null) {
        return Duration(hours: h, minutes: m, seconds: s);
      }
    }
    return null;
  }
}
