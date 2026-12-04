import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'catalogue/catalogue_client.dart';
import 'catalogue/module_installer.dart';
import 'db/app_database.dart';
import 'downloads/download_service.dart';
import 'models.dart';
import 'module/module_runtime.dart';
import 'module/webview_runtime.dart';
import 'update/update_checker.dart';

/// The single mutable place in the app.
///
/// Screens read this through `provider` and call methods on it; nothing else
/// holds a reference to the database, the queue or the module runtime.
class AppState extends ChangeNotifier {
  AppState({
    CatalogueClient? catalogueClient,
    DownloadService? downloadService,
    ModuleInstaller? moduleInstaller,
  })  : catalogue = catalogueClient ?? CatalogueClient(),
        downloads = downloadService ?? DownloadService(),
        installer = moduleInstaller ?? ModuleInstaller();

  static const String _kRepositoryUrl = 'repositoryUrl';
  static const String _kUpdateUrl = 'updateUrl';
  static const String _kWifiOnly = 'wifiOnly';
  static const String _kAllowIncompatible = 'allowIncompatible';
  static const String _kDefaultQuality = 'defaultQuality';
  static const String _kDownloadDir = 'downloadDir';
  static const String _kDownloadDirChosen = 'downloadDirChosen';

  final AppDatabase db = AppDatabase.instance;
  final CatalogueClient catalogue;
  final DownloadService downloads;
  final ModuleInstaller installer;

  CatalogueSnapshot? snapshot;
  List<InstalledModule> installed = const [];
  List<SavedItem> library = const [];
  List<DownloadEntry> downloadList = const [];
  Map<String, String> settings = const {};
  UpdateInfo? pendingUpdate;
  UpdateCheckResult? lastUpdateCheck;

  bool loadingCatalogue = false;
  String? catalogueError;
  String appVersion = '0.1.0';

  ModuleRuntime? _runtime;
  InstalledModule? _runtimeModule;
  final Set<String> _installingModules = <String>{};

  /// The currently loaded module runtime, exposed so the UI can keep its
  /// WebView attached to the widget tree (an unattached WebView never runs JS).
  ModuleRuntime? get currentRuntime => _runtime;
  StreamSubscription<void>? _downloadSubscription;

  String get repositoryUrl =>
      settings[_kRepositoryUrl] ?? CatalogueClient.defaultRepositoryUrl;
  String get updateUrl => settings[_kUpdateUrl] ?? UpdateChecker.defaultCheckUrl;
  bool get wifiOnly => settings[_kWifiOnly] == '1';
  bool get allowIncompatible => settings[_kAllowIncompatible] == '1';
  String get defaultQuality => settings[_kDefaultQuality] ?? '720';

  /// The directory downloads are written to. Empty means "use the default
  /// app storage location".
  String get downloadDir => settings[_kDownloadDir] ?? '';
  bool get hasChosenDownloadDir => settings[_kDownloadDirChosen] == '1';

  /// Catalogue entries that can actually be browsed: a release joined to a
  /// presentation entry.
  List<CatalogueModule> get browseable =>
      snapshot?.modules.where((m) => m.entry != null).toList(growable: false) ??
      const [];

  List<InstalledModule> get enabledModules =>
      installed.where((m) => m.enabled).toList(growable: false);

  Set<String> get installedIds => installed.map((m) => m.moduleId).toSet();

  Future<void> init({String? version}) async {
    if (version != null) appVersion = version;
    settings = await db.allSettings();
    installed = await db.installedModules();
    library = await db.savedItems();
    downloadList = await db.downloads();
    _downloadSubscription = downloads.changes.listen((_) {
      unawaited(_reloadDownloads());
    });
    notifyListeners();
    await refreshCatalogue();
  }

  Future<void> refreshCatalogue() async {
    loadingCatalogue = true;
    catalogueError = null;
    notifyListeners();
    try {
      snapshot = await catalogue.load(repositoryUrl);
      catalogueError = null;
    } on Object catch (error) {
      catalogueError = 'Catalogue refresh failed; showing last successful '
          'catalogue. $error';
    } finally {
      loadingCatalogue = false;
      notifyListeners();
    }
  }

  Future<InstalledModule> installModule(CatalogueModule module) async {
    if (_installingModules.contains(module.moduleId)) {
      throw StateError('Installation already in progress for ${module.moduleId}.');
    }
    _installingModules.add(module.moduleId);
    try {
      final result = await installer.install(
        module,
        appVersion: appVersion,
        allowIncompatible: allowIncompatible,
      );
      if (_runtimeModule?.moduleId == result.moduleId) {
        await _runtime?.dispose();
        _runtime = null;
        _runtimeModule = null;
      }
      installed = await db.installedModules();
      notifyListeners();
      return result;
    } finally {
      _installingModules.remove(module.moduleId);
    }
  }

