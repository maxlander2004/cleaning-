import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_file/open_file.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/crash_log.dart';
import '../core/update/update_checker.dart';
import 'modules_screen.dart';
import 'widgets.dart';

/// Slider for how many downloads transfer at once (1–8). It keeps the dragged
/// value locally so the slider follows the finger smoothly and only writes the
/// setting once the finger is lifted.
class _ConcurrencySetting extends StatefulWidget {
  const _ConcurrencySetting();

  @override
  State<_ConcurrencySetting> createState() => _ConcurrencySettingState();
}

class _ConcurrencySettingState extends State<_ConcurrencySetting> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final value = _dragValue ?? state.downloadConcurrency.toDouble();
    final count = value.round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: const Text('Simultaneous downloads'),
          subtitle: Text(
            '$count download${count == 1 ? '' : 's'} at a time. '
            'Higher is faster; lower saves data and battery.',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              const Text('1'),
              Expanded(
                child: Slider(
                  value: value,
                  min: 1,
                  max: 8,
                  divisions: 7,
                  label: '$count',
                  onChanged: (v) => setState(() => _dragValue = v),
                  onChangeEnd: (v) async {
                    await state.setDownloadConcurrency(v.round());
                    if (mounted) setState(() => _dragValue = null);
                  },
                ),
              ),
              const Text('8'),
            ],
          ),
        ),
      ],
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.embedded = false});

  /// True when this screen is a tab inside [Shell], which already draws the
  /// "Settings" app bar.
  final bool embedded;

  Future<void> _edit(
    BuildContext context,
    String title,
    String current,
    Future<void> Function(String value) onSave,
  ) async {
    final controller = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'https://github.com/…'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (value == null || value.isEmpty) return;
    await onSave(value);
  }

  Future<void> _checkUpdate(BuildContext context) async {
    final state = context.read<AppState>();
    final result = await state.checkForUpdate();
    if (!context.mounted) return;
    if (result is! UpdateAvailable) {
      showSnack(context, 'No newer build published.');
      return;
    }
    final info = result.info;

    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Update to ${info.version}?'),
        content: SingleChildScrollView(
          child: Text(
            info.changelog.isEmpty
                ? 'A newer build is published.'
                : info.changelog.map((e) => '•  $e').join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return;

    try {
      showSnack(context, 'Downloading the update…');
      final file = await UpdateChecker(checkUrl: state.updateUrl).download(info);
      if (!context.mounted) return;
      final install = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Update ready'),
          content: Text('Downloaded ${info.version}. Install now?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Install'),
            ),
          ],
        ),
      );
      if (install == true && context.mounted) {
        // Android 8+ requires explicit permission to install APKs.
        final status = await Permission.requestInstallPackages.status;
        if (!status.isGranted) {
          final requested = await Permission.requestInstallPackages.request();
          if (!requested.isGranted) {
            if (context.mounted) {
              showSnack(
                context,
                'Allow "Install unknown apps" for Vesper in system settings, '
                'then try again.',
              );
            }
            return;
          }
        }
        final result = await OpenFile.open(
          file.path,
          type: 'application/vnd.android.package-archive',
        );
        if (result.type != ResultType.done && context.mounted) {
          showSnack(context, 'Could not open installer: ${result.message}');
        }
      }
    } on Object catch (error) {
      if (!context.mounted) return;
      showSnack(context, error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return Scaffold(
      appBar: embedded ? null : AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          const SectionHeader('Catalogue'),
          ListTile(
            title: const Text('Module repository'),
            subtitle: Text(
              state.repositoryUrl,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _edit(
              context,
              'Module repository',
              state.repositoryUrl,
              (value) async {
                await state.setSetting('repositoryUrl', value);
                await state.refreshCatalogue();
              },
            ),
          ),
          ListTile(
            title: const Text('Reload catalogue'),
            subtitle: Text(
              state.snapshot == null
                  ? 'Not loaded'
                  : '${state.snapshot!.modules.length} modules, '
                      '${state.snapshot!.warnings.length} warnings',
            ),
            trailing: state.loadingCatalogue
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            onTap: state.loadingCatalogue ? null : state.refreshCatalogue,
          ),
          const Divider(),
          const SectionHeader('Models'),
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: const Text('Install models'),
            subtitle: const Text(
              'Browse the catalogue and tap a model to install it. '
              'Includes movies and anime TV shows.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ModulesScreen()),
            ),
          ),
          SwitchListTile(
            title: const Text('Allow incompatible modules'),
            subtitle: const Text(
              'Install modules built for a newer contract than this build '
              'hosts. They are written for a runtime this app does not have.',
            ),
            value: state.allowIncompatible,
            onChanged: (value) =>
                state.setSetting('allowIncompatible', value ? '1' : '0'),
          ),
          const Divider(),
          const SectionHeader('Search'),
          SwitchListTile(
            title: const Text('Advanced search'),
            subtitle: const Text('One section per plugin; otherwise a single merged grid.'),
            value: state.advancedSearch,
            onChanged: (v) => state.setSetting('search.advanced', v ? '1' : '0'),
          ),
          SwitchListTile(
            title: const Text('Search suggestions'),
            subtitle: const Text('TMDB suggestions while typing.'),
            value: state.searchSuggestions,
            onChanged: (v) => state.setSetting('search.suggestions', v ? '1' : '0'),
          ),
          SwitchListTile(
            title: const Text('Save search history'),
            subtitle: const Text(
              'Keep the last 50 searches for suggestions. Turning this off '
              'stops new searches being saved.',
            ),
            value: state.saveSearchHistory,
            onChanged: (v) => state.setSetting('search.history', v ? '1' : '0'),
          ),
          ListTile(
            title: const Text('Clear search history'),
            subtitle: const Text('Removes every saved search on this device.'),
            trailing: const Icon(Icons.delete_sweep_outlined),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Clear search history?'),
                  content: const Text(
                    'Every saved search on this device is removed.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              );
              if (ok != true || !context.mounted) return;
              await context.read<AppState>().clearSearchHistory();
              if (context.mounted) showSnack(context, 'Search history cleared.');
            },
          ),
          SwitchListTile(
            title: const Text('Group results by plugin'),
            subtitle: const Text(
              'A block per plugin with its own header. Off: one grid with a '
              'plugin badge on each poster.',
            ),
            value: state.groupedSearchResults,
            onChanged: (v) => state.setSetting('search.grouped', v ? '1' : '0'),
          ),
          SwitchListTile(
            title: const Text('New search screen'),
            subtitle: const Text(
              'History, suggestions and grouped results. Turn off to use the '
              'previous search screen.',
            ),
            value: state.searchV2,
            onChanged: (v) => state.setSetting('search.v2', v ? '1' : '0'),
          ),
          ListTile(
            title: const Text('TMDB API key'),
            subtitle: Text(
              state.tmdbApiKey.isEmpty ? 'Not set' : '••••${state.tmdbApiKey.substring(state.tmdbApiKey.length > 4 ? state.tmdbApiKey.length - 4 : 0)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _edit(
              context,
              'TMDB API key',
              state.tmdbApiKey,
              (value) => state.setSetting('tmdbApiKey', value),
            ),
          ),
          const Divider(),
          const SectionHeader('Downloads'),
          SwitchListTile(
            title: const Text('Queue on Wi-Fi only'),
            subtitle: const Text(
              'Park the queue until a Wi-Fi connection is available.',
            ),
            value: state.wifiOnly,
            onChanged: (value) => state.setSetting('wifiOnly', value ? '1' : '0'),
          ),
          const _ConcurrencySetting(),
          SwitchListTile(
            title: const Text('Compact downloads layout'),
            subtitle: const Text(
              'Grouped episodes with one action per row. Turn off to use the '
              'previous downloads screen.',
            ),
            value: state.downloadsV2,
            onChanged: (value) =>
                state.setSetting('downloads.v2', value ? '1' : '0'),
          ),
          ListTile(
            title: const Text('Default download quality'),
            subtitle: Text('Used for bulk downloads: ${state.defaultQuality}'),
            trailing: const Icon(Icons.tune),
            onTap: () async {
              const choices = ['320', '480', '720', '1080', 'auto'];
              final picked = await showDialog<String>(
                context: context,
                builder: (context) => SimpleDialog(
                  title: const Text('Default download quality'),
                  children: [
                    for (final q in choices)
                      SimpleDialogOption(
                        onPressed: () => Navigator.of(context).pop(q),
                        child: Text(q == state.defaultQuality ? '$q  (current)' : q),
                      ),
                  ],
                ),
              );
              if (picked != null) {
                await state.setSetting('defaultQuality', picked);
              }
            },
          ),
          ListTile(
            title: const Text('Download location'),
            subtitle: Text(
              state.downloadDir.isEmpty
                  ? 'Default app storage (private)'
                  : state.downloadDir,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.folder_outlined),
            onTap: () => state.changeDownloadLocation(context),
          ),
          ListTile(
            title: const Text('Delete orphaned files'),
            subtitle: const Text(
              'Removes files in the download folder that no queue row points at.',
            ),
            trailing: const Icon(Icons.cleaning_services_outlined),
            onTap: () async {
              final removed = await state.pruneDownloads();
              if (!context.mounted) return;
              showSnack(context, 'Removed $removed file(s).');
            },
          ),
          const Divider(),
          const SectionHeader('Backup'),
          ListTile(
            title: const Text('App version'),
            subtitle: FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (context, snap) => Text(
                snap.hasData
                    ? '${snap.data!.version}+${snap.data!.buildNumber}'
                    : '…',
              ),
            ),
          ),
          ListTile(
            title: const Text('Last backup'),
            subtitle: Text(state.settings['lastBackupAt'] ?? 'Never'),
          ),
          ListTile(
            title: const Text('Export backup'),
            subtitle: const Text('Save settings, library and progress to a JSON file.'),
            trailing: const Icon(Icons.save_alt),
            onTap: () async {
              try {
                final path = await context.read<AppState>().exportBackup();
                if (context.mounted) showSnack(context, 'Backup saved to $path');
              } on Object catch (e) {
                if (context.mounted) showSnack(context, e.toString());
              }
            },
          ),
          ListTile(
            title: const Text('Import backup'),
            subtitle: const Text('Restore settings, library and progress from a JSON file.'),
            trailing: const Icon(Icons.restore),
            onTap: () async {
              final picked = await FilePicker.pickFiles(type: FileType.any);
              final path = picked.isNotEmpty ? picked.single.path : null;
              if (path == null) return;
              if (!context.mounted) return;
              final confirm = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Restore backup?'),
                  content: const Text(
                    'This overwrites current settings, library and progress. '
                    'Downloads are not affected.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('Restore'),
                    ),
                  ],
                ),
              );
              if (confirm != true || !context.mounted) return;
              try {
                await context.read<AppState>().importBackup(File(path));
                if (context.mounted) showSnack(context, 'Backup restored.');
              } on Object catch (e) {
                if (context.mounted) showSnack(context, e.toString());
              }
            },
          ),
          ListTile(
            title: const Text('Crash log'),
            subtitle: const Text('View local error log captured on this device.'),
            trailing: const Icon(Icons.bug_report_outlined),
            onTap: () async {
              final text = await CrashLog.read();
              if (!context.mounted) return;
              await showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Crash log'),
                  content: SingleChildScrollView(
                    child: SelectableText(
                      text.isEmpty ? 'No errors recorded.' : text,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: text));
                        if (context.mounted) {
                          showSnack(context, 'Crash log copied.');
                        }
                      },
                      child: const Text('Copy'),
                    ),
                    TextButton(
                      onPressed: () async {
                        await CrashLog.clear();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      child: const Text('Clear'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            },
          ),
          const Divider(),
          const SectionHeader('Updates'),
          ListTile(
            title: const Text('Update manifest'),
            subtitle: Text(
              state.updateUrl,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _edit(
              context,
              'Update manifest URL',
              state.updateUrl,
              (value) => state.setSetting('updateUrl', value),
            ),
          ),
          ListTile(
            title: const Text('Check for updates'),
            subtitle: Text('This build: ${state.appVersion}'),
            trailing: const Icon(Icons.system_update_alt),
            onTap: () => _checkUpdate(context),
          ),
          const Divider(),
          const SectionHeader('About'),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'Synthra is a client for a module catalogue. It ships no '
              'media and hosts nothing.\n\n'
              'Installed modules are third-party code. This build verifies a '
              'package against its published SHA-256, which proves the download '
              'matches the catalogue - not who published it.\n\n'
              'Running a module also depends on Contract V4, which is not '
              'documented publicly. See docs/CONTRACT-V4.md in the repository.',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: Colors.white54,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
