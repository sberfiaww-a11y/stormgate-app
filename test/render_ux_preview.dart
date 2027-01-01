// Снимки настоящих экранов на учебных данных: без сети, туннеля и сервера.
//
// Запуск: STORMGATE_PREVIEW_DIR=<папка> flutter test test/render_ux_preview.dart
// Необязательно: STORMGATE_PREVIEW_ONLY=<часть имени снимка>, STORMGATE_PREVIEW_FONTS=<папка с segoeui.ttf>.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/app.dart';
import 'package:stormgate/core/core_api.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/core/updates.dart';
import 'package:stormgate/l10n/strings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';
import 'package:stormgate/ui/gate.dart';
import 'package:stormgate/ui/controls.dart';
import 'package:stormgate/ui/glyphs.dart';
import 'package:stormgate/ui/home_screen.dart';
import 'package:stormgate/ui/startup_screen.dart';
import 'package:stormgate/ui/profile_screen.dart';
import 'package:stormgate/ui/overlay.dart';

import 'support.dart';

final String? _folder = Platform.environment['STORMGATE_PREVIEW_DIR'];
final String _only = Platform.environment['STORMGATE_PREVIEW_ONLY'] ?? '';

/// Шрифт приложения и системный запасной: без него знак «∞» стал бы пустым квадратом.
Future<void> loadFonts() async {
  Future<void> add(String family, List<String> files) async {
    final loader = FontLoader(family);
    var found = false;
    for (final path in files) {
      final file = File(path);
      if (!file.existsSync()) continue;
      loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      found = true;
    }
    if (found) await loader.load();
  }

  final fonts = Platform.environment['STORMGATE_PREVIEW_FONTS'] ?? r'C:\Windows\Fonts';
  await add('Geologica', ['fonts/Geologica-StormGate.ttf']);
  await add('Segoe UI', ['$fonts/segoeui.ttf', '$fonts/segoeuib.ttf']);
  await add('monospace', ['$fonts/consola.ttf']);
}

/// Приложение на учебном стенде и снимки с него.
class Preview {
  Preview._(this.tester, this.bench, this.name);

  final WidgetTester tester;
  final Bench bench;
  final String name;
  final GlobalKey _paper = GlobalKey();

