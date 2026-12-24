import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstraction over secure key-value storage for refresh tokens and LAN pairing keys.
abstract class SecureKvStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Keys stored in [SecureKvStore].
class SecureKeys {
  SecureKeys._();

  static const String authRefreshToken = 'w2w_auth_refresh_token';
  static const String authEmail = 'w2w_auth_email';
  static const String authUid = 'w2w_auth_uid';
  static const String pairedDeviceJson = 'w2w_paired_device';
}

/// Wraps [FlutterSecureStorage] with graceful in-memory fallback if platform
/// secure storage is unavailable (e.g., locked keyring or headless Windows test).
class FlutterSecureKvStore implements SecureKvStore {
  final FlutterSecureStorage _storage;
  final Map<String, String> _fallback = {};

  FlutterSecureKvStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> read(String key) async {
    try {
      final value = await _storage.read(key: key);
      return value ?? _fallback[key];
    } catch (_) {
      return _fallback[key];
    }
  }

  @override
  Future<void> write(String key, String value) async {
    _fallback[key] = value;
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {
      // Gracefully keep in-memory copy for this session.
    }
  }

  @override
  Future<void> delete(String key) async {
    _fallback.remove(key);
    try {
      await _storage.delete(key: key);
    } catch (_) {
      // Ignore platform errors during logout/cleanup.
    }
  }
}

/// In-memory [SecureKvStore] for unit and widget tests.
class InMemorySecureKvStore implements SecureKvStore {
  final Map<String, String> _data = {};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}
