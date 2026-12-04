import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/app_state.dart';
import '../core/module/webview_runtime.dart';
import '../core/update/update_checker.dart';
import 'browse_screen.dart';
import 'downloads_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'modules_screen.dart';
import 'settings_screen.dart';
import 'settings_screen.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdate());
  }

  Future<void> _checkUpdate() async {
    final state = context.read<AppState>();
    final result = await state.checkForUpdate();
    final info = result is UpdateAvailable ? result.info : null;
    if (!mounted || info == null) return;
    await showDialog<void>(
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
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(context).pop();
              try {
                final file = await UpdateChecker(checkUrl: state.updateUrl)
                    .download(info);
                if (!context.mounted) return;
                await OpenFile.open(file.path);
              } on Object catch (error) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(error.toString())),
                );
              }
            },
            child: const Text('Download & install'),
          ),
        ],
      ),
    );
  }


  static const List<String> _titles = [
    'Home',
    'Search',
    'Library',
    'Downloads',
    'Settings',
  ];

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final running = state.downloadList
        .where((d) => d.status == 'running' || d.status == 'queued')
        .length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _titles[_index],
          style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.3),
        ),
        actions: [
          if (state.pendingUpdate != null)
            IconButton(
              tooltip: 'Update available',
              icon: const Icon(Icons.system_update_alt),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
            ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          IndexedStack(
            index: _index,
            children: const [
              HomeScreen(),
              BrowseScreen(),
              LibraryScreen(),
              DownloadsScreen(),
              SettingsScreen(),
            ],
          ),
          // Keep the active module's WebView attached to the tree: an
          // unattached WebView never executes its JavaScript.
          const _WebViewHost(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          const NavigationDestination(
            icon: Icon(Icons.search),
            label: 'Browse',
          ),
          const NavigationDestination(
            icon: Icon(Icons.bookmark_border),
            selectedIcon: Icon(Icons.bookmark),
            label: 'Library',
          ),
          NavigationDestination(
            icon: running > 0
                ? Badge.count(count: running, child: const Icon(Icons.download_outlined))
                : const Icon(Icons.download_outlined),
            selectedIcon: const Icon(Icons.download),
            label: 'Downloads',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}


class _WebViewHost extends StatelessWidget {
  const _WebViewHost();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final runtime = state.currentRuntime;
    WebViewController? controller;
    if (runtime is ModuleWebViewRuntime) {
      controller = runtime.engine?.controller;
    }
    if (controller == null) return const SizedBox.shrink();
    return Offstage(
      offstage: true,
      child: SizedBox(
        width: 10,
        height: 10,
        child: WebViewWidget(controller: controller),
      ),
    );
  }
}
