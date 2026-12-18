import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_info.dart';

/// Semantic Version (SemVer 2.0.0) parser and comparator.
class SemVer implements Comparable<SemVer> {
  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;
  final String? buildMetadata;

  const SemVer({
    required this.major,
    required this.minor,
    required this.patch,
    this.prerelease = const [],
    this.buildMetadata,
  });

  bool get isPrerelease => prerelease.isNotEmpty;

  static final RegExp _semVerRegex = RegExp(
    r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$',
  );

  static SemVer? tryParse(String raw) {
    final trimmed = raw.trim();
    final match = _semVerRegex.firstMatch(trimmed);
    if (match == null) return null;

    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) return null;

    final preGroup = match.group(4);
    final buildGroup = match.group(5);
    final preParts = preGroup == null || preGroup.isEmpty
        ? const <String>[]
        : preGroup.split('.');

    return SemVer(
      major: major,
      minor: minor,
      patch: patch,
      prerelease: preParts,
      buildMetadata: buildGroup,
    );
  }

  /// Parses GitHub tags such as `v2.0.0`, `2.0.0-beta.1`, or `desktop-v1.2.3`.
  static SemVer? fromReleaseTag(String tag) {
    var normalized = tag.trim();
    for (final prefix in const ['desktop-', 'android-', 'release-']) {
      if (normalized.toLowerCase().startsWith(prefix)) {
        normalized = normalized.substring(prefix.length);
        break;
      }
    }
    return tryParse(normalized);
  }

  String get canonical {
    final base = '$major.$minor.$patch';
    if (prerelease.isEmpty) return base;
    return '$base-${prerelease.join('.')}';
  }

  @override
  String toString() {
    final base = canonical;
    if (buildMetadata == null || buildMetadata!.isEmpty) return base;
    return '$base+$buildMetadata';
  }

  @override
  int compareTo(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    // Build metadata is ignored per SemVer 2.0.0 section 10.
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1; // Release > Pre-release
    if (other.prerelease.isEmpty) return -1;

    final len = prerelease.length < other.prerelease.length
        ? prerelease.length
        : other.prerelease.length;

    for (var i = 0; i < len; i++) {
      final a = prerelease[i];
      final b = other.prerelease[i];
      if (a == b) continue;

      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) {
        return aNum.compareTo(bNum);
      }
      if (aNum != null && bNum == null) {
        return -1; // Numeric identifiers always have lower precedence
      }
      if (aNum == null && bNum != null) {
        return 1;
      }
      return a.compareTo(b);
    }

    return prerelease.length.compareTo(other.prerelease.length);
  }

  bool operator <(SemVer other) => compareTo(other) < 0;
  bool operator <=(SemVer other) => compareTo(other) <= 0;
  bool operator >(SemVer other) => compareTo(other) > 0;
  bool operator >=(SemVer other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SemVer && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, prerelease.join('.'));
}

class GitHubReleaseAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final String contentType;
  final int downloadCount;
  final String? digest;

  const GitHubReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.contentType,
    required this.downloadCount,
    this.digest,
  });

  bool get isApk => name.toLowerCase().endsWith('.apk');
  bool get isChecksumFile {
    final lower = name.toLowerCase();
    return lower.endsWith('.sha256') || lower == 'sha256sums.txt';
  }

  String? get detectedAbi {
    final lower = name.toLowerCase();
    if (lower.contains('arm64-v8a') || lower.contains('arm64')) {
      return 'arm64-v8a';
    }
    if (lower.contains('armeabi-v7a') || lower.contains('armv7')) {
      return 'armeabi-v7a';
    }
    if (lower.contains('x86_64')) return 'x86_64';
    if (lower.contains('universal')) return 'universal';
    return null;
  }

  String get formattedSize {
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static bool isTrustedHttpsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host == 'github.com') {
      return uri.path.toLowerCase().startsWith('/margacis2/v2a/');
    }
    return host == 'objects.githubusercontent.com' ||
        host == 'release-assets.githubusercontent.com';
  }

  factory GitHubReleaseAsset.fromJson(Map<String, dynamic> json) {
    return GitHubReleaseAsset(
      name: (json['name'] as String?) ?? '',
      downloadUrl: (json['browser_download_url'] as String?) ?? '',
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
      contentType: (json['content_type'] as String?) ?? '',
      downloadCount: (json['download_count'] as num?)?.toInt() ?? 0,
      digest: json['digest'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'browser_download_url': downloadUrl,
        'size': sizeBytes,
        'content_type': contentType,
        'download_count': downloadCount,
        if (digest != null) 'digest': digest,
      };
}

class GitHubReleaseInfo {
  final String tagName;
  final SemVer? version;
  final String name;
  final String body;
  final String htmlUrl;
  final DateTime? publishedAt;
  final bool isPrerelease;
  final bool isDraft;
  final List<GitHubReleaseAsset> assets;

  const GitHubReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.body,
    required this.htmlUrl,
    required this.publishedAt,
    required this.isPrerelease,
    required this.isDraft,
    required this.assets,
  });

  List<GitHubReleaseAsset> get apkAssets =>
      assets.where((a) => a.isApk && GitHubReleaseAsset.isTrustedHttpsUrl(a.downloadUrl)).toList();

  static GitHubReleaseInfo? tryFromJson(Map<String, dynamic> json) {
    final tag = json['tag_name'] as String?;
    final htmlUrl = json['html_url'] as String?;
    if (tag == null || tag.trim().isEmpty) return null;
    if (htmlUrl == null || !htmlUrl.startsWith('https://github.com/${AppInfo.githubUsername}/${AppInfo.githubRepoName}')) {
      // Fall back to safe canonical releases URL if htmlUrl missing or malformed, or reject untrusted hosts
      if (htmlUrl != null && htmlUrl.isNotEmpty) return null;
    }

    final version = SemVer.fromReleaseTag(tag);
    if (version == null) return null;

    final rawAssets = (json['assets'] as List<dynamic>?) ?? const [];
    final assets = rawAssets
        .whereType<Map<String, dynamic>>()
        .map(GitHubReleaseAsset.fromJson)
        .where((a) => a.name.isNotEmpty && a.downloadUrl.isNotEmpty)
        .toList();

    return GitHubReleaseInfo(
      tagName: tag,
      version: version,
      name: (json['name'] as String?) ?? tag,
      body: (json['body'] as String?) ?? '',
      htmlUrl: htmlUrl ?? '${AppInfo.githubReleasesUrl}/tag/$tag',
      publishedAt: DateTime.tryParse((json['published_at'] as String?) ?? ''),
      isPrerelease: (json['prerelease'] as bool?) ?? false,
      isDraft: (json['draft'] as bool?) ?? false,
      assets: assets,
    );
  }

  Map<String, dynamic> toJson() => {
        'tag_name': tagName,
        'name': name,
        'body': body,
        'html_url': htmlUrl,
        'published_at': publishedAt?.toIso8601String(),
        'prerelease': isPrerelease,
        'draft': isDraft,
        'assets': assets.map((a) => a.toJson()).toList(),
      };
}

enum UpdateCheckState {
  idle,
  checking,
  upToDate,
  updateAvailable,
  offline,
  rateLimited,
  apiUnavailable,
}

class UpdateCheckResult {
  final UpdateCheckState state;
  final SemVer installedVersion;
  final GitHubReleaseInfo? release;
  final GitHubReleaseAsset? recommendedAsset;
  final List<String> deviceAbis;
  final DateTime checkedAt;
  final DateTime? lastSuccessfulCheckAt;
  final bool fromCache;
  final String? errorMessage;
  final DateTime? rateLimitResetAt;

  const UpdateCheckResult({
    required this.state,
    required this.installedVersion,
    this.release,
    this.recommendedAsset,
    this.deviceAbis = const [],
    required this.checkedAt,
    this.lastSuccessfulCheckAt,
    this.fromCache = false,
    this.errorMessage,
    this.rateLimitResetAt,
  });

  bool get hasUpdate => state == UpdateCheckState.updateAvailable && release != null;
}

class ApkVerificationResult {
  final bool isValid;
  final String? packageName;
  final String? versionName;
  final int? versionCode;
  final bool matchesPackage;
  final bool matchesCertificate;
  final String? apkCertSha256;
  final String? installedCertSha256;
  final String? sha256Hex;
  final bool? matchesReleaseChecksum;
  final String? errorMessage;

