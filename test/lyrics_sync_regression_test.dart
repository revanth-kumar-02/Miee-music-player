import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';

void main() {
  group('LRC Timestamp Parsing & Offset', () {
    test('parses centisecond [mm:ss.xx] and millisecond [mm:ss.xxx] precision', () {
      const lrc = '''
[00:12.34]First line
[00:15.678]Second line
[01:02.5]Half second line
''';
      final parsed = LyricParser.parse(lrc);
      expect(parsed.length, 3);
      expect(parsed[0].time, const Duration(seconds: 12, milliseconds: 340));
      expect(parsed[1].time, const Duration(seconds: 15, milliseconds: 678));
      expect(parsed[2].time, const Duration(minutes: 1, seconds: 2, milliseconds: 500));
    });

    test('applies positive and negative [offset:±ms] headers and clamps at zero', () {
      const posOffsetLrc = '''
[offset:+500]
[00:00.30]Intro line
[00:10.00]Second line
''';
      final posParsed = LyricParser.parse(posOffsetLrc);
      expect(posParsed.length, 2);
      expect(posParsed[0].time, Duration.zero); // 300ms - 500ms clamped to 0
      expect(posParsed[1].time, const Duration(seconds: 9, milliseconds: 500));

      const negOffsetLrc = '''
[offset:-1200]
[00:10.00]Delayed line
''';
      final negParsed = LyricParser.parse(negOffsetLrc);
      expect(negParsed[0].time, const Duration(seconds: 11, milliseconds: 200));
    });

    test('rejects malformed timestamps including seconds >= 60', () {
      const lrc = '''
[00:60.00]Invalid sixty seconds
[01:75.50]Invalid seventy-five seconds
[ab:cd.ef]Not numbers
[00:05.00]Valid Tamil வரி
''';
      final parsed = LyricParser.parse(lrc);
      expect(parsed.length, 1);
      expect(parsed[0].text, 'Valid Tamil வரி');
      expect(parsed[0].time, const Duration(seconds: 5));
    });

    test('expands multiple timestamps on one lyric line in chronological order', () {
      const lrc = '[01:20.00][00:10.50]Chorus line repeated';
      final parsed = LyricParser.parse(lrc);
      expect(parsed.length, 2);
      expect(parsed[0].time, const Duration(seconds: 10, milliseconds: 500));
      expect(parsed[1].time, const Duration(minutes: 1, seconds: 20));
      expect(parsed[0].text, 'Chorus line repeated');
      expect(parsed[1].text, 'Chorus line repeated');
    });

    test('shifts Enhanced LRC word timestamps alongside [offset:] header', () {
      const lrc = '''
[offset:+200]
[00:10.00]<00:10.20>Hello <00:10.80>world
''';
      final parsed = LyricParser.parse(lrc);
      expect(parsed.length, 1);
      expect(parsed[0].time, const Duration(seconds: 9, milliseconds: 800));
      expect(parsed[0].words.length, 2);
      expect(parsed[0].words[0].startTime, const Duration(seconds: 10));
      expect(parsed[0].words[1].startTime, const Duration(seconds: 10, milliseconds: 600));
    });
  });

  group('Active Lyric Binary Search & Seeking', () {
    final tamilData = LyricsData(
      isSynced: true,
      lines: [
        const LyricLine(
          time: Duration(seconds: 10),
          endTime: Duration(seconds: 16),
          text: 'பவழ மல்லி பூத்திருக்கும்',
        ),
        const LyricLine(
          time: Duration(seconds: 30), // 14s gap
          endTime: Duration(seconds: 38),
          text: 'மனசுக்குள் மழை பெய்யும்',
        ),
        const LyricLine(
          time: Duration(seconds: 40),
          text: 'நினைவுகள் பாடும் பாடல்',
        ),
      ],
    );

    test('returns -1 before first timestamp and during explicit interlude gap', () {
      expect(tamilData.findActiveLineIndex(Duration.zero), -1);
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 9, milliseconds: 999)), -1);
      // Exactly at 10s -> line 0
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 10)), 0);
      // Inside gap (16s <= pos < 30s) -> -1 (no premature next line!)
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 20)), -1);
    });

    test('handles forward seeking, backward seeking, rapid seeking, and completion', () {
      // Forward seek
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 32)), 1);
      // Backward seek
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 12)), 0);
      // Rapid seeks
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 45)), 2);
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 2)), -1);
      expect(tamilData.findActiveLineIndex(const Duration(seconds: 30)), 1);
      // Past final timestamp (no endTime on final line) keeps final line active
      expect(tamilData.findActiveLineIndex(const Duration(minutes: 4)), 2);
    });

    test('plain unsynchronized lyrics never claim an active index', () {
      const plain = LyricsData(
        isSynced: false,
        lines: [
          LyricLine(time: Duration.zero, text: 'Static line 1'),
          LyricLine(time: Duration.zero, text: 'Static line 2'),
        ],
      );
      expect(plain.findActiveLineIndex(const Duration(seconds: 10)), -1);
    });

    test('repeated timestamps select the matching lyric deterministically without crashing', () {
      const data = LyricsData(
        isSynced: true,
        lines: [
          LyricLine(time: Duration(seconds: 5), text: 'Line A'),
          LyricLine(time: Duration(seconds: 5), text: 'Line B'),
          LyricLine(time: Duration(seconds: 12), text: 'Line C'),
        ],
      );
      final idx = data.findActiveLineIndex(const Duration(seconds: 5));
      expect(idx, inInclusiveRange(0, 1));
      expect(data.findActiveLineIndex(const Duration(seconds: 12)), 2);
    });
  });
}
