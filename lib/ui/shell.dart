import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/app_state.dart';
import '../core/module/webview_runtime.dart';
import '../core/update/update_checker.dart';
import 'search_screen.dart';
import 'downloads_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'modules_screen.dart';
import 'settings_screen.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;
  final GlobalKey<SearchScreenState> _searchKey =
      GlobalKey<SearchScreenState>();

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
                  await OpenFile.open(file.path);
                }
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

    return PopScope(
      // On the Search tab the first back press clears the field instead of
      // leaving the app (the search bar is that tab's header).
      canPop: !(_index == 1 &&
          (_searchKey.currentState?.hasText ?? false)),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _searchKey.currentState?.clearText();
      },
      child: Scaffold(
      appBar: _index == 1
          ? null
          : AppBar(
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
          // The Downloads tab has no header of its own, so its single overflow
          // menu lives here.
          if (_index == 3)
            Builder(
              builder: (buttonContext) => IconButton(
                tooltip: 'Download options',
                icon: const Icon(Icons.more_vert),
                onPressed: () => showDownloadsOverflowMenu(buttonContext),
              ),
            ),
        ],
      ),
      body: Stack(
        children: [
          IndexedStack(
            index: _index,
            children: [
              HomeScreen(isActive: _index == 0),
              SearchScreen(
                key: _searchKey,
                embedded: true,
                isActive: _index == 1,
              ),
              LibraryScreen(),
              DownloadsScreen(onBrowse: () => setState(() => _index = 1)),
              SettingsScreen(embedded: true),
            ],
          ),
          // Keep the active module's WebView attached and painted: an Offstage
          // or fully transparent (opacity 0) WebView is never composed on
          // Android, so its JavaScript never ran and every module call sat
          // until its timeout. One pixel in the corner is enough to run it and
          // invisible even if a device falls back to hybrid composition.
          Positioned(
            left: 0,
            top: 0,
            width: 1,
            height: 1,
            child: const _WebViewHost(),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        indicatorColor: const Color(0xFF2979FF),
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
            label: 'Search',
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
      ),
    );
  }
}


class _WebViewHost extends StatelessWidget {
  const _WebViewHost();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    // Every live plugin runtime needs its own attached WebView: a search now
    // queries several plugins at once, and an unattached WebView never runs
    // its JavaScript. They are all one pixel and never take a touch.
    final controllers = state.liveRuntimes
        .whereType<ModuleWebViewRuntime>()
        .map((runtime) => runtime.engine?.controller)
        .whereType<WebViewController>()
        .toList(growable: false);
    if (controllers.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: Stack(
        children: [
          for (final controller in controllers)
            Positioned.fill(child: WebViewWidget(controller: controller)),
        ],
      ),
    );
  }
}
