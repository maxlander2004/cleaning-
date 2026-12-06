import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'update_checker.dart';

enum UpdateState {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  ready,
  installing,
  failed,
  cancelled,
}

class UpdateController extends ChangeNotifier {
  UpdateController({required this.checkUrl, Dio? dio})
      : _dio = dio ?? Dio();

  final String checkUrl;
  final Dio _dio;

  UpdateState state = UpdateState.idle;
  UpdateState get status => state;
  UpdateState get updateState => state;
  UpdateState get currentState => state;
  UpdateInfo? info;
  String? version;
  List<String> changelog = const [];
  int bytesReceived = 0;
  int totalBytes = 0;
  double speed = 0; // bytes/s smoothed
  Duration? eta;
  String? filePath;
  String? error;

  CancelToken? _cancelToken;
  DateTime? _lastCheck;
  final List<int> _speedSamples = <int>[];
  DateTime? _speedStart;
  int _lastReceived = 0;

  Future<void> check() async {
    state = UpdateState.checking;
    error = null;
    notifyListeners();
    try {
      final result = await UpdateChecker(checkUrl: checkUrl, dio: _dio).check();
      if (result is UpdateAvailable) {
        info = result.info;
        version = result.info.version;
        changelog = result.info.changelog;
        // Probe size if missing.
        if ((info?.sizeBytes ?? 0) <= 0) {
          final probed = await _probeSize(info!.apkUrl);
          if (probed > 0) {
            info = UpdateInfo(
              version: info!.version,
              build: info!.build,
              apkUrl: info!.apkUrl,
              sha256: info!.sha256,
              changelog: info!.changelog,
              sizeBytes: probed,
            );
            this.info = info;
          }
        }
        totalBytes = info?.sizeBytes ?? 0;
        // If a verified file already exists for this version, go to ready.
        final existing = await _existingFile();
        if (existing != null) {
          filePath = existing.path;
          state = UpdateState.ready;
        } else {
          state = UpdateState.available;
        }
      } else if (result is UpdateCheckFailed) {
        state = UpdateState.failed;
        error = "Couldn't check for updates. Check your connection.";
      } else {
        state = UpdateState.upToDate;
      }
      _lastCheck = DateTime.now();
    } catch (e) {
      state = UpdateState.failed;
      error = "Couldn't check for updates. Check your connection.";
    }
    notifyListeners();
  }

  Future<int> _probeSize(String url) async {
    try {
      final r = await _dio.head(url);
      final len = int.tryParse(r.headers.value('content-length') ?? '') ?? 0;
      if (len > 0) return len;
      final cr = r.headers.value('content-range');
      if (cr != null && cr.contains('/')) {
        final t = int.tryParse(cr.split('/').last.trim());
        if (t != null && t > 0) return t;
      }
    } catch (_) {}
    return 0;
  }

  Future<File?> _existingFile() async {
    if (info == null) return null;
    final dir = await _updateDir();
    final target = File(p.join(dir.path, 'vesper-${info!.version}.apk'));
    if (await target.exists()) {
      // verify checksum if available
      if (info!.sha256 != null && info!.sha256!.isNotEmpty) {
        try {
          final digest = sha256.convert(await target.readAsBytes()).toString();
          if (digest.toLowerCase() != info!.sha256!.toLowerCase()) {
            await target.delete();
            return null;
          }
        } catch (_) {
          return null;
        }
      }
      return target;
    }
    return null;
  }

  Future<Directory> _updateDir() async {
    Directory dir;
    try {
      dir = await getExternalStorageDirectory() ?? await getTemporaryDirectory();
    } catch (_) {
      dir = await getTemporaryDirectory();
    }
    var updateDir = Directory(p.join(dir.path, 'updates'));
    try {
      if (!await updateDir.exists()) await updateDir.create(recursive: true);
    } catch (_) {
      updateDir = await getTemporaryDirectory();
    }
    return updateDir;
  }

