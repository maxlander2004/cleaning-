import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db/app_database.dart';
import '../models.dart';

class DownloadException implements Exception {
  DownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _PauseSignal implements Exception {}

class _CancelSignal implements Exception {}

/// A queued download request carrying state values from [AppState].
class DownloadRequest {
  const DownloadRequest({
    required this.itemKey,
    required this.moduleId,
    required this.title,
    required this.source,
    this.directory = '',
    this.quality = 'auto',
    this.wifiOnly = false,
  });

  final String itemKey;
  final String moduleId;
  final String title;
  final StreamSource source;
  final String directory;
  final String quality;
  final bool wifiOnly;
}

/// A serial download queue.
///
/// One item at a time on purpose: parallel segment grabs against the same host
/// are the quickest way to get rate limited, and a queue makes "download all of
/// season 2" degrade gracefully when episode 7 fails.
class DownloadService {
  DownloadService({AppDatabase? database, Dio? dio})
      : _db = database ?? AppDatabase.instance,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              headers: const {'User-Agent': 'SynthetiqPlayer/0.1'},
              followRedirects: true,
            ));

  final AppDatabase _db;
  final Dio _dio;
  final Map<int, CancelToken> _tokens = {};
  final Set<int> _paused = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  bool _running = false;

  Stream<void> get changes => _changes.stream;

  Future<Directory> downloadRoot() async {
    final saved = (await _db.setting('downloadDir'))?.trim() ?? '';
    Directory root;
    if (saved.isNotEmpty) {
      root = Directory(saved);
    } else {
      final base = await getApplicationDocumentsDirectory();
      root = Directory(p.join(base.path, 'downloads'));
    }
    try {
      if (!await root.exists()) await root.create(recursive: true);
    } catch (_) {
      final base = await getApplicationDocumentsDirectory();
      root = Directory(p.join(base.path, 'downloads'));
      if (!await root.exists()) await root.create(recursive: true);
    }
    return root;
  }

  final Map<int, bool> _wifiOnlyById = {};
  final Map<int, String> _directoryById = {};
  final Map<int, String> _resumeMetadata = {};

  Future<void> enqueue(DownloadRequest request) async {
    final source = request.source;
    if (source.url.isEmpty) {
      throw DownloadException('That source has no URL to download.');
    }

    var bytesTotal = 0;
    if (!source.isHls) {
      bytesTotal = await _probeSize(source.url, source.headers);
    }

    final quality = request.quality != 'auto' && request.quality.isNotEmpty
        ? request.quality
        : source.quality;

    final id = await _db.enqueueDownload(DownloadEntry(
      key: request.itemKey,
      moduleId: request.moduleId,
      title: request.title,
      url: source.url,
      kind: source.isHls ? 'hls' : 'file',
      quality: quality,
      bytesTotal: bytesTotal,
      headers: source.headers,
      createdAt: DateTime.now(),
    ));
    if (id > 0) {
      _wifiOnlyById[id] = request.wifiOnly;
      _directoryById[id] = request.directory;
    }
    _changes.add(null);
    unawaited(_pump());
    if (id <= 0) {
      throw DownloadException('The queue rejected the item.');
    }
  }

  /// Queues every episode in order. Each is a normal row, so one failure does
  /// not cancel the rest.
  Future<void> enqueueAll({
    required String moduleId,
    required String seriesTitle,
    required List<({String key, String title, StreamSource source})> episodes,
  }) async {
    for (final episode in episodes) {
      await enqueue(
        DownloadRequest(
          itemKey: episode.key,
          moduleId: moduleId,
          title: '$seriesTitle - ${episode.title}',
          source: episode.source,
        ),
      );
    }
  }

  void cancel(int id) {
    _tokens[id]?.cancel('canceled by user');
  }

  /// Pauses an in-flight or queued download. The partial file is kept so the
  /// download can be resumed later, even days afterwards.
  Future<void> pause(int id) async {
    if (id < 0) return;
    _paused.add(id);
    final token = _tokens[id];
    if (token != null) {
      token.cancel('paused by user');
      return;
    }
    final entries = await _db.downloads();
    for (final entry in entries) {
      if (entry.id == id) {
        await _db.updateDownload(entry.copyWith(status: 'paused'));
        _changes.add(null);
        break;
      }
    }
  }

  /// Resumes a paused or failed download from the partial file on disk.
  Future<void> resume(int id) async {
    if (id < 0) return;
    _paused.remove(id);
    final entries = await _db.downloads();
    for (final entry in entries) {
      if (entry.id == id) {
        await _db.updateDownload(entry.copyWith(status: 'queued', error: ''));
        _changes.add(null);
        unawaited(_pump());
        break;
      }
    }
  }

  Future<void> deleteDownload(DownloadEntry entry) async {
    final id = entry.id;
    if (id != null) {
      cancel(id);
      await _db.deleteDownload(id);
    }
    final path = entry.localPath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
    _changes.add(null);
  }

  /// Removes files no queue row points at, which is what actually reclaims
  /// space after a database reset or a failed unzip.
  Future<int> pruneOrphans() async {
    final root = await downloadRoot();
    final known = {
      for (final entry in await _db.downloads())
        if (entry.localPath != null) entry.localPath!,
    };
    var removed = 0;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! File) continue;
      if (known.contains(entity.path)) continue;
      await entity.delete();
      removed++;
    }
    return removed;
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final next = await _db.nextQueued();
        if (next == null) break;
        final id = next.id;
        if (id != null && (_wifiOnlyById[id] ?? false)) {
          if (!await _isWifi()) {
            await _waitUntilWifi();
            continue;
          }
        }
        await _run(next);
      }
    } finally {
      _running = false;
      _changes.add(null);
    }
  }

  Future<bool> _isWifi() async {
    final result = await Connectivity().checkConnectivity();
    return result.contains(ConnectivityResult.wifi);
  }

  Future<void> _waitUntilWifi() async {
    final completer = Completer<void>();
    final subscription = Connectivity().onConnectivityChanged.listen((result) {
      if (result.contains(ConnectivityResult.wifi) && !completer.isCompleted) {
        completer.complete();
      }
    });
    await completer.future;
    await subscription.cancel();
  }

  Future<void> _run(DownloadEntry entry) async {
    final id = entry.id;
    if (id == null) return;
    final token = CancelToken();
    _tokens[id] = token;
    var current = entry.copyWith(status: 'running', error: '');
    await _db.updateDownload(current);
    _changes.add(null);

    try {
      final baseRoot = await downloadRoot();
      final overrideDir = (_directoryById[id] ?? '').trim();
      Directory root;
      try {
        root = overrideDir.isNotEmpty ? Directory(overrideDir) : baseRoot;
        if (!await root.exists()) await root.create(recursive: true);
      } catch (_) {
        root = baseRoot;
        if (!await root.exists()) await root.create(recursive: true);
      }
      final jobHash = sha256
          .convert(utf8.encode('${entry.key}|${entry.url}'))
          .toString()
          .substring(0, 16);
      final jobDir = Directory(p.join(root.path, jobHash));
      if (!await jobDir.exists()) await jobDir.create(recursive: true);
      final target = File(p.join(jobDir.path, '$jobHash.part'));

      if (await target.exists()) {
        current = current.copyWith(bytesDone: await target.length());
        await _db.updateDownload(current);
        _changes.add(null);
      }

      Future<void> progress(int done, int total) async {
        if (total == current.bytesTotal &&
            (done - current.bytesDone).abs() < 512 * 1024) {
          return;
        }
        current = current.copyWith(bytesDone: done, bytesTotal: total);
        await _db.updateDownload(current);
        _changes.add(null);
      }

      // Retry with backoff so a transient failure does not kill the item.
      // Paused or canceled downloads are not retried.
      var attempt = 0;
      const maxAttempts = 6;
      String? resultPath;
      while (true) {
        try {
          if (entry.kind == 'hls') {
            resultPath = await _downloadHls(entry, jobDir, token, progress);
          } else {
            await _downloadFile(entry, target, token, progress);
            resultPath = target.path;
          }
          break;
        } on Object catch (error) {
          if (token.isCancelled) {
            if (_paused.contains(id)) throw _PauseSignal();
            throw _CancelSignal();
          }
          attempt++;
          if (attempt >= maxAttempts) rethrow;
          await Future<void>.delayed(
            Duration(seconds: 2 * attempt > 30 ? 30 : 2 * attempt),
          );
        }
      }

      current = current.copyWith(
        status: 'done',
        localPath: resultPath ?? target.path,
        bytesDone: await (File(resultPath ?? target.path)).length(),
      );
      await _db.updateDownload(current);
    } on _PauseSignal {
      current = current.copyWith(status: 'paused', error: '');
      await _db.updateDownload(current);
    } on _CancelSignal {
      current = current.copyWith(status: 'canceled', error: 'canceled');
      await _db.updateDownload(current);
    } on Object catch (error) {
      current = current.copyWith(
        status: 'failed',
        error: _short(error),
      );
      await _db.updateDownload(current);
    } finally {
      _tokens.remove(id);
      _paused.remove(id);
      _changes.add(null);
    }
  }

  /// Progressive file with Range resume: a partial file continues where it
  /// stopped when the server answers 206, and restarts when it does not.
  Future<void> _downloadFile(
    DownloadEntry entry,
    File target,
    CancelToken token,
    Future<void> Function(int done, int total) progress,
  ) async {
    final id = entry.id;
    var existing = await target.exists() ? await target.length() : 0;
    final storedMeta = id == null ? null : _resumeMetadata[id];
    final requestHeaders = <String, String>{
      ...entry.headers,
      if (existing > 0) 'Range': 'bytes=$existing-',
      if (existing > 0 && storedMeta != null) 'If-Range': storedMeta,
    };
    final response = await _dio.get<ResponseBody>(
      entry.url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        headers: requestHeaders,
        validateStatus: (status) =>
            status != null &&
            (status == 200 || status == 201 || status == 206 || status == 416),
      ),
    );

    final body = response.data;
    if (response.statusCode == 416) {
      // Range not satisfiable: verify size and complete or fail.
      final contentRange = response.headers.value('content-range');
      int? total;
      if (contentRange != null && contentRange.contains('/')) {
        total = int.tryParse(contentRange.split('/').last.trim());
      }
      if (total != null && total > 0 && existing >= total) {
        return;
      }
      throw DownloadException('Download range not satisfiable (416).');
    }
    if (body == null) throw DownloadException('Empty response body.');

    final newMeta = response.headers.value('etag') ??
        response.headers.value('last-modified');
    if (id != null && newMeta != null) {
      // Reject resume if the resource changed.
      if (storedMeta != null && storedMeta != newMeta && existing > 0) {
        existing = 0;
      }
      _resumeMetadata[id] = newMeta;
    }

    final append = existing > 0 && response.statusCode == 206;
    if (!append) existing = 0;
    var length = int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        ) ??
        0;
    final contentRange = response.headers.value('content-range');
    int? rangeTotal;
    if (contentRange != null && contentRange.contains('/')) {
      rangeTotal = int.tryParse(contentRange.split('/').last.trim());
    }
    final total = rangeTotal != null && rangeTotal > 0
        ? rangeTotal
        : existing + length;

    final sink = target.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    var done = existing;
    try {
      await for (final chunk in body.stream) {
        sink.add(chunk);
        done += chunk.length;
        await progress(done, total);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
  }

  /// HLS: pick the highest-bandwidth variant, then concatenate its segments.
  /// Encrypted playlists are refused, because a file nobody can decrypt is not
  /// a download.
  Future<String> _downloadHls(
    DownloadEntry entry,
    Directory jobDir,
    CancelToken token,
    Future<void> Function(int done, int total) progress,
  ) async {
    final headers = {...entry.headers};
    final fetchedMaster = await _fetchText(entry.url, headers, token);
    var playlistUrl = fetchedMaster.url;
    var text = fetchedMaster.text;

    if (text.contains('#EXT-X-STREAM-INF')) {
      final variant = _pickVariant(text, entry.quality);
      if (variant != null) {
        playlistUrl = _resolve(playlistUrl, variant);
        final fetchedVariant = await _fetchText(playlistUrl, headers, token);
        playlistUrl = fetchedVariant.url;
        text = fetchedVariant.text;
      }
    }

    if (text.contains('#EXT-X-KEY') && !text.contains('METHOD=NONE')) {
      throw DownloadException(
        'This stream is encrypted (EXT-X-KEY). Saving it would produce a file '
        'that cannot play, so the download was stopped.',
      );
    }

    final segments = <String>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      segments.add(_resolve(playlistUrl, trimmed));
    }
    if (segments.isEmpty) {
      throw DownloadException('The playlist listed no segments.');
    }

    // Write segments and rewrite playlist with relative paths.
    final rewritten = StringBuffer();
    var segmentIndex = 0;
    final segmentFiles = <String>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        rewritten.writeln();
        continue;
      }
      if (trimmed.startsWith('#')) {
        rewritten.writeln(trimmed);
        continue;
      }
      final fileName = 'segment_$segmentIndex.ts';
      segmentFiles.add(fileName);
      final file = File(p.join(jobDir.path, fileName));
      final response = await _dio.get<ResponseBody>(
        _resolve(playlistUrl, trimmed),
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          headers: {...headers, 'Referer': playlistUrl},
        ),
      );
      final body = response.data;
      if (body != null) {
        final sink = file.openWrite();
        await for (final chunk in body.stream) {
          sink.add(chunk);
        }
        await sink.flush();
        await sink.close();
      }
      rewritten.writeln(fileName);
      segmentIndex++;
      await progress(segmentIndex, segments.length);
    }

    final indexFile = File(p.join(jobDir.path, 'index.m3u8'));
    await indexFile.writeAsString(rewritten.toString(), flush: true);
    return indexFile.path;
  }

  Future<({String text, String url})> _fetchText(
    String url,
    Map<String, String> headers,
    CancelToken token,
  ) async {
    final response = await _dio.get<String>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.plain,
        headers: {...headers, 'Referer': url},
      ),
    );
    final finalUrl = response.realUri?.toString() ?? url;
    return (text: response.data ?? '', url: finalUrl);
  }

  /// Pick the variant closest to the requested quality. Supports best/auto.
  String? _pickVariant(String master, String quality) {
    final lines = master.split('\n');
    final variants = <({int bandwidth, int height, String uri})>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
      final bandwidth = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;
      final height = int.tryParse(resMatch?.group(2) ?? '') ?? 0;
      for (var j = i + 1; j < lines.length; j++) {
        final candidate = lines[j].trim();
        if (candidate.isEmpty || candidate.startsWith('#')) continue;
        variants.add((bandwidth: bandwidth, height: height, uri: candidate));
        break;
      }
    }
    if (variants.isEmpty) return null;
    final q = quality.toLowerCase();
    if (q == 'best' || q == 'auto' || q.isEmpty) {
      variants.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
      return variants.first.uri;
    }
    final target = int.tryParse(q.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (target <= 0) {
      variants.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
      return variants.first.uri;
    }
    variants.sort((a, b) {
      final da = (a.height == 0 ? a.bandwidth : (a.height - target).abs());
      final db = (b.height == 0 ? b.bandwidth : (b.height - target).abs());
      if (da != db) return da.compareTo(db);
      return b.bandwidth.compareTo(a.bandwidth);
    });
    return variants.first.uri;
  }

  String _resolve(String base, String reference) {
    if (reference.startsWith('http://') || reference.startsWith('https://')) {
      return reference;
    }
    return Uri.parse(base).resolve(reference).toString();
  }

  Future<int> _probeSize(String url, Map<String, String> headers) async {
    // 1. HEAD request.
    try {
      final response = await _dio.head(
        url,
        options: Options(
          headers: headers,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final direct = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (direct != null && direct > 0) return direct;
    } on Object {
      // Fall through to the Range probe.
    }

    // 2. Range GET: many hosts answer 206 with Content-Range: bytes 0-0/TOTAL.
    try {
      final response = await _dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          headers: {...headers, 'Range': 'bytes=0-0'},
          validateStatus: (status) =>
              status != null && (status == 200 || status == 201 || status == 206),
        ),
      );
      final contentRange = response.headers.value('content-range');
      if (contentRange != null && contentRange.contains('/')) {
        final total = int.tryParse(contentRange.split('/').last.trim());
        if (total != null && total > 0) {
          await response.data?.stream.drain();
          return total;
        }
      }
      final length = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (length != null && length > 0 && response.statusCode == 200) {
        await response.data?.stream.drain();
        return length;
      }
      await response.data?.stream.drain();
    } on Object {
      // Give up; total stays unknown.
    }
    return 0;
  }

  String _fileNameFor(DownloadEntry entry) {
    final base = entry.title
        .replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_')
        .replaceAll(' ', '_')
        .trim();
    final stem = base.isEmpty ? 'download' : base;
    final extension = entry.kind == 'hls' ? 'ts' : 'mp4';
    return '${entry.id ?? DateTime.now().millisecondsSinceEpoch}'
        '_$stem.$extension';
  }

  String _short(Object error) {
    final text = error.toString();
    return text.length <= 180 ? text : '${text.substring(0, 180)}...';
  }

  Future<void> dispose() async {
    for (final token in _tokens.values) {
      token.cancel('service disposed');
    }
    await _changes.close();
  }
}
