import '../db/app_database.dart';
import '../models.dart';

/// What the UI needs from a module, independent of how that module runs.
///
/// Everything above this interface only knows about [MediaItem],
/// [MediaDetail] and [StreamSource]. If Contract V4 turns out to be DEX, a
/// second implementation can replace [QuickJsModuleRuntime] without touching a
/// screen.
abstract class ModuleRuntime {
  Future<void> load(InstalledModule module);
  Future<void> dispose();

  Future<List<MediaItem>> home({int page = 1});
  Future<List<MediaItem>> search(String query, {int page = 1});
  Future<MediaDetail> detail(MediaItem item);
  Future<List<StreamSource>> sources(MediaItem item, {Episode? episode});

  /// One line describing how this runtime is executing the module, shown in
  /// the Modules screen so the state is never a mystery.
  String get describe;
}

class ModuleRuntimeException implements Exception {
  ModuleRuntimeException(this.message, {this.code = 'module_error'});

  /// Used for the honest answer: this client cannot run the module yet.
  ModuleRuntimeException.unimplemented(this.message) : code = 'unimplemented';

  final String message;
  final String code;

  @override
  String toString() => message;
}
