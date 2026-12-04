import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import 'player_screen.dart';
import 'widgets.dart';

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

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

    return ListView.separated(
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
          trailing: PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'cancel') state.downloads.cancel(entry.id ?? -1);
              if (value == 'delete') await state.deleteDownload(entry);
            },
            itemBuilder: (context) => [
              if (entry.status == 'running' || entry.status == 'queued')
                const PopupMenuItem(value: 'cancel', child: Text('Cancel')),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        );
      },
    );
  }

  Widget _subtitle(DownloadEntry entry) {
    switch (entry.status) {
      case 'done':
        return Text(
          'Ready offline  ·  ${entry.quality}  ·  ${_megabytes(entry.bytesDone)}',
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
              '${entry.status}  ·  ${entry.quality}  ·  ${_megabytes(entry.bytesDone)}'
              '${entry.bytesTotal > 0 ? ' / ${_megabytes(entry.bytesTotal)}' : ''}',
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
        ? '${(mb / 1024).toStringAsFixed(1)} GB'
        : '${mb.toStringAsFixed(0)} MB';
  }

  InstalledModule? _moduleFor(AppState state, String moduleId) {
    for (final module in state.installed) {
      if (module.moduleId == moduleId) return module;
    }
    return null;
  }
}
