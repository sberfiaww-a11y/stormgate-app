/// Одноразовый код входа: правила совпадают с сервером (`billing.app_code`).
library;

/// Похожих знаков нет: из пар B и 8, S и 5, Z и 2 оставлены цифры, а I, L, O, 0 и 1 не используются.
const String loginAlphabet = 'ACDEFGHJKMNPQRTUVWXY23456789';
const int loginCodeLength = 6;

/// Русские буквы, которые на экране не отличить от латинских.
const Map<String, String> _twins = {
  'А': 'A', 'С': 'C', 'Е': 'E', 'Н': 'H', 'К': 'K', 'М': 'M', 'Р': 'P', 'Т': 'T', 'У': 'Y', 'Х': 'X', //
};

/// То, что человек набирает по одному знаку: лишнее отбрасывается, буквы приводятся к виду кода.
String cleanLoginInput(String typed) {
  final signs = StringBuffer();
  for (final rune in typed.toUpperCase().runes) {
    final raw = String.fromCharCode(rune);
    final sign = _twins[raw] ?? raw;
    if (loginAlphabet.contains(sign)) signs.write(sign);
    if (signs.length == loginCodeLength) break;
  }
  return signs.toString();
}

bool isLoginCode(String text) => text.length == loginCodeLength && text.split('').every(loginAlphabet.contains);

/// Код из ссылки `stormgate://auth?code=XXXXXX`.
String? loginCodeFromLink(String link) {
  final uri = Uri.tryParse(link.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'stormgate' || uri.host.toLowerCase() != 'auth') return null;
  final code = (uri.queryParameters['code'] ?? '').trim().toUpperCase();
  return isLoginCode(code) ? code : null;
}

/// Код из вставленного текста: сам код, ссылка или сообщение бота целиком.
String? loginCodeFrom(String text) {
  if (text.isEmpty || text.length > 2000) return null;
  final link = loginCodeFromLink(text);
  if (link != null) return link;
  String latin(String part) => part.toUpperCase().split('').map((sign) => _twins[sign] ?? sign).join();
  final whole = latin(text.replaceAll(RegExp(r'[\s-]'), ''));
  if (isLoginCode(whole)) return whole;
  for (final part in text.split(RegExp(r'[^0-9A-Za-zА-Яа-яЁё]+'))) {
    final code = latin(part);
    // В обычном тексте шестибуквенные слова встречаются часто, поэтому без цифры кодом их не считаем.
    if (isLoginCode(code) && code.contains(RegExp('[0-9]'))) return code;
  }
  return null;
}
