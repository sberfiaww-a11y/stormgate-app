import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/config.dart';
import 'package:stormgate/core/login_code.dart';
import 'package:stormgate/ui/code_input.dart';

void main() {
  test('набор знаков совпадает с серверным и не содержит похожих', () {
    expect(loginAlphabet.length, 28);
    expect(loginAlphabet.split('').toSet().length, 28);
    for (final pair in ['B8', 'S5', 'Z2', 'O0', 'I1', 'L1']) {
      expect(pair.split('').where(loginAlphabet.contains).length, lessThanOrEqualTo(1), reason: pair);
    }
  });

  test('ввод по знаку очищается и переводится с русской раскладки', () {
    expect(cleanLoginInput('a7k-9m 2'), 'A7K9M2');
    expect(cleanLoginInput('А7К9М2'), 'A7K9M2');
    expect(cleanLoginInput('сенрту'), 'CEHPTY');
    expect(cleanLoginInput('O0I1LBSZ'), '');
    expect(cleanLoginInput('A7K9M2XYZ'), 'A7K9M2');
    expect(cleanLoginInput(''), '');
  });

  test('код находится во вставленном тексте, а обычные слова кодом не считаются', () {
    expect(loginCodeFrom(' a7k 9m2 '), 'A7K9M2');
    expect(loginCodeFrom('stormgate://auth?code=A7K9M2'), 'A7K9M2');
    expect(loginCodeFrom('StormGate⚡\nКод входа в приложение\n\nA7K9M2\n\nДействует 10 минут'), 'A7K9M2');
    expect(loginCodeFrom('Никому не говорите код'), isNull);
    expect(loginCodeFrom('PLEASE CHECK'), isNull);
    expect(loginCodeFrom(''), isNull);
    expect(loginCodeFrom('A7K9M2 ' * 500), isNull, reason: 'длинный чужой текст не разбираем');
  });

  test('ссылка принимается только своя и только с правильным кодом', () {
    expect(loginCodeFromLink('stormgate://auth?code=a7k9m2'), 'A7K9M2');
    for (final link in [
      'https://auth?code=A7K9M2',
      'stormgate://other?code=A7K9M2',
      'stormgate://auth?code=A7K9M',
      'stormgate://auth?code=A7K9O2',
      'stormgate://auth',
      'не ссылка',
      '',
    ]) {
      expect(loginCodeFromLink(link), isNull, reason: link);
    }
  });

  test('поле ввода разбирает вставку целиком', () {
    const formatter = CodeFormatter();
    TextEditingValue edit(String from, String to) =>
        formatter.formatEditUpdate(TextEditingValue(text: from), TextEditingValue(text: to));
    expect(edit('A7', 'A7k').text, 'A7K');
    expect(edit('A7', 'A7!').text, 'A7');
    expect(edit('', 'Код: A7K9M2').text, 'A7K9M2');
    expect(edit('', 'stormgate://auth?code=A7K9M2').text, 'A7K9M2');
    expect(edit('', 'A7K').selection.baseOffset, 3);
  });

  test('кнопка бота ведёт на экран приложения', () {
    expect(botLoginLink('fixture_gate_bot'), 'https://t.me/fixture_gate_bot?start=app_login');
    expect(botLoginLink(''), '');
  });
}
