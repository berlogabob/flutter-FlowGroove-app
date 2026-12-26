// The lowest build that may still be used. The owner sets the number field
// `minBuild` in appConfig/minVersion; no value, no network and any failure
// block nobody.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth/auth_provider.dart';
import '../utils/app_version.dart';
import 'connectivity_service.dart';

const minVersionDocument = 'appConfig/minVersion';

/// Read once at start: on the web a later read would describe the server's
/// build, not the running one.
final runningBuildProvider = FutureProvider<int?>(
  (ref) => loadAppBuildNumber(),
);

/// Asked at start and at sign-in, never on return to an open app: that could
/// close the songs of somebody on stage.
final minVersionProvider = FutureProvider<num?>((ref) async {
  final uid = ref.watch(currentUserProvider.select((user) => user.value?.uid));
  if (uid == null) return null;
  try {
    final snapshot = await ref
        .watch(firebaseFirestoreProvider)
        .collection('appConfig')
        .doc('minVersion')
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 10));
    final value = snapshot.data()?['minBuild'];
    return value is num && value.isFinite ? value : null;
  } catch (_) {
    return null;
  }
});

final updateRequiredProvider = Provider<bool>((ref) {
  final build = ref.watch(runningBuildProvider).value;
  final user = ref.watch(currentUserProvider).value;
  if (build == null || user == null || ref.watch(offlineProvider)) {
    return false;
  }
  final minimum = ref.watch(minVersionProvider).value;
  return minimum != null && build < minimum;
});
