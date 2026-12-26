import 'dart:async';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

/// Crash reporting through Firebase Crashlytics (UX audit P0-11: crash-free
/// sessions is the first Happiness guardrail). Android and iOS only: the
/// plugin has no web implementation.
///
/// Collection follows the "share usage analytics" switch and stays off in
/// debug builds, so a developer's crashes never reach the dashboard.
class CrashReporting {
  CrashReporting._();

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Routes uncaught Flutter and platform errors to Crashlytics. Call once,
  /// after Firebase is initialized. Earlier handlers still run.
  static void install() {
    if (!supported) return;
    final crashlytics = FirebaseCrashlytics.instance;
    final previousFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      previousFlutter?.call(details);
      crashlytics.recordFlutterFatalError(details);
    };
    final previousPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      crashlytics.recordError(error, stack, fatal: true);
      return previousPlatform?.call(error, stack) ?? true;
    };
  }

  /// Logs an error the app handled itself. Consent and debug builds are
  /// covered by [setEnabled].
  static void record(Object error, StackTrace? stack) {
    debugPrint('Handled error: $error\n${stack ?? ''}');
    if (!supported) return;
    try {
      unawaited(
        FirebaseCrashlytics.instance
            .recordError(error, stack)
            .catchError((Object _) {}),
      );
    } catch (_) {
      // Firebase is not initialised (tests, very early start-up).
    }
  }

  /// Applies the user's consent. Off in debug builds whatever it says.
  static Future<void> setEnabled(bool enabled) async {
    if (!supported) return;
    try {
      await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(
        enabled && !kDebugMode,
      );
    } catch (e) {
      debugPrint('Crash reporting: $e');
    }
  }
}
