import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage service for sensitive data.
///
/// This service provides a secure way to store sensitive information like:
/// - Auth tokens
/// - API keys
/// - User credentials
///
/// Uses platform-specific secure storage:
/// - iOS: Keychain
/// - Android: Encrypted SharedPreferences
/// - Web: localStorage (fallback, less secure)
/// - macOS: Keychain
/// - Windows: Windows Credential Manager
/// - Linux: libsecret
class SecureStorageService {
  SecureStorageService() : _storage = const FlutterSecureStorage();
  final FlutterSecureStorage _storage;

  /// Write a value to secure storage.
  ///
  /// [key]: The storage key
  /// [value]: The value to store
  Future<void> write({required String key, required String value}) async {
    try {
      await _storage.write(key: key, value: value);
      debugPrint('✅ SecureStorage: Wrote $key');
    } catch (e) {
      debugPrint('❌ SecureStorage: Failed to write $key - $e');
      rethrow;
    }
  }

  /// Read a value from secure storage.
  ///
  /// [key]: The storage key
  /// Returns the value or null if not found
  Future<String?> read({required String key}) async {
    try {
      final value = await _storage.read(key: key);
      debugPrint(
        '📖 SecureStorage: Read $key = ${value != null ? '***' : 'null'}',
      );
      return value;
    } catch (e) {
      debugPrint('❌ SecureStorage: Failed to read $key - $e');
      return null;
    }
  }

  /// Delete a value from secure storage.
  ///
  /// [key]: The storage key
  Future<void> delete({required String key}) async {
    try {
      await _storage.delete(key: key);
      debugPrint('🗑️ SecureStorage: Deleted $key');
    } catch (e) {
      debugPrint('❌ SecureStorage: Failed to delete $key - $e');
      rethrow;
    }
  }

  /// Delete all values from secure storage.
  ///
  /// Use with caution!
  Future<void> deleteAll() async {
    try {
      await _storage.deleteAll();
      debugPrint('🗑️ SecureStorage: Deleted ALL');
    } catch (e) {
      debugPrint('❌ SecureStorage: Failed to delete all - $e');
      rethrow;
    }
  }

  /// Check if a key exists in secure storage.
  ///
  /// [key]: The storage key
  /// Returns true if the key exists
  Future<bool> containsKey({required String key}) async {
    try {
      final value = await _storage.read(key: key);
      return value != null;
    } catch (e) {
      debugPrint('❌ SecureStorage: Failed to check $key - $e');
      return false;
    }
  }
}

/// Global instance for easy access.
///
/// Alternatively, you can use Riverpod to provide this service.
final secureStorage = SecureStorageService();
