import 'package:flutter_test/flutter_test.dart';

import 'package:vesper_player/core/format.dart';

void main() {
  test('formatBytes', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1024), '1.0 KB');
    expect(formatBytes(1048576), '1.0 MB');
    expect(formatBytes(1500000000), '1.4 GB');
  });
}
