import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'player_screen.dart';
import 'widgets.dart';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final Set<String> _selected = <String>{};
  bool _selecting = false;
  Future<String>? _rootPath;

  @override
  void initState() {
    super.initState();
    _rootPath = context.read<AppState>().downloads.downloadRoot().then((d) => d.path);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<DownloadEntry> _filtered(List<DownloadEntry> items, int tabIndex) {
    switch (tabIndex) {
      case 1:
        return items
            .where((e) => e.status != 'done' && e.status != 'canceled')
            .toList(growable: false);
      case 2:
        return items.where((e) => e.status == 'done').toList(growable: false);
      default:
        return items;
    }
  }

  void _toggleSelect(String key) {
    setState(() {
      if (_selected.contains(key)) {
        _selected.remove(key);
      } else {
        _selected.add(key);
      }
      _selecting = _selected.isNotEmpty;
    });
  }

  void _enterSelect(String key) {
    setState(() {
      _selecting = true;
      _selected.add(key);
    });
  }

  void _clearSelection() {
    setState(() {
      _selected.clear();
      _selecting = false;
    });
  }

  Future<void> _deleteSelected(AppState state) async {
    final selected = state.downloadList.where((e) => _selected.contains(e.key)).toList();
    for (final entry in selected) {
      await state.deleteDownload(entry);
    }
    _clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final items = state.downloadList;
    final totalDone = items
        .where((e) => e.status == 'done')
        .fold<int>(0, (sum, e) => sum + e.bytesDone);

    return Column(
      children: [
        _StorageCard(
          rootPath: _rootPath,
          totalBytes: totalDone,
          count: items.length,
          onClean: () async {
            final removed = await state.pruneDownloads();
            if (context.mounted) {
              showSnack(context, 'Removed $removed orphaned download(s).');
            }
          },
        ),
        TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'All'),
            Tab(text: 'Active'),
            Tab(text: 'Completed'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _DownloadList(
                entries: _filtered(items, 0),
                selecting: _selecting,
                selected: _selected,
                onToggleSelect: _toggleSelect,
                onEnterSelect: _enterSelect,
                state: state,
              ),
              _DownloadList(
                entries: _filtered(items, 1),
                selecting: _selecting,
                selected: _selected,
                onToggleSelect: _toggleSelect,
                onEnterSelect: _enterSelect,
                state: state,
              ),
              _DownloadList(
                entries: _filtered(items, 2),
                selecting: _selecting,
                selected: _selected,
                onToggleSelect: _toggleSelect,
                onEnterSelect: _enterSelect,
                state: state,
              ),
            ],
          ),
        ),
        if (_selecting)
          _SelectionBar(
            count: _selected.length,
            onDelete: () => _deleteSelected(state),
            onCancel: _clearSelection,
          ),
      ],
    );
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard({
    required this.rootPath,
    required this.totalBytes,
    required this.count,
    required this.onClean,
  });

  final Future<String>? rootPath;
  final int totalBytes;
  final int count;
  final VoidCallback onClean;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.storage, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Storage',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const Spacer(),
                TextButton(onPressed: onClean, child: const Text('Clean up')),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '$count download(s) · ${formatBytes(totalBytes)} used',
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
            const SizedBox(height: 4),
            FutureBuilder<String>(
              future: rootPath,
              builder: (context, snapshot) {
                final path = snapshot.data;
                if (path == null) {
                  return const Text(
                    'Resolving storage location…',
                    style: TextStyle(fontSize: 11, color: Colors.white38),
                  );
                }
                return Text(
                  path,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.white38),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadList extends StatelessWidget {
  const _DownloadList({
    required this.entries,
    required this.selecting,
    required this.selected,
    required this.onToggleSelect,
    required this.onEnterSelect,
    required this.state,
  });

  final List<DownloadEntry> entries;
  final bool selecting;
  final Set<String> selected;
  final ValueChanged<String> onToggleSelect;
  final ValueChanged<String> onEnterSelect;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.download_outlined,
        title: 'Nothing here yet',
        body: 'Downloads play from this device with no network.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: entries.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 16),
      itemBuilder: (context, index) {
        final entry = entries[index];
        return _DownloadCard(
          entry: entry,
          selecting: selecting,
          selected: selected.contains(entry.key),
          onToggleSelect: () => onToggleSelect(entry.key),
          onEnterSelect: () => onEnterSelect(entry.key),
          state: state,
        );
      },
    );
  }
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({
    required this.entry,
    required this.selecting,
    required this.selected,
    required this.onToggleSelect,
    required this.onEnterSelect,
    required this.state,
  });

  final DownloadEntry entry;
  final bool selecting;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onEnterSelect;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final done = entry.status == 'done' && entry.localPath != null;
    final module = _moduleFor(state, entry.moduleId);

    return ListTile(
      leading: selecting
          ? Checkbox(value: selected, onChanged: (_) => onToggleSelect())
          : _StatusIcon(status: entry.status),
      title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: _Subtitle(entry: entry),
      onTap: selecting
          ? onToggleSelect
          : (done && module != null
              ? () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PlayerScreen(
                        module: module,
                        item: MediaItem(id: entry.key, title: entry.title),
                        source: StreamSource(
                          url: entry.localPath!,
                          type: 'mp4',
                          quality: 'offline',
                        ),
                      ),
                    ),
                  )
              : null),
      onLongPress: selecting ? null : onEnterSelect,
      trailing: selecting
          ? null
          : Wrap(
              spacing: 4,
              children: [
                if (entry.status == 'running' || entry.status == 'queued')
                  IconButton(
                    tooltip: 'Pause',
                    icon: const Icon(Icons.pause_circle_outline),
                    onPressed: () => state.pauseDownload(entry),
                  ),
                if (entry.status == 'paused' ||
                    entry.status == 'failed' ||
                    entry.status == 'canceled')
                  IconButton(
                    tooltip: 'Resume',
                    icon: const Icon(Icons.play_circle_outline),
                    onPressed: () => state.resumeDownload(entry),
                  ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => state.deleteDownload(entry),
                ),
              ],
            ),
    );
  }

  InstalledModule? _moduleFor(AppState state, String moduleId) {
    for (final module in state.installed) {
      if (module.moduleId == moduleId) return module;
    }
    return null;
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    switch (status) {
      case 'done':
        return const Icon(Icons.check_circle, color: Color(0xFF39D2A4));
      case 'failed':
        return const Icon(Icons.error_outline, color: Colors.redAccent);
      case 'paused':
        return const Icon(Icons.pause_circle_outline);
      case 'canceled':
        return const Icon(Icons.cancel_outlined);
      default:
        return const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
    }
  }
}

