import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import '../services/api/web_config.stub.dart'
    if (dart.library.html) '../services/api/web_config.web.dart';

/// Secure Environment Config Loader
///
/// This provides a unified way to load environment variables across platforms:
/// - **Web**: Uses public-only window.env (injected at runtime via config.js)
/// - **Android/iOS/Desktop**: Uses compile-time dart-defines
///
/// SECURITY:
/// - assets/env.json is retired as an app runtime source
/// - For web, use config.js injected at deployment time
/// - For non-web, pass values via flutter --dart-define / --dart-define-from-file
///
/// Setup Instructions:
/// 1. Generate web/config.js from web/config.template.js for web deploys
/// 2. Pass FIREBASE_API_KEY via dart-defines for non-web builds
/// 3. NEVER commit generated config.js or secret-bearing local env files
class EnvConfig {
  factory EnvConfig() => _instance;

  EnvConfig._internal();

  static final EnvConfig _instance = EnvConfig._internal();

  /// Get an environment variable by key
  /// Returns empty string if not found
  String get(String key, {String defaultValue = ''}) {
    if (kIsWeb) {
      // Web: Try window.env first (injected at runtime)
      try {
        final fromWeb = _getFromWebConfig(key);
        if (fromWeb.isNotEmpty && !isPlaceholder(fromWeb)) {
          return fromWeb;
        }
      } catch (e) {
        // Web config not available
      }
    } else {
      final fromDartDefine = _getFromDartDefine(key);
      if (fromDartDefine.isNotEmpty && !isPlaceholder(fromDartDefine)) {
        return fromDartDefine;
      }
    }

    return defaultValue;
  }

  /// Get Firebase API Key
  String get firebaseApiKey => get('FIREBASE_API_KEY');

  // SPOTIFY_CLIENT_ID / SPOTIFY_CLIENT_SECRET / SPOTIFY_PROXY_URL / API_PROXY_URL
  // are deliberately absent. Spotify, Deezer and lyrics.ovh are reached only
  // through the lookupTrackMetadata callable now, so the client holds no
  // third-party credential and needs no CORS shim. Do not re-add them: a client
  // secret in the bundle is a published secret.

  // TWITTER_API_KEY / TWITTER_API_SECRET / TELEGRAM_BOT_TOKEN are no longer
  // read from dart-defines either. They were compiled into every mobile build
  // that had them in .env (and the release workflow put them there), and
  // anything compiled into an APK can be pulled out of it. The bot token in
  // particular lets anyone drive the FlowGroove bot. The bot runs in Cloud
  // Functions with its own config; nothing in the app ever used these, so the
  // getters stay only as always-empty stubs. Do not wire them back up.

  /// Always empty: Twitter credentials never ship in the client.
  String get twitterApiKey => '';

  /// Always empty: Twitter credentials never ship in the client.
  String get twitterApiSecret => '';

  /// Track analysis is disabled on the client until it moves behind a backend.
  String get trackAnalysisApiKey => '';

  /// Always empty: the bot token lives only in Cloud Functions config.
  String get telegramBotToken => '';

  /// Check if Twitter credentials are configured
  bool get isTwitterConfigured {
    if (kIsWeb) {
      return false;
    }
    return twitterApiKey.isNotEmpty &&
        twitterApiSecret.isNotEmpty &&
        !isPlaceholder(twitterApiKey) &&
        !isPlaceholder(twitterApiSecret);
  }

  /// Check if Firebase is configured
  bool get isFirebaseConfigured {
    return firebaseApiKey.isNotEmpty && !isPlaceholder(firebaseApiKey);
  }

  // Helper: Get value from window.env (web only)
  String _getFromWebConfig(String key) {
    if (kIsWeb) {
      // Actually call the web implementation to read window.env
      return getWebConfig(key);
    }
    return '';
  }

  // Helper: Get value from compile-time dart-defines (non-web only).
  String _getFromDartDefine(String key) {
    switch (key) {
      case 'FIREBASE_API_KEY':
        return const String.fromEnvironment('FIREBASE_API_KEY');
      default:
        return '';
    }
  }

  // Is this a value nobody has filled in yet?
  @visibleForTesting
  static bool isPlaceholder(String value) {
    return value.isEmpty ||
        value.contains('REPLACE_ME') ||
        value.contains('your_') ||
        value.contains('YOUR_') ||
        value == 'none';
  }
}

// Global instance for easy access
final env = EnvConfig();
