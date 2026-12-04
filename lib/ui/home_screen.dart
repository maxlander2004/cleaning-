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
  bool _showFloating = true;
  double _lastOffset = 0;
  final ScrollController _scrollController = ScrollController();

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
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final offset = _scrollController.offset;
    bool next = _showFloating;
    if (offset <= 0) {
      next = true;
    } else if (offset > _lastOffset && offset > 80) {
      next = false;
    } else if (offset < _lastOffset) {
      next = true;
    }
    if (next != _showFloating) setState(() => _showFloating = next);
    _lastOffset = offset;
  }

  void _openModulePicker() {
    final state = context.read<AppState>();
    final enabled = state.enabledModules;
    if (enabled.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF15161E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: enabled.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final m = enabled[index];
              final selected = m.moduleId == _selectedModuleId;
              return ListTile(
                leading: Icon(
                  selected ? Icons.check_circle : Icons.extension_outlined,
                  color: selected ? const Color(0xFF39D2A4) : Colors.white54,
                ),
                title: Text(m.name),
                subtitle: Text(m.version, style: const TextStyle(fontSize: 12)),
                onTap: () {
                  Navigator.of(context).pop();
                  _selectModule(m.moduleId);
                },
              );
            },
          ),
        );
      },
    );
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

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.only(bottom: 96),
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
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 12,
          child: AnimatedSlide(
            duration: const Duration(milliseconds: 200),
            offset: _showFloating ? Offset.zero : const Offset(0, 1.5),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: _showFloating ? 1 : 0,
              child: Center(
                child: Material(
                  color: const Color(0xFF15161E),
                  elevation: 6,
                  borderRadius: BorderRadius.circular(24),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: _openModulePicker,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0x33FFFFFF)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.extension_outlined,
                              size: 16, color: Colors.white70),
                          const SizedBox(width: 8),
                          Text(
                            module.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.unfold_more,
                              size: 16, color: Colors.white54),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
