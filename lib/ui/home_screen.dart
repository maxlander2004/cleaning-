import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import '../core/plugin/plugin.dart';
import '../core/plugin/plugin_manager.dart';
import 'detail_screen.dart';
import 'floating_plugin_switcher.dart';
import 'section_screen.dart';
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

  MediaItem _mediaFrom(ContentItem item) => MediaItem(
        id: item.id,
        title: item.title,
        poster: item.poster,
        subtitle: item.subtitle,
        payload: <String, dynamic>{'href': item.id, 'title': item.title},
      );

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
    final target = module;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailScreen(module: target, item: _mediaFrom(item)),
      ),
    );
  }

  Future<void> _saveItem(ContentItem item) async {
    final state = context.read<AppState>();
    final moduleId = context.read<PluginManager>().active?.id;
    if (moduleId == null) return;
    if (state.isSaved(moduleId, item.id)) {
      showSnack(context, '${item.title} is already in your library.');
      return;
    }
    await state.saveToLibrary(moduleId: moduleId, item: _mediaFrom(item));
    if (!mounted) return;
    showSnack(context, '${item.title} added to your library.');
  }

  void _openSection(HomeSection section) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SectionScreen(
          title: section.title,
          items: section.items,
          onItemTap: _openDetail,
        ),
      ),
    );
  }

  /// The banner rotates through exactly the titles in the first row beneath
  /// it, so what the user sees up top is what they can browse below.
  List<ContentItem> get _heroItems {
    for (final section in _sections) {
      if (section.items.isNotEmpty) {
        return section.items.take(6).toList(growable: false);
      }
    }
    return const <ContentItem>[];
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
        body:             'Vesper ships no sources of its own. Open Settings, install a '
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
              if (active != null && _heroItems.isNotEmpty)
                SliverToBoxAdapter(
                  child: _HeroCarousel(
                    items: _heroItems,
                    onOpen: _openDetail,
                    onSave: _saveItem,
                  ),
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
                      onOpenFull: () => _openSection(section),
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


/// The top banner. It shows one title from the first Home row at a time and
/// advances to the next every [_HeroCarouselState._dwell], or as soon as the
/// user swipes sideways.
class _HeroCarousel extends StatefulWidget {
  const _HeroCarousel({
    required this.items,
    required this.onOpen,
    required this.onSave,
  });

  final List<ContentItem> items;
  final void Function(ContentItem) onOpen;
  final void Function(ContentItem) onSave;

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  /// How long a slide stays before the next one arrives.
  static const Duration _dwell = Duration(seconds: 6);
  static const Duration _slide = Duration(milliseconds: 600);

  final PageController _controller = PageController();
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _restartTimer();
  }

  @override
  void didUpdateWidget(covariant _HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final listChanged = oldWidget.items.length != widget.items.length ||
        (widget.items.isNotEmpty &&
            (oldWidget.items.isEmpty ||
                oldWidget.items.first.id != widget.items.first.id));
    if (!listChanged) return;
    _index = 0;
    if (_controller.hasClients) _controller.jumpToPage(0);
    _restartTimer();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    _timer = Timer.periodic(_dwell, (_) => _advance());
  }

  void _advance() {
    if (!mounted || widget.items.length < 2) return;
    final next = (_index + 1) % widget.items.length;
    if (!_controller.hasClients) {
      setState(() => _index = next);
      return;
    }
    _controller.animateToPage(
      next,
      duration: _slide,
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final height = MediaQuery.sizeOf(context).height * 0.6;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _controller,
            itemCount: items.length,
            onPageChanged: (value) {
              setState(() => _index = value);
              // Give the slide the user just landed on its full dwell time
              // instead of letting a pending tick cut it short.
              _restartTimer();
            },
            itemBuilder: (context, index) => _HeroSlide(
              item: items[index],
              onOpen: () => widget.onOpen(items[index]),
              onSave: () => widget.onSave(items[index]),
            ),
          ),
          Positioned(
            top: 12,
            left: 16,
            child: IconButton(
              icon: const Icon(Icons.search, color: Colors.white),
              onPressed: () {},
            ),
          ),
          const Positioned(
            top: 12,
            right: 16,
            child: CircleAvatar(
              radius: 16,
              backgroundColor: Color(0xFF1C1E27),
              child: Icon(Icons.person, size: 18, color: Colors.white70),
            ),
          ),
          if (items.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: IgnorePointer(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        height: 5,
                        width: i == _index ? 16 : 5,
                        decoration: BoxDecoration(
                          color: i == _index
                              ? Colors.white
                              : Colors.white38,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HeroSlide extends StatelessWidget {
  const _HeroSlide({
    required this.item,
    required this.onOpen,
    required this.onSave,
  });

  final ContentItem item;
  final VoidCallback onOpen;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final image = item.backdrop ?? item.poster;
    final meta = <String>[
      if (item.year != null) '${item.year}',
      ...item.genres.take(2),
      if (item.rating != null && item.rating! > 0)
        '★ ${item.rating!.toStringAsFixed(1)}',
    ];
    return GestureDetector(
      onTap: onOpen,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (image != null)
            Image.network(
              image,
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
          Positioned(
            left: 16,
            right: 16,
            bottom: 34,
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
                  meta.isEmpty ? (item.subtitle ?? '') : meta.join(' • '),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _HeroAction(
                      icon: Icons.add,
                      label: 'My List',
                      onTap: onSave,
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: onOpen,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Play'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                      ),
                    ),
                    const SizedBox(width: 10),
                    _HeroAction(
                      icon: Icons.info_outline,
                      label: 'Info',
                      onTap: onOpen,
                    ),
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
                TextButton.icon(
                  onPressed: onOpenFull,
                  icon: const Icon(Icons.chevron_right, size: 18),
                  iconAlignment: IconAlignment.end,
                  label: const Text('See all'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white70,
                    textStyle: const TextStyle(fontSize: 12.5),
                  ),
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
