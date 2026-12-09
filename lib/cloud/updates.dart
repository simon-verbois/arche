import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

/// Only the GitHub APK updates itself (`--dart-define=ARCHE_SELF_UPDATE=true`).
/// Builds for stores or F-Droid leave it off and rely on their own updater.
const selfUpdate = bool.fromEnvironment('ARCHE_SELF_UPDATE');

/// Turns a calendar version (`YYYY.W.ID`) into the number Android compares, the
/// same one `scripts/version.sh` puts in `versionCode`. Null for anything else.
int? versionCode(String version) {
  final match = RegExp(
    r'^(20[0-9]{2})\.([1-9]|[1-4][0-9]|5[0-3])\.([1-9][0-9]{0,3})$',
  ).firstMatch(version.trim());
  if (match == null) return null;
  return int.parse(match[1]!) * 1000000 +
      int.parse(match[2]!) * 10000 +
      int.parse(match[3]!);
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A published Arche release that can be installed.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.notes,
    required this.apkName,
    required this.apkUrl,
    required this.size,
    this.sha256,
    this.checksumsUrl,
  });
  final String version, notes, apkName;
  final Uri apkUrl;
  final int size;

  /// Hash published by GitHub for the APK, when it provides one.
  final String? sha256;

  /// `SHA256SUMS` published next to the APK, used when GitHub gives no hash.
  final Uri? checksumsUrl;

  int get code => versionCode(version)!;
}

/// Looks for a newer release on the project's public GitHub page, and downloads
/// it. Nothing about the user or their instance is sent: it is the same request
/// anyone's browser makes.
class Updater {
  Updater({Dio? dio, this.repository = 'simon-verbois/arche'})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
              headers: {
                'Accept': 'application/vnd.github+json',
                'User-Agent': 'Arche',
              },
            ),
          );
  final Dio _dio;
  final String repository;

  static final _apk = RegExp(r'^eu\.arche\.arche_[0-9]+\.apk$');

  /// The newest published release, or null when there is none to install.
  Future<AppRelease?> latest() async {
    try {
      final response = await _dio.get<Object?>(
        'https://api.github.com/repos/$repository/releases/latest',
      );
      final json = response.data;
      return json is Map<String, dynamic> ? parse(json) : null;
    } on DioException catch (error) {
      // No release yet: GitHub answers 404, which is not a failure.
      if (error.response?.statusCode == 404) return null;
      throw const UpdateException('network');
    }
  }

  /// Reads a GitHub release; null unless it is a final one with a usable APK.
  AppRelease? parse(Map<String, dynamic> json) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = json['tag_name'];
    if (tag is! String || versionCode(tag) == null) return null;
    final prefix = 'https://github.com/$repository/releases/download/$tag/';
    Map<String, dynamic>? apk;
    Uri? sums;
    final assets = json['assets'];
    if (assets is! List) return null;
    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      final name = asset['name'];
      final url = asset['browser_download_url'];
      // Only files published under this repository's own release are used.
      if (name is! String || url is! String || !url.startsWith(prefix)) {
        continue;
      }
      if (name == 'SHA256SUMS') sums = Uri.parse(url);
      if (_apk.hasMatch(name)) apk = asset;
    }
    if (apk == null) return null;
    final digest = apk['digest'];
    return AppRelease(
      version: tag,
      notes: (json['body'] as String?)?.trim() ?? '',
      apkName: apk['name'] as String,
      apkUrl: Uri.parse(apk['browser_download_url'] as String),
      size: (apk['size'] as num?)?.toInt() ?? 0,
      sha256: digest is String && digest.startsWith('sha256:')
          ? digest.substring(7).toLowerCase()
          : null,
      checksumsUrl: sums,
    );
  }

  Future<String> _expectedHash(AppRelease release) async {
    if (release.sha256 != null) return release.sha256!;
    final url = release.checksumsUrl;
    if (url != null) {
      final response = await _dio.get<String>(url.toString());
      for (final line in (response.data ?? '').split('\n')) {
        final parts = line.trim().split(RegExp(r'\s+'));
        if (parts.length == 2 &&
            parts[1].replaceFirst('*', '') == release.apkName) {
          return parts[0].toLowerCase();
        }
      }
    }
    // Without a published hash the download could not be checked.
    throw const UpdateException('verify');
  }

  Future<String> _hash(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  /// The folder shared with the system installer (see `file_paths.xml`).
  Future<Directory> folder() async =>
      Directory('${(await getTemporaryDirectory()).path}/updates')
          .create(recursive: true);

  /// Downloads the APK (or reuses a complete earlier download) and returns it
  /// once its SHA-256 matches the published one.
  Future<File> download(
    AppRelease release, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    final directory = await folder();
    // Older downloads are of no use any more.
    for (final entry in directory.listSync()) {
      if (entry is File && !entry.path.endsWith('/${release.apkName}')) {
        entry.deleteSync();
      }
    }
    try {
      final expected = await _expectedHash(release);
      final target = File('${directory.path}/${release.apkName}');
      if (target.existsSync() && await _hash(target) == expected) return target;
      final partial = File('${target.path}.part');
      await _dio.download(
        release.apkUrl.toString(),
        partial.path,
        onReceiveProgress: onProgress,
        cancelToken: cancel,
        options: Options(receiveTimeout: const Duration(minutes: 2)),
      );
      if (await _hash(partial) != expected) {
        partial.deleteSync();
        throw const UpdateException('verify');
      }
      return await partial.rename(target.path);
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) throw const UpdateException('cancelled');
      throw const UpdateException('network');
    }
  }
}
