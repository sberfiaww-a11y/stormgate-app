import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/auth_api.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/format.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/journal.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/core/updates.dart';
import 'package:stormgate/ui/glyphs.dart';
import 'package:stormgate/ui/vector.dart';

import 'support.dart';

void main() {
  group('форматирование', () {
    test('часы сеанса', () {
      expect(formatClock(const Duration(seconds: 9)), '00:00:09');
      expect(formatClock(const Duration(hours: 26, minutes: 3, seconds: 4)), '26:03:04');
      expect(formatClock(const Duration(seconds: -5)), '00:00:00');
    });

    test('скорость', () {
      expect(formatSpeed(0, russian: true), ('0', 'КБ/с'));
      expect(formatSpeed(150 * 1024, russian: true), ('150', 'КБ/с'));
      expect(formatSpeed(1258291, russian: true), ('1,2', 'МБ/с'));
      expect(formatSpeed(1258291, russian: false), ('1.2', 'MB/s'));
      expect(formatSpeed(120 * 1024 * 1024, russian: false), ('120', 'MB/s'));
      expect(formatSpeed(1000 * 1024, russian: false), ('1.0', 'MB/s'), reason: 'четырёх знаков в плитке не бывает');
      expect(formatSpeed(-1, russian: false), ('0', 'KB/s'));
    });

    test('дата по Москве и дни словами', () {
      final late = DateTime.utc(2026, 12, 31, 22, 30);
      expect(formatDate(late, russian: true), '01.01.2027');
      expect(formatDate(late, russian: false), '1 Jan 2027');
      expect(
        [
          for (final days in [1, 3, 5, 11, 21, 112]) formatDays(days, russian: true),
        ],
        ['1 день', '3 дня', '5 дней', '11 дней', '21 день', '112 дней'],
      );
      expect([formatDays(1, russian: false), formatDays(3, russian: false)], ['1 day', '3 days']);
      expect(fill('{used} из {limit}', {'used': 1, 'limit': '∞'}), '1 из ∞');
    });
  });

  group('журнал', () {
    test('не хранит ни адресов, ни ключей', () {
      final journal = Journal(clock: () => DateTime.utc(2026, 12, 31, 12, 30, 45));
      const secrets = [
        'dial tcp 203.0.113.7:443: timed out',
        'lookup se.stormgate.example: no such host',
        'GET https://sub.stormgate.example/AbCdEf123456?format=singbox',
        'uuid 0f5a03a8-5c08-544f-a1d8-3320c5a17eb8 rejected',
        'public_key AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
        'key Ab+Cd/1234567890== short_id=a1b2c3d4',
        'peer [2001:db8:85a3::8a2e:370:7334]:443 lost',
        'stormgate://auth?code=A7K9M2',
        '\x1B[31mFATAL\x1B[0m[0000] start service',
      ];
      secrets.forEach(journal.add);
      final text = journal.export({'StormGate': '1.0.0'});
      for (final leak in ['203.0', 'stormgate.example', 'AbCdEf', '0f5a03a8', 'AAECAw', 'Ab+Cd/', 'a1b2c3d4', '2001:', 'A7K9M2', '\x1B']) {
        expect(text, isNot(contains(leak)), reason: leak);
      }
      expect(text, contains('2026-12-31 12:30:45Z FATAL[0000] start service'));
    });

    test('обычные строки не портит и не растёт без конца', () {
      for (final line in ['Соединение: режим tun, Швеция · Основной ∞', 'exit code 23, attempt 2 of 5', 'version 1.14.12']) {
        expect(Journal.redact(line), line);
      }
      final journal = Journal(capacity: 3);
      for (var i = 0; i < 9; i++) {
        journal.add('строка $i\n\n');
      }
      final text = journal.export(const {});
      expect(text, isNot(contains('строка 5')));
      expect(text, contains('строка 6'));
      journal.clear();
      expect(journal.export(const {}), isNot(contains('строка')));
    });
  });

  group('обновления', () {
    Map<String, Object?> manifest(String version, {String url = 'https://files.stormgate.test/a.apk'}) => {
      'version': version,
      'notes': {'ru': 'Быстрее', 'en': 'Faster'},
      'android': {'url': url},
    };

    test('предлагается только более новая версия для своей системы', () {
      final source = Uri.parse('https://files.stormgate.test/latest.json');
      expect(parseUpdate(manifest('1.10.0'), current: '1.9.3', system: 'android', manifest: source)!.notes['ru'], 'Быстрее');
      expect(parseUpdate(manifest('1.10.0'), current: '1.9.3', system: 'android'), isNull);
      for (final (json, current, system) in [
        (manifest('1.9.3'), '1.9.3', 'android'),
        (manifest('1.9.2'), '1.9.3', 'android'),
        (manifest('2.0.0'), '1.0.0', 'windows'),
        (manifest('2.0.0', url: 'http://files.stormgate.test/a.apk'), '1.0.0', 'android'),
        (manifest('2.0.0', url: 'file:///etc/passwd'), '1.0.0', 'android'),
        (manifest('2.0'), '1.0.0', 'android'),
        (null, '1.0.0', 'android'),
      ]) {
        expect(parseUpdate(json, current: current, system: system, manifest: source), isNull);
      }
      expect(compareVersions('1.0.0+5', '1.0.0-beta'), 0);
      expect(compareVersions('1.0.10', '1.0.9'), 1);
    });

    test('доверие известно до запроса, соседние публичные суффиксы и неоднозначные адреса не разрешены', () {
      final source = Uri.parse('https://files.owner.co.uk/latest.json');
      for (final url in ['https://files.owner.co.uk/build.exe', 'https://cdn.files.owner.co.uk/build.exe']) {
        expect(isTrustedUpdateHost(Uri.parse(url), source), isTrue, reason: url);
      }
      for (final url in [
        'https://other.co.uk/build.exe',
        'https://other.owner.co.uk/build.exe',
        'https://files.owner.co.uk.other.test/build.exe',
        'https://evilfiles.owner.co.uk/build.exe',
        'https://files.owner.co.uk:444/build.exe',
        'https://files.owner.co.uk./build.exe',
        'https://guest@files.owner.co.uk/build.exe',
        'https://files.owner.co.uk/build.exe#fragment',
        'https://files.owner.co.uk/a%2fb.exe',
        'http://files.owner.co.uk/build.exe',
      ]) {
        expect(isTrustedUpdateHost(Uri.parse(url), source), isFalse, reason: url);
      }
      expect(isTrustedUpdateHost(Uri.parse('https://another.github.io/a.apk'), Uri.parse('https://owner.github.io/latest.json')), isFalse);
      expect(isTrustedUpdateHost(Uri.parse('https://files.owner.co.uk/build.exe'), null), isFalse);
    });

    test('явно утверждённый origin разрешает файл, но не соседний хост, порт или редирект manifest', () async {
      final source = Uri.parse('https://files.owner.co.uk/latest.json');
      final extra = Uri.parse('https://downloads.owner.co.uk');
      final json = manifest('2.0.0', url: 'https://downloads.owner.co.uk/build.apk');
      expect(parseUpdate(json, current: '1.0.0', system: 'android', manifest: source), isNull);
      expect(parseUpdate(json, current: '1.0.0', system: 'android', manifest: source, downloadOrigin: extra), isNotNull);
      for (final url in [
        'https://cdn.downloads.owner.co.uk/build.apk',
        'https://downloads.owner.co.uk.attacker.test/build.apk',
        'https://downloads.owner.co.uk:444/build.apk',
        'https://guest@downloads.owner.co.uk/build.apk',
      ]) {
        expect(
          parseUpdate(
            manifest('2.0.0', url: url),
            current: '1.0.0',
            system: 'android',
            manifest: source,
            downloadOrigin: extra,
          ),
          isNull,
        );
      }
      expect(
        parseUpdate(
          json,
          current: '1.0.0',
          system: 'android',
          manifest: source,
          downloadOrigin: Uri.parse('https://downloads.owner.co.uk/path'),
        ),
        isNull,
      );
      expect(
        parseUpdate(
          json,
          current: '1.0.0',
          system: 'android',
          manifest: source,
          downloadOrigin: Uri.parse('https://downloads.owner.co.uk?x=1'),
        ),
        isNull,
      );
      final server = FakeServer()
        ..on('/latest.json', [
          const HttpReply(302, '', {'location': 'https://downloads.owner.co.uk/other.json'}),
        ]);
      final api = UpdateApi(server.send, source.toString(), downloadOrigin: extra.toString());
      await expectLater(api.check(current: '1.0.0', system: 'android'), throwsA(isA<NetworkFailure>()));
      expect(server.asked.length, 1);
      server.on('/latest.json', [const HttpReply(200, '{"version":"2.0.0","android":{"url":"https://downloads.owner.co.uk/build.apk"}}')]);
      expect((await api.check(current: '1.0.0', system: 'android'))!.url, Uri.parse('https://downloads.owner.co.uk/build.apk'));
    });

    test('GitHub допускает только свой owner/repo и известный CDN при редиректе', () async {
      const source = 'https://github.com/owner/app/releases/latest/download/latest.json';
      const tagged = 'https://github.com/owner/app/releases/download/v2.0.0/latest.json';
      const apk = 'https://github.com/owner/app/releases/download/v2.0.0/StormGate.apk';
      final initial = Uri.parse(source);
      expect(isTrustedUpdateHost(Uri.parse(apk), initial), isTrue);
      for (final url in [
        'https://github.com/another/app/releases/download/v2.0.0/StormGate.apk',
        'https://github.com/owner/app-other/releases/download/v2.0.0/StormGate.apk',
        'https://github.com/owner/app/issues/42',
        'https://github.com/owner/app/releases/download/v2.0.0/a%2fb.apk',
        'https://raw.githubusercontent.com/owner/app/main/latest.json',
        'https://github.com.attacker.test/owner/app/releases/download/v2.0.0/a.apk',
        'https://evil.release-assets.githubusercontent.com/file',
      ]) {
        expect(isTrustedUpdateHost(Uri.parse(url), initial, githubCdn: true), isFalse, reason: url);
      }
      for (final host in ['release-assets.githubusercontent.com', 'objects.githubusercontent.com']) {
        final cdn = Uri.parse('https://$host/fixture/file?sig=fixture');
        expect(isTrustedUpdateHost(cdn, initial), isFalse);
        expect(isTrustedUpdateHost(cdn, initial, githubCdn: true), isTrue);
      }
      final server = FakeServer()
        ..on(Uri.parse(source).path, [
          const HttpReply(302, '', {'location': tagged}),
        ])
        ..on(Uri.parse(tagged).path, [
          const HttpReply(302, '', {'location': 'https://release-assets.githubusercontent.com/fixture/file?sig=fixture'}),
        ])
        ..on('/fixture/file', [const HttpReply(200, '{"version":"2.0.0","android":{"url":"$apk"}}')]);
      expect((await UpdateApi(server.send, source).check(current: '1.0.0', system: 'android'))!.url, Uri.parse(apk));
    });

    test('переход на хранилище файлов выполняется, на http нет', () async {
      final server = FakeServer()
        ..on('/latest.json', [
          const HttpReply(302, '', {'location': 'https://objects.files.stormgate.test/file'}),
        ])
        ..on('/file', [const HttpReply(200, '{"version":"9.0.0","android":{"url":"https://files.stormgate.test/a.apk"}}')]);
      final api = UpdateApi(server.send, 'https://files.stormgate.test/latest.json');
      expect((await api.check(current: '1.0.0', system: 'android'))!.version, '9.0.0');
      server.on('/latest.json', [
        const HttpReply(302, '', {'location': 'http://objects.stormgate.test/file'}),
      ]);
      await expectLater(api.check(current: '1.0.0', system: 'android'), throwsA(isA<NetworkFailure>()));
      server.on('/latest.json', [
        const HttpReply(302, '', {'location': 'https://evil.example/file'}),
      ]);
      await expectLater(api.check(current: '1.0.0', system: 'android'), throwsA(isA<NetworkFailure>()));
      server.on('/latest.json', [const HttpReply(200, '{"version":"9.0.0","android":{"url":"https://evil.example/a.apk"}}')]);
      await expectLater(api.check(current: '1.0.0', system: 'android'), throwsA(isA<NetworkFailure>()));
      await expectLater(UpdateApi(server.send, '').check(current: '1.0.0', system: 'android'), throwsA(isA<NetworkFailure>()));
      server.on('/latest.json', [const HttpReply(404, '')]);
      await expectLater(api.check(current: '1.0.0', system: 'android'), throwsA(isA<NetworkFailure>()));
    });
  });

  group('обмен кода', () {
    Future<Object> enter(HttpReply answer, {String base = 'https://sub.stormgate.test'}) async {
      final server = FakeServer()..on('/api/app/exchange', [answer]);
      try {
        return await AuthApi(
          server.send,
          base,
        ).exchange(code: 'A7K9M2', hwid: '0123456789abcdef', system: 'android', model: 'Pixel 8', headers: const {'User-Agent': 'x'});
      } on LoginFailure catch (failure) {
        return failure.error;
      }
    }

    test('успешный вход и тело запроса', () async {
      final server = FakeServer()..on('/api/app/exchange', [reply('exchange_ok')]);
      final session = await AuthApi(
        server.send,
        'https://sub.stormgate.test',
      ).exchange(code: 'A7K9M2', hwid: '0123456789abcdef', system: 'windows', model: 'ПК', headers: const {});
      expect(session.subscriptionUrl.path, '/fixture-token-1');
      final ask = server.asked.single;
      expect((ask.method, ask.uri.path), ('POST', '/api/app/exchange'));
      expect(ask.body, {'code': 'A7K9M2', 'hwid': '0123456789abcdef', 'os': 'windows', 'model': 'ПК'});
    });

    test('каждая причина отказа доходит до экрана', () async {
      for (final (status, reason, error) in [
        (401, 'invalid_code', LoginError.invalidCode),
        (429, 'too_many_attempts', LoginError.tooMany),
        (403, 'subscription_missing', LoginError.missing),
        (403, 'subscription_expired', LoginError.expired),
        (403, 'subscription_paused', LoginError.paused),
        (409, 'device_limit', LoginError.deviceLimit),
        (400, 'invalid_request', LoginError.server),
      ]) {
        expect(await enter(HttpReply(status, '{"ok":false,"error":"текст","reason":"$reason"}')), error, reason: reason);
      }
      expect(await enter(const HttpReply(429, '')), LoginError.tooMany);
      expect(await enter(const HttpReply(502, '<html>')), LoginError.server);
      expect(await enter(const HttpReply(200, '{"ok":true}')), LoginError.server);
      expect(await enter(const HttpReply(200, ''), base: ''), LoginError.notConfigured);
      expect(await enter(const HttpReply(200, ''), base: 'http://sub.stormgate.test'), LoginError.notConfigured);
    });
  });

  test('настройки переживают запись и повреждение файла', () {
    const settings = AppSettings(language: 'en', autoConnect: true, lanDirect: false, mode: TunnelMode.proxy, selected: 'x');
    expect(AppSettings.decode(settings.encode()).encode(), settings.encode());
    for (final broken in [null, '', '[]', '{"language":5,"mode":"other","selected":7}']) {
      final value = AppSettings.decode(broken);
      expect((value.language, value.autoConnect, value.lanDirect, value.mode, value.selected), ('', false, true, TunnelMode.tun, ''));
    }
  });

  test('durable logout marker persists and an I/O failure is not reported as success', () async {
    final dir = await Directory.systemTemp.createTemp('stormgate-marker-fixture-');
    final path = '${dir.path}${Platform.pathSeparator}settings.json';
    try {
      final store = FileSettingsStore(dir.path);
      expect((await store.load()).logoutPending, isFalse);
      await store.save(const AppSettings(logoutPending: true), durable: true);
      expect((await FileSettingsStore(dir.path).load()).logoutPending, isTrue);
      await expectLater(FileSettingsStore(path).save(const AppSettings(), durable: true), throwsA(isA<FileSystemException>()));
      await store.save(const AppSettings(), durable: true);
      expect((await FileSettingsStore(dir.path).load()).logoutPending, isFalse);
    } finally {
      for (final name in [path, '$path.new']) {
        final file = File(name);
        if (await file.exists()) await file.delete();
      }
      await dir.delete();
    }
  });

  group('рисунки', () {
    test('путь SVG читается вместе с дугами и слитными признаками', () {
      final box = svgPath('M10 10h20v20h-20z').getBounds();
      expect((box.left, box.top, box.right, box.bottom), (10, 10, 30, 30));
      final arc = svgPath('M2 12a10 10 0 0 1 20 0a10 10 0 01-20 0').getBounds();
      expect(arc.width, closeTo(20, 0.1));
      expect(arc.height, closeTo(20, 0.1));
      expect(svgPath('M1 1 5 1 5 5').getBounds().right, 5, reason: 'пары после M продолжают линию');
      final smooth = svgPath('M4 21c1.5-4 4.5-6 8-6s6.5 2 8 6').getBounds();
      expect((smooth.left, smooth.right), (4, 20));
      expect(() => svgPath('M1 1 X2 2'), throwsFormatException);
    });

    test('все иконки помещаются в своё поле', () {
      for (final glyph in Glyph.values) {
        final box = svgPath(glyph.data).getBounds();
        expect(box.left >= 0 && box.top >= 0 && box.right <= 24 && box.bottom <= 24 && box.longestSide > 8, isTrue, reason: glyph.name);
      }
    });
  });
}
