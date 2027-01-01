import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Ссылка подписки и профили. На Android их шифрует ключ из Keystore, на Windows учётная запись пользователя.
abstract interface class Vault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> clear();
}

class SecureVault implements Vault {
  final FlutterSecureStorage _storage = FlutterSecureStorage();

  // Reads must never mutate storage: a late, timed-out read cannot clear a new account.
  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> clear() async {
    await _storage.deleteAll();
    // Some platform backends can acknowledge a partial deletion. Check only
    // our own known keys; never return their values or put them in diagnostics.
    if (await _storage.read(key: 'session') != null || await _storage.read(key: 'profiles') != null) {
      throw Exception('Account vault cleanup incomplete');
    }
  }
}
