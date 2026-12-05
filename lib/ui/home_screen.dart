import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import '../core/plugin/plugin.dart';
import '../core/plugin/plugin_manager.dart';
import 'detail_screen.dart';
import 'floating_plugin_switcher.dart';
import 'settings_screen.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.isActive = true});

  final bool isActive;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ScrollController _scrollController = ScrollController();
  List<HomeSection> _sections = const <HomeSection>[];
  bool _loading = false;
  String? _error;
  int _loadToken = 0;

  PluginManager? _manager;
  String? _activeId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final m = context.read<PluginManager>();
    if (_manager != m) {
      _manager?.removeListener(_onManagerChanged);
      _manager = m;
      _manager!.addListener(_onManagerChanged);
      _activeId = m.active?.id;
    }
  }

  /// Reloads only when the active module actually changes. Reloading on every
  /// manager notification re-entered _load() while the previous load was still
  /// running, so the newest token always cancelled the one that would have
  /// produced content and Home never left its skeleton.
  void _onManagerChanged() {
    final next = _manager?.active?.id;
    if (next == _activeId) return;
    _activeId = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _manager?.removeListener(_onManagerChanged);
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final manager = context.read<PluginManager>();
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final sections = await manager.loadSections();
    if (!mounted || token != _loadToken) return;
    setState(() {
      _sections = sections;
      _loading = false;
      // loadSections reports its own error via manager; mirror it.
      _error = manager.error;
    });
  }

  void _openDetail(ContentItem item) {
    final state = context.read<AppState>();
    final manager = context.read<PluginManager>();
    final activeId = manager.active?.id;
    InstalledModule? module;
    for (final m in state.installed) {
      if (m.moduleId == activeId) {
        module = m;
        break;
      }
    }
    if (module == null) return;
    final media = MediaItem(
      id: item.id,
      title: item.title,
      poster: item.poster,
      subtitle: item.subtitle,
      payload: <String, dynamic>{'href': item.id, 'title': item.title},
    );
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DetailScreen(module: module!, item: media)),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final manager = context.watch<PluginManager>();

    // Re-load when the active plugin changes.
    // (Handled by listening below.)

    if (state.loadingCatalogue && state.snapshot == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.catalogueError != null && state.snapshot == null) {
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
        body: 'Synthra ships no sources of its own. Open Settings, install a '
            'model from the catalogue, and Home will fill in from it.',
        action: FilledButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SettingsScreen()),
          ),
          child: const Text('Open Settings'),
        ),
      );
    }

    final active = manager.active;
    final hasSections = _sections.isNotEmpty;

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            controller: _scrollController,
            slivers: [
              if (active != null && hasSections && _sections.first.items.isNotEmpty)
                SliverToBoxAdapter(
                  child: _HeroBanner(item: _sections.first.items.first),
                ),
              if (_loading && !hasSections)
                const SliverToBoxAdapter(child: _SkeletonRows())
              else if (_error != null && !hasSections)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.error_outline,
                    title: 'Home could not load',
                    body: _error!,
                    action: FilledButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ),
                )
              else if (!hasSections)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.home_outlined,
                    title: 'Nothing on Home yet',
                    body: 'This module did not return a home feed. '
                        'Try Search to browse its catalogue.',
                    action: FilledButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ),
                )
              else ...[
                // Continue watching row (placeholder from library if any)
                if (state.library.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _ContinueWatchingRow(items: state.library.take(8).toList()),
                  ),
                for (final section in _sections)
                  SliverToBoxAdapter(
                    child: _ContentRow(
                      title: section.title,
                      items: section.items,
                      onOpenFull: () {},
                      onItemTap: _openDetail,
                    ),
                  ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
        ),
        if (widget.isActive)
          Positioned(
            right: 16,
            bottom: 16 + 72, // above bottom nav
            child: FloatingPluginSwitcher(
              scrollController: _scrollController,
              onOpenSettings: _openSettings,
            ),
          ),
      ],
    );
  }
}


class _HeroBanner extends StatelessWidget {
  const _HeroBanner({required this.item});
  final ContentItem item;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.6;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if ((item.backdrop ?? item.poster) != null)
            Image.network(
              (item.backdrop ?? item.poster)!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  Container(color: const Color(0xFF1C1E27)),
            )
          else
            Container(color: const Color(0xFF1C1E27)),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x33000000),
                  Color(0x99000000),
                  Color(0xFF0B0C10),
                ],
                stops: [0.0, 0.5, 1.0],
              ),
            ),
          ),
          // top icons
          Positioned(
            top: 12,
            left: 16,
            child: IconButton(
              icon: const Icon(Icons.search, color: Colors.white),
              onPressed: () {},
            ),
          ),
          Positioned(
            top: 12,
            right: 16,
            child: const CircleAvatar(
              radius: 16,
              backgroundColor: Color(0xFF1C1E27),
              child: Icon(Icons.person, size: 18, color: Colors.white70),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  item.genres.isEmpty
                      ? 'Science Fiction • Thriller'
                      : item.genres.take(3).join(' • '),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _HeroAction(icon: Icons.add, label: 'My List', onTap: () {}),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: () {},
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Play'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                      ),
                    ),
                    const SizedBox(width: 10),
                    _HeroAction(icon: Icons.info_outline, label: 'Info', onTap: () {}),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroAction extends StatelessWidget {
  const _HeroAction({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 22),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }
}

class _ContinueWatchingRow extends StatelessWidget {
  const _ContinueWatchingRow({required this.items});
  final List<dynamic> items;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader('Continue Watching'),
          SizedBox(
            height: 130,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                return SizedBox(
                  width: 200,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(color: const Color(0xFF1C1E27)),
                      ),
                      const Center(
                        child: Icon(Icons.play_circle_fill, color: Colors.white70, size: 36),
                      ),
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text('S3:E1',
                              style: TextStyle(fontSize: 10, color: Colors.white)),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ContentRow extends StatelessWidget {
  const _ContentRow({
    required this.title,
    required this.items,
    required this.onOpenFull,
    required this.onItemTap,
  });

  final String title;
  final List<ContentItem> items;
  final VoidCallback onOpenFull;
  final void Function(ContentItem) onItemTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: onOpenFull,
                ),
              ],
            ),
          ),
          SizedBox(
            height: 230,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final item = items[index];
                return PosterCard(
                  title: item.title,
                  imageUrl: item.poster,
                  width: 120,
                  onTap: () => onItemTap(item),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SkeletonRows extends StatelessWidget {
  const _SkeletonRows();
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: List.generate(
          3,
          (_) => Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Container(
              height: 200,
              decoration: BoxDecoration(
                color: const Color(0xFF1C1E27),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