class _Subtitle extends StatelessWidget {
  const _Subtitle({required this.entry});

  final DownloadEntry entry;

  @override
  Widget build(BuildContext context) {
    switch (entry.status) {
      case 'done':
        return Text(
          'Ready offline · ${entry.quality} · ${formatBytes(entry.bytesDone)}',
          style: const TextStyle(color: Color(0xFF39D2A4), fontSize: 12),
        );
      case 'failed':
        return Text(
          entry.error ?? 'Failed',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.redAccent, fontSize: 12),
        );
      case 'canceled':
        return const Text('Canceled', style: TextStyle(fontSize: 12));
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 6),
            LinearProgressIndicator(value: entry.progress, minHeight: 2),
            const SizedBox(height: 4),
            Text(
              '${entry.status} · ${entry.quality} · '
              '${entry.bytesDone > 0 ? formatBytes(entry.bytesDone) : 'starting'}'
              '${entry.bytesTotal > 0 ? ' / ${formatBytes(entry.bytesTotal)}' : '  (size unknown)'}',
              style: const TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ],
        );
    }
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.onDelete,
    required this.onCancel,
  });

  final int count;
  final VoidCallback onDelete;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Text('$count selected', style: const TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              TextButton(onPressed: onCancel, child: const Text('Cancel')),
              FilledButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