  Future<void> uninstallModule(InstalledModule module) async {
    if (_runtimeModule?.moduleId == module.moduleId) {
      await _runtime?.dispose();
      _runtime = null;
      _runtimeModule = null;
    }
    await installer.uninstall(module);
    installed = await db.installedModules();
    notifyListeners();
  }

  Future<void> setModuleEnabled(InstalledModule module, bool enabled) async {
    await db.setModuleEnabled(module.moduleId, enabled);
    installed = await db.installedModules();
    notifyListeners();
  }

  Future<void> setModulePinned(InstalledModule module, bool pinned) async {
    await (db.db).then((d) => d.update(
          'modules',
          {'pinned': pinned ? 1 : 0},
          where: 'module_id = ?',
          whereArgs: [module.moduleId],
        ));
    installed = await db.installedModules();
    notifyListeners();
  }

  /// Loads (or reuses) the runtime for a module: the WebView host that runs the
  /// module's `index.js`. Throws [ModuleRuntimeException] with a readable reason
  /// when the package is broken or has no script.
  Future<ModuleRuntime> runtimeFor(InstalledModule module) async {
    final existing = _runtime;
    if (existing != null && _runtimeModule?.moduleId == module.moduleId) {
      return existing;
    }
    await existing?.dispose();
    final runtime = ModuleWebViewRuntime();
    // Expose the runtime (and its WebView controller) before loading so the
    // host widget mounts the WebView; otherwise the platform view is never
    // created and the module's JavaScript never runs.
    _runtime = runtime;
    _runtimeModule = module;
    notifyListeners();
    try {
      await WidgetsBinding.instance.endOfFrame;
      await runtime.load(module);
    } catch (error) {
      await runtime.dispose();
      if (_runtime == runtime) {
        _runtime = null;
        _runtimeModule = null;
      }
      notifyListeners();
      rethrow;
    }
    notifyListeners();
    return runtime;
  }

  Future<void> saveToLibrary({
    required String moduleId,
    required MediaItem item,
  }) async {
    await db.saveItem(
      key: '$moduleId:${item.id}',
      moduleId: moduleId,
      title: item.title,
      poster: item.poster,
      payload: jsonEncode(item.toJson()),
    );
    library = await db.savedItems();
    notifyListeners();
  }

  Future<void> removeFromLibrary(SavedItem item) async {
    await db.unsaveItem(item.key);
    library = await db.savedItems();
    notifyListeners();
  }

  bool isSaved(String moduleId, String itemId) =>
      library.any((e) => e.key == '$moduleId:$itemId');

  Future<int?> resumeFor(String moduleId, String itemId) =>
      db.resumePosition('$moduleId:$itemId');

  Future<void> saveProgress(
    String moduleId,
    String itemId,
    int positionMs,
    int durationMs,
  ) =>
      db.saveProgress('$moduleId:$itemId', positionMs, durationMs);

  Future<void> queueDownload({
    required String moduleId,
    required String itemId,
    required String title,
    required StreamSource source,
  }) =>
      downloads.enqueue(
        DownloadRequest(
          itemKey: '$moduleId:$itemId',
          moduleId: moduleId,
          title: title,
          source: source,
          directory: downloadDir,
          quality: defaultQuality,
          wifiOnly: wifiOnly,
        ),
      );

  Future<void> deleteDownload(DownloadEntry entry) async {
    await downloads.deleteDownload(entry);
    await _reloadDownloads();
  }

  Future<void> pauseDownload(DownloadEntry entry) async {
    final id = entry.id;
    if (id == null) return;
    await downloads.pause(id);
    await _reloadDownloads();
  }

  Future<void> resumeDownload(DownloadEntry entry) async {
    final id = entry.id;
    if (id == null) return;
    await downloads.resume(id);
    await _reloadDownloads();
  }

  Future<int> pruneDownloads() async {
    final removed = await downloads.pruneOrphans();
    await _reloadDownloads();
    return removed;
  }

  Future<List<({String query, DateTime time, String? key})>> searchHistory() =>
      db.searchHistory();

  Future<void> addSearchHistory(String query, {String? cacheKey}) =>
      db.addSearchHistory(query, cacheKey: cacheKey);

  Future<void> deleteSearchHistory(String query) => db.deleteSearchHistory(query);

