import 'dart:collection';

/// Confidence tier for lyric synchronization and instrumental detection.
enum SyncConfidence {
  high,
  medium,
  low,
  unknown,
}

/// Origin of lyric timing metadata.
enum LyricsTimingSource {
  lrc,
  enhancedLrc,
  youtubeCaption,
  plain,
}

/// Category of non-vocal / instrumental timeline segment.
enum InstrumentalSegmentType {
  intro,
  instrumental,
  interlude,
  bgm,
  outro,
  unknownNonVocal,
}

/// How an instrumental or non-vocal segment was identified.
enum InstrumentalDetectionSource {
  lrclibFlag,
  lrcMarker,
  captionMarker,
  timestampGap,
}

/// Word-level timing token parsed from Enhanced LRC (`<mm:ss.xx>word`).
class LyricsWord {
  final String text;
  final Duration startTime;
  final Duration? endTime;
  final SyncConfidence confidence;

  const LyricsWord({
    required this.text,
    required this.startTime,
    this.endTime,
    this.confidence = SyncConfidence.high,
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'startMs': startTime.inMilliseconds,
        if (endTime != null) 'endMs': endTime!.inMilliseconds,
        'confidence': confidence.name,
      };

  factory LyricsWord.fromJson(Map<String, dynamic> json) {
    final confName = json['confidence'] as String? ?? 'high';
    return LyricsWord(
      text: json['text'] as String? ?? '',
      startTime:
          Duration(milliseconds: (json['startMs'] as num?)?.toInt() ?? 0),
      endTime: json['endMs'] != null
          ? Duration(milliseconds: (json['endMs'] as num).toInt())
          : null,
      confidence: SyncConfidence.values.firstWhere(
        (c) => c.name == confName,
        orElse: () => SyncConfidence.high,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsWord &&
          runtimeType == other.runtimeType &&
          text == other.text &&
          startTime == other.startTime &&
          endTime == other.endTime &&
          confidence == other.confidence;

  @override
  int get hashCode =>
      text.hashCode ^
      startTime.hashCode ^
      endTime.hashCode ^
      confidence.hashCode;
}

/// Model representing a single line of lyrics with its start/end timestamps
/// and optional word-level timing tokens.
class LyricLine {
  final Duration time;
  final String text;
  final Duration? endTime;
  final List<LyricsWord> words;
  final bool isInstrumentalCue;
  final LyricsTimingSource source;
  final SyncConfidence confidence;

  const LyricLine({
    required this.time,
    required this.text,
    this.endTime,
    this.words = const [],
    this.isInstrumentalCue = false,
    this.source = LyricsTimingSource.lrc,
    this.confidence = SyncConfidence.high,
  });

  Duration get startTime => time;

  bool get hasWordTimestamps => words.isNotEmpty;

  LyricLine copyWith({
    Duration? time,
    String? text,
    Duration? endTime,
    List<LyricsWord>? words,
    bool? isInstrumentalCue,
    LyricsTimingSource? source,
    SyncConfidence? confidence,
  }) {
    return LyricLine(
      time: time ?? this.time,
      text: text ?? this.text,
      endTime: endTime ?? this.endTime,
      words: words ?? this.words,
      isInstrumentalCue: isInstrumentalCue ?? this.isInstrumentalCue,
      source: source ?? this.source,
      confidence: confidence ?? this.confidence,
    );
  }

  Map<String, dynamic> toJson() => {
        'startMs': time.inMilliseconds,
        'text': text,
        if (endTime != null) 'endMs': endTime!.inMilliseconds,
        if (words.isNotEmpty) 'words': words.map((w) => w.toJson()).toList(),
        if (isInstrumentalCue) 'isInstrumentalCue': true,
        'source': source.name,
        'confidence': confidence.name,
      };

  factory LyricLine.fromJson(Map<String, dynamic> json) {
    final sourceName = json['source'] as String? ?? 'lrc';
    final confName = json['confidence'] as String? ?? 'high';
    final rawWords = json['words'] as List<dynamic>? ?? const [];
    return LyricLine(
      time: Duration(milliseconds: (json['startMs'] as num?)?.toInt() ?? 0),
      text: json['text'] as String? ?? '',
      endTime: json['endMs'] != null
          ? Duration(milliseconds: (json['endMs'] as num).toInt())
          : null,
      words: rawWords
          .whereType<Map>()
          .map((m) => LyricsWord.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      isInstrumentalCue: json['isInstrumentalCue'] as bool? ?? false,
      source: LyricsTimingSource.values.firstWhere(
        (s) => s.name == sourceName,
        orElse: () => LyricsTimingSource.lrc,
      ),
      confidence: SyncConfidence.values.firstWhere(
        (c) => c.name == confName,
        orElse: () => SyncConfidence.high,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricLine &&
          runtimeType == other.runtimeType &&
          time == other.time &&
          text == other.text &&
          endTime == other.endTime &&
          isInstrumentalCue == other.isInstrumentalCue;

  @override
  int get hashCode =>
      time.hashCode ^
      text.hashCode ^
      endTime.hashCode ^
      isInstrumentalCue.hashCode;
}

/// Represents a detected instrumental / non-vocal passage in a synchronized timeline.
class InstrumentalSegment {
  final Duration startTime;
  final Duration endTime;
  final InstrumentalSegmentType type;
  final InstrumentalDetectionSource source;
  final SyncConfidence confidence;

  const InstrumentalSegment({
    required this.startTime,
    required this.endTime,
    required this.type,
    required this.source,
    required this.confidence,
  });

  Duration get duration =>
      endTime > startTime ? endTime - startTime : Duration.zero;

  bool get isValid =>
      endTime > startTime && confidence != SyncConfidence.unknown;

  String get displayLabel {
    switch (type) {
      case InstrumentalSegmentType.intro:
        return '♪  Intro';
      case InstrumentalSegmentType.interlude:
        return '♫  Interlude';
      case InstrumentalSegmentType.bgm:
        return '♪  Music';
      case InstrumentalSegmentType.outro:
        return '♪  Outro';
      case InstrumentalSegmentType.instrumental:
      case InstrumentalSegmentType.unknownNonVocal:
        return '♪  Instrumental';
    }
  }

  Map<String, dynamic> toJson() => {
        'startMs': startTime.inMilliseconds,
        'endMs': endTime.inMilliseconds,
        'type': type.name,
        'source': source.name,
        'confidence': confidence.name,
      };

  factory InstrumentalSegment.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String? ?? 'instrumental';
    final srcName = json['source'] as String? ?? 'lrcMarker';
    final confName = json['confidence'] as String? ?? 'medium';
    return InstrumentalSegment(
      startTime:
          Duration(milliseconds: (json['startMs'] as num?)?.toInt() ?? 0),
      endTime: Duration(milliseconds: (json['endMs'] as num?)?.toInt() ?? 0),
      type: InstrumentalSegmentType.values.firstWhere(
        (t) => t.name == typeName,
        orElse: () => InstrumentalSegmentType.instrumental,
      ),
      source: InstrumentalDetectionSource.values.firstWhere(
        (s) => s.name == srcName,
        orElse: () => InstrumentalDetectionSource.lrcMarker,
      ),
      confidence: SyncConfidence.values.firstWhere(
        (c) => c.name == confName,
        orElse: () => SyncConfidence.medium,
      ),
    );
  }
}

/// A single item on the merged synchronized lyrics + instrumental timeline.
class LyricsTimelineEntry {
  final LyricLine? line;
  final InstrumentalSegment? segment;

  const LyricsTimelineEntry.line(this.line) : segment = null;
  const LyricsTimelineEntry.segment(this.segment) : line = null;

  bool get isLine => line != null;
  bool get isSegment => segment != null;

  Duration get startTime => line?.startTime ?? segment!.startTime;
  Duration? get endTime => line?.endTime ?? segment?.endTime;
}

/// Typed playback context passed into the lyrics synchronization layer.
/// Keeps track identity, actual loaded audio duration, current position,
/// and user-controlled offset strictly decoupled from stored LRC timestamps.
class LyricsPlaybackContext {
  final String trackId;
  final String? youtubeVideoId;
  final Duration? actualDuration;
  final Duration playbackPosition;
  final Duration lyricsOffset;

  const LyricsPlaybackContext({
    required this.trackId,
    this.youtubeVideoId,
    this.actualDuration,
    required this.playbackPosition,
    this.lyricsOffset = Duration.zero,
  });

  /// Effective timeline lookup position.
  ///
  /// Positive [lyricsOffset]: lyrics appear later.
  /// Negative [lyricsOffset]: lyrics appear earlier.
  Duration get effectiveLyricsPosition => playbackPosition - lyricsOffset;

  LyricsPlaybackContext copyWith({
    Duration? actualDuration,
    Duration? playbackPosition,
    Duration? lyricsOffset,
  }) {
    return LyricsPlaybackContext(
      trackId: trackId,
      youtubeVideoId: youtubeVideoId,
      actualDuration: actualDuration ?? this.actualDuration,
      playbackPosition: playbackPosition ?? this.playbackPosition,
      lyricsOffset: lyricsOffset ?? this.lyricsOffset,
    );
  }
}

/// Container for resolved lyrics, explicitly capturing synchronization,
/// word-level availability, alignment review metadata, and verified/conservative
/// instrumental segments.
class LyricsData with IterableMixin<LyricLine> {
  final List<LyricLine> lines;
  final bool isSynced;
  final String? source;
  final List<InstrumentalSegment> segments;
  final bool hasWordTimestamps;
  final bool isInstrumentalTrack;
  final String? captionLanguage;
  final int? lrclibId;
  final Duration? lrclibDuration;
  final Duration? durationMismatch;
  final bool needsSyncReview;
  final Duration? resolvedActualDuration;

  const LyricsData({
    required this.lines,
    required this.isSynced,
    this.source,
    this.segments = const [],
    this.hasWordTimestamps = false,
    this.isInstrumentalTrack = false,
    this.captionLanguage,
    this.lrclibId,
    this.lrclibDuration,
    this.durationMismatch,
    this.needsSyncReview = false,
    this.resolvedActualDuration,
  });

  static const empty = LyricsData(lines: [], isSynced: false);

  LyricsData copyWith({
    List<LyricLine>? lines,
    bool? isSynced,
    String? source,
    List<InstrumentalSegment>? segments,
    bool? hasWordTimestamps,
    bool? isInstrumentalTrack,
    String? captionLanguage,
    int? lrclibId,
    Duration? lrclibDuration,
    Duration? durationMismatch,
    bool? needsSyncReview,
    Duration? resolvedActualDuration,
  }) {
    return LyricsData(
      lines: lines ?? this.lines,
      isSynced: isSynced ?? this.isSynced,
      source: source ?? this.source,
      segments: segments ?? this.segments,
      hasWordTimestamps: hasWordTimestamps ?? this.hasWordTimestamps,
      isInstrumentalTrack: isInstrumentalTrack ?? this.isInstrumentalTrack,
      captionLanguage: captionLanguage ?? this.captionLanguage,
      lrclibId: lrclibId ?? this.lrclibId,
      lrclibDuration: lrclibDuration ?? this.lrclibDuration,
      durationMismatch: durationMismatch ?? this.durationMismatch,
      needsSyncReview: needsSyncReview ?? this.needsSyncReview,
      resolvedActualDuration:
          resolvedActualDuration ?? this.resolvedActualDuration,
    );
  }

  @override
  Iterator<LyricLine> get iterator => lines.iterator;

  @override
  bool get isEmpty => lines.isEmpty && segments.isEmpty && !isInstrumentalTrack;

  @override
  bool get isNotEmpty => !isEmpty;

  @override
  int get length => lines.length;

  LyricLine operator [](int index) => lines[index];

  /// Builds a merged, chronologically sorted timeline of lyric lines and valid
  /// instrumental segments without duplicating overlapping intervals.
  List<LyricsTimelineEntry> buildTimeline() {
    final entries = <LyricsTimelineEntry>[
      for (final l in lines) LyricsTimelineEntry.line(l),
      for (final s in segments)
        if (s.isValid) LyricsTimelineEntry.segment(s),
    ];
    entries.sort((a, b) {
      final cmp = a.startTime.compareTo(b.startTime);
      if (cmp != 0) return cmp;
      // Place lyric lines before segments on exact tie
      return a.isLine ? -1 : 1;
    });
    return entries;
  }

  /// Returns the active **verified** instrumental segment at [position],
  /// strictly excluding inferred `timestampGap` entries so arbitrary gaps
  /// between lyric lines never display a ♪ indicator.
  InstrumentalSegment? findActiveVerifiedInstrumentalSegment(
      Duration position) {
    if (!isSynced || segments.isEmpty) return null;
    for (final seg in segments) {
      if (!seg.isValid) continue;
      if (seg.source == InstrumentalDetectionSource.timestampGap) continue;
      if (position >= seg.startTime && position < seg.endTime) {
        return seg;
      }
    }
    return null;
  }

  /// Binary-search active line index in [lines] using `startTime <= pos < effectiveEnd`.
  /// Returns `-1` when [position] is before the first line or inside an instrumental gap.
  int findActiveLineIndex(Duration position) {
    if (!isSynced || lines.isEmpty) return -1;
    int low = 0;
    int high = lines.length - 1;
    int candidate = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (lines[mid].startTime <= position) {
        candidate = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (candidate == -1) return -1;

    final line = lines[candidate];
    final effectiveEnd = line.endTime ??
        (candidate + 1 < lines.length ? lines[candidate + 1].startTime : null);
    if (effectiveEnd != null && position >= effectiveEnd) {
      return -1;
    }
    return candidate;
  }

  /// Finds active index in a merged [timeline] using binary search and active-range bounds.
  static int findActiveTimelineIndex(
    List<LyricsTimelineEntry> timeline,
    Duration position,
  ) {
    if (timeline.isEmpty) return -1;
    int low = 0;
    int high = timeline.length - 1;
    int candidate = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (timeline[mid].startTime <= position) {
        candidate = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (candidate == -1) return -1;

    final entry = timeline[candidate];
    final effectiveEnd = entry.endTime ??
        (candidate + 1 < timeline.length
            ? timeline[candidate + 1].startTime
            : null);
    if (effectiveEnd != null && position >= effectiveEnd) {
      return -1;
    }
    return candidate;
  }

  Map<String, dynamic> toJson() => {
        'v': 2,
        'isSynced': isSynced,
        if (source != null) 'source': source,
        'hasWordTimestamps': hasWordTimestamps,
        'isInstrumentalTrack': isInstrumentalTrack,
        if (captionLanguage != null) 'captionLanguage': captionLanguage,
        if (lrclibId != null) 'lrclibId': lrclibId,
        if (lrclibDuration != null)
          'lrclibDurationMs': lrclibDuration!.inMilliseconds,
        if (durationMismatch != null)
          'durationMismatchMs': durationMismatch!.inMilliseconds,
        if (needsSyncReview) 'needsSyncReview': true,
        if (resolvedActualDuration != null)
          'resolvedActualDurationMs': resolvedActualDuration!.inMilliseconds,
        'lines': lines.map((l) => l.toJson()).toList(),
        if (segments.isNotEmpty)
          'segments': segments.map((s) => s.toJson()).toList(),
      };

  factory LyricsData.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'] as List<dynamic>? ?? const [];
    final rawSegments = json['segments'] as List<dynamic>? ?? const [];
    final parsedLines = rawLines
        .whereType<Map>()
        .map((m) => LyricLine.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    final parsedSegments = rawSegments
        .whereType<Map>()
        .map((m) => InstrumentalSegment.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    return LyricsData(
      lines: parsedLines,
      isSynced: json['isSynced'] as bool? ?? false,
      source: json['source'] as String?,
      segments: parsedSegments,
      hasWordTimestamps: json['hasWordTimestamps'] as bool? ??
          parsedLines.any((l) => l.hasWordTimestamps),
      isInstrumentalTrack: json['isInstrumentalTrack'] as bool? ?? false,
      captionLanguage: json['captionLanguage'] as String?,
      lrclibId: (json['lrclibId'] as num?)?.toInt(),
      lrclibDuration: json['lrclibDurationMs'] != null
          ? Duration(milliseconds: (json['lrclibDurationMs'] as num).toInt())
          : null,
      durationMismatch: json['durationMismatchMs'] != null
          ? Duration(milliseconds: (json['durationMismatchMs'] as num).toInt())
          : null,
      needsSyncReview: json['needsSyncReview'] as bool? ?? false,
      resolvedActualDuration: json['resolvedActualDurationMs'] != null
          ? Duration(
              milliseconds: (json['resolvedActualDurationMs'] as num).toInt())
          : null,
    );
  }
}

/// Parser for standard `.lrc` and Enhanced LRC (`<mm:ss.xx>word`) formatted lyrics.
class LyricParser {
  static final RegExp _lineTagRegex = RegExp(r'\[(\d+):(\d+)(?:\.(\d+))?\]');
  static final RegExp _wordTagRegex = RegExp(r'<(\d+):(\d+)(?:\.(\d+))?>');
  static final RegExp _offsetTagRegex =
      RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]$', caseSensitive: false);

  static final RegExp _explicitInstrumentalCueRegex = RegExp(
    r'^(?:\[(?:instrumental|music|interlude|intro|outro|இசை)\]|\((?:instrumental|music|interlude|intro|outro)\)|♪+|♫+)$',
    caseSensitive: false,
  );

  static Duration? _parseTimestamp(
      String minStr, String secStr, String? msStr) {
    final minutes = int.tryParse(minStr);
    final seconds = int.tryParse(secStr);
    if (minutes == null ||
        seconds == null ||
        minutes < 0 ||
        seconds < 0 ||
        seconds >= 60) {
      return null;
    }
    final rawMs = (msStr ?? '00').replaceAll(RegExp(r'[^0-9]'), '');
    final ms = int.tryParse(rawMs.padRight(3, '0').substring(0, 3)) ?? 0;
    return Duration(minutes: minutes, seconds: seconds, milliseconds: ms);
  }

  /// Classifies an explicit instrumental cue string, returning its segment type
  /// or `null` if [rawText] is a normal vocal lyric line.
  static InstrumentalSegmentType? classifyInstrumentalCue(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;
    if (!_explicitInstrumentalCueRegex.hasMatch(trimmed)) return null;
    final lower = trimmed.toLowerCase();
    if (lower.contains('intro')) return InstrumentalSegmentType.intro;
    if (lower.contains('outro')) return InstrumentalSegmentType.outro;
    if (lower.contains('interlude')) return InstrumentalSegmentType.interlude;
    if (lower.contains('music') || lower.contains('இசை')) {
      return InstrumentalSegmentType.bgm;
    }
    return InstrumentalSegmentType.instrumental;
  }

  /// Parses standard and Enhanced LRC formatted [lrcText] into sorted [LyricLine]s.
  ///
  /// - Supports multi-timestamp lines (`[00:12.30][00:15.50] Hello world!`).
  /// - Supports Enhanced LRC word tags (`[00:12.00] <00:12.20>Hello <00:12.60>world`),
  ///   populating `LyricLine.words` and stripping `<...>` markup from `text`.
  /// - Marks explicit instrumental cues (`[Instrumental]`, `[Music]`, `♪`, etc.)
  ///   with `isInstrumentalCue: true`.
  static List<LyricLine> parse(String lrcText) {
    final rawLines = lrcText.split('\n');
    final List<LyricLine> lyrics = [];

    // Standard LRC `[offset:±ms]`: positive shifts lyrics earlier (subtract),
    // negative shifts lyrics later (add).
    int offsetMs = 0;
    for (var raw in rawLines) {
      final offsetMatch = _offsetTagRegex.firstMatch(raw.trim());
      if (offsetMatch != null) {
        offsetMs = int.tryParse(offsetMatch.group(1)!) ?? 0;
      }
    }

    Duration applyOffset(Duration raw) {
      if (offsetMs == 0) return raw;
      final shiftedMs = raw.inMilliseconds - offsetMs;
      return Duration(milliseconds: shiftedMs < 0 ? 0 : shiftedMs);
    }

    for (var line in rawLines) {
      line = line.trim();
      if (line.isEmpty) continue;
      if (_offsetTagRegex.hasMatch(line)) continue;

      final matches = _lineTagRegex.allMatches(line).toList();
      if (matches.isEmpty) continue;

      final rawBody = line.substring(matches.last.end).trim();
      final wordResult = _parseEnhancedWords(rawBody);
      final cleanText = wordResult.$1;
      final shiftedWords = offsetMs == 0 || wordResult.$2.isEmpty
          ? wordResult.$2
          : wordResult.$2
              .map(
                (w) => LyricsWord(
                  text: w.text,
                  startTime: applyOffset(w.startTime),
                  endTime: w.endTime != null ? applyOffset(w.endTime!) : null,
                  confidence: w.confidence,
                ),
              )
              .toList();
      final cueType = classifyInstrumentalCue(cleanText);

      for (final match in matches) {
        final duration = _parseTimestamp(
          match.group(1)!,
          match.group(2)!,
          match.group(3),
        );
        if (duration == null) continue;

        lyrics.add(
          LyricLine(
            time: applyOffset(duration),
            text: cleanText,
            words: matches.length == 1 ? shiftedWords : const [],
            isInstrumentalCue: cueType != null,
            source: shiftedWords.isNotEmpty
                ? LyricsTimingSource.enhancedLrc
                : LyricsTimingSource.lrc,
            confidence: SyncConfidence.high,
          ),
        );
      }
    }

    lyrics.sort((a, b) => a.time.compareTo(b.time));
    return lyrics;
  }

  /// Parses Enhanced LRC word tags (`<mm:ss.xx>word`) from [rawBody].
  /// Returns `(cleanText, words)`. Never fabricates word timestamps.
  static (String, List<LyricsWord>) _parseEnhancedWords(String rawBody) {
    final matches = _wordTagRegex.allMatches(rawBody).toList();
    if (matches.isEmpty) {
      final stripped = rawBody
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return (stripped, const []);
    }

    final words = <LyricsWord>[];
    final cleanBuf = StringBuffer();

    // Text before the first word tag (preserve if non-empty)
    final prefix = rawBody.substring(0, matches.first.start).trim();
    if (prefix.isNotEmpty) {
      cleanBuf.write(prefix);
    }

    for (int i = 0; i < matches.length; i++) {
      final m = matches[i];
      final startTime = _parseTimestamp(m.group(1)!, m.group(2)!, m.group(3));
      final nextStart =
          (i + 1 < matches.length) ? matches[i + 1].start : rawBody.length;
      final segmentText = rawBody.substring(m.end, nextStart).trim();

      if (segmentText.isNotEmpty) {
        if (cleanBuf.isNotEmpty) cleanBuf.write(' ');
        cleanBuf.write(segmentText);

        if (startTime != null) {
          words.add(
            LyricsWord(
              text: segmentText,
              startTime: startTime,
              confidence: SyncConfidence.high,
            ),
          );
        }
      }
    }

    // Sort and assign safe endTimes from subsequent word startTimes
    words.sort((a, b) => a.startTime.compareTo(b.startTime));
    final finalizedWords = <LyricsWord>[];
    for (int i = 0; i < words.length; i++) {
      final w = words[i];
      final nextStart = i + 1 < words.length ? words[i + 1].startTime : null;
      final end =
          (nextStart != null && nextStart > w.startTime) ? nextStart : null;
      finalizedWords.add(
        LyricsWord(
          text: w.text,
          startTime: w.startTime,
          endTime: end,
          confidence: w.confidence,
        ),
      );
    }

    return (
      cleanBuf
          .toString()
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim(),
      finalizedWords,
    );
  }

  /// Parses [lrcText] into a complete [LyricsData] with separated lyric lines,
  /// explicit instrumental segments, and conservative gap-inferred segments.
  static LyricsData parseDetailed(
    String lrcText, {
    Duration? trackDuration,
    String? source,
    bool isInstrumentalTrack = false,
  }) {
    final parsedAll = parse(lrcText);
    if (parsedAll.isEmpty) {
      if (isInstrumentalTrack &&
          trackDuration != null &&
          trackDuration > const Duration(seconds: 5)) {
        return LyricsData(
          lines: const [],
          isSynced: true,
          source: source,
          isInstrumentalTrack: true,
          segments: [
            InstrumentalSegment(
              startTime: Duration.zero,
              endTime: trackDuration,
              type: InstrumentalSegmentType.instrumental,
              source: InstrumentalDetectionSource.lrclibFlag,
              confidence: SyncConfidence.high,
            ),
          ],
        );
      }
      return LyricsData.empty;
    }

    final vocalLines = <LyricLine>[];
    final segments = <InstrumentalSegment>[];

    for (int i = 0; i < parsedAll.length; i++) {
      final current = parsedAll[i];
      final nextTime = i + 1 < parsedAll.length ? parsedAll[i + 1].time : null;

      if (current.isInstrumentalCue) {
        final segType = classifyInstrumentalCue(current.text) ??
            InstrumentalSegmentType.instrumental;
        final segEnd = nextTime ??
            (trackDuration != null && trackDuration > current.time
                ? trackDuration
                : current.time + const Duration(seconds: 10));
        if (segEnd > current.time) {
          segments.add(
            InstrumentalSegment(
              startTime: current.time,
              endTime: segEnd,
              type: segType,
              source: InstrumentalDetectionSource.lrcMarker,
              confidence: SyncConfidence.medium,
            ),
          );
        }
      } else if (current.text.isNotEmpty) {
        // Assign conservative endTime if a next line/cue exists
        final inferredEnd = current.endTime ??
            (nextTime != null && nextTime > current.time
                ? _conservativeLineEnd(current, nextTime)
                : (trackDuration != null && trackDuration > current.time
                    ? _conservativeLineEnd(current, trackDuration)
                    : null));
        vocalLines.add(current.copyWith(endTime: inferredEnd));
      }
    }

    final mergedSegments = mergeAndInferSegments(
      vocalLines: vocalLines,
      explicitSegments: segments,
      trackDuration: trackDuration,
      isSynced: true,
    );

    return LyricsData(
      lines: vocalLines,
      isSynced: true,
      source: source,
      segments: mergedSegments,
      hasWordTimestamps: vocalLines.any((l) => l.hasWordTimestamps),
      isInstrumentalTrack: isInstrumentalTrack,
    );
  }

  /// Computes a conservative line endTime before [boundary]:
  /// - If the gap is short (`<= 10s`), the line spans until [boundary].
  /// - If the gap is long (`> 10s`), cap the active vocal line at `min(8s, gap * 0.4)`
  ///   so it doesn't stay highlighted across a long instrumental interlude/outro.
  static Duration _conservativeLineEnd(LyricLine line, Duration boundary) {
    if (boundary <= line.time) return line.time;
    final gap = boundary - line.time;
    if (gap <= const Duration(seconds: 10)) {
      return boundary;
    }
    if (line.words.isNotEmpty && line.words.last.startTime > line.time) {
      final wordTail = line.words.last.endTime ??
          (line.words.last.startTime + const Duration(seconds: 2));
      return wordTail < boundary ? wordTail : boundary;
    }
    final cap = Duration(
      milliseconds: (gap.inMilliseconds * 0.4).round().clamp(3000, 8000),
    );
    return line.time + cap;
  }

  /// Combines explicit instrumental segments with conservative synced-timeline
  /// gap inference (`SyncConfidence.low`), strictly avoiding overlaps with vocal lines.
  static List<InstrumentalSegment> mergeAndInferSegments({
    required List<LyricLine> vocalLines,
    required List<InstrumentalSegment> explicitSegments,
    required Duration? trackDuration,
    required bool isSynced,
  }) {
    if (!isSynced || vocalLines.isEmpty) {
      return explicitSegments.where((s) => s.isValid).toList()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));
    }

    final result = <InstrumentalSegment>[
      for (final s in explicitSegments)
        if (s.isValid) s,
    ];

    bool overlapsExplicitOrVocal(Duration start, Duration end) {
      for (final s in result) {
        if (start < s.endTime && end > s.startTime) return true;
      }
      for (final l in vocalLines) {
        final lEnd = l.endTime ?? (l.startTime + const Duration(seconds: 4));
        if (start < lEnd && end > l.startTime) return true;
      }
      return false;
    }

    // 1. Intro before first vocal line (>= 10s)
    final firstStart = vocalLines.first.startTime;
    if (firstStart >= const Duration(seconds: 10) &&
        !overlapsExplicitOrVocal(Duration.zero, firstStart)) {
      result.add(
        InstrumentalSegment(
          startTime: Duration.zero,
          endTime: firstStart,
          type: InstrumentalSegmentType.intro,
          source: InstrumentalDetectionSource.timestampGap,
          confidence: SyncConfidence.low,
        ),
      );
    }

    // 2. Interludes between vocal lines (gap >= 10s after conservative vocal end)
    for (int i = 0; i + 1 < vocalLines.length; i++) {
      final current = vocalLines[i];
      final next = vocalLines[i + 1];
      final gapStart = current.endTime ?? current.startTime;
      final gapEnd = next.startTime;
      if (gapEnd - gapStart >= const Duration(seconds: 10) &&
          !overlapsExplicitOrVocal(gapStart, gapEnd)) {
        result.add(
          InstrumentalSegment(
            startTime: gapStart,
            endTime: gapEnd,
            type: InstrumentalSegmentType.interlude,
            source: InstrumentalDetectionSource.timestampGap,
            confidence: SyncConfidence.low,
          ),
        );
      }
    }

    // 3. Outro after final vocal line (>= 12s remaining)
    if (trackDuration != null && trackDuration > vocalLines.last.startTime) {
      final lastEnd = vocalLines.last.endTime ??
          (vocalLines.last.startTime + const Duration(seconds: 5));
      if (trackDuration > lastEnd &&
          trackDuration - lastEnd >= const Duration(seconds: 12) &&
          !overlapsExplicitOrVocal(lastEnd, trackDuration)) {
        result.add(
          InstrumentalSegment(
            startTime: lastEnd,
            endTime: trackDuration,
            type: InstrumentalSegmentType.outro,
            source: InstrumentalDetectionSource.timestampGap,
            confidence: SyncConfidence.low,
          ),
        );
      }
    }

    result.sort((a, b) => a.startTime.compareTo(b.startTime));
    return result;
  }
}
