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
  String? _selectedModuleId;
  List<MediaItem> _items = const [];
  bool _loading = false;
  String? _error;
  bool _showModuleStrip = false;

  InstalledModule? _resolveModule(AppState state) {
    final enabled = state.enabledModules;
    if (enabled.isEmpty) return null;
    if (_selectedModuleId != null) {
      for (final m in enabled) {
        if (m.moduleId == _selectedModuleId) return m;
      }
    }
    return enabled.first;
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final module = _resolveModule(state);
    if (module == null) {
      setState(() {
        _selectedModuleId = null;
        _items = const [];
        _error = null;
      });
      return;
    }

    setState(() {
      _selectedModuleId = module.moduleId;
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

  void _selectModule(String moduleId) {
    if (_selectedModuleId == moduleId) return;
    setState(() => _selectedModuleId = moduleId);
    _load();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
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

    final module = _resolveModule(state) ?? state.enabledModules.first;
    final enabled = state.enabledModules;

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
                  'The module returned nothing for its home feed. Try another '
                  'module below, or pull to refresh.',
                  textAlign: TextAlign.center,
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
          SectionHeader('Module'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: InkWell(
              onTap: () => setState(() => _showModuleStrip = !_showModuleStrip),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF15161E),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0x22FFFFFF)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.extension_outlined, size: 18, color: Colors.white70),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        module.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      module.version,
                      style: const TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      _showModuleStrip
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_up,
                      color: Colors.white54,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_showModuleStrip)
            SizedBox(
              height: 52,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                itemCount: enabled.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final m = enabled[index];
                  final selected = m.moduleId == module.moduleId;
                  return ChoiceChip(
                    label: Text(m.name),
                    selected: selected,
                    onSelected: (_) {
                      _selectModule(m.moduleId);
                      setState(() => _showModuleStrip = false);
                    },
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'Tap the box above to open the strip of installed modules.',
              style: const TextStyle(fontSize: 11, color: Colors.white30),
            ),
          ),
        ],
      ),
    );
  }
}
