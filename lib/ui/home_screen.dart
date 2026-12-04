import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import '../core/module/module_runtime.dart';
import 'detail_screen.dart';
import 'widgets.dart';

class _HomeSection {
  const _HomeSection(this.module, this.items);

  final InstalledModule module;
  final List<MediaItem> items;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<_HomeSection> _sections = const [];
  MediaItem? _hero;
  InstalledModule? _heroModule;
  bool _loading = false;
  String? _error;

  Future<void> _load() async {
    final state = context.read<AppState>();
    final enabled = state.enabledModules;
    if (enabled.isEmpty) {
      setState(() {
        _sections = const [];
        _hero = null;
        _heroModule = null;
        _error = null;
        _loading = false;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final sections = <_HomeSection>[];
      for (final module in enabled) {
        try {
          final runtime = await state.runtimeFor(module);
          final items = await runtime.home();
          if (items.isNotEmpty) {
            sections.add(_HomeSection(module, items));
          }
        } on Object {
          // One broken module must not blank the whole home screen.
        }
      }
      if (!mounted) return;
      setState(() {
        _sections = sections;
        if (sections.isNotEmpty && sections.first.items.isNotEmpty) {
          _hero = sections.first.items.first;
          _heroModule = sections.first.module;
        } else {
          _hero = null;
          _heroModule = null;
        }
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
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _openDetail(InstalledModule module, MediaItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DetailScreen(module: module, item: item),
      ),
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

    if (_loading && _sections.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return EmptyState(
        icon: Icons.error_outline,
        title: 'Home could not load',
        body: _error!,
        action: FilledButton(
          onPressed: _load,
          child: const Text('Retry'),
        ),
      );
    }

    if (_sections.isEmpty) {
      return EmptyState(
        icon: Icons.movie_outlined,
        title: 'Nothing to show',
        body: 'The installed modules returned no home feed. Pull to refresh.',
        action: FilledButton(
          onPressed: _load,
          child: const Text('Reload'),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        slivers: [
          if (_hero != null && _heroModule != null)
            SliverToBoxAdapter(
              child: _HeroCard(
                item: _hero!,
                module: _heroModule!,
                onPlay: () => _openDetail(_heroModule!, _hero!),
                onInfo: () => _openDetail(_heroModule!, _hero!),
              ),
            ),
          for (final section in _sections) ...[
            SliverToBoxAdapter(
              child: SectionHeader(section.module.name),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 200,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: section.items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final item = section.items[index];
                    return PosterCard(
                      title: item.title,
                      subtitle: item.subtitle,
                      imageUrl: item.poster,
                      width: 120,
                      onTap: () => _openDetail(section.module, item),
                    );
                  },
                ),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.item,
    required this.module,
    required this.onPlay,
    required this.onInfo,
  });

  final MediaItem item;
  final InstalledModule module;
  final VoidCallback onPlay;
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 420,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (item.poster != null && item.poster!.isNotEmpty)
            Image.network(
              item.poster!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(color: const Color(0xFF1C1E27)),
            )
          else
            Container(color: const Color(0xFF1C1E27)),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Color(0x66000000),
                  Color(0xDD000000),
                ],
                stops: [0.3, 0.7, 1.0],
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (item.subtitle != null && item.subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    item.subtitle!,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: onPlay,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Play'),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: onInfo,
                      icon: const Icon(Icons.info_outline),
                      label: const Text('More info'),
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