  Future<void> clearSearchHistory() => db.clearSearchHistory();

  Set<String> get selectedSearchPlugins {
    final raw = settings['search.selectedPlugins'];
    if (raw == null || raw.isEmpty) return <String>{};
    return raw.split(',').where((e) => e.isNotEmpty).toSet();
  }

  Set<String> get selectedSearchTypes {
    final raw = settings['search.selectedTypes'];
    if (raw == null || raw.isEmpty) return {'movie', 'series', 'anime'};
    return raw.split(',').where((e) => e.isNotEmpty).toSet();
  }

  Future<void> saveSearchSelection(Set<String> plugins, Set<String> types) async {
    await setSetting('search.selectedPlugins', plugins.join(','));
    await setSetting('search.selectedTypes', types.join(','));
  }

  bool get advancedSearch => settings['search.advanced'] != '0';
  bool get searchSuggestions => settings['search.suggestions'] != '0';

  String get tmdbApiKey {
    const fromEnv = String.fromEnvironment('TMDB_API_KEY');
    if (fromEnv.isNotEmpty) return fromEnv;
    return settings['tmdbApiKey'] ?? '';
  }

  Future<void> setSetting(String key, String value) async {
    await db.setSetting(key, value);
    settings = await db.allSettings();
    notifyListeners();
  }

  /// Ensures the user has picked a download location at least once. Returns
  /// false only when the user cancels the very first prompt and we should not
  /// proceed with a download.
  Future<bool> ensureDownloadLocation(BuildContext context) async {
    if (hasChosenDownloadDir) return true;
    return _chooseDownloadLocation(context, allowCancel: true);
  }

  /// Lets the user change the download location from Settings at any time.
  Future<void> changeDownloadLocation(BuildContext context) async {
    await _chooseDownloadLocation(context, allowCancel: true);
  }

  Future<bool> _chooseDownloadLocation(
    BuildContext context, {
    required bool allowCancel,
  }) async {
    final externalDir = await getExternalStorageDirectory();
    final publicDownloadsDir = await getDownloadsDirectory();
    if (!context.mounted) return false;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: allowCancel,
      builder: (context) => SimpleDialog(
        title: const Text('Where should downloads be saved?'),
        children: [
          SimpleDialogOption(
            onPressed: externalDir == null
                ? null
                : () => Navigator.of(context).pop('external'),
            child: Text(
              externalDir == null
                  ? 'External storage (not available)'
                  : 'External storage (recommended)\n${externalDir.path}',
            ),
          ),
          if (publicDownloadsDir != null)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop('downloads'),
              child: Text('Public Downloads (advanced)\n${publicDownloadsDir.path}'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('app'),
            child: const Text('App storage (private)\nHidden from your file manager'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('custom'),
            child: const Text('Custom folder...\nType a path you created yourself'),
          ),
        ],
      ),
    );
    if (choice == null) return false;
    String value = '';
    if (choice == 'custom') {
      final controller = TextEditingController(text: downloadDir);
      final entered = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Custom download folder'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: '/storage/emulated/0/MyDownloads',
              helperText: 'Create the folder first, or enter a new path to create it.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text),
              child: const Text('Use'),
            ),
          ],
        ),
      );
      if (entered == null || entered.trim().isEmpty) return false;
      final dir = Directory(entered.trim());
      try {
        if (!await dir.exists()) await dir.create(recursive: true);
      } catch (_) {
        return false;
      }
      value = dir.path;
    } else if (choice == 'external' && externalDir != null) {
      value = externalDir.path;
    } else if (choice == 'downloads' && publicDownloadsDir != null) {
      value = publicDownloadsDir.path;
    } else if (choice == 'app') {
      value = '';
    } else {
      return false;
    }
    await setSetting(_kDownloadDir, value);
    await setSetting(_kDownloadDirChosen, '1');
    return true;
  }

  Future<void> resetRepositoryUrl() async {
    await setSetting(_kRepositoryUrl, CatalogueClient.defaultRepositoryUrl);
    await refreshCatalogue();
  }

  Future<UpdateCheckResult> checkForUpdate() async {
    final result = await UpdateChecker(checkUrl: updateUrl).check();
    lastUpdateCheck = result;
    pendingUpdate = result is UpdateAvailable ? result.info : null;
    notifyListeners();
    return result;
  }

  Future<String?> _reloadDownloads() async {
    downloadList = await db.downloads();
    notifyListeners();
    return null;
  }

  @override
  void dispose() {
    _downloadSubscription?.cancel();
    _runtime?.dispose();
    downloads.dispose();
    super.dispose();
  }
}
