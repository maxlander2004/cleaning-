import 'package:flutter_test/flutter_test.dart';
import 'package:vesper_player/core/downloads/size_probe.dart';
import 'package:vesper_player/core/format.dart';

void main() {
  test('parseContentRangeTotal', () {
    expect(parseContentRangeTotal('bytes 0-0/1500000000'), 1500000000);
    expect(parseContentRangeTotal('bytes 0-0/*'), isNull);
    expect(parseContentRangeTotal(null), isNull);
  });

  test('parseSizeLabel', () {
    expect(parseSizeLabel('720p - 1.4 GB'), (1.4 * 1024 * 1024 * 1024).round());
    expect(parseSizeLabel('no size here'), isNull);
  });

  test('estimateHlsSizeFromText', () {
    const master = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720
720p.m3u8
''';
    const variant = '''#EXTM3U
#EXTINF:10.0,
seg1.ts
#EXTINF:10.0,
seg2.ts
''';
    final total = estimateHlsSizeFromText(
      masterText: master,
      variantText: variant,
      quality: '720',
    );
    // 2000000/8 * 20 = 5,000,000
    expect(total, 5000000);
  });

  test('formatBytes', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(1500000000), '1.4 GB');
  });
}