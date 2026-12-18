import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:v2a/services/github_update_service.dart';

void main() {
  group('SemVer parsing and comparison', () {
    test('compares major, minor, and patch versions numerically', () {
      expect(SemVer.tryParse('1.2.9')! < SemVer.tryParse('1.2.10')!, isTrue);
      expect(SemVer.tryParse('1.2.3')! < SemVer.tryParse('1.3.0')!, isTrue);
      expect(SemVer.tryParse('1.9.0')! < SemVer.tryParse('2.0.0')!, isTrue);
      expect(SemVer.tryParse('v2.0.0') == SemVer.tryParse('2.0.0+200'), isTrue);
    });

    test('handles prerelease precedence and release tags correctly', () {
      final alpha = SemVer.tryParse('2.0.0-alpha.2')!;
      final alpha10 = SemVer.tryParse('2.0.0-alpha.10')!;
      final beta = SemVer.tryParse('2.0.0-beta.1')!;
      final release = SemVer.tryParse('2.0.0')!;
      final desktopTag = SemVer.fromReleaseTag('desktop-v1.2.3')!;

      expect(alpha < alpha10, isTrue);
      expect(alpha10 < beta, isTrue);
      expect(beta < release, isTrue);
      expect(desktopTag < release, isTrue);
      expect(desktopTag.canonical, equals('1.2.3'));
    });

    test('rejects invalid version strings', () {
      expect(SemVer.tryParse('not-a-version'), isNull);
      expect(SemVer.tryParse('2.0'), isNull);
    });
  });

  group('GitHubUpdateService API, ABI selection, caching & verification', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    Map<String, dynamic> sampleReleaseJson({
      String tag = 'v2.1.0',
      String htmlUrl = 'https://github.com/margacis2/v2a/releases/tag/v2.1.0',
      String? digest,
    }) {
      return {
        'tag_name': tag,
        'name': 'V2A 2.1.0 Studio',
        'body': '- Added feature X\n- Fixed bug Y',
        'html_url': htmlUrl,
        'published_at': '2026-12-20T10:00:00Z',
        'prerelease': false,
        'draft': false,
        'assets': [
          {
            'name': 'V2A-armeabi-v7a-release.apk',
            'browser_download_url':
                'https://github.com/margacis2/v2a/releases/download/$tag/V2A-armeabi-v7a-release.apk',
            'size': 28000000,
            'content_type': 'application/vnd.android.package-archive',
            'download_count': 10,
          },
          {
            'name': 'V2A-arm64-v8a-release.apk',
            'browser_download_url':
                'https://github.com/margacis2/v2a/releases/download/$tag/V2A-arm64-v8a-release.apk',
            'size': 31000000,
            'content_type': 'application/vnd.android.package-archive',
            'download_count': 42,
            if (digest != null) 'digest': digest,
          },
          {
            'name': 'V2A-universal-release.apk',
            'browser_download_url':
                'https://github.com/margacis2/v2a/releases/download/$tag/V2A-universal-release.apk',
            'size': 62000000,
            'content_type': 'application/vnd.android.package-archive',
            'download_count': 5,
          },
        ],
      };
    }

    test('detects updateAvailable and picks matching ABI or universal APK', () async {
      final client = MockClient((req) async {
        expect(req.url.toString(),
            equals('https://api.github.com/repos/margacis2/v2a/releases/latest'));
        return http.Response(jsonEncode(sampleReleaseJson(tag: 'v2.1.0')), 200);
      });

      final service = GitHubUpdateService.forTest(
        httpClient: client,
        installedVersionOverride: SemVer.tryParse('2.0.0+200'),
      );

      final result = await service.checkForUpdates(forceRefresh: true);
      expect(result.state, equals(UpdateCheckState.updateAvailable));
      expect(result.hasUpdate, isTrue);
      expect(result.release?.tagName, equals('v2.1.0'));
      expect(result.lastSuccessfulCheckAt, isNotNull);

      final arm64 = GitHubUpdateService.selectBestApkAsset(
        result.release!,
        ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(arm64?.name, equals('V2A-arm64-v8a-release.apk'));

      final fallbackUniv = GitHubUpdateService.selectBestApkAsset(
        result.release!,
        ['mips64'],
      );
      expect(fallbackUniv?.name, equals('V2A-universal-release.apk'));

      final cached = await service.loadCachedResult();
      expect(cached?.fromCache, isTrue);
      expect(cached?.release?.tagName, equals('v2.1.0'));
    });

    test('reports upToDate when installed >= latest tag including desktop-v1.2.3', () async {
      final client = MockClient((_) async {
        return http.Response(jsonEncode(sampleReleaseJson(tag: 'desktop-v1.2.3')), 200);
      });

      final service = GitHubUpdateService.forTest(
        httpClient: client,
        installedVersionOverride: SemVer.tryParse('2.0.0+200'),
      );

      final result = await service.checkForUpdates(forceRefresh: true);
      expect(result.state, equals(UpdateCheckState.upToDate));
      expect(result.hasUpdate, isFalse);
    });

    test('handles rate limiting (403), offline errors, and untrusted release JSON', () async {
      // 1. Seed a cached check first
      final okClient = MockClient(
        (_) async => http.Response(jsonEncode(sampleReleaseJson(tag: 'v2.0.0')), 200),
      );
      final serviceOk = GitHubUpdateService.forTest(
        httpClient: okClient,
        installedVersionOverride: SemVer.tryParse('2.0.0'),
      );
      await serviceOk.checkForUpdates(forceRefresh: true);

      // 2. Rate limited 403 preserves lastSuccessfulCheckAt
      final rateClient = MockClient(
        (_) async => http.Response(
          '{"message":"API rate limit exceeded"}',
          403,
          headers: {'x-ratelimit-reset': '1800000000'},
        ),
      );
      final serviceRate = GitHubUpdateService.forTest(
        httpClient: rateClient,
        installedVersionOverride: SemVer.tryParse('2.0.0'),
      );
      final rateRes = await serviceRate.checkForUpdates(forceRefresh: true);
      expect(rateRes.state, equals(UpdateCheckState.rateLimited));
      expect(rateRes.rateLimitResetAt, isNotNull);
      expect(rateRes.lastSuccessfulCheckAt, isNotNull);

      // 3. Offline SocketException
      final offlineClient = MockClient((_) => throw const SocketException('No route'));
      final serviceOffline = GitHubUpdateService.forTest(
        httpClient: offlineClient,
        installedVersionOverride: SemVer.tryParse('2.0.0'),
      );
      final offRes = await serviceOffline.checkForUpdates(forceRefresh: true);
      expect(offRes.state, equals(UpdateCheckState.offline));
      expect(offRes.lastSuccessfulCheckAt, isNotNull);

      // 4. Rejects malicious non-official release html_url
      final badHostClient = MockClient((_) async {
        return http.Response(
          jsonEncode(sampleReleaseJson(
            tag: 'v9.9.9',
            htmlUrl: 'https://evil.example.com/fake-release',
          )),
          200,
        );
      });
      final serviceBad = GitHubUpdateService.forTest(
        httpClient: badHostClient,
        installedVersionOverride: SemVer.tryParse('2.0.0'),
      );
      final badRes = await serviceBad.checkForUpdates(forceRefresh: true);
      expect(badRes.state, equals(UpdateCheckState.apiUnavailable));
    });

    test('validates APK magic bytes and rejects mismatched SHA-256 digests', () async {
      final tempDir = await Directory.systemTemp.createTemp('v2a_apk_verify_');
      try {
        final fakeFile = File(p.join(tempDir.path, 'corrupted.apk'));
        await fakeFile.writeAsBytes(utf8.encode('not-a-zip-apk'));

        final service = GitHubUpdateService.forTest(
          httpClient: MockClient((_) async => http.Response('', 404)),
        );
        final badMagic = await service.verifyApkFile(apkPath: fakeFile.path);
        expect(badMagic.isValid, isFalse);
        expect(badMagic.errorMessage, contains('magic'));

        // Valid ZIP header (PK\x03\x04) + padded payload
        final zipBytes = <int>[0x50, 0x4B, 0x03, 0x04, ...List.filled(2048, 0x41)];
        final goodApk = File(p.join(tempDir.path, 'V2A-arm64-v8a-release.apk'));
        await goodApk.writeAsBytes(zipBytes);
        final expectedSha = sha256.convert(zipBytes).toString();

        final mismatchAsset = const GitHubReleaseAsset(
          name: 'V2A-arm64-v8a-release.apk',
          downloadUrl:
              'https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-arm64-v8a-release.apk',
          sizeBytes: 2052,
          contentType: 'application/vnd.android.package-archive',
          downloadCount: 1,
          digest: 'sha256:0000000000000000000000000000000000000000000000000000000000000000',
        );
        final mismatch = await service.verifyApkFile(
          apkPath: goodApk.path,
          asset: mismatchAsset,
        );
        expect(mismatch.isValid, isFalse);
        expect(mismatch.matchesReleaseChecksum, isFalse);

        final matchAsset = GitHubReleaseAsset(
          name: 'V2A-arm64-v8a-release.apk',
          downloadUrl:
              'https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-arm64-v8a-release.apk',
          sizeBytes: 2052,
          contentType: 'application/vnd.android.package-archive',
          downloadCount: 1,
          digest: 'sha256:$expectedSha',
        );
        final matched = await service.verifyApkFile(
          apkPath: goodApk.path,
          asset: matchAsset,
        );
        expect(matched.isValid, isTrue);
        expect(matched.matchesReleaseChecksum, isTrue);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
