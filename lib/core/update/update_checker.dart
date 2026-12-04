import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A newer build, as published by `check.json`.
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.build,
    required this.apkUrl,
    this.sha256,
    this.changelog = const [],
  });

  final String version;
  final int build;
  final String apkUrl;
  final String? sha256;
  final List<String> changelog;
}

/// The Tuneify-shaped update check:
///
/// ```json
/// { "version": "0.2.0", "build": 2, "apkUrl": "https://...",
///   "sha256": "...", "changelog": ["what changed"] }
/// ```
///
/// Nothing here installs anything. It returns what is available and the screen
/// asks the user, because an app that can silently replace itself is a
/// supply-chain hole.
class UpdateChecker {
  UpdateChecker({required this.checkUrl, Dio? dio})
      : _dio = dio ?? Dio();

  final String checkUrl;
  final Dio _dio;

  static const String defaultCheckUrl =
      'https://raw.githubusercontent.com/maxlander2004/cleaning-/main/check.json';

  /// Returns null when this build is already the newest.
  Future<UpdateInfo?> check() async {
    if (checkUrl.trim().isEmpty) return null;
    final response = await _dio.get<String>(
      checkUrl,
      options: Options(responseType: ResponseType.plain),
    );
    final text = response.data;
    if (text == null || text.trim().isEmpty) return null;

    final decoded = jsonDecode(text);
    if (decoded is! Map) return null;

    final build = (decoded['build'] as num?)?.toInt() ?? 0;
    final version = decoded['version']?.toString() ?? '';
    final apkUrl = decoded['apkUrl']?.toString() ?? '';
    if (apkUrl.isEmpty) return null;

    final info = await PackageInfo.fromPlatform();
    final localBuild = int.tryParse(info.buildNumber) ?? 0;
    if (build <= localBuild) return null;

    final changelog = decoded['changelog'];
    return UpdateInfo(
      version: version,
      build: build,
      apkUrl: apkUrl,
      sha256: decoded['sha256']?.toString(),
      changelog: changelog is List
          ? changelog.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
    );
  }

  /// Downloads the APK to a cache file and verifies it when a checksum was
  /// published. Returns the file for the system installer.
  Future<File> download(
    UpdateInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final target = File(p.join(dir.path, 'synthetiq-${info.build}.apk'));

    await _dio.download(
      info.apkUrl,
      target.path,
      onReceiveProgress: (received, total) {
        if (total > 0) onProgress?.call((received / total).clamp(0.0, 1.0));
      },
    );

    final expected = info.sha256;
    if (expected != null && expected.isNotEmpty) {
      final digest = sha256.convert(await target.readAsBytes()).toString();
      if (digest != expected.toLowerCase()) {
        await target.delete();
        throw StateError(
          'The downloaded update did not match its published checksum and was '
          'deleted.',
        );
      }
    }
    return target;
  }
}
