import 'dart:convert';
import 'dart:io';

import 'package:flutter_js/flutter_js.dart';
import 'package:path/path.dart' as p;

import '../db/app_database.dart';
import '../models.dart';
import 'module_runtime.dart';

/// A best-effort Contract V4 host on QuickJS.
///
/// **Read docs/CONTRACT-V4.md before relying on this.** The catalogue publishes
/// binary-only signed packages and nobody outside the Synthetiq project has
/// documented the contract. This class does the only two things that can be
/// done honestly in advance:
///
/// 1. inspect the unpacked package and say what it is made of
/// 2. if it is JavaScript with a `synthetiq` global, dispatch calls to it with
///    tight guards
///
/// If the package is DEX, native code or an opaque container, [load] throws
/// [ModuleRuntimeException.unimplemented] and the UI says so. That is not a
/// bug to paper over; a JavaScript engine cannot run DEX.
class QuickJsModuleRuntime implements ModuleRuntime {
  QuickJsModuleRuntime();

  static const List<String> _entryCandidates = <String>[
    'main.js',
    'index.js',
    'module.js',
    'bundle.js',
    'dist/main.js',
    'dist/index.js',
  ];

  JavascriptRuntime? _js;
  String _entry = '';
  InstalledModule? _module;

  @override
  String get describe {
    final module = _module;
    if (module == null) return 'not loaded';
    if (_js == null) return 'installed, not running';
    return 'QuickJS: $_entry';
  }

  @override
  Future<void> load(InstalledModule module) async {
    _module = module;
    final dir = Directory(module.installPath);
    if (!await dir.exists()) {
      throw ModuleRuntimeException(
        'The installed files for ${module.name} are missing from disk.',
      );
    }

    final contents = await inspect(module.installPath);
    final entry = await _findEntry(dir, contents.files);
    if (entry == null) {
      throw ModuleRuntimeException.unimplemented(
        contents.describeNoEntry(module.name),
      );
    }

    final source = await File(p.join(dir.path, entry)).readAsString();
    final js = getJavascriptRuntime(xhr: false);
    js.onMessage('host', (dynamic args) {
      // Host bridge. Contract V4 decides what belongs here: an allowlisted HTTP
      // call, a cache read, a log line. Until the contract is known, accepting
      // arbitrary host calls from module code would be worse than not running
      // the module at all.
      return jsonEncode({'error': 'host bridge not implemented'});
    });

    js.evaluate('''

      var console = { log: function () {} };
      var host = { post: function (m) { return sendMessage('host', m); } };
    ''');
    js.evaluate(source);

    final probe = js.evaluate(
      "typeof synthetiq !== 'undefined' ? 'ok' : 'missing'",
    ).stringResult;

    if (probe != 'ok') {
      js.dispose();
      throw ModuleRuntimeException.unimplemented(
        '${module.name} is JavaScript, but it does not expose a `synthetiq` '
        'entry object, so this client does not know how to call it. '
        'Contract V4 needs documenting before this can work.',
      );
    }

    _js = js;
    _entry = entry;
  }

  @override
  Future<void> dispose() async {
    _js?.dispose();
    _js = null;
  }

  @override
  Future<List<MediaItem>> home({int page = 1}) async {
    final value = await _invoke('home', {'page': page});
    return _asList(value).map(MediaItem.fromJson).toList(growable: false);
  }

  @override
  Future<List<MediaItem>> search(String query, {int page = 1}) async {
    final value = await _invoke('search', {'query': query, 'page': page});
    return _asList(value).map(MediaItem.fromJson).toList(growable: false);
  }

  @override
  Future<MediaDetail> detail(MediaItem item) async {
    final value = await _invoke('detail', {'item': item.toJson()});
    if (value is! Map) {
      throw ModuleRuntimeException('detail() returned ${value.runtimeType}');
    }
    final json = Map<String, dynamic>.from(value);
    final episodes = json['episodes'];
    return MediaDetail(
      item: item,
      overview: json['overview']?.toString(),
      backdrop: json['backdrop']?.toString(),
      year: (json['year'] as num?)?.toInt(),
      episodes: episodes is List
          ? episodes
              .whereType<Map>()
              .map((e) => Episode.fromJson(Map<String, dynamic>.from(e)))
              .toList(growable: false)
          : const <Episode>[],
    );
  }

