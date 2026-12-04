import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import 'player_screen.dart';
import 'widgets.dart';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  Future<String>? _rootPath;

  @override
  void initState() {
    super.initState();
    _rootPath = context.read<AppState>().downloads.downloadRoot().then((d) => d.path);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final items = state.downloadList;

    if (items.isEmpty) {
      return const EmptyState(
        icon: Icons.download_outlined,
        title: 'No downloads',
        body: 'Downloads play from this device with no network. HLS streams are '
            'saved segment by segment, and an encrypted stream is refused '
            'rather than saved broken.',
      );
    }

    return Column(
      children: [
        FutureBuilder<String>(
          future: _rootPath,
          builder: (context, snapshot) {
            final path = snapshot.data;
            if (path == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  const Icon(Icons.folder_outlined, size: 16, color: Colors.white54),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Saved to: $path',
                      style: const TextStyle(fontSize: 11, color: Colors.white38),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        Expanded(
          child: ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: items.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 16),
      itemBuilder: (context, index) {
        final entry = items[index];
        final module = _moduleFor(state, entry.moduleId);
        final done = entry.status == 'done' && entry.localPath != null;

        return ListTile(
          title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: _subtitle(entry),
          onTap: done && module != null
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
              : null,
          trailing: Wrap(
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
      },
    ),
        ),
      ],
    );
  }

  Widget _subtitle(DownloadEntry entry) {
    switch (entry.status) {
      case 'done':
        return Text(
          'Ready offline  ·  ${entry.quality}  ·  ${_megabytes(entry.bytesDone)}'
          '${entry.localPath != null ? '\nSaved: ${entry.localPath}' : ''}',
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
              '${entry.status}  ·  ${entry.quality}  ·  ${entry.bytesDone > 0 ? _megabytes(entry.bytesDone) : 'starting'}'
              '${entry.bytesTotal > 0 ? ' / ${_megabytes(entry.bytesTotal)}' : '  (size unknown)'}',
              style: const TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ],
        );
    }
  }

  String _megabytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(2)} GB'
        : (mb >= 10 ? '${mb.toStringAsFixed(0)} MB' : '${mb.toStringAsFixed(1)} MB');
  }

  InstalledModule? _moduleFor(AppState state, String moduleId) {
    for (final module in state.installed) {
      if (module.moduleId == moduleId) return module;
    }
    return null;
  }
}
