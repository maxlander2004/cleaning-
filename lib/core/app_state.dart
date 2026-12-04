import 'dart:async';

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

  bool loadingCatalogue = false;
  String? catalogueError;
  String appVersion = '0.1.0';

  ModuleRuntime? _runtime;
  InstalledModule? _runtimeModule;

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
    } on Object catch (error) {
      snapshot = null;
      catalogueError = error.toString();
    } finally {
      loadingCatalogue = false;
      notifyListeners();
    }
  }

  Future<InstalledModule> installModule(CatalogueModule module) async {
    final result = await installer.install(
      module,
      appVersion: appVersion,
      allowIncompatible: allowIncompatible,
    );
    installed = await db.installedModules();
    notifyListeners();
    return result;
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
      payload: '{}',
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
        itemKey: '$moduleId:$itemId',
        moduleId: moduleId,
        title: title,
        source: source,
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
    await _chooseDownloadLocation(context, allowCancel: true);
    return true;
  }

  /// Lets the user change the download location from Settings at any time.
  Future<void> changeDownloadLocation(BuildContext context) async {
    await _chooseDownloadLocation(context, allowCancel: true);
  }

  Future<void> _chooseDownloadLocation(
    BuildContext context, {
    required bool allowCancel,
  }) async {
    final downloadsDir = await getDownloadsDirectory();
    if (!context.mounted) return;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: allowCancel,
      builder: (context) => SimpleDialog(
        title: const Text('Where should downloads be saved?'),
        children: [
          SimpleDialogOption(
            onPressed: downloadsDir == null
                ? null
                : () => Navigator.of(context).pop('downloads'),
            child: Text(
              downloadsDir == null
                  ? 'Downloads folder (not available on this device)'
                  : 'Downloads folder (recommended)\n${downloadsDir.path}',
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('app'),
            child: const Text('App storage (private)\nHidden from your file manager'),
          ),
        ],
      ),
    );
    String value = '';
    if (choice == 'downloads' && downloadsDir != null) {
      value = downloadsDir.path;
    }
    await setSetting(_kDownloadDir, value);
    await setSetting(_kDownloadDirChosen, '1');
  }

  Future<void> resetRepositoryUrl() async {
    await setSetting(_kRepositoryUrl, CatalogueClient.defaultRepositoryUrl);
    await refreshCatalogue();
  }

  Future<UpdateInfo?> checkForUpdate() async {
    try {
      pendingUpdate = await UpdateChecker(checkUrl: updateUrl).check();
    } on Object {
      pendingUpdate = null;
    }
    notifyListeners();
    return pendingUpdate;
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