  const ApkVerificationResult({
    required this.isValid,
    this.packageName,
    this.versionName,
    this.versionCode,
    this.matchesPackage = false,
    this.matchesCertificate = false,
    this.apkCertSha256,
    this.installedCertSha256,
    this.sha256Hex,
    this.matchesReleaseChecksum,
    this.errorMessage,
  });
}

class ApkDownloadResult {
  final bool success;
  final String? filePath;
  final ApkVerificationResult? verification;
  final String? errorMessage;

  const ApkDownloadResult({
    required this.success,
    this.filePath,
    this.verification,
    this.errorMessage,
  });
}

class ApkInstallLaunchResult {
  final bool launched;
  final bool needsUnknownSourcesPermission;
  final String? errorMessage;

  const ApkInstallLaunchResult({
    required this.launched,
    this.needsUnknownSourcesPermission = false,
    this.errorMessage,
  });
}

/// Official GitHub release checker & verified APK updater for `margacis2/v2a`.
class GitHubUpdateService extends ChangeNotifier {
  static final GitHubUpdateService _instance = GitHubUpdateService._internal();
  factory GitHubUpdateService() => _instance;

  GitHubUpdateService._internal({
    http.Client? httpClient,
    SemVer? installedVersionOverride,
  })  : _httpClient = httpClient ?? http.Client(),
        _installedVersionOverride = installedVersionOverride;

  @visibleForTesting
  factory GitHubUpdateService.forTest({
    required http.Client httpClient,
    SemVer? installedVersionOverride,
  }) {
    return GitHubUpdateService._internal(
      httpClient: httpClient,
      installedVersionOverride: installedVersionOverride,
    );
  }

  static const MethodChannel _updaterChannel = MethodChannel('com.v2a.converter/updater');
  static const String _cacheReleaseKey = 'v2a_update_cached_release_v1';
  static const String _cacheCheckedAtKey = 'v2a_update_last_checked_at_v1';
  static const Duration _autoCheckCooldown = Duration(hours: 6);

  final http.Client _httpClient;
  final SemVer? _installedVersionOverride;

  UpdateCheckResult? _lastResult;
  UpdateCheckResult? get lastResult => _lastResult;

  bool _isChecking = false;
  bool get isChecking => _isChecking;

  bool _isDownloading = false;
  bool get isDownloading => _isDownloading;

  double _downloadProgress = 0.0;
  double get downloadProgress => _downloadProgress;

  int _downloadedBytes = 0;
  int get downloadedBytes => _downloadedBytes;

  int _downloadTotalBytes = 0;
  int get downloadTotalBytes => _downloadTotalBytes;

  String? _downloadedApkPath;
  String? get downloadedApkPath => _downloadedApkPath;

  ApkVerificationResult? _lastVerification;
  ApkVerificationResult? get lastVerification => _lastVerification;

  SemVer get installedVersion =>
      _installedVersionOverride ?? SemVer.tryParse(AppInfo.fullVersion)!;

  Future<List<String>> getDeviceAbis() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _updaterChannel.invokeMethod<List<dynamic>>('getDeviceAbis');
      return raw?.map((e) => e.toString()).toList() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// Selects the best APK asset from a release for the current device ABI list.
  static GitHubReleaseAsset? selectBestApkAsset(
    GitHubReleaseInfo release,
    List<String> deviceAbis,
  ) {
    final apks = release.apkAssets;
    if (apks.isEmpty) return null;

    for (final abi in deviceAbis) {
      final lowerAbi = abi.toLowerCase();
      for (final asset in apks) {
        if (asset.detectedAbi == lowerAbi) return asset;
      }
    }

    for (final asset in apks) {
      if (asset.detectedAbi == 'universal') return asset;
    }

    return apks.first;
  }

  Future<UpdateCheckResult> checkForUpdatesIfDue() async {
    final prefs = await SharedPreferences.getInstance();
    final lastTs = prefs.getString(_cacheCheckedAtKey);
    final lastDate = lastTs != null ? DateTime.tryParse(lastTs) : null;
    if (lastDate != null && DateTime.now().difference(lastDate) < _autoCheckCooldown) {
      final cached = await loadCachedResult();
      if (cached != null) {
        _lastResult = cached;
        notifyListeners();
        return cached;
      }
    }
    return checkForUpdates();
  }

