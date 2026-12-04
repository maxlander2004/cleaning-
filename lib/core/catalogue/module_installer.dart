import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db/app_database.dart';
import '../models.dart';
import 'catalogue_client.dart';

class InstallException implements Exception {
  InstallException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Downloads, verifies, unpacks and registers one module.
///
/// The checksum is compared in memory before a single byte is written, so a
/// tampered or half-published zip never reaches the modules directory.
class ModuleInstaller {
  ModuleInstaller({CatalogueClient? client, AppDatabase? database})
      : _client = client ?? CatalogueClient(),
        _db = database ?? AppDatabase.instance;

  final CatalogueClient _client;
  final AppDatabase _db;

  Future<Directory> modulesRoot() async {
    final base = await getApplicationSupportDirectory();
    final root = Directory(p.join(base.path, 'modules'));
    if (!await root.exists()) await root.create(recursive: true);
    return root;
  }

  Future<InstalledModule> install(
    CatalogueModule module, {
    required String appVersion,
    bool allowIncompatible = false,
    void Function(double progress)? onProgress,
  }) async {
    final expected = module.checksum;
    if (expected == null) {
      throw InstallException(
        '${module.title} publishes no checksum. Refusing to install '
        'unverified code.',
      );
    }
    if (module.checksumConflict) {
      throw InstallException(
        'The repository publishes two different checksums for '
        '${module.title}. Wait for it to finish publishing.',
      );
    }

    onProgress?.call(0.05);
    final bytes = await _client.fetchPackage(module.release.packageUrl);
    onProgress?.call(0.55);

    final actual = sha256.convert(bytes).toString();
    if (actual != expected) {
      throw InstallException(
        'Checksum mismatch for ${module.fileName}. Expected $expected, got '
        '$actual. Nothing was installed.',
      );
    }

    late final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } on Object catch (error) {
      throw InstallException('${module.fileName} is not a readable zip: $error');
    }

    // The real compatibility question is the contract the code calls, not the
    // catalogue's app numbering. Read it from the zip before writing anything.
    final contract = _contractVersionOf(archive);
    if (contract != null &&
        contract > kSupportedContractVersion &&
        !allowIncompatible) {
      throw InstallException(
        '${module.title} is built for module contract v$contract and this '
        'build hosts v$kSupportedContractVersion. Enable "allow incompatible '
        'modules" in Settings if you accept the risk.',
      );
    }

    final root = await modulesRoot();
    final targetDir = p.join(
      root.path,
      _safeSegment(module.moduleId.isEmpty ? module.title : module.moduleId),
      _safeSegment(module.version),
    );
    final target = Directory(targetDir);
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);

    final written = <String>[];
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final name = entry.name;
      // Zip-slip guard: nothing may escape the module directory.
      if (p.isAbsolute(name) || name.split('/').contains('..')) continue;
      final outFile = File(p.join(targetDir, name));
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(entry.content as List<int>, flush: true);
      written.add(name);
    }
    onProgress?.call(0.9);

    if (written.isEmpty) {
      await target.delete(recursive: true);
      throw InstallException('${module.fileName} unpacked to no files.');
    }

    // Keep a record of what shipped, so a module that misbehaves can be traced
    // back to the exact package that was installed.
    await File(p.join(targetDir, 'install.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'moduleId': module.moduleId,
        'familyId': module.release.familyId,
        'identity': module.release.identity,
        'version': module.version,
        'contentType': module.contentType,
        'minAppVersion': module.release.minAppVersion,
        'contractVersion': contract,
        'installedByAppVersion': appVersion,
        'packageUrl': module.release.packageUrl,
        'sha256': actual,
        'signature': module.release.signature,
        'signatureVerified': false,
        'installedAt': DateTime.now().toIso8601String(),
        'files': written,
      }),
    );

    final installed = InstalledModule(
      moduleId: module.moduleId.isEmpty ? module.title : module.moduleId,
      familyId: module.release.familyId,
      name: module.title,
      version: module.version,
      category: module.category,
      iconUrl: module.iconUrl,
      contentType: module.contentType,
      installPath: targetDir,
      sha256: actual,
      enabled: true,
      installedAt: DateTime.now(),
    );
    await _db.upsertModule(installed);
    onProgress?.call(1);
    return installed;
  }

  Future<void> uninstall(InstalledModule module) async {
    final dir = Directory(module.installPath);
    if (await dir.exists()) {
      final root = await modulesRoot();
      // Only ever delete inside our own modules directory.
      if (p.isWithin(root.path, dir.path)) {
        await dir.delete(recursive: true);
      }
    }
    await _db.deleteModule(module.moduleId);
  }

  static String _safeSegment(String value) =>
      value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  /// The `contractVersion` declared by the zip's shallowest `module.json`.
  /// Returns null when the package ships no manifest, so an unreadable module
  /// is not refused for the wrong reason.
  static int? _contractVersionOf(Archive archive) {
    ArchiveFile? manifest;
    for (final entry in archive) {
      if (!entry.isFile) continue;
      if (p.basename(entry.name) != 'module.json') continue;
      if (manifest == null || entry.name.length < manifest.name.length) {
        manifest = entry;
      }
    }
    if (manifest == null) return null;
    try {
      final decoded = jsonDecode(utf8.decode(manifest.content as List<int>));
      if (decoded is! Map) return null;
      final value = decoded['contractVersion'] ?? decoded['contract_version'];
      if (value is num) return value.toInt();
      return int.tryParse('$value');
    } on Object {
      return null;
    }
  }
}
