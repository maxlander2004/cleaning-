import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import '../core/module/module_runtime.dart';
import 'detail_screen.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  InstalledModule? _module;
  List<MediaItem> _items = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final enabled = state.enabledModules;
    if (enabled.isEmpty) {
      setState(() {
        _module = null;
        _items = const [];
        _error = null;
      });
      return;
    }

    final module = enabled.first;
    setState(() {
      _module = module;
      _loading = true;
      _error = null;
    });

    try {
      final runtime = await state.runtimeFor(module);
      final items = await runtime.home();
      if (!mounted) return;
      setState(() {
        _items = items;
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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    if (state.loadingCatalogue && state.snapshot == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.catalogueError != null) {
      return EmptyState(
        icon: Icons.cloud_off,
        title: 'Catalogue unreachable',
        body: state.catalogueError!,
        action: FilledButton(
          onPressed: state.refreshCatalogue,
          child: const Text('Retry'),
        ),
      );
    }

    if (state.enabledModules.isEmpty) {
      return EmptyState(
        icon: Icons.extension_outlined,
        title: 'No module installed',
        body: 'Synthetiq ships no sources of its own. Open the Modules tab, '
            'install one from the catalogue, and Home will fill in from it.',
        action: FilledButton(
          onPressed: state.refreshCatalogue,
          child: const Text('Reload catalogue'),
        ),
      );
    }

    final module = _module ?? state.enabledModules.first;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SectionHeader(
            module.name,
            trailing: Text(
              module.version,
              style: const TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            NoticeCard(
              title: 'This build cannot run ${module.name}',
              body: _error!,
            )
          else if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(
                child: Text(
                  'The module returned nothing for its home feed.',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 14,
                children: [
                  for (final item in _items)
                    PosterCard(
                      title: item.title,
                      subtitle: item.subtitle,
                      imageUrl: item.poster,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => DetailScreen(
                            module: module,
                            item: item,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (_items.isNotEmpty) ...[
            SectionHeader(
              'About this module',
              trailing: IconButton(
                tooltip: 'Reload',
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 18),
              ),
            ),
            NoticeCard(
              title: module.category,
              body: 'Content comes from ${module.name}, not from this app. '
                  'Synthetiq hosts nothing and cannot vouch for what a module '
                  'returns.',
            ),
          ],
        ],
      ),
    );
  }
}