  Future<UpdateCheckResult?> loadCachedResult() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_cacheReleaseKey);
      final tsStr = prefs.getString(_cacheCheckedAtKey);
      final ts = tsStr != null ? DateTime.tryParse(tsStr) : null;
      if (jsonStr == null) return null;

      final decoded = jsonDecode(jsonStr);
      if (decoded is! Map<String, dynamic>) return null;
      final release = GitHubReleaseInfo.tryFromJson(decoded);
      if (release == null || release.version == null) return null;

      final abis = await getDeviceAbis();
      final hasUpdate = release.version! > installedVersion;
      return UpdateCheckResult(
        state: hasUpdate ? UpdateCheckState.updateAvailable : UpdateCheckState.upToDate,
        installedVersion: installedVersion,
        release: release,
        recommendedAsset: hasUpdate ? selectBestApkAsset(release, abis) : null,
        deviceAbis: abis,
        checkedAt: ts ?? DateTime.now(),
        lastSuccessfulCheckAt: ts,
        fromCache: true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<UpdateCheckResult> checkForUpdates({bool forceRefresh = false}) async {
    if (_isChecking) {
      return _lastResult ??
          UpdateCheckResult(
            state: UpdateCheckState.checking,
            installedVersion: installedVersion,
            checkedAt: DateTime.now(),
          );
    }

    _isChecking = true;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    final previousSuccessStr = prefs.getString(_cacheCheckedAtKey);
    final previousSuccess =
        previousSuccessStr != null ? DateTime.tryParse(previousSuccessStr) : null;
    final abis = await getDeviceAbis();

    try {
      final uri = Uri.parse(AppInfo.githubLatestReleaseApiUrl);
      final response = await _httpClient
          .get(
            uri,
            headers: {
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
              'User-Agent': 'V2A-Studio/${AppInfo.version} (https://github.com/margacis2/v2a)',
            },
          )
          .timeout(const Duration(seconds: 12));

      final now = DateTime.now();

      if (response.statusCode == 403 || response.statusCode == 429) {
        final resetHeader = response.headers['x-ratelimit-reset'];
        final resetEpoch = resetHeader != null ? int.tryParse(resetHeader) : null;
        final resetAt = resetEpoch != null
            ? DateTime.fromMillisecondsSinceEpoch(resetEpoch * 1000)
            : null;
        final res = UpdateCheckResult(
          state: UpdateCheckState.rateLimited,
          installedVersion: installedVersion,
          deviceAbis: abis,
          checkedAt: now,
          lastSuccessfulCheckAt: previousSuccess,
          rateLimitResetAt: resetAt,
          errorMessage: 'GitHub API rate limit reached. Try again later or open GitHub directly.',
        );
        _lastResult = res;
        return res;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final res = UpdateCheckResult(
          state: UpdateCheckState.apiUnavailable,
          installedVersion: installedVersion,
          deviceAbis: abis,
          checkedAt: now,
          lastSuccessfulCheckAt: previousSuccess,
          errorMessage: 'GitHub API returned HTTP ${response.statusCode}.',
        );
        _lastResult = res;
        return res;
      }

      final dynamic decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        final res = UpdateCheckResult(
          state: UpdateCheckState.apiUnavailable,
          installedVersion: installedVersion,
          deviceAbis: abis,
          checkedAt: now,
          lastSuccessfulCheckAt: previousSuccess,
          errorMessage: 'Invalid response format from GitHub Releases API.',
        );
        _lastResult = res;
        return res;
      }

      final release = GitHubReleaseInfo.tryFromJson(decoded);
      if (release == null || release.version == null) {
        final res = UpdateCheckResult(
          state: UpdateCheckState.apiUnavailable,
          installedVersion: installedVersion,
          deviceAbis: abis,
          checkedAt: now,
          lastSuccessfulCheckAt: previousSuccess,
          errorMessage: 'GitHub release tag could not be validated cleanly.',
        );
        _lastResult = res;
        return res;
      }

      await prefs.setString(_cacheReleaseKey, jsonEncode(release.toJson()));
      await prefs.setString(_cacheCheckedAtKey, now.toIso8601String());

      final hasUpdate = release.version! > installedVersion;
      final res = UpdateCheckResult(
        state: hasUpdate ? UpdateCheckState.updateAvailable : UpdateCheckState.upToDate,
        installedVersion: installedVersion,
        release: release,
        recommendedAsset: hasUpdate ? selectBestApkAsset(release, abis) : null,
        deviceAbis: abis,
        checkedAt: now,
        lastSuccessfulCheckAt: now,
        fromCache: false,
      );
      _lastResult = res;
      return res;
    } on SocketException {
      final res = UpdateCheckResult(
        state: UpdateCheckState.offline,
        installedVersion: installedVersion,
        deviceAbis: abis,
        checkedAt: DateTime.now(),
        lastSuccessfulCheckAt: previousSuccess,
        errorMessage: 'No internet connection. Connect to check GitHub releases.',
      );
      _lastResult = res;
      return res;
    } on TimeoutException {
      final res = UpdateCheckResult(
        state: UpdateCheckState.offline,
        installedVersion: installedVersion,
        deviceAbis: abis,
        checkedAt: DateTime.now(),
        lastSuccessfulCheckAt: previousSuccess,
        errorMessage: 'Connection to GitHub timed out.',
      );
      _lastResult = res;
      return res;
    } on FormatException catch (e) {
      final res = UpdateCheckResult(
        state: UpdateCheckState.apiUnavailable,
        installedVersion: installedVersion,
        deviceAbis: abis,
        checkedAt: DateTime.now(),
        lastSuccessfulCheckAt: previousSuccess,
        errorMessage: 'Invalid release JSON from GitHub: ${e.message}',
      );
      _lastResult = res;
      return res;
    } catch (e) {
      final res = UpdateCheckResult(
        state: UpdateCheckState.apiUnavailable,
        installedVersion: installedVersion,
        deviceAbis: abis,
        checkedAt: DateTime.now(),
        lastSuccessfulCheckAt: previousSuccess,
        errorMessage: 'Unable to check updates: $e',
      );
      _lastResult = res;
      return res;
    } finally {
      _isChecking = false;
      notifyListeners();
    }
  }

  /// Downloads and strictly verifies a release APK asset from official GitHub URLs.
  Future<ApkDownloadResult> downloadAndVerifyApk({
    required GitHubReleaseAsset asset,
    GitHubReleaseInfo? release,
  }) async {
    if (!asset.isApk || !GitHubReleaseAsset.isTrustedHttpsUrl(asset.downloadUrl)) {
      return const ApkDownloadResult(
        success: false,
        errorMessage: 'Untrusted or non-APK download URL rejected.',
      );
    }
    if (_isDownloading) {
      return const ApkDownloadResult(
        success: false,
        errorMessage: 'Another APK download is already in progress.',
      );
    }

    _isDownloading = true;
    _downloadProgress = 0.0;
    _downloadedBytes = 0;
    _downloadTotalBytes = asset.sizeBytes;
    _lastVerification = null;
    notifyListeners();

    File? partFile;
    try {
      final cacheDir = await getTemporaryDirectory();
      final updatesDir = Directory(p.join(cacheDir.path, 'v2a_updates'));
      if (!await updatesDir.exists()) {
        await updatesDir.create(recursive: true);
      }

      final safeName = p.basename(asset.name).replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final finalPath = p.join(updatesDir.path, safeName);
      partFile = File('$finalPath.part');
      if (await partFile.exists()) await partFile.delete();

      final request = http.Request('GET', Uri.parse(asset.downloadUrl));
      request.headers['User-Agent'] = 'V2A-Studio/${AppInfo.version}';
      final streamed = await _httpClient.send(request).timeout(const Duration(seconds: 30));

      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        return ApkDownloadResult(
          success: false,
          errorMessage: 'APK download failed (HTTP ${streamed.statusCode}).',
        );
      }

      final expectedTotal = streamed.contentLength ?? asset.sizeBytes;
      _downloadTotalBytes = expectedTotal;

      final sink = partFile.openWrite();
      var received = 0;
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        _downloadedBytes = received;
        if (expectedTotal > 0) {
          _downloadProgress = (received / expectedTotal).clamp(0.0, 1.0);
        }
        notifyListeners();
      }
      await sink.flush();
      await sink.close();

      if (received < 1024) {
        await partFile.delete();
        return const ApkDownloadResult(
          success: false,
          errorMessage: 'Downloaded file is too small to be a valid APK.',
        );
      }

      final finalFile = File(finalPath);
      if (await finalFile.exists()) await finalFile.delete();
      await partFile.rename(finalPath);

      final verification = await verifyApkFile(
        apkPath: finalPath,
        asset: asset,
        release: release,
      );
      _lastVerification = verification;
      if (!verification.isValid) {
        await finalFile.delete();
        return ApkDownloadResult(
          success: false,
          verification: verification,
          errorMessage: verification.errorMessage ?? 'APK verification failed.',
        );
      }

      _downloadedApkPath = finalPath;
      return ApkDownloadResult(
        success: true,
        filePath: finalPath,
        verification: verification,
      );
    } catch (e) {
      if (partFile != null && await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      return ApkDownloadResult(
        success: false,
        errorMessage: 'Download failed: $e',
      );
    } finally {
      _isDownloading = false;
      notifyListeners();
    }
  }

  /// Validates APK binary header, optional SHA-256 checksum, package identity, and signing cert.
  Future<ApkVerificationResult> verifyApkFile({
    required String apkPath,
    GitHubReleaseAsset? asset,
    GitHubReleaseInfo? release,
  }) async {
    final file = File(apkPath);
    if (!await file.exists()) {
      return const ApkVerificationResult(
        isValid: false,
        errorMessage: 'APK file not found.',
      );
    }

    // 1. Verify ZIP/APK magic header (PK\x03\x04)
    final raf = await file.open();
    try {
      final header = await raf.read(4);
      if (header.length < 4 ||
          header[0] != 0x50 ||
          header[1] != 0x4B ||
          header[2] != 0x03 ||
          header[3] != 0x04) {
        return const ApkVerificationResult(
          isValid: false,
          errorMessage: 'File is not a valid APK archive (bad magic header).',
        );
      }
    } finally {
      await raf.close();
    }

    // 2. Compute SHA-256 digest
    final shaDigest = await sha256.bind(file.openRead()).first;
    final actualSha256 = shaDigest.toString().toLowerCase();

    bool? matchesReleaseChecksum;
    if (asset?.digest != null && asset!.digest!.toLowerCase().startsWith('sha256:')) {
      final expected = asset.digest!.substring(7).trim().toLowerCase();
      matchesReleaseChecksum = actualSha256 == expected;
      if (matchesReleaseChecksum == false) {
        return ApkVerificationResult(
          isValid: false,
          sha256Hex: actualSha256,
          matchesReleaseChecksum: false,
          errorMessage: 'SHA-256 digest mismatch against GitHub release metadata.',
        );
      }
    } else if (release != null && asset != null) {
      final checksumAsset = release.assets.cast<GitHubReleaseAsset?>().firstWhere(
            (a) =>
                a != null &&
                a.isChecksumFile &&
                GitHubReleaseAsset.isTrustedHttpsUrl(a.downloadUrl),
            orElse: () => null,
          );
      if (checksumAsset != null) {
        final expected = await _fetchExpectedSha256ForAsset(checksumAsset, asset.name);
        if (expected != null) {
          matchesReleaseChecksum = actualSha256 == expected.toLowerCase();
          if (matchesReleaseChecksum == false) {
            return ApkVerificationResult(
              isValid: false,
              sha256Hex: actualSha256,
              matchesReleaseChecksum: false,
              errorMessage: 'Downloaded APK checksum did not match release SHA256SUMS.',
            );
          }
        }
      }
    }

    // 3. On Android, validate PackageInfo & signing certificate continuity natively.
    if (Platform.isAndroid) {
      try {
        final res = await _updaterChannel.invokeMapMethod<String, dynamic>(
          'verifyApkFile',
          {'apkPath': apkPath},
        );
        if (res == null) {
          return ApkVerificationResult(
            isValid: false,
            sha256Hex: actualSha256,
            matchesReleaseChecksum: matchesReleaseChecksum,
            errorMessage: 'Android PackageManager returned no archive info.',
          );
        }
        final pkgName = res['packageName'] as String?;
        final matchesPkg = (res['matchesPackage'] as bool?) ?? false;
        final matchesCert = (res['matchesCertificate'] as bool?) ?? false;
        final valid = (res['valid'] as bool?) ?? false;
        if (!valid || !matchesPkg) {
          return ApkVerificationResult(
            isValid: false,
            packageName: pkgName,
            versionName: res['versionName'] as String?,
            versionCode: (res['versionCode'] as num?)?.toInt(),
            matchesPackage: matchesPkg,
            matchesCertificate: matchesCert,
            apkCertSha256: res['apkCertSha256'] as String?,
            installedCertSha256: res['installedCertSha256'] as String?,
            sha256Hex: actualSha256,
            matchesReleaseChecksum: matchesReleaseChecksum,
            errorMessage: (res['error'] as String?) ??
                'Package ID mismatch (expected ${AppInfo.androidApplicationId}, got $pkgName).',
          );
        }

        return ApkVerificationResult(
          isValid: matchesCert,
          packageName: pkgName,
          versionName: res['versionName'] as String?,
          versionCode: (res['versionCode'] as num?)?.toInt(),
          matchesPackage: matchesPkg,
          matchesCertificate: matchesCert,
          apkCertSha256: res['apkCertSha256'] as String?,
          installedCertSha256: res['installedCertSha256'] as String?,
          sha256Hex: actualSha256,
          matchesReleaseChecksum: matchesReleaseChecksum,
          errorMessage: matchesCert
              ? null
              : 'Signing certificate differs from the currently installed app. Android requires matching signatures for in-place updates; open GitHub release page or uninstall old build first.',
        );
      } catch (e) {
        return ApkVerificationResult(
          isValid: false,
          sha256Hex: actualSha256,
          matchesReleaseChecksum: matchesReleaseChecksum,
          errorMessage: 'Android APK verification failed: $e',
        );
      }
    }

    return ApkVerificationResult(
      isValid: true,
      sha256Hex: actualSha256,
      matchesReleaseChecksum: matchesReleaseChecksum,
    );
  }

  Future<String?> _fetchExpectedSha256ForAsset(
    GitHubReleaseAsset checksumAsset,
    String targetFilename,
  ) async {
    try {
      final resp = await _httpClient
          .get(Uri.parse(checksumAsset.downloadUrl))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final lines = LineSplitter.split(resp.body);
      for (final line in lines) {
        final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line.trim());
        if (match != null) {
          final fileInLine = p.basename(match.group(2)!.trim());
          if (fileInLine == targetFilename) {
            return match.group(1)!.toLowerCase();
          }
        }
      }
      // Single-hash .sha256 file fallback
      final single = RegExp(r'^([0-9a-fA-F]{64})\b').firstMatch(resp.body.trim());
      return single?.group(1)?.toLowerCase();
    } catch (_) {
      return null;
    }
  }

  /// Launches Android's system package installer confirmation UI. Never installs silently.
  Future<ApkInstallLaunchResult> installDownloadedApk(String apkPath) async {
    if (!Platform.isAndroid) {
      return const ApkInstallLaunchResult(
        launched: false,
        errorMessage: 'APK installation is only supported on Android.',
      );
    }

    try {
      final canInstall = await _updaterChannel.invokeMethod<bool>('canRequestPackageInstalls') ?? true;
      if (!canInstall) {
        await _updaterChannel.invokeMethod<bool>('openInstallPermissionSettings');
        return const ApkInstallLaunchResult(
          launched: false,
          needsUnknownSourcesPermission: true,
          errorMessage: 'Allow "Install unknown apps" for V2A in Android Settings, then tap Install again.',
        );
      }

      await _updaterChannel.invokeMethod<bool>('installApk', {'apkPath': apkPath});
      return const ApkInstallLaunchResult(launched: true);
    } catch (e) {
      return ApkInstallLaunchResult(
        launched: false,
        errorMessage: 'Could not open Android installer: $e',
      );
    }
  }

  Future<bool> openOfficialUrl(String url) async {
    if (!url.startsWith('https://github.com/margacis2')) {
      return false;
    }
    try {
      if (Platform.isAndroid) {
        return await _updaterChannel.invokeMethod<bool>('openExternalUrl', {'url': url}) ?? false;
      }
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', url], runInShell: true);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [url]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [url]);
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }
}
