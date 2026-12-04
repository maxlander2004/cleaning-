import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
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

  Future<void> enqueue({
    required String itemKey,
    required String moduleId,
    required String title,
    required StreamSource source,
  }) async {
    if (source.url.isEmpty) {
      throw DownloadException('That source has no URL to download.');
    }

    // Best-effort size lookup so the queue can show the real total (in MB)
    // before the first byte is downloaded. Some hosts reject HEAD or omit
    // Content-Length, so fall back to a one-byte Range GET and parse the
    // Content-Range total. HLS totals stay unknown (0).
    var bytesTotal = 0;
    if (!source.isHls) {
      bytesTotal = await _probeSize(source.url, source.headers);
    }

    final id = await _db.enqueueDownload(DownloadEntry(
      key: itemKey,
      moduleId: moduleId,
      title: title,
      url: source.url,
      kind: source.isHls ? 'hls' : 'file',
      quality: source.quality,
      bytesTotal: bytesTotal,
      headers: source.headers,
      createdAt: DateTime.now(),
    ));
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
        itemKey: episode.key,
        moduleId: moduleId,
        title: '$seriesTitle - ${episode.title}',
        source: episode.source,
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
        await _run(next);
      }
    } finally {
      _running = false;
      _changes.add(null);
    }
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
      final root = await downloadRoot();
      final target = File(p.join(root.path, _fileNameFor(entry)));

      // Resume from a partial file instead of discarding it. This is what makes
      // a download survive a dropped connection or a restart days later.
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
      while (true) {
        try {
          if (entry.kind == 'hls') {
            await _downloadHls(entry, target, token, progress);
          } else {
            await _downloadFile(entry, target, token, progress);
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
        localPath: target.path,
        bytesDone: await target.length(),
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
    var existing = await target.exists() ? await target.length() : 0;
    final response = await _dio.get<ResponseBody>(
      entry.url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          ...entry.headers,
          if (existing > 0) 'Range': 'bytes=$existing-',
        },
        validateStatus: (status) =>
            status != null && (status == 200 || status == 201 || status == 206),
      ),
    );

    final body = response.data;
    if (body == null) throw DownloadException('Empty response body.');

    final append = existing > 0 && response.statusCode == 206;
    if (!append) existing = 0;
    var length = int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        ) ??
        0;
    // Some hosts omit Content-Length on 206 but provide Content-Range.
    final contentRange = response.headers.value('content-range');
    int? rangeTotal;
    if (contentRange != null && contentRange.contains('/')) {
      rangeTotal = int.tryParse(contentRange.split('/').last.trim());
    }
    final total = rangeTotal != null && rangeTotal > 0
        ? (append ? rangeTotal : rangeTotal)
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
  Future<void> _downloadHls(
    DownloadEntry entry,
    File target,
    CancelToken token,
    Future<void> Function(int done, int total) progress,
  ) async {
    final headers = {...entry.headers};
    var playlistUrl = entry.url;
    var text = await _plain(entry.url, headers, token);

    if (text.contains('#EXT-X-STREAM-INF')) {
      final variant = _pickVariant(text);
      if (variant != null) {
        playlistUrl = _resolve(entry.url, variant);
        text = await _plain(playlistUrl, headers, token);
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

    final sink = target.openWrite();
    var done = 0;
    try {
      for (var i = 0; i < segments.length; i++) {
        final response = await _dio.get<ResponseBody>(
          segments[i],
          cancelToken: token,
          options: Options(
            responseType: ResponseType.stream,
            headers: {...headers, 'Referer': playlistUrl},
          ),
        );
        final body = response.data;
        if (body == null) continue;
        await for (final chunk in body.stream) {
          sink.add(chunk);
          done += chunk.length;
        }
        await progress(done, i + 1);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
  }

  Future<String> _plain(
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
    return response.data ?? '';
  }

  /// Highest BANDWIDTH wins; ties go to the first listed.
  String? _pickVariant(String master) {
    final lines = master.split('\n');
    String? best;
    var bestBandwidth = -1;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final match = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final bandwidth = int.tryParse(match?.group(1) ?? '') ?? 0;
      for (var j = i + 1; j < lines.length; j++) {
        final candidate = lines[j].trim();
        if (candidate.isEmpty || candidate.startsWith('#')) continue;
        if (bandwidth > bestBandwidth) {
          bestBandwidth = bandwidth;
          best = candidate;
        }
        break;
      }
    }
    return best;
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
