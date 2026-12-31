import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Ссылка подписки и профили. На Android их шифрует ключ из Keystore, на Windows учётная запись пользователя.
abstract interface class Vault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> clear();
}

class SecureVault implements Vault {
  final FlutterSecureStorage _storage = FlutterSecureStorage();

  /// Ключ шифрования пропадает, если перенести данные на другое устройство. Тогда нужен новый вход, а не сбой.
  /// Вид исключения зависит от системы, поэтому перехватываются все.
  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } on Exception {
      await clear();
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> clear() async {
    try {
      await _storage.deleteAll();
    } on Exception {
      // Читать нечем и удалять нечего: записи без ключа бесполезны.
    }
  }
}
