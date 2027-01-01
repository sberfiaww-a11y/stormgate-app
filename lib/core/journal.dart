import 'dart:collection';

/// Журнал для поддержки. В нём нет ни адресов, ни ключей: всё похожее на них заменяется ещё при записи,
/// поэтому в память и в файл попадает уже обезличенный текст.
class Journal {
  Journal({this.capacity = 600, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final int capacity;
  final DateTime Function() _clock;
  final Queue<String> _lines = Queue();

  void add(String text) {
    final at = _clock().toUtc();
    String two(int value) => value.toString().padLeft(2, '0');
    for (final line in text.split('\n')) {
      if (line.trim().isEmpty) continue;
      _lines.add('${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}:${two(at.second)}Z ${redact(line.trim())}');
      if (_lines.length > capacity) _lines.removeFirst();
    }
  }

  /// Текст для отправки. Шапка описывает сборку и систему, но не человека и не устройство.
  String export(Map<String, String> about) =>
      [for (final MapEntry(:key, :value) in about.entries) '$key: $value', '', ..._lines].join('\n');

  /// Only fixed lifecycle milestones may leave the app; engine messages are arbitrary text.
  /// This deliberately discards all event arguments, even ones the best-effort redactor would miss.
  Iterable<String> get safeMilestones sync* {
    final pattern = RegExp(
      r'^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}Z) (Вход выполнен|Соединение установлено|Соединение завершено|Маршрут не отвечает)$',
    );
    for (final line in _lines.where(pattern.hasMatch)) {
      yield line;
    }
  }

  void clear() => _lines.clear();

  static final List<(RegExp, String)> _rules = [
    (RegExp(r'\x1B\[[0-9;]*m'), ''),
    (RegExp(r'''\b[a-z][a-z0-9+.-]*://[^\s"'<>]+''', caseSensitive: false), '[ссылка]'),
    (RegExp(r'\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b', caseSensitive: false), '[ключ]'),
    (RegExp(r'(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?(?![\w.])'), '[адрес]'),
    // IPv6: не меньше двух двоеточий, чтобы не задеть время 12:30:45.
    (RegExp(r'(?<![\w:])(?=[0-9a-f:]*(?:::|[a-f]))(?:[0-9a-f]{0,4}:){2,7}[0-9a-f]{0,4}(?![\w:])', caseSensitive: false), '[адрес]'),
    (RegExp(r'\b(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}\b(?::\d+)?', caseSensitive: false), '[узел]'),
    // Короткие идентификаторы Reality (sid / short_id) и токены/ключи в Base64 (+, /, -, _).
    (RegExp(r'\b(sid|short_id)\s*[:=]\s*"?[0-9a-f]{4,16}"?', caseSensitive: false), '[ключ]'),
    (RegExp(r'(?<![\w+/=-])(?=[\w+/_-]*\d)(?=[\w+/_-]*[a-z])[\w+/_-]{12,}={0,2}(?![\w+/=-])', caseSensitive: false), '[ключ]'),
  ];

  static String redact(String text) {
    var result = text;
    for (final (pattern, replacement) in _rules) {
      result = result.replaceAll(pattern, replacement);
    }
    return result;
  }
}