  static Future<Preview> open(
    WidgetTester tester,
    String name, {
    Size size = const Size(390, 844),
    bool day = false,
    double type = 1,
    String language = 'ru',
    bool signedIn = true,
    bool still = true,
    String subscription = 'subscription_full',
    EdgeInsets safe = EdgeInsets.zero,
    AppSettings settings = const AppSettings(),
  }) async {
    final wide = size.width >= 880;
    final bench = Bench(system: wide ? CoreSystem.windows : CoreSystem.android, signedIn: signedIn)
      ..now = DateTime.utc(2026, 12, 31, 12, 42, 18);
    final preview = Preview._(tester, bench, name);
    bench.settings.value = settings.copyWith(language: language);
    bench.server.on('/fixture-token-1', [_subscription(subscription)]);
    bench.engine.reachable.addAll({
      const Endpoint('fi.test', 443): 38,
      const Endpoint('fi.test', 9443): 72,
      const Endpoint('se.test', 443): 124,
      const Endpoint('se.test', 9443): null,
      const Endpoint('entry.test', 443): 32,
    });
    final view = tester.view, platform = tester.platformDispatcher;
    view
      ..devicePixelRatio = 2
      ..physicalSize = size * 2
      ..padding = FakeViewPadding(top: safe.top * 2, bottom: safe.bottom * 2)
      ..viewPadding = FakeViewPadding(top: safe.top * 2, bottom: safe.bottom * 2);
    platform
      ..platformBrightnessTestValue = day ? Brightness.light : Brightness.dark
      ..textScaleFactorTestValue = type
      ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: still);
    addTearDown(view.reset);
    addTearDown(platform.clearAllTestValues);
    await tester.runAsync(() async {
      await bench.boot();
      const delays = <int?>[39, 53, 124, null, 38, 72, 63, 95];
      bench.core.delays = {for (final (i, route) in (bench.controller.profiles?.profiles ?? const []).indexed) route.tag: delays[i % 8]};
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: preview._paper,
        child: StormGateApp(controller: bench.controller),
      ),
    );
    await preview.settle();
    return preview;
  }

  /// Срок в учебной подписке заменён близкой датой: на снимке он должен выглядеть обычно.
  static HttpReply _subscription(String name) {
    final source = reply(name), headers = {...source.headers}, packed = headers['x-stormgate-account'];
    if (name != 'subscription_full' || packed == null) return source;
    final expiry = DateTime.utc(2027, 1, 24, 12).millisecondsSinceEpoch ~/ 1000;
    final account = jsonDecode(utf8.decode(base64Decode(packed))) as Map<String, dynamic>;
    account
      ..['expires_at'] = expiry
      ..['devices'] = 2;
    headers['x-stormgate-account'] = base64Encode(utf8.encode(jsonEncode(account)));
    return HttpReply(200, source.body, headers);
  }

  Future<void> settle([Duration wait = const Duration(seconds: 1)]) async {
    await tester.runAsync(Bench.calm);
    await tester.pump();
    await tester.pump(wait);
  }

  Future<void> run(Future<void> Function() action) async {
    await tester.runAsync(() async {
      await action();
      await Bench.calm();
    });
    await settle();
  }

  ServerProfile route(LocationGroup group, [int place = 0]) => bench.controller.profiles!.of(group)[place];

  /// Начинает подключение и не ждёт его конца: ответ движка держит `hold`.
  Future<void> begin() => run(() async => unawaited(bench.controller.connect()));

  Future<void> connect() async {
    await run(bench.controller.connect);
    bench.core.speed.add(const Traffic(240 * 1024, 6 * 1024 * 1024));
    await settle();
  }

  /// Состояние, в котором приложение застал снимок. Каждое получено событием движка, а не подставлено экрану.
  Future<void> reach(String state) async {
    final controller = bench.controller, engine = bench.engine;
    switch (state) {
      case 'off':
        await run(controller.measure);
      case 'connecting':
        engine.hold = Completer<void>();
        await begin();
      case 'checking':
        bench.core.hold = Completer<void>();
        await begin();
      case 'unavailable':
        bench.core.knowsProfile = false;
        await connect();
      case 'on':
        await connect();
      case 'reconnecting':
        await connect();
        engine.emit(const EngineEvent(LinkState.connecting));
        await settle();
      case 'stop-unconfirmed':
        await connect();
        await run(() async {
          final failed = engine.holdStop = Completer<void>();
          final stopping = controller.disconnect();
          failed.completeError(PlatformException(code: 'coreFailed'));
          expect(await stopping, isFalse);
          engine.holdStop = null;
        });
        await settle(const Duration(seconds: 6));
        expect(find.text(Strings.of(controller.language).stopUnknown), findsWidgets);
        expect(find.text(Strings.of(controller.language).retry), findsWidgets);
      case 'stopping':
        await connect();
        engine.emit(const EngineEvent(LinkState.stopping));
        await settle();
      case 'problem':
        engine.failures.add(EngineFailure.coreFailed);
        await run(controller.connect);
        await settle(const Duration(seconds: 6)); // сообщение внизу уже погасло
      case 'silent':
        await run(() => controller.select(route(LocationGroup.sweden)));
        bench.core.delays = {...bench.core.delays, route(LocationGroup.sweden).tag: null, route(LocationGroup.sweden, 1).tag: 65};
        await connect();
        await run(controller.measure);
      default:
        throw ArgumentError.value(state);
    }
  }

  /// Assert user-facing desktop geometry with the actual font, not just absence of overflow.
  void checkFirstWord(Finder renderedText, String word) {
    final rich = find.descendant(of: renderedText, matching: find.byType(RichText));
    final box = tester.renderObject<RenderParagraph>(rich);
    final lineTops = box
        .getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: word.length))
        .map((rect) => rect.top.round())
        .toSet();
    expect(lineTops, hasLength(1), reason: 'the first word "$word" must fit without splitting at 320px / 200%');
  }

  void checkDesktopRail() {
    final logicalHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final status = find.text(Strings.of(bench.controller.language).stateOn);
    expect(tester.getTopLeft(status).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.byType(GateScene)).dy));
    expect(tester.getBottomLeft(find.byType(SessionPanel)).dy, lessThanOrEqualTo(logicalHeight + 1));
    expect(tester.getBottomLeft(find.byType(AccountStrip)).dy, lessThanOrEqualTo(logicalHeight + 1));
  }

  Future<void> shot([String suffix = '']) async {
    expect(tester.takeException(), isNull);
    final paper = _paper.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await paper.toImage(pixelRatio: 2);
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File('$_folder/$name$suffix.png').writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      } finally {
        image.dispose();
      }
    });
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    bench.controller.dispose();
  }
}

