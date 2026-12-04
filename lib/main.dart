import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/app_state.dart';
import 'core/plugin/plugin_manager.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // libmpv backs every player in the app; it must be initialised once.
  MediaKit.ensureInitialized();

  final state = AppState();
  final plugins = PluginManager(state: state);
  var version = '0.1.0';
  try {
    final info = await PackageInfo.fromPlatform();
    version = info.version;
  } on Object {
    // Package metadata is unavailable in some test runners; the default is
    // good enough for the version gate on module installs.
  }

  try {
    await state.init(version: version);
    await plugins.init();
    runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: state),
          ChangeNotifierProvider.value(value: plugins),
        ],
        child: const SynthraApp(),
      ),
    );
  } on Object catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Startup failed: $error\n\nPlease restart the app.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
