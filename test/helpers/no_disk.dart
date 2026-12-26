import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Widget tests have no storage plugin, and a question nobody answers never
/// returns under fake time. Answer "no folder", as on a device without a disk,
/// so unsent takes are held in memory.
void withoutDisk() {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null),
  );
  tearDown(
    () => TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
}
