import 'song_language_classifier.dart';

/// Conservative recording-version categories derived strictly from track/release evidence.
enum RecordingVersionType {
  none,
  original,
  officialAudio,
  officialVideo,
  acoustic,
  unplugged,
  live,
  cover,
  remix,
  instrumental,
  slowed,
  spedUp,
}

/// Structured recording-version and language-certainty metadata for a song candidate or track.
///
/// Keeps version classification strictly separate from language classification and
/// never infers recording language from artist identity.
class RecordingVersionInfo {
  final RecordingVersionType versionType;
  final String? versionLabel;
  final String? expectedLanguage;
  final LanguageCertainty languageCertainty;
  final String? albumName;
  final String? recordingMbid;
  final String? releaseMbid;
  final String? sourceVideoId;

  const RecordingVersionInfo({
    this.versionType = RecordingVersionType.none,
    this.versionLabel,
    this.expectedLanguage,
    this.languageCertainty = LanguageCertainty.unknown,
    this.albumName,
    this.recordingMbid,
    this.releaseMbid,
    this.sourceVideoId,
  });

  bool get hasReliableVersionLabel =>
      versionType != RecordingVersionType.none &&
      versionLabel != null &&
      versionLabel!.isNotEmpty;

  bool get isLanguageKnown =>
      languageCertainty == LanguageCertainty.known &&
      expectedLanguage != null &&
      expectedLanguage!.isNotEmpty;

  bool get hasSupportingLanguage =>
      (languageCertainty == LanguageCertainty.known ||
          languageCertainty == LanguageCertainty.supporting) &&
      expectedLanguage != null &&
      expectedLanguage!.isNotEmpty;

  RecordingVersionInfo copyWith({
    RecordingVersionType? versionType,
    String? versionLabel,
    String? expectedLanguage,
    LanguageCertainty? languageCertainty,
    String? albumName,
    String? recordingMbid,
    String? releaseMbid,
    String? sourceVideoId,
  }) {
    return RecordingVersionInfo(
      versionType: versionType ?? this.versionType,
      versionLabel: versionLabel ?? this.versionLabel,
      expectedLanguage: expectedLanguage ?? this.expectedLanguage,
      languageCertainty: languageCertainty ?? this.languageCertainty,
      albumName: albumName ?? this.albumName,
      recordingMbid: recordingMbid ?? this.recordingMbid,
      releaseMbid: releaseMbid ?? this.releaseMbid,
      sourceVideoId: sourceVideoId ?? this.sourceVideoId,
    );
  }

  /// Derives [RecordingVersionInfo] conservatively from recording/release metadata.
  ///
  /// - Language is resolved via [SongLanguageClassifier.classifyTextDetailed] using
  ///   track title, channel, and album (never artist identity alone).
  /// - Version is detected via word-boundary matching; ordinary uploads without explicit
  ///   version cues receive [RecordingVersionType.none] and `versionLabel == null`.
  factory RecordingVersionInfo.fromMetadata({
    required String title,
    String? rawTitle,
    String channelTitle = '',
    String? albumName,
    String? explicitLanguage,
    LanguageCertainty? explicitCertainty,
    String? recordingMbid,
    String? releaseMbid,
    String? sourceVideoId,
  }) {
    final primaryTitle =
        (rawTitle != null && rawTitle.trim().isNotEmpty) ? rawTitle : title;
    final langResult = (explicitLanguage != null &&
            explicitLanguage.trim().isNotEmpty &&
            explicitCertainty != null)
        ? SongLanguageClassification(
            language: explicitLanguage.trim(),
            certainty: explicitCertainty,
          )
        : SongLanguageClassifier.classifyTextDetailed(
            title: primaryTitle,
            channelTitle: channelTitle,
            albumName: albumName,
          );

    final (detectedType, detectedLabel) = detectVersion(
      title: title,
      rawTitle: rawTitle,
      albumName: albumName,
      channelTitle: channelTitle,
    );

    return RecordingVersionInfo(
      versionType: detectedType,
      versionLabel: detectedLabel,
      expectedLanguage: langResult.hasSupporting ? langResult.language : null,
      languageCertainty: langResult.certainty,
      albumName: albumName,
      recordingMbid: recordingMbid,
      releaseMbid: releaseMbid,
      sourceVideoId: sourceVideoId,
    );
  }