  @override
  Future<List<StreamSource>> sources(MediaItem item, {Episode? episode}) async {
    final value = await _invoke('sources', {
      'item': item.toJson(),
      if (episode != null) 'episode': episode.id,
    });
    return _asList(value).map(StreamSource.fromJson).toList(growable: false);
  }

  Future<dynamic> _invoke(String name, Map<String, dynamic> arguments) async {
    final js = _js;
    if (js == null) {
      throw ModuleRuntimeException.unimplemented(
        'The module has not been loaded, so $name() cannot run.',
      );
    }
    final payload = jsonEncode(arguments);
    final script = '''
      (function () {
        try {
          if (!synthetiq || typeof synthetiq.$name !== 'function') {
            return JSON.stringify({ error: 'no $name() on synthetiq' });
          }
          var out = synthetiq.$name($payload);
          return JSON.stringify({ value: out === undefined ? null : out });
        } catch (e) {
          return JSON.stringify({ error: String(e) });
        }
      })()
    ''';
    final raw = js.evaluate(script).stringResult;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw ModuleRuntimeException('$name() produced unreadable output');
    }
    final error = decoded['error'];
    if (error != null) {
      throw ModuleRuntimeException('$name() failed inside the module: $error');
    }
    return decoded['value'];
  }

  List<Map<String, dynamic>> _asList(dynamic value) {
    if (value is List) {
      return value
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: false);
    }
    if (value is Map && value['items'] is List) {
      return _asList(value['items']);
    }
    return const <Map<String, dynamic>>[];
  }

  Future<String?> _findEntry(Directory dir, List<String> files) async {
    for (final candidate in _entryCandidates) {
      if (files.contains(candidate)) return candidate;
      if (await File(p.join(dir.path, candidate)).exists()) return candidate;
    }
    // One level of nesting: some packages wrap everything in a folder.
    for (final file in files) {
      final base = p.basename(file);
      if (base == 'main.js' || base == 'index.js') return file;
    }
    return null;
  }

  /// Lists what an unpacked package contains. Cheap, no code is executed, and
  /// this is what answers the Contract V4 question on a real module.
  static Future<PackageContents> inspect(String installPath) async {
    final files = <String>[];
    final dir = Directory(installPath);
    if (await dir.exists()) {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          files.add(p.relative(entity.path, from: installPath));
        }
      }
    }
    return PackageContents(files);
  }
}

/// The file list of an installed package, summarised for humans.
class PackageContents {
  PackageContents(this.files);

  final List<String> files;

  Map<String, int> get extensions {
    final counts = <String, int>{};
    for (final file in files) {
      var ext = p.extension(file).toLowerCase();
      if (ext.isEmpty) ext = '(none)';
      counts[ext] = (counts[ext] ?? 0) + 1;
    }
    return counts;
  }

  bool get hasNativeCode => files.any((f) {
        final lower = f.toLowerCase();
        return lower.endsWith('.dex') ||
            lower.endsWith('.so') ||
            lower.endsWith('.jar') ||
            lower.endsWith('.apk');
      });

  bool get hasJavaScript =>
      files.any((f) => f.toLowerCase().endsWith('.js'));

  String get summary => extensions.entries
      .map((e) => '${e.key} x${e.value}')
      .join(', ');

  String describeNoEntry(String moduleName) {
    if (hasNativeCode) {
      return '$moduleName ships native code (${summary}). This is a DEX/native '
          'module: no JavaScript engine can execute it, so it needs an Android '
          'host that loads it as code. See docs/CONTRACT-V4.md, outcome B.';
    }
    if (hasJavaScript) {
      return '$moduleName contains JavaScript but no recognisable entry point '
          '(${summary}). Open the Modules screen to see the file list.';
    }
    return '$moduleName contains no JavaScript entry point (${summary}). Its '
        'contract is unknown, so this client cannot run it yet.';
  }
}
