import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// A module that has been unpacked on disk and registered.
class InstalledModule {
  const InstalledModule({
    required this.moduleId,
    required this.name,
    required this.installPath,
    required this.installedAt,
    this.familyId = '',
    this.version = '0',
    this.category = 'Other',
    this.iconUrl = '',
    this.contentType = 'video',
    this.sha256,
    this.enabled = true,
    this.pinned = false,
  });

  final String moduleId;
  final String familyId;
  final String name;
  final String version;
  final String category;
  final String iconUrl;
  final String contentType;
  final String installPath;
  final String? sha256;
  final bool enabled;
  final bool pinned;
  final DateTime installedAt;

  InstalledModule copyWith({bool? enabled, bool? pinned}) => InstalledModule(
        moduleId: moduleId,
        familyId: familyId,
        name: name,
        version: version,
        category: category,
        iconUrl: iconUrl,
        contentType: contentType,
        installPath: installPath,
        sha256: sha256,
        enabled: enabled ?? this.enabled,
        pinned: pinned ?? this.pinned,
        installedAt: installedAt,
      );

  Map<String, Object?> toRow() => {
        'module_id': moduleId,
        'family_id': familyId,
        'name': name,
        'version': version,
        'category': category,
        'icon_url': iconUrl,
        'content_type': contentType,
        'install_path': installPath,
        'sha256': sha256,
        'enabled': enabled ? 1 : 0,
        'pinned': pinned ? 1 : 0,
        'installed_at': installedAt.millisecondsSinceEpoch,
      };

  factory InstalledModule.fromRow(Map<String, Object?> row) => InstalledModule(
        moduleId: row['module_id'] as String,
        familyId: (row['family_id'] as String?) ?? '',
        name: (row['name'] as String?) ?? '',
        version: (row['version'] as String?) ?? '0',
        category: (row['category'] as String?) ?? 'Other',
        iconUrl: (row['icon_url'] as String?) ?? '',
        contentType: (row['content_type'] as String?) ?? 'video',
        installPath: (row['install_path'] as String?) ?? '',
        sha256: row['sha256'] as String?,
        enabled: (row['enabled'] as int?) == 1,
        pinned: (row['pinned'] as int?) == 1,
        installedAt: DateTime.fromMillisecondsSinceEpoch(
          (row['installed_at'] as int?) ?? 0,
        ),
      );
}

/// A title the user saved to the library.
class SavedItem {
  const SavedItem({
    required this.key,
    required this.moduleId,
    required this.title,
    required this.payload,
    required this.addedAt,
    this.poster,
  });

  final String key;
  final String moduleId;
  final String title;
  final String? poster;
  final String payload;
  final DateTime addedAt;

  factory SavedItem.fromRow(Map<String, Object?> row) => SavedItem(
        key: row['item_key'] as String,
        moduleId: (row['module_id'] as String?) ?? '',
        title: (row['title'] as String?) ?? '',
        poster: row['poster'] as String?,
        payload: (row['payload'] as String?) ?? '{}',
        addedAt: DateTime.fromMillisecondsSinceEpoch(
          (row['added_at'] as int?) ?? 0,
        ),
      );
}

/// One row of the download queue.
class DownloadEntry {
  const DownloadEntry({
    required this.key,
    required this.moduleId,
    required this.title,
    required this.url,
    required this.kind,
    required this.createdAt,
    this.id,
    this.quality = 'auto',
    this.status = 'queued',
    this.bytesDone = 0,
    this.bytesTotal = 0,
    this.localPath,
    this.error,
    this.headers = const {},
  });

  final int? id;
  final String key;
  final String moduleId;
  final String title;
  final String url;

  /// `file` or `hls`.
  final String kind;
  final String quality;

  /// `queued`, `running`, `done`, `failed` or `canceled`.
  final String status;
  final int bytesDone;
  final int bytesTotal;
  final String? localPath;
  final String? error;
  final Map<String, String> headers;
  final DateTime createdAt;

  double get progress =>
      bytesTotal <= 0 ? 0 : (bytesDone / bytesTotal).clamp(0.0, 1.0);

