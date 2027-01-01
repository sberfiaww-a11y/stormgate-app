/// Числа и даты на экране. Без внешних пакетов: языков два, правила короткие.
library;

String two(int value) => value.toString().padLeft(2, '0');

/// `00:04:09`, после суток часы продолжают расти: `26:03:04`.
String formatClock(Duration duration) {
  final seconds = duration.isNegative ? 0 : duration.inSeconds;
  return '${two(seconds ~/ 3600)}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
}

/// Число и единица скорости. Меньше мегабайта дробь не нужна: она только мелькала бы.
(String, String) formatSpeed(int bytesPerSecond, {required bool russian}) {
  final value = bytesPerSecond < 0 ? 0 : bytesPerSecond;
  final units = russian ? const ['КБ/с', 'МБ/с', 'ГБ/с'] : const ['KB/s', 'MB/s', 'GB/s'];
  var amount = value / 1024;
  var unit = 0;
  while (amount >= 1000 && unit < units.length - 1) {
    amount /= 1024;
    unit++;
  }
  final text = unit == 0 ? amount.round().toString() : amount.toStringAsFixed(amount < 100 ? 1 : 0);
  return (russian ? text.replaceAll('.', ',') : text, units[unit]);
}

const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Дата по московскому времени, как в боте и на портале. Вне русского месяц пишется словом: 03.04 читают по-разному.
String formatDate(DateTime moment, {required bool russian}) {
  final at = moment.toUtc().add(const Duration(hours: 3));
  return russian ? '${two(at.day)}.${two(at.month)}.${at.year}' : '${at.day} ${_months[at.month - 1]} ${at.year}';
}

/// Русская форма слова при числе: одна для 1 и 21, другая для 2–4, третья для остальных.
String plural(int count, String one, String few, String many) {
  final tail = count % 100;
  return switch (count % 10) {
    1 when tail != 11 => one,
    2 || 3 || 4 when tail < 12 || tail > 14 => few,
    _ => many,
  };
}

/// `1 день`, `3 дня`, `12 дней`; в английском две формы.
String formatDays(int count, {required bool russian}) {
  if (!russian) return count == 1 ? '1 day' : '$count days';
  return '$count ${plural(count, 'день', 'дня', 'дней')}';
}

/// Подставляет значения вместо `{имя}`.
String fill(String text, Map<String, Object> values) {
  var result = text;
  values.forEach((name, value) => result = result.replaceAll('{$name}', '$value'));
  return result;
}
