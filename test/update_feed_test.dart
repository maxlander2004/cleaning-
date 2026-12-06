import 'package:flutter_test/flutter_test.dart';
import 'package:vesper_player/core/update/update_checker.dart';

void main() {
  test('releaseTagsFromFeed reads tags newest first', () {
    const atom = '''<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Release notes from vesper-player</title>
  <entry>
    <title>v0.1.56</title>
    <link rel="alternate" href="https://github.com/maxlander2004/vesper-player/releases/tag/v0.1.56"/>
  </entry>
  <entry>
    <title>v0.1.55</title>
    <link rel="alternate" href="https://github.com/maxlander2004/vesper-player/releases/tag/v0.1.55"/>
  </entry>
</feed>''';
    expect(releaseTagsFromFeed(atom), ['v0.1.56', 'v0.1.55']);
  });

  test('default update manifest points at the renamed repository', () {
    expect(UpdateChecker.defaultCheckUrl, contains('/vesper-player/releases/latest'));
    expect(UpdateChecker.releasesFeedUrl, contains('/vesper-player/releases.atom'));
  });
}