  DownloadEntry copyWith({
    int? id,
    String? status,
    int? bytesDone,
    int? bytesTotal,
    String? localPath,
    String? error,
  }) =>
      DownloadEntry(
        id: id ?? this.id,
        key: key,
        moduleId: moduleId,
        title: title,
        url: url,
        kind: kind,
        quality: quality,
        status: status ?? this.status,
        bytesDone: bytesDone ?? this.bytesDone,
        bytesTotal: bytesTotal ?? this.bytesTotal,
        localPath: localPath ?? this.localPath,
        error: error ?? this.error,
        headers: headers,
        createdAt: createdAt,
      );

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'item_key': key,
        'module_id': moduleId,
        'title': title,
        'url': url,
        'kind': kind,
        'quality': quality,
        'status': status,
        'bytes_done': bytesDone,
        'bytes_total': bytesTotal,
        'local_path': localPath,
        'error': error,
        'headers': headers.entries.map((e) => '${e.key}\u0001${e.value}').join('\u0002'),
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory DownloadEntry.fromRow(Map<String, Object?> row) {
    final rawHeaders = (row['headers'] as String?) ?? '';
    final headers = <String, String>{};
    for (final pair in rawHeaders.split('\u0002')) {
      final bits = pair.split('\u0001');
      if (bits.length == 2) headers[bits[0]] = bits[1];
    }
    return DownloadEntry(
      id: row['id'] as int?,
      key: (row['item_key'] as String?) ?? '',
      moduleId: (row['module_id'] as String?) ?? '',
      title: (row['title'] as String?) ?? '',
      url: (row['url'] as String?) ?? '',
      kind: (row['kind'] as String?) ?? 'file',
      quality: (row['quality'] as String?) ?? 'auto',
      status: (row['status'] as String?) ?? 'queued',
      bytesDone: (row['bytes_done'] as int?) ?? 0,
      bytesTotal: (row['bytes_total'] as int?) ?? 0,
      localPath: row['local_path'] as String?,
      error: row['error'] as String?,
      headers: headers,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at'] as int?) ?? 0,
      ),
    );
  }
}

