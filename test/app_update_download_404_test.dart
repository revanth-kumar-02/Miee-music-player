import 'dart:io';
import 'dart:typed_data';

import 'package:Miee/features/updates/data/app_update_repository.dart';
import 'package:Miee/features/updates/domain/app_release.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _StatusAdapter implements HttpClientAdapter {
  int statusCode;
  final Uint8List body;
  int calls = 0;

  _StatusAdapter({required this.statusCode, Uint8List? body})
      : body = body ?? Uint8List(0);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    if (statusCode >= 400) {
      return ResponseBody.fromString(
        '{"error":"not_found"}',
        statusCode,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    return ResponseBody.fromBytes(
      body,
      statusCode,
      headers: {
        Headers.contentLengthHeader: [body.length.toString()],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

AppRelease _rel(List<int> bytes,
    {String path = 'releases/miee-v4.1.0-b5.apk'}) {
  return AppRelease(
    id: 'rel-5',
    versionName: '4.1.0',
    versionCode: 5,
    apkStoragePath: path,
    releaseNotes: const ['Bug fixes'],
    isActive: true,
    isMandatory: true,
    minimumSupportedVersion: 1,
    apkSha256: sha256.convert(bytes).toString().toLowerCase(),
    fileSize: bytes.length,
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_update_404_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('AppUpdateRepository.normalizeObjectPath', () {
    test('strips leading slashes and duplicated app-releases/ bucket prefix',
        () {
      expect(
        AppUpdateRepository.normalizeObjectPath('releases/miee-v4.1.0-b5.apk'),
        'releases/miee-v4.1.0-b5.apk',
      );
      expect(
        AppUpdateRepository.normalizeObjectPath('/releases/miee-v4.1.0-b5.apk'),
        'releases/miee-v4.1.0-b5.apk',
      );
      expect(
        AppUpdateRepository.normalizeObjectPath(
          'app-releases/releases/miee-v4.1.0-b5.apk',
        ),
        'releases/miee-v4.1.0-b5.apk',
      );
      expect(
        AppUpdateRepository.normalizeObjectPath(
          '/app-releases/releases/miee-v4.1.0-b5.apk',
        ),
        'releases/miee-v4.1.0-b5.apk',
      );
    });
  });

  group('AppUpdateRepository.downloadAndVerifyApk error handling', () {
    test(
        'maps HTTP 404 to user-friendly AppUpdateErrorKind.notFound without leaking URLs',
        () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final dio = Dio();
      dio.httpClientAdapter = _StatusAdapter(statusCode: 404);

      final repo = AppUpdateRepository(
        dio: dio,
        updatesDirResolver: () async => tempDir,
        signedApkUrlResolver: (_) async =>
            'https://example.supabase.co/storage/v1/object/sign/app-releases/releases/miee-v4.1.0-b5.apk?token=secret-tok',
      );

      await expectLater(
        () => repo.downloadAndVerifyApk(
          release: _rel(bytes),
          cancelToken: CancelToken(),
        ),
        throwsA(
          isA<AppUpdateDownloadException>()
              .having((e) => e.kind, 'kind', AppUpdateErrorKind.notFound)
              .having(
                (e) => e.userMessage,
                'userMessage',
                contains('could not be found'),
              )
              .having(
                (e) => e.toString(),
                'no token leak',
                isNot(contains('secret-tok')),
              ),
        ),
      );
    });

    test('maps HTTP 403 to AppUpdateErrorKind.expiredUrl', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final dio = Dio();
      dio.httpClientAdapter = _StatusAdapter(statusCode: 403);

      final repo = AppUpdateRepository(
        dio: dio,
        updatesDirResolver: () async => tempDir,
        signedApkUrlResolver: (_) async =>
            'https://example.supabase.co/storage/v1/object/sign/app-releases/releases/miee-v4.1.0-b5.apk',
      );

      await expectLater(
        () => repo.downloadAndVerifyApk(
          release: _rel(bytes),
          cancelToken: CancelToken(),
        ),
        throwsA(
          isA<AppUpdateDownloadException>()
              .having((e) => e.kind, 'kind', AppUpdateErrorKind.expiredUrl),
        ),
      );
    });

    test('rejects invalid storage path before attempting download', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      var resolverCalled = false;
      final repo = AppUpdateRepository(
        updatesDirResolver: () async => tempDir,
        signedApkUrlResolver: (_) async {
          resolverCalled = true;
          return 'https://example.com/file.apk';
        },
      );

      await expectLater(
        () => repo.downloadAndVerifyApk(
          release: _rel(bytes, path: 'releases/../evil.apk'),
          cancelToken: CancelToken(),
        ),
        throwsA(
          isA<AppUpdateDownloadException>().having(
              (e) => e.kind, 'kind', AppUpdateErrorKind.invalidMetadata),
        ),
      );
      expect(resolverCalled, isFalse);
    });

    test('retry performs a fresh download attempt after 404 and succeeds',
        () async {
      final bytes = Uint8List.fromList(List.generate(32, (i) => i));
      final adapter = _StatusAdapter(statusCode: 404, body: bytes);
      final dio = Dio();
      dio.httpClientAdapter = adapter;

      final repo = AppUpdateRepository(
        dio: dio,
        updatesDirResolver: () async => tempDir,
        signedApkUrlResolver: (_) async =>
            'https://example.supabase.co/storage/v1/object/sign/app-releases/releases/miee-v4.1.0-b5.apk',
      );

      await expectLater(
        () => repo.downloadAndVerifyApk(
          release: _rel(bytes),
          cancelToken: CancelToken(),
        ),
        throwsA(isA<AppUpdateDownloadException>()),
      );

      // Simulate object becoming available on retry
      adapter.statusCode = 200;
      final file = await repo.downloadAndVerifyApk(
        release: _rel(bytes),
        cancelToken: CancelToken(),
      );
      expect(await file.exists(), isTrue);
      expect(await file.length(), bytes.length);
      expect(adapter.calls, 2);
    });

    test('rejects APK size mismatch with AppUpdateErrorKind.sizeMismatch',
        () async {
      final expected = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
      final wrongSize = Uint8List.fromList([1, 2, 3]);
      final dio = Dio();
      dio.httpClientAdapter = _StatusAdapter(statusCode: 200, body: wrongSize);

      final repo = AppUpdateRepository(
        dio: dio,
        updatesDirResolver: () async => tempDir,
        signedApkUrlResolver: (_) async => 'https://example.com/a.apk',
      );

      await expectLater(
        () => repo.downloadAndVerifyApk(
          release: _rel(expected),
          cancelToken: CancelToken(),
        ),
        throwsA(
          isA<AppUpdateDownloadException>()
              .having((e) => e.kind, 'kind', AppUpdateErrorKind.sizeMismatch),
        ),
      );
    });

    test('rejects SHA-256 mismatch with AppUpdateErrorKind.checksumMismatch',
        () async {
      final expected = Uint8List.fromList([1, 2, 3, 4]);
      final corrupted = Uint8List.fromList([9, 8, 7, 6]);
      final dio = Dio();
      dio.httpClientAdapter = _StatusAdapter(statusCode: 200, body: corrupted);

      final repo = AppUpdateRepository(
        dio: dio,
        updatesDirResolver: () async => tempDir,
        signedApkUrlResolver: (_) async => 'https://example.com/a.apk',
      );

      await expectLater(
        () => repo.downloadAndVerifyApk(
          release: _rel(expected),
          cancelToken: CancelToken(),
        ),
        throwsA(
          isA<AppUpdateDownloadException>().having(
              (e) => e.kind, 'kind', AppUpdateErrorKind.checksumMismatch),
        ),
      );
    });
  });
}
