import 'package:flutter/foundation.dart';
import 'youtube_model.dart';
import '../../search/domain/online_playlist.dart';
import '../../search/domain/query_relevance_evaluator.dart';
import '../../search/domain/search_diagnostics.dart';

/// Level of confidence that a YouTube result represents a genuine, playable music track.
enum MusicTrackConfidence {
  /// Confirmed official music release (Official Music Video, Official Audio,
  /// verified record label / artist channel, VEVO, YouTube Music category).
  officialMusic,

  /// Highly likely to be a legitimate song, performance, or version
  /// (matches standard song conventions, reasonable duration, positive musical cues).
  likelyMusic,

  /// Ambiguous metadata: lacks strong positive music markers, but also lacks
  /// any non-music evidence. Treated cautiously.
  uncertain,

  /// Confirmed non-music content (comedy sketch, podcast, talk show, reaction,
  /// vlog, gameplay, review, drama episode, movie scene, advertisement, etc.).
  rejected,
}

/// Structured verdict returned by [MusicResultClassifier.evaluateRecommendationEligibility]
/// indicating whether a candidate represents genuine music rather than utility audio.
class MusicEligibilityVerdict {
  final bool eligible;
  final String? reason;
  final int utilityScore;

  const MusicEligibilityVerdict({
    required this.eligible,
    this.reason,
    this.utilityScore = 0,
  });

  @override
  String toString() =>
      'MusicEligibilityVerdict(eligible: $eligible, score: $utilityScore, reason: $reason)';
}

/// Detailed classification verdict for a YouTube video.
class MusicTrackClassification {
  final MusicTrackConfidence confidence;
  final bool isMusic;
  final String? rejectionReason;
  final int musicScore;

  const MusicTrackClassification({
    required this.confidence,
    required this.isMusic,
    this.rejectionReason,
    this.musicScore = 0,
  });

  @override
  String toString() =>
      'MusicTrackClassification(confidence: $confidence, isMusic: $isMusic, score: $musicScore, reason: $rejectionReason)';
}

/// A comprehensive, deterministic, zero-AI classifier that identifies genuine
/// music tracks and rejects irrelevant general YouTube videos (comedy clips, podcasts,
/// talk shows, vlogs, reactions, gameplay, web series, movie scenes, roasts, etc.).
class MusicResultClassifier {
  /// Classifies a [video] into a [MusicTrackClassification].
  static MusicTrackClassification classify(
    YouTubeVideo video, {
    String? query,
    bool forIndividualPlayback = false,
    bool enableLogging = true,
  }) {
    final rawTitle = (video.rawTitle ?? video.title).trim();
    final rawChannel = (video.rawChannelTitle ?? video.channelTitle).trim();
    final durationSec = _parseDurationSeconds(video.duration);

    final titleLower = rawTitle.toLowerCase();
    final channelLower = rawChannel.toLowerCase();
    final queryLower = (query ?? '').toLowerCase().trim();

    MusicTrackClassification makeVerdict(
      MusicTrackConfidence confidence,
      bool isMusic,
      String? rejectionReason,
      int score,
    ) {
      final verdict = MusicTrackClassification(
        confidence: confidence,
        isMusic: isMusic,
        rejectionReason: rejectionReason,
        musicScore: score,
      );
      if (enableLogging) {
        if (!isMusic || confidence == MusicTrackConfidence.rejected) {
          debugPrint(
            '[MusicClassifier] REJECTED: "$rawTitle" [dur: ${video.duration}, chan: "$rawChannel"] -> ${rejectionReason ?? "Rejected"}',
          );
        } else {
          debugPrint(
            '[MusicClassifier] ACCEPTED: "$rawTitle" [dur: ${video.duration}, chan: "$rawChannel"] -> tier: ${confidence.name}, score: $score',
          );
        }
      }
      return verdict;
    }

    // 0. Verified Music Catalogue Signal:
    // Tracks identified via official MusicBrainz or Apple iTunes catalogue are confirmed studio releases.
    if (video.metadataProvider == 'musicbrainz' ||
        video.metadataProvider == 'itunes') {
      return makeVerdict(
        MusicTrackConfidence.officialMusic,
        true,
        null,
        100,
      );
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1. Definite Non-Music Signals (REJECTION CHECKS)
    // ─────────────────────────────────────────────────────────────────────────

    // Channel-level rejection: non-music entertainment, scene vaults, clips & comedy channels
    final nonMusicChannelPatterns = [
      // Scene / Vault / Piracy channels
      'cinema vault',
      'movie vault',
      'comedy vault',
      'film vault',
      'scenes hub',
      'comedy galatta',
      'comedy junction',
      'comedy club',
      'tamil comedy',
      'telugu comedy',
      'hindi comedy',
      'cine comedy',
      'movie scenes',
      'movie scene',
      'film scenes',
      'action scenes',
      'scene clips',
      'entertainment vault',
      'tamil cinema vault',
      'telugu cinema vault',
      'filmnagar',
      'sillymonks',
      'movie masala',
      // Influencer / Vlogger / Commentary / Roasting / Creator channels
      'irfan\'s view',
      'irfans view',
      'irfan view',
      'madan gowri',
      'mg squad',
      'parithabangal',
      'gopi sudhakar',
      'mic set',
      'micset',
      'jump cuts',
      'jumpcuts',
      'plip plip',
      'plipplip',
      'black sheep',
      'blacksheep',
      'ttf vasan',
      'twin throttlers',
      'village cooking',
      'peppa foodie',
      'food lovers tv',
      'dindigul food court',
      'a2d channel',
      'tech boss',
      'tamil tech',
      'tamil pokkisham',
      'vj siddhu vlogs',
      'vj siddhu',
      'puvi vlogs',
      'cherry vlogs',
      'sivaangi krishnakumar',
      'sivaangi',
      'pugazh',
      'manimegalai',
      'blue sattai',
      'tamil talkies',
      'touring talkies',
      'redn owl',
      'red\'n owl',
      'it is prashanth',
      'valai pechu',
      // Sports Entertainment / Wrestling / Combat channels
      'wwe',
      'world wrestling entertainment',
      'wrestling',
      'smackdown',
      'wrestlemania',
      'royal rumble',
      'all elite wrestling',
      'aew',
      'ufc',
      'mma',
      'bellator',
      // Instagram Meme / Skit / Reel / Comedy page channels
      'kaathadi club',
      'editz',
      'amv',
      'vfx',
      'kaathadi',
      'guyskills',
      'guy skills',
      'awesome machi',
      'awesomemachi',
      'mokkapostu',
      'mokka postu',
      'mokka post',
      'chennai memes',
      'tamil memes',
      'troll cinema',
      'troll machi',
      'fun panrom',
      'nakkalites',
      'temple monkeys',
      'fully sury',
      'bad company',
      'put chutney',
      'singam pulli',
      'karikku',
      'filtercopy',
      'hasley india',
      'round2hell',
      'r2h',
      'ashish chanchlani',
      'carryminati',
      'harsh beniwal',
      'bb ki vines',
      'bhuvan bam',
      // Media / Gossip / News / Public Review portals
      'behindwoods',
      'behindwoods air',
      'behindwoods ice',
      'behindwoods tv',
      'behindwoods o2',
      'galatta tamil',
      'galatta plus',
      'galatta voice',
      'indiaglitz',
      'cinema vikatan',
      'vikatan tv',
      'time pass vikatan',
      'filmibeat',
      'cineulagam',
      'cinema express',
      'polimer news',
      'sun news',
      'news7 tamil',
      'puthiyathalaimurai',
      'thanthi tv',
    ];

    for (final pattern in nonMusicChannelPatterns) {
      if (channelLower.contains(pattern)) {
        if (!_isOfficialMusicLabel(channelLower)) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Non-music entertainment or scene vault channel: "$rawChannel"',
            0,
          );
        }
      }
    }