void main() {
  setUpAll(loadFonts);
  const small = Size(360, 640), window = Size(1280, 800);

  void scene(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, body, skip: _folder == null || !name.contains(_only));

  // Actual cold-start UI: hold local fixture operations, not a fake sleep.
  for (final (name, day, size, text, language, failure) in [
    ('startup-night', false, const Size(390, 844), 1.0, 'ru', false),
    ('startup-day', true, const Size(390, 844), 1.0, 'ru', false),
    ('startup-wide', false, const Size(1280, 800), 1.0, 'en', false),
    ('startup-320-200', true, const Size(320, 568), 2.0, 'ru', true),
  ]) {
    scene(name, (tester) async {
      final bench = Bench(system: size.width >= 880 ? CoreSystem.windows : CoreSystem.android, systemLanguage: language);
      bench.settings.value = AppSettings(language: language);
      final preview = Preview._(tester, bench, name);
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = size * 2;
      tester.platformDispatcher
        ..platformBrightnessTestValue = day ? Brightness.light : Brightness.dark
        ..textScaleFactorTestValue = text
        ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final device = bench.engine.holdDevice = Completer<void>();
      final account = bench.vault.holdRead = Completer<void>();
      final restore = bench.engine.holdAttach = Completer<void>();
      bench.engine.failInitialLink = failure;
      await tester.pumpWidget(
        RepaintBoundary(
          key: preview._paper,
          child: StormGateApp(controller: bench.controller),
        ),
      );
      await preview.run(() async => unawaited(bench.controller.boot()));
      expect(find.text(StartupScreen.label(BootStage.device, language)), findsOneWidget);
      await preview.shot('-device');
      await preview.run(() async => device.complete());
      expect(find.text(StartupScreen.label(BootStage.account, language)), findsOneWidget);
      await preview.shot('-account');
      await preview.run(() async => account.complete());
      expect(find.text(StartupScreen.label(BootStage.restore, language)), findsOneWidget);
      await preview.shot('-restore');
      await preview.run(() async => restore.complete());
      if (failure) {
        expect(find.text('Повторить'), findsOneWidget);
        expect(
          tester.getBottomRight(find.text('Повторить')).dy,
          lessThanOrEqualTo(size.height),
          reason: 'retry remains on the first error viewport at 200 percent',
        );
        await preview.shot('-failed');
        bench.engine.failInitialLink = false;
        await tester.ensureVisible(find.text('Повторить'));
        await tester.tap(find.text('Повторить'));
        await preview.settle();
      }
      expect(find.byType(StartupScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      await preview.shot('-ready');
      await preview.close();
    });
  }

  for (final wide in [false, true]) {
    final name = wide ? 'wide-day-confirming-off' : 'phone-night-confirming-off';
    scene(name, (tester) async {
      final preview = await Preview.open(tester, name, size: wide ? window : const Size(390, 844), day: wide);
      await preview.connect();
      final c = preview.bench.controller, engine = preview.bench.engine;
      final answer = engine.holdStop = Completer<void>();
      await preview.run(() async {
        unawaited(c.disconnect());
        engine.emit(const EngineEvent(LinkState.off));
      });
      expect(c.awaitingStopAck, isTrue);
      expect(find.text(Strings.of(c.language).stopWaiting), findsWidgets);
      await preview.shot();
      await preview.run(() async { answer.complete(); });
      await preview.close();
    });
  }

  for (final day in [false, true]) {
    final look = day ? 'day' : 'night';
    for (final state in ['off', 'connecting', 'checking', 'unavailable', 'on', 'reconnecting', 'stopping', 'stop-unconfirmed', 'problem', 'silent']) {
      scene('phone-$look-$state', (tester) async {
        final preview = await Preview.open(
          tester,
          'phone-$look-$state',
          day: day,
          settings: const AppSettings(selected: '🇫🇮 Финляндия · Основной ∞'),
        );
        await preview.reach(state);
        await preview.shot();
        await preview.close();
      });
    }
    for (final state in ['off', 'checking', 'on', 'stop-unconfirmed', 'problem']) {
      scene('small-$look-$state', (tester) async {
        final preview = await Preview.open(tester, 'small-$look-$state', size: small, day: day);
        await preview.reach(state);
        await preview.shot();
        await preview.close();
      });
      scene('wide-$look-$state', (tester) async {
        final preview = await Preview.open(
          tester,
          'wide-$look-$state',
          size: window,
          day: day,
          settings: const AppSettings(selected: '🇫🇮 Финляндия · Основной ∞'),
        );
        await preview.reach(state);
        if (state == 'on') preview.checkDesktopRail();
        await preview.shot();
        await preview.close();
      });
    }
    scene('large-$look', (tester) async {
      final preview = await Preview.open(tester, 'large-$look', day: day, type: 2);
      await preview.reach('off');
      await preview.shot('-off');
      await preview.reach('on');
      await preview.shot('-on');
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -900));
      await preview.settle();
      await preview.shot('-on-end');
      await preview.close();
    });
    scene('locations-$look', (tester) async {
      final preview = await Preview.open(
        tester,
        'locations-$look',
        day: day,
        settings: AppSettings(selected: '🇫🇮 Финляндия · Основной ∞', favorites: {'🇫🇮 Финляндия · Основной ∞'}),
      );
      await tester.tap(find.byType(LocationCard));
      await preview.settle();
      await preview.shot('-closed');
      for (final group in [LocationGroup.finland, LocationGroup.sweden]) {
        final row = find.byKey(ValueKey('group-${group.name}'));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await preview.settle();
      }
      await preview.shot('-open');
      await tester.tap(find.text(Strings.russian.favorites));
      await preview.settle();
      await preview.shot('-favorites');
      await preview.close();
    });
    scene('profile-$look', (tester) async {
      final preview = await Preview.open(tester, 'profile-$look', day: day);
      await tester.tap(find.bySemanticsLabel(Strings.russian.profile));
      await preview.settle();
      await preview.shot();
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await preview.settle();
      await preview.shot('-end');
      await preview.close();
    });
    scene('login-$look', (tester) async {
      final preview = await Preview.open(tester, 'login-$look', day: day, signedIn: false);
      await preview.shot();
      preview.bench.server.on('/api/app/exchange', [const HttpReply(401, '{"reason":"invalid_code"}')]);
      await tester.enterText(find.byType(EditableText), 'A7K9M2');
      await preview.settle();
      await tester.enterText(find.byType(EditableText), 'A7K');
      await preview.settle();
      await preview.shot('-typing');
      await preview.close();
    });
    scene('expired-$look', (tester) async {
      final preview = await Preview.open(tester, 'expired-$look', day: day, subscription: 'subscription_expired');
      await preview.shot();
      await preview.close();
    });
    scene('login-wide-$look', (tester) async {
      final preview = await Preview.open(tester, 'login-wide-$look', size: window, day: day, signedIn: false);
      await preview.shot();
      await preview.close();
    });
    scene('profile-wide-$look', (tester) async {
      final preview = await Preview.open(tester, 'profile-wide-$look', size: window, day: day);
      await tester.tap(find.bySemanticsLabel(Strings.russian.profile));
      await preview.settle();
      await preview.shot();
      await preview.close();
    });
    scene('dialog-$look', (tester) async {
      final preview = await Preview.open(tester, 'dialog-$look', day: day);
      final strings = Strings.russian;
      unawaited(
        ask(
          tester.element(find.byType(HomeScreen)),
          title: strings.signOutTitle,
          text: strings.signOutText,
          yes: strings.signOut,
          no: strings.cancel,
          danger: true,
        ),
      );
      await preview.settle();
      await preview.shot();
      await preview.close();
    });
  }

  scene('profile-actions-theme', (tester) async {
    final preview = await Preview.open(tester, 'profile-actions-theme', size: window, day: true);
    final strings = Strings.russian;
    await tester.tap(find.bySemanticsLabel(strings.profile));
    await preview.settle();
    expect(find.text(strings.manageDevices), findsOneWidget);
    await preview.shot('-system-light');
    await tester.tap(find.text(strings.appearanceNight));
    await preview.settle();
    expect(preview.bench.settings.value.appearance, AppearanceMode.night);
    expect(MediaQuery.platformBrightnessOf(tester.element(find.byType(ProfileScreen))), Brightness.dark);
    await preview.shot('-app-dark');
    final diagnostic = find.text(strings.diagnosticTitle);
    await tester.ensureVisible(diagnostic);
    await tester.tap(diagnostic);
    await preview.settle();
    expect(find.text(strings.copyReport), findsOneWidget);
    await preview.shot('-diagnostic');
    await preview.close();
  });

  scene('large-locations-320', (tester) async {
    final preview = await Preview.open(tester, 'large-locations-320', size: const Size(320, 568), type: 2);
    await tester.ensureVisible(find.byType(LocationCard));
    await tester.tap(find.byType(LocationCard));
    await preview.settle();
    final autoName = Strings.russian.routeName(preview.route(LocationGroup.auto));
    preview.checkFirstWord(find.text(autoName), autoName.split('\u00a0').first);
    await preview.shot('-entry');
    final finland = find.byKey(const ValueKey('group-finland'));
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(finland, 150, scrollable: list);
    await Scrollable.ensureVisible(tester.element(finland), alignment: 0.25);
    await preview.settle();
    final header = find.descendant(of: finland, matching: find.byType(BoltText));
    final paragraph = find.descendant(of: header, matching: find.byType(RichText));
    expect(tester.renderObject<RenderParagraph>(paragraph).didExceedMaxLines, isFalse);
    // Activate the visible header, not a large row's geometric centre behind the pinned title.
    await tester.tap(header.hitTestable());
    await preview.settle();
    expect(tester.widget<Pressable>(finland).expanded, isTrue);
    final first = find.text(Strings.russian.routeName(preview.route(LocationGroup.finland)));
    expect(first, findsOneWidget);
    preview.checkFirstWord(first, 'Финляндия');
    await Scrollable.ensureVisible(tester.element(first), alignment: 0.65);
    await preview.settle();
    await preview.shot('-group');
    await preview.close();
  });

  scene('phone-notch', (tester) async {
    final preview = await Preview.open(tester, 'phone-notch', size: const Size(412, 915), safe: const EdgeInsets.only(top: 38, bottom: 24));
    preview.bench.controller.update = UpdateInfo(version: '1.1.0', url: Uri.parse('https://example.com/app'), notes: const {});
    await preview.reach('on');
    await preview.shot('-on');
    await preview.close();
  });
  scene('phone-english', (tester) async {
    final preview = await Preview.open(tester, 'phone-english', language: 'en', size: small);
    await preview.reach('on');
    await preview.shot('-on');
    await preview.close();
  });
  scene('phone-quick', (tester) async {
    final preview = await Preview.open(
      tester,
      'phone-quick',
      settings: const AppSettings(
        selected: '🇫🇮 Финляндия · Основной ∞',
        lastConnected: '🇸🇪 Швеция · Основной ∞',
        favorites: {'🇷🇺 Россия · Финляндия ∞'},
        pinned: '🇷🇺 Россия · Финляндия ∞',
      ),
    );
    await preview.reach('off');
    await preview.shot();
    await preview.close();
  });
  for (final width in [880.0, 1000.0, 1920.0]) {
    scene('wide-${width.round()}', (tester) async {
      final preview = await Preview.open(tester, 'wide-${width.round()}', size: Size(width, width > 1500 ? 1040 : 640));
      await preview.reach('on');
      preview.checkDesktopRail();
      await preview.shot('-on');
      await preview.close();
    });
  }

  // Раскрытие и закрытие кадр за кадром: движение начинается только с ответом движка.
  for (final day in [false, true]) {
    scene('motion-${day ? 'day' : 'night'}', (tester) async {
      final preview = await Preview.open(tester, 'motion-${day ? 'day' : 'night'}', day: day, still: false);
      final hold = preview.bench.engine.hold = Completer<void>();
      await tester.runAsync(() async {
        unawaited(preview.bench.controller.connect());
        await Bench.calm();
      });
      await tester.pump();
      Future<void> film(String part, int frames, int step) async {
        for (var i = 0; i < frames; i++) {
          await preview.shot('-$part-${'$i'.padLeft(2, '0')}');
          await tester.pump(Duration(milliseconds: step));
        }
      }

      await film('1start', 6, 400);
      final probe = preview.bench.core.hold = Completer<void>();
      hold.complete();
      await tester.runAsync(Bench.calm);
      await tester.pump();
      await film('1verify', 5, 200);
      probe.complete();
      await tester.runAsync(Bench.calm);
      await tester.pump();
      await film('2open', 7, 150);
      expect(tester.state<GateSceneState>(find.byType(GateScene)).moving, isFalse);
      preview.bench.engine.emit(const EngineEvent(LinkState.connecting));
      await tester.runAsync(Bench.calm);
      await tester.pump();
      expect(find.text(Strings.russian.stateOn), findsNothing);
      expect(find.text(Strings.russian.reconnect), findsOneWidget);
      await film('3restore', 6, 400);
      await preview.close();
    });
  }
}