/// One file, five tables. Raw SQL rather than drift so the project compiles
/// without a code-generation step; see README.
class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  Database? _db;

  Future<Database> get db async {
    final existing = _db;
    if (existing != null) return existing;
    final path = await getDatabasesPath();
    final opened = await openDatabase(
      p.join(path, 'synthetiq.db'),
      version: 2,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    _db = opened;
    return opened;
  }

  Future<void> _onCreate(Database d, int version) async {
    await d.execute('''
      CREATE TABLE modules (
        module_id TEXT PRIMARY KEY,
        family_id TEXT,
        name TEXT,
        version TEXT,
        category TEXT,
        icon_url TEXT,
        content_type TEXT,
        install_path TEXT,
        sha256 TEXT,
        enabled INTEGER NOT NULL DEFAULT 1,
        pinned INTEGER NOT NULL DEFAULT 0,
        installed_at INTEGER NOT NULL
      )
    ''');
    await d.execute('''
      CREATE TABLE library (
        item_key TEXT PRIMARY KEY,
        module_id TEXT,
        title TEXT,
        poster TEXT,
        payload TEXT,
        added_at INTEGER NOT NULL
      )
    ''');
    await d.execute('''
      CREATE TABLE progress (
        item_key TEXT PRIMARY KEY,
        position_ms INTEGER NOT NULL,
        duration_ms INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await d.execute('''
      CREATE TABLE downloads (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_key TEXT,
        module_id TEXT,
        title TEXT,
        url TEXT,
        kind TEXT,
        quality TEXT,
        status TEXT,
        bytes_done INTEGER DEFAULT 0,
        bytes_total INTEGER DEFAULT 0,
        local_path TEXT,
        error TEXT,
        headers TEXT,
        created_at INTEGER NOT NULL
      )
    ''');
    await d.execute('''
      CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT)
    ''');
    await d.execute('''
      CREATE TABLE search_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        query TEXT NOT NULL,
        searched_at INTEGER NOT NULL,
        cache_key TEXT
      )
    ''');
  }

  Future<void> _onUpgrade(Database d, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await d.execute('ALTER TABLE modules ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0');
      } on Object {
        // Column may already exist; ignore.
      }
      await d.execute('''
        CREATE TABLE IF NOT EXISTS search_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          query TEXT NOT NULL,
          searched_at INTEGER NOT NULL,
          cache_key TEXT
        )
      ''');
    }
  }

  Future<List<InstalledModule>> installedModules() async {
    final rows = await (await db).query('modules', orderBy: 'name COLLATE NOCASE');
    return rows.map(InstalledModule.fromRow).toList(growable: false);
  }

  Future<InstalledModule?> module(String moduleId) async {
    final rows = await (await db)
        .query('modules', where: 'module_id = ?', whereArgs: [moduleId], limit: 1);
    return rows.isEmpty ? null : InstalledModule.fromRow(rows.first);
  }

  Future<void> upsertModule(InstalledModule module) async {
    await (await db).insert(
      'modules',
      module.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> setModuleEnabled(String moduleId, bool enabled) async {
    await (await db).update(
      'modules',
      {'enabled': enabled ? 1 : 0},
      where: 'module_id = ?',
      whereArgs: [moduleId],
    );
  }

  Future<void> deleteModule(String moduleId) async {
    await (await db)
        .delete('modules', where: 'module_id = ?', whereArgs: [moduleId]);
  }

  Future<List<SavedItem>> savedItems() async {
    final rows = await (await db).query('library', orderBy: 'added_at DESC');
    return rows.map(SavedItem.fromRow).toList(growable: false);
  }

  Future<void> saveItem({
    required String key,
    required String moduleId,
    required String title,
    required String payload,
    String? poster,
  }) async {
    await (await db).insert(
      'library',
      {
        'item_key': key,
        'module_id': moduleId,
        'title': title,
        'poster': poster,
        'payload': payload,
        'added_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> unsaveItem(String key) async {
    await (await db).delete('library', where: 'item_key = ?', whereArgs: [key]);
  }

  Future<void> saveProgress(String key, int positionMs, int durationMs) async {
    await (await db).insert(
      'progress',
      {
        'item_key': key,
        'position_ms': positionMs,
        'duration_ms': durationMs,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int?> resumePosition(String key) async {
    final rows = await (await db).query(
      'progress',
      where: 'item_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['position_ms'] as int?;
  }

  Future<int> enqueueDownload(DownloadEntry entry) async {
    final row = Map<String, Object?>.from(entry.toRow())..remove('id');
    return (await db).insert('downloads', row);
  }

  Future<void> updateDownload(DownloadEntry entry) async {
    final id = entry.id;
    if (id == null) return;
    final row = Map<String, Object?>.from(entry.toRow())..remove('id');
    await (await db).update('downloads', row, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<DownloadEntry>> downloads() async {
    final rows = await (await db).query('downloads', orderBy: 'created_at DESC');
    return rows.map(DownloadEntry.fromRow).toList(growable: false);
  }

  Future<DownloadEntry?> nextQueued() async {
    final rows = await (await db).query(
      'downloads',
      where: 'status = ?',
      whereArgs: ['queued'],
      orderBy: 'created_at ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : DownloadEntry.fromRow(rows.first);
  }

  Future<void> deleteDownload(int id) async {
    await (await db).delete('downloads', where: 'id = ?', whereArgs: [id]);
  }

  Future<String?> setting(String key) async {
    final rows = await (await db)
        .query('kv', where: 'k = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['v'] as String?;
  }

  Future<void> setSetting(String key, String value) async {
    await (await db).insert(
      'kv',
      {'k': key, 'v': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, String>> allSettings() async {
    final rows = await (await db).query('kv');
    return {
      for (final row in rows)
        (row['k'] as String): (row['v'] as String?) ?? '',
    };
  }

  Future<void> addSearchHistory(String query, {String? cacheKey}) async {
    if (query.trim().isEmpty) return;
    await (await db).insert('search_history', {
      'query': query.trim(),
      'searched_at': DateTime.now().millisecondsSinceEpoch,
      'cache_key': cacheKey,
    });
    // Keep newest 50.
    await (await db).rawDelete(
      'DELETE FROM search_history WHERE id NOT IN (SELECT id FROM search_history ORDER BY searched_at DESC LIMIT 50)',
    );
  }

  Future<List<({String query, DateTime time, String? key})>> searchHistory() async {
    final rows = await (await db).query('search_history', orderBy: 'searched_at DESC');
    return rows
        .map((r) => (
              query: (r['query'] as String?) ?? '',
              time: DateTime.fromMillisecondsSinceEpoch((r['searched_at'] as int?) ?? 0),
              key: r['cache_key'] as String?,
            ))
        .toList(growable: false);
  }

  Future<void> deleteSearchHistory(String query) async {
    await (await db).delete('search_history', where: 'query = ?', whereArgs: [query]);
  }

  Future<void> clearSearchHistory() async {
    await (await db).delete('search_history');
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
