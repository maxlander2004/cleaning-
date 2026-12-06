import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import '../core/module/module_runtime.dart';
import '../core/downloads/size_probe.dart';
import 'downloads_screen.dart';
import 'player_screen.dart';
import '../core/format.dart';
import 'widgets.dart';

class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.module, required this.item});

  final InstalledModule module;
  final MediaItem item;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  MediaDetail? _detail;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _selectionMode = false;
  final Set<int> _selectedEpisodes = <int>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    try {
      final runtime = await state.runtimeFor(widget.module);
      final detail = await runtime.detail(widget.item);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } on ModuleRuntimeException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _play(Episode? episode) async {
    final state = context.read<AppState>();
    setState(() => _busy = true);
    try {
      final runtime = await state.runtimeFor(widget.module);
      final rawSources = await runtime.sources(widget.item, episode: episode);
      final sources = List<StreamSource>.from(rawSources)
        ..sort((a, b) {
          final aFailed = state.failedPlaybackHosts.contains(Uri.tryParse(a.url)?.host);
          final bFailed = state.failedPlaybackHosts.contains(Uri.tryParse(b.url)?.host);
          if (aFailed != bFailed) return aFailed ? 1 : -1;
          return 0;
        });
      if (!mounted) return;
      setState(() => _busy = false);
      if (sources.isEmpty) {
        showSnack(context, 'The module returned no playable sources.');
        return;
      }
      final chosen = await _pickSource(sources);
      if (chosen == null || !mounted) return;
      final epIndex = episode == null
          ? 0
          : (_detail?.episodes.indexOf(episode) ?? 0);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerScreen(
            module: widget.module,
            item: widget.item,
            episode: episode,
            source: chosen,
            sources: sources,
            sourceIndex: sources.indexOf(chosen),
            episodes: _detail?.episodes,
            episodeIndex: epIndex,
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showSnack(context, error.toString());
    }
  }

  Future<ProbeResult> _probeSource(StreamSource source) async {
    final label = [source.quality, source.serverName]
        .where((s) => s != null && s.toString().trim().isNotEmpty)
        .join(' ');
    return probeSize(
      url: source.url,
      headers: source.headers,
      isHls: source.isHls,
      label: label,
      quality: source.quality,
    );
  }

  String _megabytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(2)} GB'
        : '${mb.toStringAsFixed(0)} MB';
  }

  Future<StreamSource?> _pickSource(List<StreamSource> sources, {int maxBytes = 0}) {
    // For HLS master playlists, expose common quality variants so the user
    // can pick a lower (smaller) stream instead of always taking the top one.
    final expanded = <StreamSource>[];
    for (final source in sources) {
      expanded.add(source);
      if (source.isHls) {
        for (final q in const ['360', '480', '720']) {
          if (source.quality.toLowerCase().contains(q)) continue;
          expanded.add(
            StreamSource(
              url: source.url,
              type: source.type,
              quality: q,
              headers: source.headers,
              subtitles: source.subtitles,
              streamType: source.streamType,
              contentType: source.contentType,
              serverName: source.serverName,
              language: source.language,
              requiresHeaders: source.requiresHeaders,
            ),
          );
        }
      }
    }
    return showModalBottomSheet<StreamSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView.builder(
        shrinkWrap: true,
        itemCount: expanded.length,
        itemBuilder: (context, index) {
          final source = expanded[index];
          return FutureBuilder<ProbeResult>(
            future: _probeSource(source),
            builder: (context, snapshot) {
              final probe = snapshot.data;
              final total = probe?.total ?? 0;
              final sizeText = total <= 0
                  ? (source.isHls ? 'HLS stream' : 'Unknown size')
                  : '${probe!.isEstimate ? '~' : ''}${formatBytes(total)}';
              return ListTile(
                leading: Icon(
                  source.isHls ? Icons.hd_outlined : Icons.movie_outlined,
                ),
                title: Text(
                  '${source.quality.isEmpty ? 'auto' : source.quality}  ·  $sizeText',
                ),
                subtitle: Text(
                  source.isHls ? 'HLS stream' : 'Direct file',
                ),
                onTap: () => Navigator.of(context).pop(source),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _downloadEpisode(Episode episode) async {
    final state = context.read<AppState>();
    final key = '${widget.module.moduleId}:${widget.item.id}:${episode.id}';
    DownloadEntry? existing;
    for (final e in state.downloadList) {
      if (e.key == key) {
        existing = e;
        break;
      }
    }
    if (existing != null && (existing.status == 'queued' || existing.status == 'running' || existing.status == 'paused' || existing.status == 'done')) {
      if (!mounted) return;
      final msg = existing.status == 'done' ? 'Already downloaded' : 'Already in your downloads';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          action: SnackBarAction(
            label: 'View',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()),
              );
            },
          ),
        ),
      );
      return;
    }
    if (!await state.ensureDownloadLocation(context) || !mounted) return;
    setState(() => _busy = true);
    try {
      final runtime = await state.runtimeFor(widget.module);
      final sources = await runtime.sources(widget.item, episode: episode);
      if (!mounted) return;
      setState(() => _busy = false);
      if (sources.isEmpty) {
        showSnack(context, 'No downloadable source for this episode.');
        return;
      }
      final chosen = await _pickSource(sources);
      if (chosen == null || !mounted) return;
      await state.queueDownload(
        moduleId: widget.module.moduleId,
        itemId: '${widget.item.id}:${episode.id}',
        title: '${_detail?.title ?? widget.item.title} - ${episode.title}',
        source: chosen,
        poster: _detail?.backdrop ?? widget.item.poster,
        payload: jsonEncode(widget.item.toJson()),
      );
      if (!mounted) return;
      showSnack(context, 'Queued ${episode.title}.');
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showSnack(context, error.toString());
    }
  }

  Future<StreamSource?> _bestDownloadSource(
    List<StreamSource> sources,
  ) async {
    if (sources.isEmpty) return null;
    final probed = await Future.wait(
      sources.map((source) async {
        final probe = await _probeSource(source);
        return (source: source, total: probe.total);
      }),
    );
    final pool = probed;
    final target = context.read<AppState>().defaultQuality.toLowerCase();
    for (final entry in pool) {
      if (entry.source.quality.toLowerCase() == target) return entry.source;
    }
    for (final q in const ['480', '720', '360']) {
      for (final entry in pool) {
        if (entry.source.quality.toLowerCase().contains(q)) return entry.source;
      }
    }
    // Otherwise pick the smallest known source.
    StreamSource? best;
    int bestSize = -1;
    for (final entry in pool) {
      if (entry.total > 0 && (bestSize < 0 || entry.total < bestSize)) {
        bestSize = entry.total;
        best = entry.source;
      }
    }
    return best ?? pool.first.source;
  }

  Future<void> _downloadAll() => _downloadBulk(
        List<int>.generate(_detail?.episodes.length ?? 0, (i) => i),
      );

  Future<void> _downloadSelected() =>
      _downloadBulk(_selectedEpisodes.toList()..sort());

  /// Prefer a source whose label already matches [quality]; otherwise prefer
  /// an HLS source, whose master playlist can serve the requested rendition.
  StreamSource _sourceForQuality(List<StreamSource> sources, String quality) {
    final target = quality.toLowerCase();
    if (target != 'auto' && target != 'best') {
      for (final source in sources) {
        if (source.quality.toLowerCase() == target) return source;
      }
      for (final source in sources) {
        if (source.quality.toLowerCase().contains(target)) return source;
      }
    }
    for (final source in sources) {
      if (source.isHls) return source;
    }
    return sources.first;
  }

  /// One quality choice for the whole batch, so 200 episodes do not prompt
  /// 200 times.
  Future<String?> _chooseBulkQuality(int count) async {
    final preset = context.read<AppState>().defaultQuality;
    const choices = <String>['320', '480', '720', '1080', 'auto'];
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 2),
              child: Text(
                'Download quality',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'One choice for all $count episodes. Episodes without that '
                'quality use the closest available.',
                style: const TextStyle(color: Colors.white54, fontSize: 12.5),
              ),
            ),
            const SizedBox(height: 4),
            for (final q in choices)
              ListTile(
                title: Text(q == 'auto' ? 'Best available' : '${q}p'),
                subtitle: q == preset ? const Text('Default') : null,
                trailing: q == preset
                    ? const Icon(Icons.check, color: Color(0xFF4C8DFF))
                    : null,
                onTap: () => Navigator.of(context).pop(q),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadBulk(List<int> indices) async {
    final detail = _detail;
    final state = context.read<AppState>();
    if (detail == null || indices.isEmpty) return;
    if (!await state.ensureDownloadLocation(context) || !mounted) return;

    final quality = await _chooseBulkQuality(indices.length);
    if (quality == null || !mounted) return;
    await state.setSetting('defaultQuality', quality);
    if (!mounted) return;

    setState(() => _busy = true);
    var queued = 0;
    var skipped = 0;
    var already = 0;
    try {
      final runtime = await state.runtimeFor(widget.module);
      for (final index in indices) {
        if (index < 0 || index >= detail.episodes.length) continue;
        final episode = detail.episodes[index];
        final key = '${widget.module.moduleId}:${widget.item.id}:${episode.id}';
        final exists = state.downloadList.any((e) =>
            e.key == key &&
            (e.status == 'queued' ||
                e.status == 'running' ||
                e.status == 'paused' ||
                e.status == 'done'));
        if (exists) {
          already++;
          continue;
        }
        final sources = await runtime.sources(widget.item, episode: episode);
        if (sources.isEmpty) {
          skipped++;
          continue;
        }
        final chosen = _sourceForQuality(sources, quality);
        await state.queueDownload(
          moduleId: widget.module.moduleId,
          itemId: '${widget.item.id}:${episode.id}',
          title: '${detail.title} - ${episode.title}',
          source: chosen,
          poster: detail.backdrop ?? widget.item.poster,
          payload: jsonEncode(widget.item.toJson()),
          quality: quality,
        );
        queued++;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _selectedEpisodes.clear();
        _selectionMode = false;
      });
      final label = quality == 'auto' ? 'best available' : '${quality}p';
      showSnack(
        context,
        queued == 0 && already > 0
            ? '$already already downloaded.'
            : 'Queued $queued episodes at $label.'
                '${skipped > 0 ? ' $skipped had no source.' : ''}'
                '${already > 0 ? ' $already already downloaded.' : ''}',
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showSnack(context, error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final saved = state.isSaved(widget.module.moduleId, widget.item.id);
    final detail = _detail;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: saved ? 'Remove from library' : 'Save to library',
            icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
            onPressed: () async {
              if (saved) {
                final entry = state.library.firstWhere(
                  (e) => e.key == '${widget.module.moduleId}:${widget.item.id}',
                );
                await state.removeFromLibrary(entry);
              } else {
                await state.saveToLibrary(
                  moduleId: widget.module.moduleId,
                  item: widget.item,
                );
              }
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.only(bottom: 28),
        children: [
          if (detail?.backdrop != null)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Image.network(
                detail!.backdrop!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.item.title,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (detail?.year != null) '${detail!.year}',
                    widget.module.name,
                    if (detail != null)
                      detail.episodes.isEmpty
                          ? 'film'
                          : '${detail.episodes.length} episodes',
                  ].join('  ·  '),
                  style: const TextStyle(color: Colors.white54, fontSize: 12.5),
                ),
                if (detail?.overview != null && detail!.overview!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    detail.overview!,
                    style: const TextStyle(
                      color: Colors.white70,
                      height: 1.45,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            NoticeCard(title: 'This build cannot open the title', body: _error!)
          else if (detail == null || detail.episodes.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.icon(
                onPressed: _busy ? null : () => _play(null),
                icon: const Icon(Icons.play_arrow),
                label: const Text('Play'),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _play(detail.episodes.first),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play first'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _downloadAll,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Download all'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() {
                      _selectionMode = !_selectionMode;
                      if (!_selectionMode) _selectedEpisodes.clear();
                    }),
                    icon: Icon(_selectionMode ? Icons.close : Icons.checklist),
                    label: Text(_selectionMode ? 'Cancel' : 'Select'),
                  ),
                ],
              ),
            ),
            if (_selectionMode) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        if (_selectedEpisodes.length == detail.episodes.length) {
                          _selectedEpisodes.clear();
                        } else {
                          _selectedEpisodes
                            ..clear()
                            ..addAll(List.generate(detail.episodes.length, (i) => i));
                        }
                      }),
                      child: Text(
                        _selectedEpisodes.length == detail.episodes.length
                            ? 'Deselect all'
                            : 'Select all',
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _busy || _selectedEpisodes.isEmpty
                          ? null
                          : _downloadSelected,
                      icon: const Icon(Icons.download),
                      label: Text('Download (${_selectedEpisodes.length})'),
                    ),
                  ],
                ),
              ),
            ],
            const SectionHeader('Episodes'),
            ..._seasonGroups(detail.episodes),
          ],
          const SizedBox(height: 10),
        ],
      ),
          if (_busy)
            Positioned.fill(
              child: Container(
                color: Colors.black54,
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('Loading…',
                        style: TextStyle(color: Colors.white70)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _seasonGroups(List<Episode> episodes) {
    final groups = <int, List<int>>{};
    for (var i = 0; i < episodes.length; i++) {
      final season = episodes[i].season <= 0 ? 1 : episodes[i].season;
      groups.putIfAbsent(season, () => <int>[]).add(i);
    }
    final widgets = <Widget>[];
    // If only one season, skip header noise.
    final showSeasonHeaders = groups.length > 1;
    for (final season in (groups.keys.toList()..sort())) {
      if (showSeasonHeaders) {
        widgets.add(SectionHeader('Season $season'));
      }
      for (final index in groups[season]!) {
        final episode = episodes[index];
        widgets.add(
          ListTile(
            dense: true,
            leading: _selectionMode
                ? Checkbox(
                    value: _selectedEpisodes.contains(index),
                    onChanged: (value) {
                      setState(() {
                        if (value == true) {
                          _selectedEpisodes.add(index);
                        } else {
                          _selectedEpisodes.remove(index);
                        }
                      });
                    },
                  )
                : SizedBox(
                    width: 34,
                    child: Text(
                      episode.label,
                      style: const TextStyle(color: Colors.white38),
                    ),
                  ),
            title: Text(episode.title),
            subtitle: episode.overview != null && episode.overview!.isNotEmpty
                ? Text(
                    episode.overview!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white38),
                  )
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Download',
                  icon: const Icon(Icons.download_outlined, size: 20),
                  onPressed: _busy ? null : () => _downloadEpisode(episode),
                ),
                const Icon(Icons.play_circle_outline),
              ],
            ),
            onTap: _busy
                ? null
                : _selectionMode
                    ? () => setState(() {
                          if (_selectedEpisodes.contains(index)) {
                            _selectedEpisodes.remove(index);
                          } else {
                            _selectedEpisodes.add(index);
                          }
                        })
                    : () => _play(episode),
          ),
        );
      }
    }
    return widgets;
  }
}