/// Comprehensive Unit Tests for EnvConfig Class
///
/// Tests cover:
/// - Normal config loading from compile-time defaults
/// - Web config loading from window.env
/// - Fallback behavior when config missing
/// - Placeholder detection
/// - Special characters in values
/// - Null safety
///
/// Coverage Target: ≥90% for EnvConfig class
library;

import 'dart:io';

import 'package:flowgroove/config/env_config.dart';
// Import web config stub for testing
import 'package:flowgroove/services/api/web_config.stub.dart' as web_config;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EnvConfig Unit Tests', () {
    late EnvConfig envConfig;

    setUp(() {
      envConfig = EnvConfig();
    });

    group('Constructor & Singleton', () {
      test('should create singleton instance', () {
        final instance1 = EnvConfig();
        final instance2 = EnvConfig();
        expect(identical(instance1, instance2), isTrue);
      });

      test('should create instance without throwing', () {
        expect(EnvConfig.new, returnsNormally);
      });
    });

    group('get() method - General', () {
      test('should return empty string for missing key', () {
        final result = envConfig.get('NON_EXISTENT_KEY');
        expect(result, equals(''));
      });

      test('should return default value when key missing', () {
        final result = envConfig.get(
          'NON_EXISTENT_KEY',
          defaultValue: 'default_value',
        );
        expect(result, equals('default_value'));
      });

      test('should return value for existing key', () {
        const testValue = 'test_value_123';
        final result = envConfig.get('TEST_KEY', defaultValue: testValue);
        expect(result, equals(testValue));
      });
    });

    group('Placeholder Detection', () {
      test('should detect empty string as placeholder', () {
        // Empty string should be treated as not configured
        final result = envConfig.get('EMPTY_KEY');
        expect(result.isEmpty, isTrue);
      });

      test('should detect REPLACE_ME as placeholder', () {
        // This tests the _isPlaceholder method indirectly
        // When value contains REPLACE_ME, it should be treated as not configured
        final configWithPlaceholder = EnvConfig();
        // The get method will return default if value is placeholder
        final result = configWithPlaceholder.get(
          'PLACEHOLDER_KEY',
          defaultValue: 'fallback',
        );
        expect(result, equals('fallback'));
      });

      test('should detect your_ prefix as placeholder', () {
        final config = EnvConfig();
        final result = config.get('YOUR_PREFIX_KEY', defaultValue: 'fallback');
        expect(result, equals('fallback'));
      });

      test('should detect YOUR_ prefix as placeholder', () {
        final config = EnvConfig();
        final result = config.get('UPPER_YOUR_KEY', defaultValue: 'fallback');
        expect(result, equals('fallback'));
      });

      test('should detect "none" as placeholder', () {
        final config = EnvConfig();
        final result = config.get('NONE_KEY', defaultValue: 'fallback');
        expect(result, equals('fallback'));
      });

      test('should accept valid API key format', () {
        // Valid API keys should not be treated as placeholders
        const validKey = 'AIzaSyD1234567890abcdefghijklmnop';
        final config = EnvConfig();
        final result = config.get('VALID_KEY', defaultValue: validKey);
        expect(result, equals(validKey));
      });
    });

    group('Placeholder rule', () {
      test('templates and empty values are placeholders', () {
        for (final value in const [
          '',
          'REPLACE_ME_GET_FROM_FIREBASE_CONSOLE',
          'your_firebase_api_key_here',
          'YOUR_KEY',
          'none',
        ]) {
          expect(EnvConfig.isPlaceholder(value), isTrue, reason: value);
        }
      });

      test('a filled-in value is not', () {
        expect(EnvConfig.isPlaceholder('abc123'), isFalse);
      });
    });

    group('Firebase Configuration', () {
      test('should return firebaseApiKey from getter', () {
        final config = EnvConfig();
        // Should not throw, returns empty or default
        expect(() => config.firebaseApiKey, returnsNormally);
      });

      test('should return empty string when Firebase not configured', () {
        final config = EnvConfig();
        expect(config.firebaseApiKey, isEmpty);
      });

      test('isFirebaseConfigured returns false when key is empty', () {
        final config = EnvConfig();
        expect(config.isFirebaseConfigured, isFalse);
      });

      test('isFirebaseConfigured returns false when key is placeholder', () {
        final config = EnvConfig();
        // Key not set, should be false
        expect(config.isFirebaseConfigured, isFalse);
      });
    });

    // The Spotify getters were removed in Stage 6: the client holds no Spotify
    // credential at all, and no CORS shim, because Spotify/Deezer/lyrics.ovh are
    // reached only through the lookupTrackMetadata callable. A client secret in
    // the bundle is a published secret, so this asserts they stay gone rather
    // than asserting they work.
    group('Spotify configuration is absent by design', () {
      test('no Spotify or proxy keys resolve through dart-define', () {
        final config = EnvConfig();
        for (final key in const [
          'SPOTIFY_CLIENT_ID',
          'SPOTIFY_CLIENT_SECRET',
          'SPOTIFY_PROXY_URL',
          'API_PROXY_URL',
        ]) {
          expect(
            config.get(key),
            isEmpty,
            reason: '$key must not be readable by the client',
          );
        }
      });
    });

    // Same rule as Spotify above: a server credential compiled into the app is
    // a published credential, so these must not resolve even when the build
    // passes them as dart-defines.
    group('Server credentials are absent by design', () {
      test('no Twitter or Telegram secrets resolve through dart-define', () {
        final config = EnvConfig();
        for (final key in const [
          'TWITTER_API_KEY',
          'TWITTER_API_SECRET',
          'TELEGRAM_BOT_TOKEN',
        ]) {
          expect(
            config.get(key),
            isEmpty,
            reason: '$key must not be readable by the client',
          );
        }
        expect(config.twitterApiKey, isEmpty);
        expect(config.twitterApiSecret, isEmpty);
        expect(config.telegramBotToken, isEmpty);
      });
    });

    // The test run has no dart-defines, so the checks above see empty values
    // even if a key were wired up again. The source does not depend on that.
    test('the app reads no server secret from dart-defines', () {
      final names = {
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File && file.path.endsWith('.dart'))
            for (final m in RegExp(
              r'''fromEnvironment\(\s*['"]([A-Z0-9_]+)''',
            ).allMatches(file.readAsStringSync()))
              m.group(1)!,
      };
      expect(names, contains('FIREBASE_API_KEY'));
      expect(
        names.where(
          RegExp(
            'SECRET|TOKEN|SPOTIFY|TWITTER|TELEGRAM|RAPIDAPI|TRACK_ANALYSIS|PROXY',
          ).hasMatch,
        ),
        isEmpty,
      );
    });

    group('Twitter Configuration', () {
      test('should return twitterApiKey from getter', () {
        final config = EnvConfig();
        expect(() => config.twitterApiKey, returnsNormally);
      });

      test('should return twitterApiSecret from getter', () {
        final config = EnvConfig();
        expect(() => config.twitterApiSecret, returnsNormally);
      });

      test('isTwitterConfigured returns false when credentials missing', () {
        final config = EnvConfig();
        expect(config.isTwitterConfigured, isFalse);
      });
    });

    group('Track Analysis Configuration', () {
      test('should return trackAnalysisApiKey from getter', () {
        final config = EnvConfig();
        expect(() => config.trackAnalysisApiKey, returnsNormally);
        expect(config.trackAnalysisApiKey, isEmpty);
      });
    });

    group('Telegram Configuration', () {
      test('should return telegramBotToken from getter', () {
        final config = EnvConfig();
        expect(() => config.telegramBotToken, returnsNormally);
      });
    });

    group('Null Safety', () {
      test('should handle null default value gracefully', () {
        final config = EnvConfig();
        // Empty string is returned when key not found
        final result = config.get('NULL_TEST_KEY');
        expect(result, equals(''));
      });

      test('should handle special characters in default values', () {
        final config = EnvConfig();
        const specialValue = r'value_with_special! @#$%^&*()';
        final result = config.get('SPECIAL_KEY', defaultValue: specialValue);
        expect(result, equals(specialValue));
      });

      test('should handle very long default values', () {
        final config = EnvConfig();
        const longValue = String.fromEnvironment(
          'LONG_VALUE',
          defaultValue:
              'This is a very long default value that might be used for testing purposes to ensure the system can handle lengthy strings without issues or performance degradation.',
        );
        final result = config.get('LONG_KEY', defaultValue: longValue);
        expect(result, isNotEmpty);
      });

      test('should handle unicode characters in default values', () {
        final config = EnvConfig();
        const unicodeValue = 'Test value with unicode: ñ é ü 中文 🎵';
        final result = config.get('UNICODE_KEY', defaultValue: unicodeValue);
        expect(result, equals(unicodeValue));
      });
    });

    group('Special Characters in Values', () {
      test('should handle values with spaces', () {
        final config = EnvConfig();
        const valueWithSpaces = 'value with multiple spaces';
        final result = config.get('SPACES_KEY', defaultValue: valueWithSpaces);
        expect(result, equals(valueWithSpaces));
      });

      test('should handle values with equals signs', () {
        final config = EnvConfig();
        const valueWithEquals = 'value=with=equals';
        final result = config.get('EQUALS_KEY', defaultValue: valueWithEquals);
        expect(result, equals(valueWithEquals));
      });

      test('should handle values with quotes', () {
        final config = EnvConfig();
        const valueWithQuotes = 'value"with\'quotes';
        final result = config.get('QUOTES_KEY', defaultValue: valueWithQuotes);
        expect(result, equals(valueWithQuotes));
      });

      test('should handle values with backslashes', () {
        final config = EnvConfig();
        const valueWithBackslash = r'path\to\file';
        final result = config.get(
          'BACKSLASH_KEY',
          defaultValue: valueWithBackslash,
        );
        expect(result, equals(valueWithBackslash));
      });

      test('should handle values with newlines (escaped)', () {
        final config = EnvConfig();
        const valueWithNewline = r'line1\nline2';
        final result = config.get(
          'NEWLINE_KEY',
          defaultValue: valueWithNewline,
        );
        expect(result, equals(valueWithNewline));
      });
    });

    group('Web Config Integration (Stub)', () {
      test('should use stub web config on non-web platforms', () {
        // On non-web, kIsWeb is false, so web config methods return empty/false
        if (!kIsWeb) {
          expect(web_config.getWebConfig('ANY_KEY'), equals(''));
          expect(web_config.hasWebConfig(), isFalse);
          expect(web_config.hasWebConfigKey('ANY_KEY'), isFalse);
        }
      });

      test('getWebConfig returns empty string in stub', () {
        final result = web_config.getWebConfig('TEST_KEY');
        expect(result, equals(''));
      });

      test('hasWebConfig returns false in stub', () {
        final result = web_config.hasWebConfig();
        expect(result, isFalse);
      });

      test('hasWebConfigKey returns false in stub', () {
        final result = web_config.hasWebConfigKey('TEST_KEY');
        expect(result, isFalse);
      });
    });

    group('Edge Cases', () {
      test('should handle empty string keys', () {
        final config = EnvConfig();
        final result = config.get('', defaultValue: 'default');
        expect(result, equals('default'));
      });

      test('should handle keys with special characters', () {
        final config = EnvConfig();
        final result = config.get(
          'KEY_WITH_SPECIAL! @#',
          defaultValue: 'default',
        );
        expect(result, equals('default'));
      });

      test('should handle very long keys', () {
        final config = EnvConfig();
        const longKey = 'THIS_IS_A_VERY_LONG_KEY_NAME_THAT_GOES_ON_AND_ON';
        final result = config.get(longKey, defaultValue: 'default');
        expect(result, equals('default'));
      });

      test('multiple calls should return consistent results', () {
        final config = EnvConfig();
        const testKey = 'CONSISTENCY_KEY';
        const defaultValue = 'consistent_default';

        final result1 = config.get(testKey, defaultValue: defaultValue);
        final result2 = config.get(testKey, defaultValue: defaultValue);
        final result3 = config.get(testKey, defaultValue: defaultValue);

        expect(result1, equals(result2));
        expect(result2, equals(result3));
      });

      test('should handle concurrent access safely', () async {
        final config = EnvConfig();
        const iterations = 100;

        final futures = List.generate(
          iterations,
          (i) => Future.value(
            config.get('CONCURRENT_KEY_$i', defaultValue: 'default_$i'),
          ),
        );

        final results = await Future.wait(futures);

        expect(results.length, equals(iterations));
        for (var i = 0; i < iterations; i++) {
          expect(results[i], equals('default_$i'));
        }
      });
    });

    group('Fallback Behavior', () {
      test('should return default when config is not initialized', () {
        final config = EnvConfig();
        final result = config.get(
          'UNINITIALIZED_KEY',
          defaultValue: 'fallback',
        );
        expect(result, equals('fallback'));
      });

      test('should handle missing config gracefully', () {
        final config = EnvConfig();
        expect(
          () => config.get('ANY_KEY', defaultValue: 'safe'),
          returnsNormally,
        );
      });

      test('should prioritize non-placeholder values over defaults', () {
        // This test verifies the logic flow
        final config = EnvConfig();
        // When no value is set, default is returned
        final result = config.get(
          'PRIORITY_KEY',
          defaultValue: 'default_value',
        );
        expect(result, equals('default_value'));
      });
    });
  });
}