    // Universal non-music creator / influencer / vlogger / entertainment channel archetypes
    if (_hasCreatorChannelArchetype(channelLower)) {
      if (!_isOfficialMusicLabel(channelLower)) {
        final hasMusicProof = _hasExplicitMusicKeyword(titleLower) ||
            titleLower.contains('official audio') ||
            titleLower.contains('official video') ||
            titleLower.contains('lyric video');
        if (!hasMusicProof) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Creator / influencer / vlogger channel ($rawChannel) lacking verified music release',
            0,
          );
        }
      }
    }

    // Reject unofficial 8D / 16D / 3D fan-edited audio uploads (often misattributed
    // or completely different devotional/ambient tracks reuploaded under hit titles).
    if (RegExp(r'\b(8d|16d|3d)\s+(audio|song|music|version|mix|edit|remix)\b')
            .hasMatch(titleLower) &&
        !_isOfficialMusicLabel(channelLower)) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Unofficial 8D/16D/3D audio-modified upload: "$rawTitle"',
        0,
      );
    }

    // Universal non-music creator / influencer / review / challenge title archetypes
    if (_hasCreatorTitleArchetype(titleLower, rawTitle)) {
      final isOfficialSong = titleLower.contains('official music video') ||
          titleLower.contains('official audio') ||
          titleLower.contains('lyric video') ||
          titleLower.contains('lyrical video') ||
          titleLower.contains('full video song') ||
          titleLower.contains('original soundtrack');
      if (!isOfficialSong && !_isOfficialMusicLabel(channelLower)) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Creator vlog, challenge, review, or lifestyle title structure',
          0,
        );
      }
    }

    // A. Comedy, sketches, jokes, roasts, pranks, memes, and laughter emojis
    final comedyPatterns = [
      'standup comedy',
      'stand-up comedy',
      'standup',
      'stand-up',
      'roast video',
      'roast',
      'prank video',
      'prank',
      'funny video',
      'funny clips',
      'funny clip',
      'funny scenes',
      'comedy scenes',
      'comedy scene',
      'comedy sketch',
      'comedy clips',
      'comedy club',
      'kaathadi club',
      'troll video',
      'meme video',
      'jokes',
      'laughter club',
      'mimicry',
      'stress buster',
      'non-stop comedy',
      'non stop comedy',
      'comedy show',
      'chiri show',
      'comedy track',
      'comedy galatta',
      'comedy time',
      'laughter time',
      'goundamani',
      'senthil',
      'vadivelu',
      'vivek comedy',
      'santhanam comedy',
      'brahmanandam',
      'ali comedy',
      'sunil comedy',
      'jagathy',
      'suraj venjaramoodu',
      'innocent comedy',
      'kapil sharma',
      'johnny lever',
      'ultimate comedy',
      'super comedy',
      'blockbuster comedy',
      'evergreen comedy',
    ];

    for (final pattern in comedyPatterns) {
      if (titleLower.contains(pattern) || channelLower.contains(pattern)) {
        if (!_isExplicitQueryMatch(pattern, queryLower)) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Comedy or entertainment sketch content ($pattern)',
            0,
          );
        }
      }
    }

    // Check for laughter emojis (😂, 🤣, 😆) in titles
    if (rawTitle.contains('😂') ||
        rawTitle.contains('🤣') ||
        rawTitle.contains('😆')) {
      if (!_isOfficialMusicLabel(channelLower)) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Comedy / meme laughter marker in title',
          0,
        );
      }
    }

    // Wrestling / Combat Sports Entertainment Promos & Shows (e.g. WWE: Voices, Smackdown highlights)
    if (RegExp(
            r'\b(wwe:|wwe\s|smackdown|raw highlights|wrestlemania|royal rumble|aew dynamite|ufc \d+|mma fight)\b',
            caseSensitive: false)
        .hasMatch(titleLower)) {
      if (!_isExplicitQueryMatch('wwe', queryLower) &&
          !_isExplicitQueryMatch('wrestling', queryLower) &&
          !_isExplicitQueryMatch('ufc', queryLower)) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Wrestling / combat sports entertainment content',
          0,
        );
      }
    }

    // Sports auctions, match discussions, commentary, and talk/debate clips
    // (e.g. "IPL 2027 CSK auction discussion"). Preserves legitimate sports
    // anthems/theme songs when explicit music cues are present.
    final hasStrongMusicCue = RegExp(
      r'\b(song|songs|anthem|theme|bgm|ost|soundtrack|music video|lyrical|official audio|official video)\b',
      caseSensitive: false,
    ).hasMatch(titleLower);
    final isSportsOrDiscussion = RegExp(
      r'\b(auction|discussion|match preview|match review|post[- ]match|pre[- ]match|playing xi|fantasy tips|squad analysis|mega auction|mini auction|retention list|trade window|debate|roast)\b',
      caseSensitive: false,
    ).hasMatch(titleLower);
    if (isSportsOrDiscussion &&
        !hasStrongMusicCue &&
        !_isOfficialMusicLabel(channelLower) &&
        !_isLegitimateMusicalSuite(titleLower)) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Sports auction, discussion, or non-music commentary content',
        0,
      );
    }

    // B. Podcasts, talk shows, interviews, Q&A, and episodic content
    final podcastPatterns = [
      'podcast',
      'talk show',
      'round table',
      'interview',
      'press meet',
      'success meet',
      'press conference',
      'conversation with',
      'q&a',
      'full episode',
      'part - ',
      'part -',
      'part- ',
      'part-',
    ];

    for (final pattern in podcastPatterns) {
      if (titleLower.contains(pattern) || channelLower.contains(pattern)) {
        if (!_isLegitimateMusicalSuite(titleLower)) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Podcast, talk show, interview, or episodic content ($pattern)',
            0,
          );
        }
      }
    }

    // Check episodic regex (e.g. "Ep 12", "Ep. 45", "Episode 10", or long "Part 1")
    final episodeRegex =
        RegExp(r'\b(ep|episode)\.?\s*#?\s*\d+\b', caseSensitive: false);
    final longPartRegex = RegExp(r'\bpart\s+[1-9]\d*\b', caseSensitive: false);
    if ((episodeRegex.hasMatch(rawTitle) ||
            (_parseDurationSeconds(video.duration) > 360 &&
                longPartRegex.hasMatch(rawTitle))) &&
        !_isLegitimateMusicalSuite(titleLower)) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Episodic numbering indicates non-music show/series',
        0,
      );
    }

    // B.2. Generic placeholder / clickbait spam uploads without recording identity
    final genericPlaceholderRegex = RegExp(
      r'^(new|latest|trending|top|viral|best)\s+(song|songs|music|track|tracks|hits|hit)(\s+(19|20)\d{2})?$',
      caseSensitive: false,
    );
    final hasVerifiedIdentity = video.metadataProvider == 'itunes' ||
        video.metadataProvider == 'musicbrainz' ||
        (video.albumName != null && video.albumName!.trim().isNotEmpty) ||
        (video.canonicalArtist != null &&
            video.canonicalArtist!.trim().isNotEmpty) ||
        channelLower.endsWith(' - topic') ||
        channelLower.contains('vevo');
    if (!hasVerifiedIdentity &&
        genericPlaceholderRegex.hasMatch(rawTitle.trim())) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Generic placeholder upload without recording identity',
        0,
      );
    }

    // C. Reactions, reviews, critiques, and breakdowns
    final reactionPatterns = [
      'reaction',
      'reacts to',
      'reacting to',
      'first time hearing',
      'first listen',
      'honest review',
      'album review',
      'song review',
      'breakdown',
      'analysis',
      'critique',
    ];

    for (final pattern in reactionPatterns) {
      if (titleLower.contains(pattern) || channelLower.contains(pattern)) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Reaction, review, or critique video',
          0,
        );
      }
    }

    // C.2. Video essays, commentary, documentaries, exposé videos, controversy breakdowns, and industry discussions
    final commentaryAndDocPatterns = [
      'dark truth',
      'the dark truth',
      'truth of',
      'the truth of',
      'truth about',
      'the truth about',
      'music industry',
      'film industry',
      'cinema industry',
      'paid pr',
      'pr game',
      'video essay',
      'case study',
      'documentary',
      'scam exposed',
      'exposed',
      'expose',
      'controversy',
      'downfall of',
      'rise and fall',
      'rise & fall',
      'what happened to',
      'untold story',
      'hidden truth',
      'dark side of',
      'conspiracy',
      'biography',
      'history of',
      'evolution of',
      'ending explained',
      'story explained',
      'scene breakdown',
    ];

    for (final pattern in commentaryAndDocPatterns) {
      if (titleLower.contains(pattern) || channelLower.contains(pattern)) {
        if (!_isLegitimateMusicalSuite(titleLower)) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Commentary, documentary, video essay, or industry discussion ($pattern)',
            0,
          );
        }
      }
    }

    // D. Gaming, walkthroughs, vlogs, tech, tutorials, and unboxings
    final generalVideoPatterns = [
      'gameplay',
      'playthrough',
      'walkthrough',
      'gaming',
      'vlog',
      'daily vlog',
      'travel vlog',
      'unboxing',
      'tutorial',
      'how to',
      // 'diy' moved to word boundary
      'live stream',
      'livestream',
      'stream archive',
      'news live',
      'highlights',
      'match highlights',
    ];

    for (final pattern in generalVideoPatterns) {
      if (titleLower.contains(pattern) || channelLower.contains(pattern)) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Gaming, vlog, tutorial, news, or general video',
          0,
        );
      }
    }

    // E. Web series, movies, serials, dramatic scenes, dialogues
    final dramaScenePatterns = [
      'web series',
      'short film',
      'full movie',
      'movie scene',
      'movie scenes',
      'climax scene',
      'action scene',
      'action scenes',
      'fight scene',
      'fight scenes',
      'death scene',
      'emotional scene',
      'sentiment scene',
      'mass scene',
      'mass scenes',
      'entry scene',
      'intro scene',
      'interval scene',
      'court scene',
      'chase scene',
      'bgm scene',
      'bgm scenes',
      'dialogue scene',
      'punch dialogue',
      'mass dialogue',
      'famous dialogue',
      'best dialogues',
      'dialogues',
      'serial',
      'telefilm',
      'natok',
      'behind the scenes',
      'making of',
      'audio launch',
      'trailer launch',
      'teaser launch',
    ];

    for (final pattern in dramaScenePatterns) {
      if (titleLower.contains(pattern) || channelLower.contains(pattern)) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Movie scene, short film, web series, dialogue, or drama content ($pattern)',
          0,
        );
      }
    }

    // Isolated scene clips (e.g. "[BLACK PANTHER] (2018) All The Stars Scene", "All The Stars Scene")
    // Strip soundtrack attribution clauses like `(From "Scene")` and respect album titles
    // that legitimately contain the word "scene" (e.g. movie OSTs titled "Scene").
    final albumMentionsScene =
        (video.albumName ?? '').toLowerCase().contains('scene');
    final titleWithoutFromAttribution = titleLower
        .replaceAll(
          RegExp(
            r'[\(\[\{]\s*from\s+(?:the\s+)?(?:movie|film|motion\s+picture|album)?\s*[^\)\]\}]*[\)\]\}]',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\s+[\-\–\—]\s+from\s+["\x27]?[^"\x27]+["\x27]?\s*$',
            caseSensitive: false,
          ),
          ' ',
        );
    final isExplicitFilmClip = RegExp(
      r'\b(film\s+clip|movie\s+clip|deleted\s+scene)\b',
      caseSensitive: false,
    ).hasMatch(titleLower);
    final isIsolatedSceneWord = RegExp(
      r'[\(\[\{\|\-]?\s*\b(scene|scenes)\b',
      caseSensitive: false,
    ).hasMatch(titleWithoutFromAttribution);
    if ((isExplicitFilmClip || (!albumMentionsScene && isIsolatedSceneWord)) &&
        !(query != null && query.toLowerCase().contains('scene'))) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Movie scene or film clip',
        0,
      );
    }

    // E2. Utility audio guard (ringtones, notification sounds, alarm tones, UI/system SFX).
    // Multi-signal scoring ensures songs that merely contain a single ambiguous word
    // (like "Ringtone" or "Alarm") stay eligible while utility audio is rejected.
    final eligibility = evaluateRecommendationEligibility(
      title: rawTitle,
      artist: rawChannel,
      duration: video.duration,
    );
    if (!eligibility.eligible) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        eligibility.reason ?? 'utility_audio',
        0,
      );
    }

    // F. Commercial trailers, promos, teasers, ads, and milestone celebration videos
    final milestonePromoRegex = RegExp(
      r'(\b\d+\s*[mbk]\+?\s*views\b|\bcelebration\s*video\b|\bsuccess\s*meet\b|\bthanks\s*meet\b)',
      caseSensitive: false,
    );
    if (milestonePromoRegex.hasMatch(rawTitle)) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Milestone views celebration or promotional teaser clip',
        0,
      );
    }

    final promoPatterns = [
      'official trailer',
      'movie trailer',
      'teaser trailer',
      'first look',
      'motion poster',
      'sneak peek',
      'promo video',
      'video promo',
      'song promo',
      'special promo',
      'title glimpse',
      'official glimpse',
    ];

    for (final pattern in promoPatterns) {
      if (titleLower.contains(pattern)) {
        // Exemption: Official music label or verified artist releasing a lyrical/audio promo song,
        // glimpse theme, or motion poster rap/theme/BGM track.
        final isOfficialAudioRelease = _isOfficialMusicLabel(channelLower) ||
            _isVerifiedMusicArtist(channelLower) ||
            channelLower.endsWith('- topic') ||
            titleLower.contains('audio') ||
            titleLower.contains('song') ||
            titleLower.contains('lyric');
        final hasMusicalTrackCue = RegExp(
          r'\b(theme|bgm|ost|rap|soundtrack|score|anthem|song|lyric|lyrical|audio|music)\b',
          caseSensitive: false,
        ).hasMatch(titleLower);
        if ((pattern == 'song promo' ||
                pattern == 'special promo' ||
                pattern == 'title glimpse' ||
                pattern == 'official glimpse') &&
            isOfficialAudioRelease) {
          continue;
        }
        if (pattern == 'motion poster' &&
            (hasMusicalTrackCue || isOfficialAudioRelease)) {
          continue;
        }
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Commercial trailer or promotional preview',
          0,
        );
      }
    }

    // F.2. Short-clip non-musical guard: Sub-25s clips lacking short-form musical structure
    final isExplicitShortFormTrack = titleLower.contains('intro') ||
        titleLower.contains('interlude') ||
        titleLower.contains('prelude') ||
        titleLower.contains('outro') ||
        titleLower.contains('skit') ||
        titleLower.contains('theme');
    final isMusicSource = channelLower.endsWith('- topic') ||
        channelLower.contains('- topic') ||
        _isOfficialMusicLabel(channelLower) ||
        _isVerifiedMusicArtist(channelLower) ||
        _hasPositiveMusicIndicator(titleLower, channelLower) ||
        _hasExplicitMusicKeyword(titleLower) ||
        (query != null && query.toLowerCase().contains(titleLower));

    if (durationSec > 0 &&
        durationSec < 25 &&
        !isExplicitShortFormTrack &&
        !isMusicSource) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Sub-25s short clip without short-form musical marker',
        0,
      );
    }

    // G. Influencer vlogs, lifestyle, food reviews, commentary, reality shows & public reactions
    final influencerVlogPatterns = [
      'tn info',
      'cinema info',
      'movie info',
      'vlog',
      'vlogs',
      'daily vlog',
      'travel vlog',
      'family vlog',
      'lifestyle vlog',
      'house tour',
      'home tour',
      'room tour',
      'car delivery',
      'bike delivery',
      'shopping vlog',
      'what i eat',
      'grwm',
      'morning routine',
      'daily routine',
      'day in my life',
      'q&a session',
      'q and a',
      'our wedding',
      'food review',
      'food vlog',
      'biryani review',
      'street food',
      'village cooking',
      'traditional cooking',
      'eating challenge',
      'kitchen vlog',
      'recipe vlog',
      'eating 100',
      'food street',
      'public review',
      'theatre response',
      'theater response',
      'theatre reaction',
      'audience response',
      'audience reaction',
      'fdfs review',
      'fdfs response',
      'fdfs',
      'movie review',
      'trailer review',
      'teaser review',
      'teaser reaction',
      'trailer reaction',
      'box office collection',
      'box office report',
      'box office',
      'valai pechu',
      'press meet',
      'success meet',
      'celebrity interview',
      'exclusive interview',
      'face to face interview',
      'bigg boss',
      'cook with comali',
      'cwc',
      'super singer',
      'serial promo',
      'today episode',
      'full episode',
      'mega serial',
      'parithabangal',
      'plip plip',
      'jump cuts',
      'mic set',
      'black sheep',
      '24 hours challenge',
      'challenge video',
      'prank video',
      'prank call',
      'roast video',
      'roasting video',
      'troll video',
      'moto vlog',
      'motovlog',
      'superbike ride',
      'ladakh ride',
      'unboxing video',
      'smartphone review',
      'specifications',
    ];

    for (final pattern in influencerVlogPatterns) {
      if (titleLower.contains(pattern) || channelLower.contains(pattern)) {
        if (!_isExplicitQueryMatch(pattern, queryLower)) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Influencer vlog, review, commentary, reality show, or lifestyle content ($pattern)',
            0,
          );
        }
      }
    }

    // H. Multi-song compilations and jukeboxes (when individual song is expected)
    final compilationPatterns = [
      'jukebox',
      'audio jukebox',
      'video jukebox',
      'songs jukebox',
      'all songs jukebox',
      'full songs jukebox',
      'full album songs',
      'full album jukebox',
      'all songs',
      'all song',
      'song collection',
      'songs collection',
      'hits collection',
      'best songs of',
      'best of songs',
      'top 10 songs',
      'top 20 songs',
      'top 50 songs',
      'non stop songs',
      'nonstop songs',
      'back to back songs',
      'b2b songs',
      'mashup mix',
      'continuous mix',
      'evergreen hits collection',
    ];

    final wantsCompilation = queryLower.contains('jukebox') ||
        queryLower.contains('compilation') ||
        queryLower.contains('all songs');

    if (forIndividualPlayback || !wantsCompilation) {
      for (final pattern in compilationPatterns) {
        if (titleLower.contains(pattern)) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Multi-song compilation or jukebox not suitable for individual song playback ($pattern)',
            0,
          );
        }
      }

      if (durationSec > 420 &&
          !_isOfficialMusicLabel(channelLower) &&
          !_isVerifiedMusicArtist(channelLower) &&
          RegExp(
            r'\b(\d+\s*(?:min|mins|minute|minutes|hr|hrs|hour|hours)\s*(?:loop|extended|bgm|mix)|loop)\b',
            caseSensitive: false,
          ).hasMatch(titleLower)) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Extended loop/compilation video (${video.duration}) not suitable for individual song playback',
          0,
        );
      }
    }

    // H. Long duration check with lack of musical evidence
    // Standard songs are typically 1.5 to 7.0 minutes.
    // Classical music, full concerts, DJ sets, OSTs, and extended mixes are legitimate long music.
    final isLongMusic = _hasPositiveMusicIndicator(titleLower, channelLower);
    final isVerifiedChannel = _isOfficialMusicLabel(channelLower) ||
        _isVerifiedMusicArtist(channelLower);

    if (durationSec > 540 && !isLongMusic && !isVerifiedChannel) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Long duration (${video.duration}) exceeds single-track limit without long-music genre indicators or verified music channel',
        0,
      );
    }

    if (durationSec > 420 && !isLongMusic && !isVerifiedChannel) {
      return makeVerdict(
        MusicTrackConfidence.rejected,
        false,
        'Extended duration (${video.duration}) lacking positive music indicators',
        0,
      );
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. Positive Music Signals & Confidence Scoring
    // ─────────────────────────────────────────────────────────────────────────

    int score = 25; // Baseline starting score for unverified candidates
    bool hasMusicIndicator = false;

    // Signal: Official Music Label or VEVO channel (+50 points)
    if (_isOfficialMusicLabel(channelLower)) {
      score += 50;
      hasMusicIndicator = true;
    }

    // Signal: Official Audio / Video Song / Lyrical (+40 points)
    if (titleLower.contains('official music video') ||
        titleLower.contains('official audio') ||
        titleLower.contains('official video') ||
        titleLower.contains('lyric video') ||
        titleLower.contains('lyrical video') ||
        titleLower.contains('full video song') ||
        titleLower.contains('video song') ||
        titleLower.contains('audio song') ||
        titleLower.contains('lyrical song') ||
        titleLower.contains('theme track') ||
        titleLower.contains('theme song') ||
        titleLower.contains('original score') ||
        titleLower.contains('original soundtrack') ||
        titleLower.contains('soundtrack') ||
        RegExp(r'\b(theme|ost|bgm|score|instrumental)\b', caseSensitive: false)
            .hasMatch(titleLower) ||
        titleLower.contains('original soundtrack') ||
        titleLower.contains('visualizer')) {
      score += 40;
      hasMusicIndicator = true;
    }

    final hasMusicKeywordInTitle = _hasExplicitMusicKeyword(titleLower);
    final isMusicLabelChannel = _isOfficialMusicLabel(channelLower);

    // Signal: Recognized music track structure (Artist - Title or Title | Movie | Artist) (+25 points)
    // NOTE: ' | ' and ' - ' are commonly used by influencers & vloggers (e.g. "Biryani Review | Irfan's view").
    // A separator ONLY awards points if the title has an explicit music keyword OR channel is a verified music label.
    if (rawTitle.contains(' - ') ||
        rawTitle.contains(' – ') ||
        rawTitle.contains(' — ') ||
        rawTitle.contains(' | ')) {
      if (hasMusicKeywordInTitle || isMusicLabelChannel) {
        score += 25;
        hasMusicIndicator = true;
      }
    }

    // Signal: Legitimate musical version indicators (+30 points)
    if (_isLegitimateMusicVersion(titleLower)) {
      score += 30;
      hasMusicIndicator = true;
    }

    // Signal: Musical collaboration / credit markers (+20 points)
    if (RegExp(r'\b(feat\.?|ft\.?|prod\.?|with|singers?:|composer:|music:)\b',
            caseSensitive: false)
        .hasMatch(rawTitle)) {
      score += 20;
      hasMusicIndicator = true;
    }

    // Signal: Typical song duration (1:15 to 7:00) (+15 points)
    if (durationSec >= 75 && durationSec <= 420) {
      score += 15;
    }

    // Signal: Verified metadata from Apple iTunes (+50 points)
    if (video.metadataProvider == 'itunes') {
      score += 50;
      hasMusicIndicator = true;
    }

    // Signal: Verified song marker in view count (+30 points)
    if (video.viewCount.toLowerCase().contains('verified song')) {
      score += 30;
      hasMusicIndicator = true;
    }

    // Signal: Soundtrack / Film Album Structure (e.g. (From "Leo"), (From "Amaran"), [From "..."]) (+35 points)
    final hasSoundtrackPattern = titleLower.contains('(from ') ||
        titleLower.contains('[from ') ||
        titleLower.contains('{from ') ||
        RegExp(r'\bfrom\s+["\u201C\u201D\u2018\u2019]', caseSensitive: false)
            .hasMatch(rawTitle);
    if (hasSoundtrackPattern) {
      score += 35;
      hasMusicIndicator = true;
    }

    // Signal: Verified Music Artist or Composer Channel (+40 points)
    final isVerifiedArtistChannel = _isVerifiedMusicArtist(channelLower);
    if (isVerifiedArtistChannel) {
      score += 40;
      hasMusicIndicator = true;
    }

    // Signal: High View Count on Valid Song Format (+15 to +40 points)
    final numericViews = _parseNumericViews(video) ?? video.rawViewCount;
    if (numericViews != null && numericViews >= 10000000) {
      score += 40;
      hasMusicIndicator = true;
    } else if (numericViews != null && numericViews >= 1000000) {
      score += 30;
      hasMusicIndicator = true;
    } else if (numericViews != null && numericViews >= 100000) {
      score += 15;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Final Confidence Determination
    // ─────────────────────────────────────────────────────────────────────────

    if (score >= 75) {
      return makeVerdict(
        MusicTrackConfidence.officialMusic,
        true,
        null,
        score,
      );
    } else if (hasMusicIndicator && score >= 45) {
      return makeVerdict(
        MusicTrackConfidence.likelyMusic,
        true,
        null,
        score,
      );
    } else {
      // Ambiguous metadata (e.g. unknown channel, generic title, short/missing duration)
      final isVeryShortClip = durationSec > 0 && durationSec < 25;
      final isMusicSource = channelLower.endsWith('- topic') ||
          channelLower.contains('- topic') ||
          isMusicLabelChannel ||
          isVerifiedArtistChannel ||
          hasMusicIndicator ||
          isExplicitShortFormTrack ||
          (query != null && query.toLowerCase().contains(titleLower));

      if (isVeryShortClip &&
          !isMusicSource &&
          !titleLower.contains('song') &&
          !titleLower.contains('intro')) {
        return makeVerdict(
          MusicTrackConfidence.rejected,
          false,
          'Sub-25s short clip without musical evidence',
          20,
        );
      }

      // If video has zero musical indicators and is from an unverified channel:
      // Strictly reject if it actually matches creator/vlog/scene archetypes or is an extreme duration.
      if (!hasMusicIndicator &&
          !isMusicLabelChannel &&
          !isVerifiedArtistChannel) {
        final hasCreatorArchetype = _hasCreatorChannelArchetype(channelLower) ||
            _hasCreatorTitleArchetype(rawTitle, video.rawTitle ?? video.title);
        if (hasCreatorArchetype ||
            durationSec > 540 ||
            (durationSec > 0 && durationSec < 25)) {
          return makeVerdict(
            MusicTrackConfidence.rejected,
            false,
            'Non-music video lacking verifiable musical indicators (song, audio, lyric, or label)',
            score,
          );
        }
      }

      return makeVerdict(
        MusicTrackConfidence.uncertain,
        true, // Preserved cautiously for indie/obscure tracks
        null,
        score,
      );
    }
  }

  /// Convenience helper: returns true if the video is classified as acceptable music.
  static bool isValidMusicTrack(YouTubeVideo video, {String? query}) {
    final verdict = classify(video, query: query, enableLogging: false);
    if (!verdict.isMusic ||
        verdict.confidence == MusicTrackConfidence.rejected) {
      return false;
    }
    if (verdict.confidence == MusicTrackConfidence.uncertain) {
      final channelLower =
          (video.rawChannelTitle ?? video.channelTitle).toLowerCase();
      final rawTitle = (video.rawTitle ?? video.title).toLowerCase();
      if (_hasCreatorChannelArchetype(channelLower) ||
          _hasCreatorTitleArchetype(rawTitle, video.rawTitle ?? video.title)) {
        return false;
      }
    }
    return true;
  }

  /// Returns true if the video is verified as a legitimate individual music track,
  /// rejecting compilations, jukeboxes, scene clips, and uncertain candidates lacking musical indicators.
  static bool isValidIndividualSong(YouTubeVideo video, {String? query}) {
    final rawTitle = (video.rawTitle ?? video.title).toLowerCase();
    final channelLower =
        (video.rawChannelTitle ?? video.channelTitle).toLowerCase();
    if (_isEditorialOrSpokenClip(
      rawTitle: rawTitle,
      channelLower: channelLower,
      durationSec: _parseDurationSeconds(video.duration),
    )) {
      return false;
    }

    final verdict = classify(
      video,
      query: query,
      forIndividualPlayback: true,
      enableLogging: false,
    );
    if (!verdict.isMusic ||
        verdict.confidence == MusicTrackConfidence.rejected) {
      return false;
    }
    if (verdict.confidence == MusicTrackConfidence.uncertain) {
      final rawTitle = (video.rawTitle ?? video.title).toLowerCase();
      final channelLower =
          (video.rawChannelTitle ?? video.channelTitle).toLowerCase();
      final titleL = (video.rawTitle ?? video.title).toLowerCase();
      final hasSoundtrack = titleL.contains('(from ') ||
          titleL.contains('[from ') ||
          titleL.contains('{from ') ||
          RegExp(r'\bfrom\s+["\u201C\u201D\u2018\u2019]', caseSensitive: false)
              .hasMatch(video.rawTitle ?? video.title);
      final hasPositiveProof = _hasExplicitMusicKeyword(rawTitle) ||
          _isOfficialMusicLabel(channelLower) ||
          _isVerifiedMusicArtist(channelLower) ||
          hasSoundtrack ||
          _hasMusicCredits(video.rawTitle ?? video.title) ||
          _isLegitimateMusicVersion(rawTitle) ||
          _hasPositiveMusicIndicator(rawTitle, channelLower);
      return hasPositiveProof && verdict.musicScore >= 35;
    }
    return true;
  }

  /// Strict duration parser for autoplay/room queue generation.
  /// Returns 0 for missing, empty, negative, malformed, or out-of-range values.
  static int parseStrictDurationSeconds(String durationStr) {
    final trimmed = durationStr.trim();
    if (trimmed.isEmpty) return 0;
    final parts = trimmed.split(':');
    if (parts.length == 2) {
      final mStr = parts[0].trim();
      final sStr = parts[1].trim();
      if (!RegExp(r'^\d+$').hasMatch(mStr) ||
          !RegExp(r'^\d{1,2}$').hasMatch(sStr)) {
        return 0;
      }
      final m = int.tryParse(mStr);
      final s = int.tryParse(sStr);
      if (m == null || s == null || s < 0 || s >= 60) return 0;
      final total = m * 60 + s;
      return total > 0 ? total : 0;
    } else if (parts.length == 3) {
      final hStr = parts[0].trim();
      final mStr = parts[1].trim();
      final sStr = parts[2].trim();
      if (!RegExp(r'^\d+$').hasMatch(hStr) ||
          !RegExp(r'^\d{1,2}$').hasMatch(mStr) ||
          !RegExp(r'^\d{1,2}$').hasMatch(sStr)) {
        return 0;
      }
      final h = int.tryParse(hStr);
      final m = int.tryParse(mStr);
      final s = int.tryParse(sStr);
      if (h == null ||
          m == null ||
          s == null ||
          m < 0 ||
          m >= 60 ||
          s < 0 ||
          s >= 60) {
        return 0;
      }
      final total = h * 3600 + m * 60 + s;
      return total > 0 ? total : 0;
    }
    return 0;
  }

  static final RegExp _emojiAndDecorRegex = RegExp(
    r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]+',
    unicode: true,
  );

  static String _normalizeForMatch(String input) {
    return input
        .toLowerCase()
        .replaceAll(_emojiAndDecorRegex, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static final RegExp _devotionalKeywordRegex = RegExp(
    r'(\b(bakthi|bhakti|paadalgal|padalgal|devotional|vinayagar|vinayaka|'
    r'murugan|amman|ayyappan|sivan|shiva|hanuman|krishna|ganesha|ganapathi|'
    r'mantra|mantras|sloka|slokas|shloka|shlokas|bhajan|bhajans|kirtan|'
    r'stotram|aarti|suprabhatam|thevaram|thiruppugazh)\b|'
    r'பக்தி|பாடல்கள்|விநாயகர்|முருகன்|அம்மன்|ஐயப்பன்|சிவன்|மந்திரம்|ஸ்லோகம்|பஜனை|திருப்புகழ்|தேவாரம்)',
    caseSensitive: false,
    unicode: true,
  );

  /// Detects whether a track's title or channel clearly indicates devotional content.
  static bool isDevotionalContent({
    required String title,
    String channel = '',
  }) {
    final normTitle = _normalizeForMatch(title);
    final normChannel = _normalizeForMatch(channel);
    return _devotionalKeywordRegex.hasMatch(normTitle) ||
        _devotionalKeywordRegex.hasMatch(normChannel);
  }

  static final RegExp _compilationTitleRegex = RegExp(
    r'(\bmass\s+hits\b|\bevergreen\s+hits\b|\bmelody\s+hits\b|\bsuper\s+hits\b|'
    r'\bmega\s+hits\b|\ball\s+hits\b|\ball\s+time\s+hits\b|\bhit\s+songs\b|'
    r'\bhits\s+collection\b|\bsongs\s+collection\b|\bsong\s+collection\b|'
    r'\bbest\s+of\b|\bjukebox\b|\bnon[\s-]?stop\b|\bmega[\s-]?mix\b|'
    r'\bmashup\s+mix\b|\bcontinuous\s+mix\b|\bmedley\b|\bfull\s+album\b|'
    r'\bfull\s+playlist\b|\bplaylist\b|\bcompilation\b|'
    r'\btop\s*\d+\s*(songs|hits|tracks)?\b|'
    r'\b(party|love|sad|old|new|retro|classic|golden|folk|kuthu|duet|solo|latest|trending)\s+hits\b|'
    r'\bhits\s*(?:mix|collection|playlist|songs|vol\.?\s*\d+|volume\s*\d+)\b|'
    r'\b(60s|70s|80s|90s|2000s|2010s|2k)\s*[-–—]?\s*(?:hits|songs|melodies|melody|collection|collections|mix|jukebox|playlist|non[\s-]?stop|classics|evergreen|special|memories)\b|'
    r'(?:60s|70s|80s|90s|2000s|2010s|2k)\s*[-–—]?\s*(?:களின்|ஹிட்ஸ்|பாடல்கள்|மெலடிஸ்|தொகுப்பு)|'
    r'ஹிட்ஸ்\s*(?:பாடல்கள்|தொகுப்பு|கலெக்ஷன்)|தொகுப்பு|கலெக்ஷன்|நான்ஸ்டாப்)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _artistHitsSuffixRegex = RegExp(
    r'^(?!hits\s+different\b)[\p{L}\p{N}.&\s]{3,32}\s+hits(?:\s*[-–—|•:(].*|\s+\d{4})?$',
    caseSensitive: false,
    unicode: true,
  );

  /// Detects compilation, collection, medley, decade-mix, and "`<artist>` hits" titles
  /// while preserving genuine single songs (including those with years or composer credits).
  static bool isCompilationOrMixTitle(String rawTitle) {
    final norm = _normalizeForMatch(rawTitle);
    if (norm.isEmpty) return false;
    if (_compilationTitleRegex.hasMatch(norm)) return true;
    // Match "<artist> hits" style titles (e.g. "Anirudh Hits", "Rahman Hits | Tamil").
    if (_artistHitsSuffixRegex.hasMatch(norm)) return true;
    return false;
  }

  /// Checks whether a channel is an authoritative music label, Topic, VEVO, or verified artist
  /// without treating generic words like "music" or "audio" alone as official proof.
  static bool _isTrustedAutoplaySource(YouTubeVideo video) {
    if (video.metadataProvider == 'musicbrainz' ||
        video.metadataProvider == 'itunes') {
      return true;
    }
    final channelLower =
        (video.rawChannelTitle ?? video.channelTitle).toLowerCase().trim();
    if (channelLower.endsWith(' - topic') ||
        channelLower.contains('- topic') ||
        channelLower.contains('vevo') ||
        _isVerifiedMusicArtist(channelLower)) {
      return true;
    }
    const authoritativeLabels = [
      't-series',
      'tseries',
      'saregama',
      'sony music',
      'sonymusicsouth',
      'zee music',
      'aditya music',
      'think music',
      'speed records',
      'lahari music',
      'muzik247',
      'tips official',
      'satyam audios',
      'manorama music',
      'yrf',
      'yash raj films',
      'eros now',
      'warner',
      'universal music',
      'atlantic',
      'def jam',
      'columbia',
      'interscope',
      'spinnin',
      'monstercat',
      'anjunabeats',
      'ultra records',
      'wunderbar films',
      'wunderbar',
      'divo music',
      'divomovies',
      'lyca productions',
      'raaj kamal',
      'mythri movie makers',
      'hombale films',
      'dvv entertainment',
      'geetha arts',
      'sithara entertainments',
      'dream warrior pictures',
      'studio green',
      'ags entertainment',
      'red giant movies',
      'sun tv',
      'sun pictures',
      'sun nxt',
    ];
    return authoritativeLabels.any(channelLower.contains);
  }

  static final RegExp _aiOrLowTrustChannelRegex = RegExp(
    r'(\bai\s+tales\b|\bai\s+tunes\b|\bai\s+tales\s*&\s*tunes\b|'
    r'\bai\s+(?:generated|music|songs|beats|mix|melody|audio|studio)\b|'
    r'\bgenerated\s+by\s+ai\b|'
    r'\bmulti\s+flash\b|\bvaldemar\s+song\b|'
    r'\b(hits|songs|jukebox|mix|playlist|compilation)\s+(hub|world|zone|station|box|corner|factory)\b)',
    caseSensitive: false,
  );

  static final RegExp _genericCinemaChannelRegex = RegExp(
    r'\b(tamil|telugu|hindi|malayalam|kannada)\s+cinema\b',
    caseSensitive: false,
  );

  /// Identifies obvious AI-generated or low-trust compilation/reupload channels
  /// for autoplay/room queue generation, while protecting official/verified sources.
  static bool isLowTrustAutoplayChannel(YouTubeVideo video) {
    if (_isTrustedAutoplaySource(video)) return false;

    final channelNorm =
        _normalizeForMatch(video.rawChannelTitle ?? video.channelTitle);
    final titleNorm = _normalizeForMatch(video.rawTitle ?? video.title);

    if (_aiOrLowTrustChannelRegex.hasMatch(channelNorm)) {
      return true;
    }

    if (_genericCinemaChannelRegex.hasMatch(channelNorm)) {
      final hasSoundtrackCue = titleNorm.contains('(from ') ||
          titleNorm.contains('[from ') ||
          titleNorm.contains('official audio') ||
          titleNorm.contains('official music video') ||
          titleNorm.contains('lyrical');
      if (isCompilationOrMixTitle(titleNorm) || !hasSoundtrackCue) {
        return true;
      }
    }

    return false;
  }

  /// Strict single-song quality gate specifically for automatically generated
  /// autoplay and Listening Room queues. Does NOT affect explicit user search.
  ///
  /// Returns `null` when [video] is eligible for autoplay, or a structured
  /// rejection reason string when rejected.
  static String? autoplayRejectionReason(
    YouTubeVideo video, {
    bool seedIsDevotional = false,
  }) {
    final rawTitle = (video.rawTitle ?? video.title).trim();
    final rawChannel = (video.rawChannelTitle ?? video.channelTitle).trim();

    // 1. Reject missing, empty, zero, negative, or unparseable durations.
    final durationSec = parseStrictDurationSeconds(video.duration);
    if (durationSec <= 0) {
      return 'missing_duration';
    }

    // 2. Reject compilations, decade mixes, medleys, and "<artist> hits".
    if (isCompilationOrMixTitle(rawTitle)) {
      return 'compilation_or_mix';
    }

    // 3. Context-aware devotional guard: reject devotional tracks when seed is not devotional.
    if (!seedIsDevotional &&
        isDevotionalContent(title: rawTitle, channel: rawChannel)) {
      return 'devotional_drift';
    }

    // 4. Reject obvious AI-generated or low-trust compilation/reupload channels.
    if (isLowTrustAutoplayChannel(video)) {
      return 'low_trust_channel';
    }

    // 5. Enforce confidence floor: require officialMusic or strong likelyMusic (>= 50).
    // Uncertain and rejected candidates are excluded from autoplay/room queues.
    final verdict = classify(
      video,
      forIndividualPlayback: true,
      enableLogging: false,
    );
    if (!verdict.isMusic) {
      return verdict.rejectionReason ?? 'classifier_rejected';
    }
    if (verdict.confidence == MusicTrackConfidence.officialMusic) {
      return null;
    }
    if (verdict.confidence == MusicTrackConfidence.likelyMusic) {
      return verdict.musicScore >= 50
          ? null
          : 'low_confidence_${verdict.musicScore}';
    }
    return 'confidence_${verdict.confidence.name}';
  }

  /// Strict single-song quality gate specifically for automatically generated
  /// autoplay and Listening Room queues. Does NOT affect explicit user search.
  static bool isValidAutoplayTrack(
    YouTubeVideo video, {
    bool seedIsDevotional = false,
  }) {
    return autoplayRejectionReason(
          video,
          seedIsDevotional: seedIsDevotional,
        ) ==
        null;
  }

  /// Contextually detects editorial, storytelling, interview, or promotional spoken-word
  /// clips (including short clips uploaded by music labels like "Lyricist X shares the...").
  static bool _isEditorialOrSpokenClip({
    required String rawTitle,
    required String channelLower,
    required int durationSec,
  }) {
    final hasExplicitSongFormat = rawTitle.contains('official audio') ||
        rawTitle.contains('official music video') ||
        rawTitle.contains('full song') ||
        rawTitle.contains('full audio') ||
        rawTitle.contains('lyrical video') ||
        rawTitle.contains('lyric video') ||
        channelLower.endsWith('- topic');

    if (hasExplicitSongFormat) return false;

    final editorialPattern = RegExp(
      r'\b(shares\s+the|shares\s+his|shares\s+her|talks\s+about|speaks\s+about|'
      r'opens\s+up|story\s+behind|creator\s+commentary|artist\s+discussion|'
      r'sneak\s+peek|special\s+glimpse|first\s+glimpse|making\s+story)\b',
      caseSensitive: false,
    );
    if (editorialPattern.hasMatch(rawTitle)) {
      return true;
    }

    // Ambiguous short clips (< 65s) even on music label channels must carry
    // explicit musical recording evidence (not just a spoken promo/teaser/story).
    if (durationSec > 0 && durationSec < 65) {
      final hasShortMusicEvidence = rawTitle.contains('song') ||
          rawTitle.contains('audio') ||
          rawTitle.contains('lyrical') ||
          rawTitle.contains('intro') ||
          rawTitle.contains('interlude') ||
          rawTitle.contains('prelude') ||
          rawTitle.contains('outro') ||
          rawTitle.contains('theme') ||
          rawTitle.contains('ost') ||
          rawTitle.contains('bgm') ||
          rawTitle.contains('acoustic') ||
          rawTitle.contains('live') ||
          rawTitle.contains('remix') ||
          rawTitle.contains('instrumental');
      if (!hasShortMusicEvidence) {
        return true;
      }
    }

    return false;
  }

  /// Filters out rejected non-music videos and ranks results with official music prioritized.
  static List<YouTubeVideo> filterAndRankMusicTracks(
    List<YouTubeVideo> videos, {
    String? query,
    int maxResults = 30,
    bool individualOnly = false,
    bool traceDiagnostics = false,
  }) {
    if (videos.isEmpty) return const [];

    final normQuery =
        (query ?? '').trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final classified =
        <({YouTubeVideo video, MusicTrackClassification verdict})>[];
    for (final v in videos) {
      final verdict = classify(
        v,
        query: query,
        forIndividualPlayback: individualOnly,
        enableLogging: false,
      );
      final accepted = verdict.isMusic &&
          verdict.confidence != MusicTrackConfidence.rejected &&
          (!individualOnly ||
              verdict.confidence != MusicTrackConfidence.uncertain ||
              verdict.musicScore >= 35);
      if (traceDiagnostics) {
        SearchDiagnostics().recordRelevanceDecision(
          RelevanceDecisionRecord(
            videoId: v.id,
            title: v.rawTitle ?? v.title,
            category: 'youtube_classifier',
            artist: v.rawChannelTitle ?? v.channelTitle,
            album: v.albumName ?? '',
            duration: v.duration,
            provider: v.metadataProvider ?? 'youtube',
            normalizedQuery: normQuery,
            matchedTokens: const [],
            matchType: verdict.confidence.name,
            score: verdict.musicScore.toDouble(),
            accepted: accepted,
            rejectionReason: accepted
                ? null
                : (verdict.rejectionReason ??
                    'uncertain_low_score(${verdict.musicScore})'),
            stage: individualOnly ? 'individual_filter' : 'music_filter',
          ),
        );
      }
      if (accepted) {
        classified.add((video: v, verdict: verdict));
      }
    }

    // Sort by music confidence score descending, while preserving original discovery order
    // for equal confidence tiers
    classified.sort((a, b) {
      final tierA = _confidenceTier(a.verdict.confidence);
      final tierB = _confidenceTier(b.verdict.confidence);
      if (tierA != tierB) {
        return tierB.compareTo(tierA);
      }
      return b.verdict.musicScore.compareTo(a.verdict.musicScore);
    });

    return classified.map((c) => c.video).take(maxResults).toList();
  }

  static int _confidenceTier(MusicTrackConfidence confidence) {
    switch (confidence) {
      case MusicTrackConfidence.officialMusic:
        return 3;
      case MusicTrackConfidence.likelyMusic:
        return 2;
      case MusicTrackConfidence.uncertain:
        return 1;
      case MusicTrackConfidence.rejected:
        return 0;
    }
  }

  /// Checks whether title has music industry credit markers (singers, composer, feat, prod).
  static bool _hasMusicCredits(String rawTitle) {
    return RegExp(
      r'\b(feat\.?|ft\.?|prod\.?|with|singers?:|composer:|music:)\b',
      caseSensitive: false,
    ).hasMatch(rawTitle);
  }

  /// Detects whether a channel matches universal non-music creator / vlogger / entertainment archetypes.
  /// This protects against both established influencers and new / growing creators without needing hardcoded names.
  static bool _hasCreatorChannelArchetype(String channelLower) {
    if (_isOfficialMusicLabel(channelLower) ||
        _isVerifiedMusicArtist(channelLower)) return false;

    final creatorWords = [
      'vlog',
      'vlogs',
      'vlogger',
      'vlogging',
      'lifestyle',
      'diaries',
      'diary',
      'stories',
      'foodie',
      'foodies',
      'food hunt',
      'food hunter',
      'street food',
      'kitchen',
      'cooking',
      'cooks',
      'recipes',
      'recipe',
      'bites',
      'tastes',
      'feast',
      'technology',
      'unboxing',
      'reviewer',
      'reviews',
      'gaming',
      'gamer',
      'gameplay',
      'gadgets',
      'mobiles',
      'comedy',
      'trolls',
      'memes',
      'prank',
      'roast',
      'filmibeat',
      'cineulagam',
      'behindwoods',
      'galatta',
      'talkies',
      'cinema vault',
      'movie vault',
      'comedy vault',
      'scenes hub',
      'action scenes',
      'movie scenes',
      'fitness',
      'workout',
      'pasanga',
      'pullingo',
      'nanbargal',
      'tamizhan',
      'tamilan',
      'telugodu',
      'kannadiga',
      'malayali',
      // Instagram & Meme page archetypes
      'editz',
      'amv',
      'vfx',
      'kaathadi',
      'guyskills',
      'skills',
      'machi',
      'mokkapostu',
      'mokka',
      'reels',
      'reel',
      'insta',
      'instagram',
      'vines',
      'skits',
      'skit',
      'spoof',
      'parody',
      'troll',
      'trolls',
      'meme',
      'memes',
    ];

    for (final word in creatorWords) {
      if (channelLower.contains(word)) {
        return true;
      }
    }

    final tokenRegex = RegExp(
      r'\b(tech|unbox|review|games|plays|troll|meme|pranks|roasts|cine|vault|scenes|gym|nanban|boys|girls|media|tube|talks|speaks)\b',
      caseSensitive: false,
    );
    return tokenRegex.hasMatch(channelLower);
  }

  /// Detects whether a title matches universal creator / vlogger / influencer / review / challenge tropes.
  static bool _hasCreatorTitleArchetype(String titleLower, String rawTitle) {
    final creatorPatterns = [
      // 1. First-Person Narratives & Personal Activities
      'my new',
      'our new',
      'my first',
      'our first',
      'my dream',
      'our dream',
      'i bought',
      'we bought',
      'i purchased',
      'we purchased',
      'i got',
      'we got',
      'i tried',
      'we tried',
      'i visited',
      'we visited',
      'i went',
      'we went',
      'i traveled',
      'we traveled',
      'i spent',
      'we spent',
      'i challenged',
      'i survived',
      'we survived',
      'how i',
      'why i',
      'what happened',
      'what i eat',
      'a day in my',
      'day in my life',
      'day in the life',
      'morning routine',
      'night routine',
      'daily routine',
      'grwm',
      'get ready with me',
      'house tour',
      'home tour',
      'room tour',
      'car delivery',
      'bike delivery',
      'superbike delivery',
      'taking delivery',
      'surprise for',
      'surprise gift',
      'emotional moment',
      'meeting my',
      'with my wife',
      'with my mom',
      'with my dad',
      'with my family',
      'with my friends',
      'answering your',
      'q&a',
      'ask me anything',

      // 2. Transliterated Regional Creator Tropes
      'enga veedu',
      'enga veetu',
      'ennoda pudhu',
      'en pudhu',
      'enoda pudhu',
      'puthu bike',
      'puthu car',
      'pudhu bike',
      'pudhu car',
      'naan vangitaen',
      'naan vangiten',
      'naanga vangitom',
      'vangitom',
      'vangiyachi',
      'saptom',
      'saptingala',
      'saapda ponom',
      'ponom',
      'vandhom',
      'paathom',
      'kelambitom',
      'ooruku ponom',
      'village tour',
      'thiruvizha vlog',
      'kovil thiruvizha',
      'valaikappu',
      'seemantham',
      'kalyanam vlog',
      'marriage vlog',
      'wedding vlog',
      'baby shower vlog',

      // 3. Food, Cooking & Travel Hunts
      'street food',
      'village cooking',
      'traditional cooking',
      'taste test',
      'food hunt',
      'food hunter',
      'midnight food',
      'midnight biryani',
      'food review',
      'restaurant review',
      'biryani review',
      'eating challenge',
      'food challenge',
      'unlimited buffet',
      'secret spot',
      'hidden gem',
      'must try spot',
      'must visit',
      'food vlog',
      'eating 100',

      // 4. Consumer Reviews, Buying Guides & Testing
      'unboxing & review',
      'full review',
      'honest review',
      'ownership review',
      'mileage test',
      'camera test',
      'speed test',
      'battery drain test',
      'drop test',
      'which is best',
      'which one to buy',
      'best budget',
      'cheap and best',
      'cheap & best',
      "don't buy",
      'dont buy',
      'worth-a',
      'worth ah',
      'worthu',
      'worth ya',
      'waste-a',
      'waste ah',
      'waste ya',
      'scam exposed',
      'scam alert',
      'the truth about',
      'reality of',
      'watch before you buy',
      'shopping haul',
      'shopping vlog',
      'dress shopping',

      // 5. Entertainment Gossip, Movie Tracking & Theatre Responses
      'public review',
      'theatre review',
      'theater review',
      'theatre response',
      'theater response',
      'theatre reaction',
      'theater reaction',
      'audience response',
      'audience reaction',
      'fdfs review',
      'fdfs response',
      'fdfs celebration',
      'fans celebration',
      'theatre celebration',
      'box office report',
      'box office collection',
      'box office',
      'day 1 collection',
      'day 2 collection',
      'total collection',
      'movie review',
      'trailer review',
      'teaser review',
      'trailer reaction',
      'teaser reaction',
      'scene breakdown',
      'easter eggs',
      'hidden details',
      'story explained',
      'climax explained',
      'ending explained',
      'ott release date',
      'press meet',
      'success meet',
      'celebrity interview',
      'exclusive interview',
      'face to face interview',
      'round table interview',

      // 6. Instagram, Meme Pages, Skits & Reels Tropes
      'reels compilation',
      'reel compilation',
      'insta reels',
      'instagram reels',
      'trending reels',
      'viral reels',
      'reels video',
      'reel video',
      'reels shorts',
      'insta trend',
      'instagram trending',
      'meme compilation',
      'memes compilation',
      'troll compilation',
      'fun compilation',
      'mokka compilation',
      'comedy skit',
      'parody video',
      'spoof video',
      'relatable memes',
      'relatable meme',
      'expectations vs reality',
      'viral meme',
      'viral video',
      'funny reel',
      'funny reels',
      'comedy reel',
      'comedy reels',
      'guyskills',
      'kaathadi club',
    ];

    for (final pattern in creatorPatterns) {
      if (titleLower.contains(pattern)) {
        return true;
      }
    }

    // Character mashups / AMV edit titles (e.g. "BATMAN ft:- One Sun One Moon", "Spiderman x Song")
    if (RegExp(
            r'\b(batman|spiderman|superman|iron\s*man|anime|amv|goku|naruto|luffy)\b.*\b(ft\.?|x|vs\.?)\b',
            caseSensitive: false)
        .hasMatch(rawTitle)) {
      return true;
    }

    // Trailing / multiple question mark clickbait (e.g. "Emotional Moment ???!", "What Happened ???")
    if (RegExp(r'(\?{2,}|(\?!|\!\?){1,})').hasMatch(rawTitle)) {
      return true;
    }

    return false;
  }

  /// Parses numeric view count from YouTubeVideo or formatted viewCount string.
  static int? _parseNumericViews(YouTubeVideo video) {
    if (video.rawViewCount != null) return video.rawViewCount;
    final viewStr = video.viewCount;
    if (viewStr.isEmpty) return null;
    final clean = viewStr
        .toLowerCase()
        .replaceAll('views', '')
        .replaceAll(',', '')
        .trim();
    if (clean.isEmpty || clean.contains('no views')) return null;
    if (clean.endsWith('b')) {
      final val = double.tryParse(clean.replaceAll('b', '')) ?? 0.0;
      return (val * 1000000000).toInt();
    } else if (clean.endsWith('m')) {
      final val = double.tryParse(clean.replaceAll('m', '')) ?? 0.0;
      return (val * 1000000).toInt();
    } else if (clean.endsWith('k')) {
      final val = double.tryParse(clean.replaceAll('k', '')) ?? 0.0;
      return (val * 1000).toInt();
    }
    return int.tryParse(clean);
  }

  /// Checks if channel belongs to a verified music artist, composer, or official artist channel.
  static bool _isVerifiedMusicArtist(String channelLower) {
    if (_isOfficialMusicLabel(channelLower)) return true;

    // Reject fan/status/edit channels
    const fanIndicators = [
      'fan',
      'editz',
      'edits',
      'status',
      'reels',
      'shorts',
      'update',
      'updates',
      'army',
      'club',
      'cover',
      'tribute',
      'lyrics',
      'zone',
      'vibes',
      'creation',
      'beatz',
      'beats',
      'mashup',
      'remix',
      'world',
      'hub',
      'unplugged',
      'scene',
    ];
    for (final fi in fanIndicators) {
      if (RegExp(r'\b' + RegExp.escape(fi) + r'\b').hasMatch(channelLower)) {
        return false;
      }
    }

    if (channelLower.endsWith(' - topic') ||
        channelLower.endsWith(' topic') ||
        channelLower.contains('vevo') ||
        channelLower.endsWith(' official') ||
        channelLower.endsWith(' - official')) {
      return true;
    }

    final verifiedArtists = [
      'kendrick lamar',
      'kendrick lamar, sza',
      'sza',
      'lana del rey',
      'rihanna',
      'beyonce',
      'travis scott',
      'post malone',
      'kanye west',
      'bruno mars',
      'billie eilish',
      'adele',
      'eminem',
      'lady gaga',
      'justin bieber',
      'katy perry',
      'shakira',
      'selena gomez',
      'ariana grande',
      'shawn mendes',
      'olivia rodrigo',
      'sabrina carpenter',
      'charli xcx',
      'harry styles',
      'maroon 5',
      'linkin park',
      'imagine dragons',
      'queen',
      'the beatles',
      'nirvana',
      'michael jackson',
      'david bowie',
      'radiohead',
      'frank ocean',
      'tyler, the creator',
      'tyler the creator',
      'j. cole',
      'j cole',
      '21 savage',
      'metro boomin',
      'future',
      'lil nas x',
      'doja cat',
      'cardi b',
      'nicki minaj',
      'megan thee stallion',
      'mac miller',
      'juice wrld',
      'anirudh ravichander',
      'anirudh',
      'a.r. rahman',
      'ar rahman',
      'a. r. rahman',
      'dhanush',
      'sai abhyankkar',
      'yuvan shankar raja',
      'yuvan',
      'harris jayaraj',
      'sid sriram',
      'devi sri prasad',
      'santhosh narayanan',
      'g.v. prakash',
      'gv prakash',
      'tippu',
      'pradeep kumar',
      'karthik',
      'shreya ghoshal',
      'arijit singh',
      'armaan malik',
      'darshan raval',
      'diljit dosanjh',
      'satinder sartaaj',
      's. p. balasubrahmanyam',
      'spb',
      'k. j. yesudas',
      'chithra',
      'coldplay',
      'ed sheeran',
      'dua lipa',
      'taylor swift',
      'the weeknd',
      'bts',
      'drake',
      'alan walker',
      'sanjay subrahmanyan',
    ];
    for (final artist in verifiedArtists) {
      if (channelLower == artist ||
          channelLower.startsWith('$artist ') ||
          channelLower.endsWith(' $artist') ||
          channelLower == '$artist official' ||
          channelLower == '$artist - official' ||
          channelLower.contains('$artist vevo') ||
          channelLower.contains('$artist - topic') ||
          channelLower.contains('$artist topic')) {
        return true;
      }
    }
    return false;
  }

  /// Identifies whether channel is a known music label, distributor, or official artist channel.
  static bool _isOfficialMusicLabel(String channelLower) {
    // Exclude wrestling and sports entertainment channels even if name includes 'music' (e.g. WWE Music)
    if (channelLower.contains('wwe') ||
        channelLower.contains('wrestling') ||
        channelLower.contains('ufc') ||
        channelLower.contains('mma')) {
      return false;
    }

    if (channelLower.contains('wunderbar films') ||
        channelLower.contains('wunderbar') ||
        channelLower.contains('divo music') ||
        channelLower.contains('divomovies') ||
        channelLower.contains('lyca productions') ||
        channelLower.contains('raaj kamal') ||
        channelLower.contains('mythri movie makers') ||
        channelLower.contains('hombale films') ||
        channelLower.contains('dvv entertainment') ||
        channelLower.contains('geetha arts') ||
        channelLower.contains('sithara entertainments') ||
        channelLower.contains('dream warrior pictures') ||
        channelLower.contains('studio green') ||
        channelLower.contains('ags entertainment') ||
        channelLower.contains('red giant movies') ||
        channelLower.contains('yash raj films')) {
      return true;
    }
    if (channelLower.endsWith(' - topic') ||
        channelLower.contains('- topic') ||
        channelLower.contains('vevo') ||
        channelLower.contains('records') ||
        channelLower.contains('recordings') ||
        channelLower.contains('music') ||
        channelLower.contains('audio') ||
        channelLower.contains('sound') ||
        channelLower.contains('t-series') ||
        channelLower.contains('tseries') ||
        channelLower.contains('saregama') ||
        channelLower.contains('sony music') ||
        channelLower.contains('sonymusicsouth') ||
        channelLower.contains('zee music') ||
        channelLower.contains('aditya music') ||
        channelLower.contains('think music') ||
        channelLower.contains('speed records') ||
        channelLower.contains('lahari music') ||
        channelLower.contains('muzik247') ||
        channelLower.contains('tips official') ||
        channelLower.contains('satyam audios') ||
        channelLower.contains('manorama music') ||
        channelLower.contains('yrf') ||
        channelLower.contains('eros now') ||
        channelLower.contains('warner') ||
        channelLower.contains('universal music') ||
        channelLower.contains('atlantic') ||
        channelLower.contains('def jam') ||
        channelLower.contains('columbia') ||
        channelLower.contains('interscope') ||
        channelLower.contains('spinnin') ||
        channelLower.contains('monstercat') ||
        channelLower.contains('anjunabeats') ||
        channelLower.contains('ultra records') ||
        channelLower.contains('sun tv') ||
        channelLower.contains('sun pictures') ||
        channelLower.contains('sun gemini') ||
        channelLower.contains('sun nxt') ||
        channelLower.contains('kalaignar') ||
        channelLower.contains('vijay television') ||
        channelLower.contains('star vijay') ||
        channelLower.contains('star maa') ||
        channelLower.contains('zee tamil') ||
        channelLower.contains('zee telugu')) {
      return true;
    }
    return false;
  }

  /// Checks if video title contains explicit musical keywords.
  static bool _hasExplicitMusicKeyword(String titleLower) {
    // If it's a commentary on the music industry or music review, exclude the keyword match
    if (titleLower.contains('music industry') ||
        titleLower.contains('music review') ||
        titleLower.contains('about music') ||
        titleLower.contains('dark truth') ||
        titleLower.contains('truth of')) {
      return false;
    }

    return titleLower.contains('song') ||
        titleLower.contains('songs') ||
        titleLower.contains('audio') ||
        titleLower.contains('music video') ||
        titleLower.contains('official music') ||
        titleLower.contains('track') ||
        titleLower.contains('soundtrack') ||
        titleLower.contains('ost') ||
        titleLower.contains('theme') ||
        titleLower.contains('bgm') ||
        titleLower.contains('lyric') ||
        titleLower.contains('lyrical') ||
        titleLower.contains('remix') ||
        titleLower.contains('cover') ||
        titleLower.contains('acoustic') ||
        titleLower.contains('unplugged') ||
        titleLower.contains('instrumental') ||
        titleLower.contains('visualizer') ||
        titleLower.contains('orchestra') ||
        titleLower.contains('symphony') ||
        titleLower.contains('raga') ||
        titleLower.contains('album');
  }

  /// Checks if long video has legitimate musical cues (concert, symphony, classical recital, extended mix, etc.).
  static bool _hasPositiveMusicIndicator(
      String titleLower, String channelLower) {
    final musicIndicators = [
      'symphony',
      'orchestra',
      'philharmonic',
      'raga',
      'classical',
      'recital',
      'sonata',
      'concerto',
      'nocturne',
      'live at',
      'live in',
      'live from',
      'live on',
      'live session',
      'live version',
      'live concert',
      '(live)',
      '[live]',
      'live mtv',
      'mtv live',
      'concert',
      'full concert',
      'live performance',
      'unplugged',
      'official video',
      'official music video',
      'official audio',
      'music video',
      'official visualizer',
      'official lyric video',
      'extended mix',
      'club mix',
      'dj mix',
      'continuous mix',
      'ambient mix',
      'chillout mix',
      'soundtrack',
      'ost',
      'score',
      'suite',
      'medley',
      'album',
      'full album',
      'discography',
      'remaster',
      'opera',
    ];

    for (final ind in musicIndicators) {
      if (titleLower.contains(ind) || channelLower.contains(ind)) {
        return true;
      }
    }
    return _isOfficialMusicLabel(channelLower);
  }

  /// Checks legitimate musical variations (live, acoustic, remix, cover, instrumental).
  static bool _isLegitimateMusicVersion(String titleLower) {
    return titleLower.contains('live') ||
        titleLower.contains('acoustic') ||
        titleLower.contains('unplugged') ||
        titleLower.contains('remix') ||
        titleLower.contains('mix') ||
        titleLower.contains('extended') ||
        titleLower.contains('instrumental') ||
        titleLower.contains('karaoke') ||
        titleLower.contains('cover') ||
        titleLower.contains('orchestral') ||
        titleLower.contains('piano version') ||
        titleLower.contains('guitar version') ||
        titleLower.contains('sped up') ||
        titleLower.contains('slowed') ||
        titleLower.contains('theme') ||
        titleLower.contains('soundtrack') ||
        titleLower.contains('score') ||
        titleLower.contains('ost') ||
        titleLower.contains('bgm');
  }

  /// Identifies legitimate multi-part musical suites (e.g. Pink Floyd's "Parts I-IX", "Pt. 1").
  static bool _isLegitimateMusicalSuite(String titleLower) {
    if (titleLower.contains('parts ') ||
        titleLower.contains('pt. ') ||
        titleLower.contains('pt ') ||
        titleLower.contains('symphony') ||
        titleLower.contains('suite') ||
        titleLower.contains('act ') ||
        titleLower.contains('movement')) {
      return true;
    }
    return false;
  }

  static bool _isExplicitQueryMatch(String term, String queryLower) {
    if (queryLower.isEmpty) return false;
    return queryLower.contains(term);
  }

  static int parseDurationSeconds(String durationStr) =>
      _parseDurationSeconds(durationStr);

  static int _parseDurationSeconds(String durationStr) {
    if (durationStr.isEmpty) return 0;
    final parts = durationStr.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      return m * 60 + s;
    } else if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      return h * 3600 + m * 60 + s;
    }
    return 0;
  }

  /// Validates whether an [OnlinePlaylist] is a genuine music playlist rather
  /// than a TV serial, drama episode archive, reality show, podcast, or off-topic
  /// non-music playlist.
  static bool isValidMusicPlaylist(OnlinePlaylist playlist, {String? query}) {
    final titleLower = playlist.title.trim().toLowerCase();
    final authorLower = playlist.author.trim().toLowerCase();
    final combined = '$titleLower $authorLower';
    final queryLower = (query ?? '').trim().toLowerCase();

    if (titleLower.isEmpty || playlist.trackCount <= 0) {
      return false;
    }

    final hasExplicitMusicCue = _hasExplicitMusicKeyword(titleLower) ||
        titleLower.contains('hits') ||
        titleLower.contains('melody') ||
        titleLower.contains('melodies') ||
        titleLower.contains('playlist') ||
        titleLower.contains('lofi') ||
        titleLower.contains('lo-fi') ||
        titleLower.contains('jukebox') ||
        titleLower.contains('mashup') ||
        titleLower.contains('classical') ||
        titleLower.contains('ghazal') ||
        titleLower.contains('qawwali') ||
        titleLower.contains('devotional') ||
        titleLower.contains('bhajan');

    // Definite non-music serial / episode / webisode / broadcast show patterns
    const hardNonMusicPlaylistPatterns = [
      'webisode',
      'webisodes',
      'serial',
      'telefilm',
      'natok',
      'tv show',
      'reality show',
      'bigg boss',
      'cooku with comali',
      'precap',
      'precaps',
      'mahasangamam',
      'maha sangamam',
      'full episode',
      'full episodes',
      'all episodes',
      'latest episode',
      'today episode',
      'episodes',
      'best scenes',
      'best scene',
      'emotional scene',
      'emotional scenes',
      'romance scene',
      'romance scenes',
      'drama scene',
      'drama scenes',
      'serial scene',
      'serial scenes',
      'comedy scene',
      'comedy scenes',
      'movie scene',
      'movie scenes',
      'film scenes',
      'action scenes',
      'deleted scenes',
      'short film',
      'short films',
      'full movie',
      'web series',
      'gameplay',
      'walkthrough',
      'playthrough',
      'unboxing',
      'tutorial',
      'tutorials',
      'lecture',
      'lectures',
      'full course',
      'crash course',
      'podcast',
      'podcasts',
      'audiobook',
      'standup comedy',
      'stand-up comedy',
      'roast',
      'prank',
      'vlog',
      'vlogs',
      'news live',
      'match highlights',
      'recipe',
      'recipes',
      'cooking',
      'kitchen',
      'healthy food',
      'snack',
      'snacks',
      'sweets',
      'dessert',
      'desserts',
      'baking',
      'whatsapp status',
      'status video',
      'youtube shorts',
      'dance performance',
      'folk band',
      'temple festival',
      'interview',
      'interviews',
      'trailer',
      'teaser',
    ];

    for (final pattern in hardNonMusicPlaylistPatterns) {
      if (combined.contains(pattern) && !queryLower.contains(pattern)) {
        return false;
      }
    }

    // Episodic numbering (e.g. "Episode 145", "Ep 12")
    if (RegExp(r'\b(ep|episode)\.?\s*#?\s*\d+\b', caseSensitive: false)
            .hasMatch(playlist.title) &&
        !_isLegitimateMusicalSuite(titleLower)) {
      return false;
    }

    // Drama / Season markers rejected unless carrying explicit music cues (e.g. "K-Drama OST")
    final hasDramaOrShowMarker = RegExp(
      r'\b(drama|kdrama|k-drama|cdrama|c-drama|season\s+\d+|super\s+singer|sa\s+re\s+ga\s+ma|indian\s+idol)\b',
      caseSensitive: false,
    ).hasMatch(combined);
    if (hasDramaOrShowMarker &&
        !hasExplicitMusicCue &&
        !queryLower.contains('drama')) {
      return false;
    }

    // Broadcast TV network tags in playlist titles without music cues strongly
    // identify TV serial archives (e.g. "Zee Tamil", "Star Vijay", "Sun TV").
    const tvBroadcastMarkers = [
      'zee tamil',
      'zee telugu',
      'zee tv',
      'zee marathi',
      'zee kannada',
      'zee bangla',
      'zee keralam',
      'zee5',
      'star vijay',
      'vijay tv',
      'vijay television',
      'star maa',
      'star plus',
      'star jalsha',
      'star pravah',
      'colors tv',
      'colors tamil',
      'colors kannada',
      'colors marathi',
      'sun tv',
      'gemini tv',
      'surya tv',
      'udaya tv',
      'asianet',
      'mazhavil manorama',
      'flowers tv',
      'sony tv',
      'sab tv',
      'sony sab',
      'dangal tv',
    ];
    for (final tv in tvBroadcastMarkers) {
      if (combined.contains(tv) && !hasExplicitMusicCue) {
        return false;
      }
    }

    // Large episode/clip dumps lacking explicit music cues (e.g. 100+ clip playlists)
    if (playlist.trackCount >= 80 &&
        !hasExplicitMusicCue &&
        RegExp(r'\b(scenes?|promos?|highlights?|clips?|moments?|tv|show|part\s*\d+)\b',
                caseSensitive: false)
            .hasMatch(titleLower)) {
      return false;
    }

    return true;
  }

  /// Filters non-music and off-topic playlists and ranks relevant music playlists.
  static List<OnlinePlaylist> filterAndRankMusicPlaylists(
    List<OnlinePlaylist> playlists, {
    String? query,
    int maxResults = 25,
  }) {
    if (playlists.isEmpty) return const [];

    final valid = <OnlinePlaylist>[];
    final cleanQuery = (query ?? '').trim().toLowerCase();
    for (final p in playlists) {
      if (isValidMusicPlaylist(p, query: query)) {
        valid.add(p);
      } else {
        SearchDiagnostics().recordRelevanceDecision(
          RelevanceDecisionRecord(
            title: p.title,
            category: 'playlist',
            artist: p.author,
            album: '',
            provider: 'youtube',
            normalizedQuery: cleanQuery,
            matchedTokens: const [],
            matchType: 'rejected',
            score: 0.0,
            accepted: false,
            rejectionReason: 'non_music_playlist_pattern',
          ),
        );
      }
    }
    if (valid.isEmpty) return const [];

    if (cleanQuery.isEmpty) {
      return valid.take(maxResults).toList();
    }

    final coreQuery = QueryRelevanceEvaluator.extractCoreEntity(cleanQuery);
    final rawTokens = coreQuery
        .split(RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true))
        .where((t) => t.isNotEmpty)
        .toList();
    final queryTokens = <String>[];
    for (final t in rawTokens) {
      if (!queryTokens.contains(t)) {
        queryTokens.add(t);
      }
    }

    final scored = <({OnlinePlaylist playlist, int score, int index})>[];
    final isCollection = QueryRelevanceEvaluator.isCollectionQuery(cleanQuery);

    bool hasMusicAuthorOrTitleCue(OnlinePlaylist p, String titleLower) {
      if (_hasExplicitMusicKeyword(titleLower) ||
          titleLower.contains('hits') ||
          titleLower.contains('playlist') ||
          titleLower.contains('jukebox') ||
          titleLower.contains('songs') ||
          titleLower.contains('song') ||
          titleLower.contains('music') ||
          titleLower.contains('audio') ||
          titleLower.contains('album') ||
          titleLower.contains('ost') ||
          titleLower.contains('soundtrack') ||
          titleLower.contains('lofi') ||
          titleLower.contains('remix') ||
          titleLower.contains('unplugged')) {
        return true;
      }
      final authorLower = p.author.trim().toLowerCase();
      if (authorLower.isEmpty) return false;
      return _isOfficialMusicLabel(authorLower) ||
          authorLower.endsWith('- topic') ||
          authorLower.contains('music') ||
          authorLower.contains('records') ||
          authorLower.contains('audio') ||
          authorLower.contains('vevo');
    }

    for (int i = 0; i < valid.length; i++) {
      final p = valid[i];
      final titleLower = p.title.trim().toLowerCase();
      final titleTokens = titleLower
          .split(RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true))
          .where((t) => t.isNotEmpty)
          .toSet();

      final matchedTokensList = <String>[];
      int matchedCount = 0;
      if (queryTokens.isNotEmpty) {
        for (final qTok in queryTokens) {
          final qKeys = QueryRelevanceEvaluator.transliterationKeys(qTok);
          final hit = titleTokens.any((cTok) {
            if (cTok == qTok) return true;
            final cKeys = QueryRelevanceEvaluator.transliterationKeys(cTok);
            return qKeys.any(cKeys.contains);
          });
          if (hit) {
            matchedCount++;
            matchedTokensList.add(qTok);
          }
        }

        final minRequired =
            queryTokens.length == 1 ? 1 : (queryTokens.length * 0.65).ceil();
        if (matchedCount < minRequired) {
          SearchDiagnostics().recordRelevanceDecision(
            RelevanceDecisionRecord(
              title: p.title,
              category: 'playlist',
              artist: p.author,
              album: '',
              provider: 'youtube',
              normalizedQuery: cleanQuery,
              matchedTokens: matchedTokensList,
              matchType: 'rejected',
              score: 0.0,
              accepted: false,
              rejectionReason:
                  'insufficient_playlist_title_overlap ($matchedCount/$minRequired)',
            ),
          );
          continue;
        }
      }

      // Single-token / ambiguous queries must NOT admit random non-music playlists
      // (e.g. cooking/lifestyle/clip playlists sharing an ambiguous word) unless
      // the playlist carries explicit music cues in its title or channel/author.
      final hasMusicCue = hasMusicAuthorOrTitleCue(p, titleLower);
      if (queryTokens.length <= 1 && !isCollection && !hasMusicCue) {
        SearchDiagnostics().recordRelevanceDecision(
          RelevanceDecisionRecord(
            title: p.title,
            category: 'playlist',
            artist: p.author,
            album: '',
            provider: 'youtube',
            normalizedQuery: cleanQuery,
            matchedTokens: matchedTokensList,
            matchType: 'rejected',
            score: 0.0,
            accepted: false,
            rejectionReason: 'ambiguous_single_token_playlist_lacks_music_cues',
          ),
        );
        continue;
      }

      int score = matchedCount * 100;
      if (queryTokens.isNotEmpty && matchedCount >= queryTokens.length) {
        score += 150;
      }
      if (titleLower == cleanQuery) {
        score += 200;
      } else if (titleLower.startsWith(cleanQuery)) {
        score += 100;
      }
      if (hasMusicCue) {
        score += 30;
      }
      if (p.trackCount >= 5 && p.trackCount <= 80) {
        score += 20;
      }

      SearchDiagnostics().recordRelevanceDecision(
        RelevanceDecisionRecord(
          title: p.title,
          category: 'playlist',
          artist: p.author,
          album: '',
          provider: 'youtube',
          normalizedQuery: cleanQuery,
          matchedTokens: matchedTokensList,
          matchType: titleLower == cleanQuery
              ? 'exact_playlist_title'
              : 'music_playlist_match',
          score: score.toDouble(),
          accepted: true,
        ),
      );
      scored.add((playlist: p, score: score, index: i));
    }

    scored.sort((a, b) {
      final diff = b.score.compareTo(a.score);
      if (diff != 0) return diff;
      return a.index.compareTo(b.index);
    });

    return scored.map((e) => e.playlist).take(maxResults).toList();
  }

  // ── Shared Music Content Eligibility Filter (Batch 4.4) ───────────────────

  static final RegExp _strongUtilityAudioPattern = RegExp(
    r'(\b(?:iphone|android|samsung|nokia|pixel|xiaomi|oneplus|huawei|mobile|phone|call|incoming\s+call|whatsapp)\s+(?:ring\s*tone|ringtones?|tone|sound|notification|alert)\b|\bcaller\s*tunes?\b|\bnotification\s+(?:sound|tone|sfx|alert)s?\b|\b(?:message|sms|text)\s+(?:tone|sound|alert)s?\b|\balarm\s+(?:sound|tone|clock|ringtone)s?\b|\b(?:morning|wake\s*up|loud)\s+alarm\b|\bdevice\s+alerts?\b|\bsystem\s+(?:sound|tone|ui)s?\b|\bui\s+(?:sound|sfx|effect)s?\b|\b(?:button|click)\s+sounds?\b|\bsound\s+effects?\b|\b(?:sfx|ringtones?)\s+pack\b|\b(?:download|best|free)\s+ringtones?\b|\bringtone\s+download\b)',
    caseSensitive: false,
  );

  static final RegExp _secondaryUtilityCuePattern = RegExp(
    r'\b(ringtones?|ring\s*tone|sfx|alert\s*tone|alert\s*sound|chime|beep|dial\s*tone)\b',
    caseSensitive: false,
  );

  static final RegExp _utilityModifierPattern = RegExp(
    r'\b(trap|remix|bass\s*boosted|earrape|loud|pack|collection|mp3|download|free|status|effect|effects|loop|short)\b',
    caseSensitive: false,
  );

  static final RegExp _artistOrAlbumUtilityPattern = RegExp(
    r'\b(ringtones?|sound\s*effects?|sfx|notification\s*sounds?|alarm\s*sounds?|system\s*sounds?|ui\s*sounds?|alert\s*sounds?|call\s*tones?|mobile\s*tones?|phone\s*tones?)\b',
    caseSensitive: false,
  );

  /// Evaluates whether a track/candidate is eligible as genuine music content
  /// for recommendation surfaces (Daily Mix, Made for You, Radio, Smart Shuffle,
  /// autoplay queue continuation).
  ///
  /// Uses multi-signal scoring rather than single-keyword blacklists so that
  /// legitimate songs (remixes, covers, instrumentals, live tracks, short songs,
  /// or artistic titles containing words like "Ringtone" or "Alarm") remain eligible.
  static MusicEligibilityVerdict evaluateRecommendationEligibility({
    required String title,
    String artist = '',
    String? album,
    String? duration,
    String? description,
  }) {
    final titleLower = title.trim().toLowerCase();
    final artistLower = artist.trim().toLowerCase();
    final albumLower = (album ?? '').trim().toLowerCase();
    final descLower = (description ?? '').trim().toLowerCase();

    if (titleLower.isEmpty) {
      return const MusicEligibilityVerdict(eligible: true);
    }

    int score = 0;
    if (_strongUtilityAudioPattern.hasMatch(titleLower)) {
      score += 3;
    } else if (_secondaryUtilityCuePattern.hasMatch(titleLower)) {
      score += 1;
    }

    if (_artistOrAlbumUtilityPattern.hasMatch(artistLower) ||
        (albumLower.isNotEmpty &&
            _artistOrAlbumUtilityPattern.hasMatch(albumLower))) {
      score += 2;
    }

    if (descLower.isNotEmpty &&
        _strongUtilityAudioPattern.hasMatch(descLower)) {
      score += 2;
    }

    if (score > 0) {
      if (_utilityModifierPattern.hasMatch(titleLower)) {
        score += 1;
      }
      final durationSec = _parseDurationSeconds(duration ?? '');
      if (durationSec > 0 && durationSec <= 45) {
        score += 1;
      }
      if (score >= 3) {
        final String reason;
        if (titleLower.contains('notification') ||
            titleLower.contains('message tone') ||
            titleLower.contains('sms tone') ||
            titleLower.contains('text tone') ||
            titleLower.contains('whatsapp tone')) {
          reason = 'utility_audio_notification';
        } else if (titleLower.contains('alarm')) {
          reason = 'utility_audio_alarm';
        } else if (titleLower.contains('sound effect') ||
            titleLower.contains('ui sound') ||
            titleLower.contains('system sound') ||
            titleLower.contains('sfx')) {
          reason = 'utility_audio_sound_effect';
        } else {
          reason = 'utility_audio_ringtone';
        }
        return MusicEligibilityVerdict(
          eligible: false,
          reason: reason,
          utilityScore: score,
        );
      }
    }

    return MusicEligibilityVerdict(eligible: true, utilityScore: score);
  }
}
