import 'dart:io';

/// Free bytes on the volume that holds [path], or null when the device will
/// not tell us. Android ships `df`, so this needs no platform channel and no
/// extra dependency.
Future<int?> freeBytesOn(String path) async {
  final candidates = <List<String>>[
    ['-k', path],
    ['-P', '-k', path],
  ];
  for (final args in candidates) {
    try {
      final result = await Process.run('df', args);
      if (result.exitCode != 0) continue;
      final text = (result.stdout is String) ? result.stdout as String : '';
      final lines = text
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      if (lines.length < 2) continue;
      final cols = lines.last.trim().split(RegExp(r'\s+'));
      if (cols.length < 4) continue;
      // Filesystem 1K-blocks Used Available Use% Mounted-on
      final availableKb = int.tryParse(cols[3]);
      if (availableKb == null) continue;
      return availableKb * 1024;
    } on Object {
      // Try the next form, then give up quietly.
    }
  }
  return null;
}