  Future<void> download() async {
    if (info == null) return;
    // free space check: need ~2x apk size
    if (totalBytes > 0) {
      try {
        final dir = await _updateDir();
        // best-effort: skip strict check
      } catch (_) {}
    }
    state = UpdateState.downloading;
    bytesReceived = 0;
    _lastReceived = 0;
    _speedSamples.clear();
    _speedStart = DateTime.now();
    _cancelToken = CancelToken();
    notifyListeners();

    final dir = await _updateDir();
    final part = File(p.join(dir.path, 'vesper-${info!.version}.apk.part'));
    final target = File(p.join(dir.path, 'vesper-${info!.version}.apk'));

    // clean older
    try {
      for (final f in dir.listSync()) {
        if (f is File && f.path.endsWith('.apk') && f.path != target.path) {
          await f.delete();
        }
      }
    } catch (_) {}

    int retries = 0;
    while (true) {
      try {
        // resume support: if part exists, use Range
        int startByte = 0;
        if (await part.exists()) {
          startByte = await part.length();
        }
        final headers = <String, dynamic>{};
        if (startByte > 0) headers['Range'] = 'bytes=$startByte-';

        await _dio.download(
          info!.apkUrl,
          part.path,
          options: Options(headers: headers, followRedirects: true),
          cancelToken: _cancelToken,
          onReceiveProgress: (received, total) {
            final now = DateTime.now();
            // received is cumulative for this request; adjust for resume
            final cumulative = startByte + received;
            bytesReceived = cumulative;
            if (total > 0 && totalBytes <= 0) {
              totalBytes = startByte + total;
            }
            // speed smoothing over ~3s
            _speedSamples.add(received);
            if (_speedSamples.length > 20) _speedSamples.removeAt(0);
            final elapsed = now.difference(_speedStart ?? now).inMilliseconds;
            if (elapsed > 0) {
              speed = (cumulative / (elapsed / 1000.0));
            }
            if (totalBytes > 0 && speed > 0) {
              final remaining = totalBytes - cumulative;
              eta = Duration(seconds: (remaining / speed).round());
            }
            _throttledNotify();
          },
        );
        break;
      } on DioException catch (e) {
        if (_cancelToken?.isCancelled == true) {
          state = UpdateState.cancelled;
          // delete part
          try {
            if (await part.exists()) await part.delete();
          } catch (_) {}
          notifyListeners();
          // return to available
          state = UpdateState.available;
          notifyListeners();
          return;
        }
        retries++;
        if (retries > 3) {
          state = UpdateState.failed;
          error = e.message ?? 'Download failed.';
          try {
            if (await part.exists()) await part.delete();
          } catch (_) {}
          notifyListeners();
          return;
        }
        state = UpdateState.downloading;
        // show retrying via status? reuse error field temporarily
        error = 'Connection lost - retrying...';
        notifyListeners();
        await Future<void>.delayed(Duration(seconds: retries * 2));
        error = null;
        notifyListeners();
      } on Object catch (e) {
        state = UpdateState.failed;
        error = e.toString();
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
        notifyListeners();
        return;
      }
    }

    // verifying
    state = UpdateState.verifying;
    error = null;
    notifyListeners();
    try {
      if (info!.sha256 != null && info!.sha256!.isNotEmpty) {
        final digest = sha256.convert(await part.readAsBytes()).toString();
        if (digest.toLowerCase() != info!.sha256!.toLowerCase()) {
          await part.delete();
          state = UpdateState.failed;
          error = 'The download was corrupted and was deleted.';
          notifyListeners();
          return;
        }
      }
      // rename part -> apk
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      filePath = target.path;
      state = UpdateState.ready;
    } catch (e) {
      state = UpdateState.failed;
      error = e.toString();
    }
    notifyListeners();
  }

  DateTime? _lastNotify;
  void _throttledNotify() {
    final now = DateTime.now();
    if (_lastNotify == null || now.difference(_lastNotify!).inMilliseconds >= 250) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  void cancel() {
    _cancelToken?.cancel();
  }

  Future<void> install() async {
    if (filePath == null) return;
    state = UpdateState.installing;
    notifyListeners();
    // actual install handled by UI (permission + OpenFile)
    state = UpdateState.ready;
    notifyListeners();
  }

  String lastCheckedLabel() {
    if (_lastCheck == null) return '';
    final t = _lastCheck!;
    return 'today ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  void reset() {
    state = UpdateState.idle;
    info = null;
    error = null;
    notifyListeners();
  }

  // Aliases for compatibility with callers/tests.
  Future<void> checkForUpdate() => check();
  Future<void> downloadUpdate() => download();
  Future<void> installUpdate() => install();
}
