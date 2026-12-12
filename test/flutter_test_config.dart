import 'dart:async';

import 'package:flowgroove/screens/songs/components/collapsible_section.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs around every test file. Session memory that lives in statics must
/// not leak from one test into the next.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(CollapsibleSection.remembered.clear);
  await testMain();
}
