import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('only Android has a native backing engine', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        backingEngineAvailable,
        platform == TargetPlatform.android,
        reason: '$platform',
      );
    }
  });
}
