import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/db/app_database.dart';
import '../core/models.dart';
import '../core/module/module_runtime.dart';
import 'detail_screen.dart';
import 'widgets.dart';

class _SearchHit {
  const _SearchHit({required this.item, required this.module});

  final MediaItem item;
  final InstalledModule module;
}

class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  final TextEditingController _controller = TextEditingController();
  InstalledModule? _selected; // null means "all modules"
  List<_SearchHit> _results = const [];
  bool _busy = false;
  bool _searched = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final state = context.read<AppState>();
    final enabled = state.enabledModules;
    if (enabled.isEmpty) return;

    final query = _controller.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _busy = true;
      _searched = true;
      _error = null;
      _results = const [];
    });

    final hits = <_SearchHit>[];
    try {
      final targets = _selected == null ? enabled : <InstalledModule>[_selected!];
      for (final module in targets) {
        try {
          final runtime = await state.runtimeFor(module);
          final items = await runtime.search(query);
          for (final item in items) {
            hits.add(_SearchHit(item: item, module: module));
          }
        } on Object {
          // One module failing should not kill the whole search.
        }
      }
      if (!mounted) return;
      setState(() {
        _results = hits;
        _busy = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _results = const [];
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final modules = state.enabledModules;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _controller,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: 'Search the catalogue',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: const Color(0xFF15161E),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              suffixIcon: IconButton(
                icon: const Icon(Icons.arrow_forward),
                onPressed: _busy ? null : _search,
              ),
            ),
          ),
        ),
        if (modules.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: modules.length + 1,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                if (index == 0) {
                  final selected = _selected == null;
                  return ChoiceChip(
                    label: const Text('All'),
                    selected: selected,
                    onSelected: (_) => setState(() => _selected = null),
                  );
                }
                final module = modules[index - 1];
                final selected = _selected?.moduleId == module.moduleId;
                return ChoiceChip(
                  label: Text(module.name),
                  selected: selected,
                  onSelected: (_) => setState(() => _selected = module),
                );
              },
            ),
          ),
        const SizedBox(height: 8),
        Expanded(child: _body(modules)),
      ],
    );
  }

  Widget _body(List<InstalledModule> modules) {
    if (modules.isEmpty) {
      return const EmptyState(
        icon: Icons.extension_outlined,
        title: 'Nothing to search yet',
        body: 'Install a module from the Modules tab first. Searches run inside '
            'the module you pick, not across the whole catalogue.',
      );
    }
    if (_busy) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return NoticeCard(title: 'Search could not run', body: _error!);
    }
    if (!_searched) {
      return const EmptyState(
        icon: Icons.search,
        title: 'Search a module',
        body: 'Pick a module above (or All) and type a title.',
      );
    }
    if (_results.isEmpty) {
      return const EmptyState(
        icon: Icons.search_off,
        title: 'No matches',
        body: 'That module returned nothing for this title. Try another module '
            'or a shorter query.',
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 130,
        childAspectRatio: 0.52,
        crossAxisSpacing: 10,
        mainAxisSpacing: 14,
      ),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final hit = _results[index];
        final item = hit.item;
        return PosterCard(
          title: item.title,
          subtitle: _selected == null ? hit.module.name : item.subtitle,
          imageUrl: item.poster,
          width: double.infinity,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DetailScreen(module: hit.module, item: item),
            ),
          ),
        );
      },
    );
  }
}