  /// Conservative word-boundary version detector.
  ///
  /// Returns `(RecordingVersionType.none, null)` when no reliable version cue is present.
  static (RecordingVersionType, String?) detectVersion({
    required String title,
    String? rawTitle,
    String? albumName,
    String channelTitle = '',
  }) {
    final titleLower = '${rawTitle ?? ''} $title'.toLowerCase();
    final combinedLower = '$titleLower ${albumName ?? ''}'.toLowerCase();

    bool hasWord(String text, String phrase) {
      return RegExp(
        r'(?:^|[^a-z0-9])' + RegExp.escape(phrase) + r'(?:$|[^a-z0-9])',
        caseSensitive: false,
      ).hasMatch(text);
    }

    // Check distinctive performance/arrangement variants first
    if (hasWord(combinedLower, 'unplugged')) {
      return (RecordingVersionType.unplugged, 'Unplugged');
    }
    if (hasWord(combinedLower, 'acoustic')) {
      return (RecordingVersionType.acoustic, 'Acoustic');
    }
    if (hasWord(titleLower, 'slowed') ||
        hasWord(titleLower, 'slowed + reverb') ||
        hasWord(titleLower, 'slowed and reverb')) {
      return (RecordingVersionType.slowed, 'Slowed');
    }
    if (hasWord(titleLower, 'sped up') ||
        hasWord(titleLower, 'speed up') ||
        hasWord(titleLower, 'nightcore')) {
      return (RecordingVersionType.spedUp, 'Sped Up');
    }
    if (hasWord(titleLower, 'remix') ||
        hasWord(titleLower, 'club mix') ||
        hasWord(titleLower, 'dj mix') ||
        hasWord(titleLower, 'rework')) {
      return (RecordingVersionType.remix, 'Remix');
    }
    if (hasWord(titleLower, 'cover') ||
        hasWord(titleLower, 'piano cover') ||
        hasWord(titleLower, 'guitar cover')) {
      return (RecordingVersionType.cover, 'Cover');
    }
    if (hasWord(titleLower, 'instrumental') ||
        hasWord(titleLower, 'karaoke') ||
        hasWord(titleLower, 'minus one') ||
        hasWord(titleLower, 'bgm')) {
      return (RecordingVersionType.instrumental, 'Instrumental');
    }
    if (hasWord(titleLower, 'live') ||
        hasWord(titleLower, 'live at') ||
        hasWord(titleLower, 'live in') ||
        hasWord(titleLower, 'live performance')) {
      // Avoid false-positive "live" on non-live words like "live your life"
      if (RegExp(
        r'(?:^|[\(\[\-\s])live(?:\s+(?:at|in|from|on|session|performance|version|concert)\b|\s*(?:[\)\]\-|]|$))',
        caseSensitive: false,
      ).hasMatch(titleLower)) {
        return (RecordingVersionType.live, 'Live');
      }
    }

    // Original / Official Audio / Official Video cues (never guessed without evidence)
    if (hasWord(titleLower, 'original version') ||
        hasWord(titleLower, 'original mix') ||
        hasWord(titleLower, 'original soundtrack')) {
      return (RecordingVersionType.original, 'Original');
    }
    if (hasWord(titleLower, 'official audio') ||
        hasWord(titleLower, 'audio song') ||
        channelTitle.toLowerCase().endsWith(' - topic')) {
      return (RecordingVersionType.officialAudio, 'Official Audio');
    }
    if (hasWord(titleLower, 'official video') ||
        hasWord(titleLower, 'official music video') ||
        hasWord(titleLower, 'video song')) {
      return (RecordingVersionType.officialVideo, 'Official Video');
    }

    return (RecordingVersionType.none, null);
  }
}
