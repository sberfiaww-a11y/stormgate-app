import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/app.dart';
import 'package:stormgate/core/core_api.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/l10n/strings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';
import 'package:stormgate/ui/backdrop.dart';
import 'package:stormgate/ui/code_input.dart';
import 'package:stormgate/ui/controls.dart';
import 'package:stormgate/ui/glyphs.dart';
import 'package:stormgate/ui/home_screen.dart';
import 'package:stormgate/ui/locations_screen.dart';
import 'package:stormgate/ui/login_screen.dart';
import 'package:stormgate/ui/metel.dart';
import 'package:stormgate/ui/power_button.dart';
import 'package:stormgate/ui/profile_screen.dart';

import 'support.dart';

const Strings ru = Strings.russian;

Finder button(String text) => find.widgetWithText(IceButton, text);
Finder title(String text) => find.byWidgetPredicate((widget) => widget is BoltText && widget.text == text);

/// Закрывает экран и останавливает таймеры приложения до конца теста.
Future<void> leave(WidgetTester tester, Bench bench) async {
  await tester.pumpWidget(const SizedBox());
  bench.controller.dispose();
}

void main() {
  /// Буфер обмена теста. `null`: пусто.
  String? clipboard;
  int clipboardReads = 0;

  setUp(() {
    clipboard = null;
    clipboardReads = 0;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      // EditableText may check availability (hasStrings) for its editing controls;
      // the privacy invariant is never fetching the clipboard's contents without a user action.
      if (call.method == 'Clipboard.getData') clipboardReads++;
      return switch (call.method) {
        'Clipboard.getData' => clipboard == null ? null : {'text': clipboard},
        'Clipboard.hasStrings' => {'value': clipboard != null},
        _ => null,
      };
    });
  });

  group('вход', () {
    Future<Bench> open(WidgetTester tester) async {
      final bench = Bench(signedIn: false);
      await tester.runAsync(bench.boot);
      await show(tester, LoginScreen(controller: bench.controller, strings: ru, bot: 'fixture_gate_bot'));
      return bench;
    }

    testWidgets('шесть ячеек, вход начинается с последним знаком', (tester) async {
      final bench = await open(tester);
      expect(find.byType(MetelBadge), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'a7k9m');
      await tester.pump();
      expect(bench.server.asked, isEmpty);
      for (final sign in ['A', '7', 'K', '9', 'M']) {
        expect(find.descendant(of: find.byType(CodeInput), matching: find.text(sign)), findsOneWidget);
      }
      await tester.enterText(find.byType(EditableText), 'a7k9m2');
      await tester.runAsync(Bench.calm);
      expect(bench.controller.signedIn, isTrue);
      await leave(tester, bench);
    });

    testWidgets('отказ объяснён, поле очищено, тот же код из буфера сам не повторяется', (tester) async {
      final bench = await open(tester);
      bench.server.on('/api/app/exchange', [const HttpReply(401, '{"reason":"invalid_code"}')]);
      clipboard = 'A7K9M2';
      await tester.enterText(find.byType(EditableText), 'A7K9M2');
      await tester.runAsync(Bench.calm);
      await tester.pump();
      expect(find.text(ru.login.values.first), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(Bench.calm);
      expect(bench.server.asked, hasLength(1));
      await leave(tester, bench);
    });

    testWidgets('буфер обмена не читается при старте и возвращении; явная вставка требует подтверждения', (tester) async {
      clipboard = 'A7K9M2';
      final bench = await open(tester);
      expect(clipboardReads, 0);
      expect(bench.server.asked, isEmpty);
      Future<void> comeBack(String? text) async {
        clipboard = text;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.runAsync(Bench.calm);
        await tester.pump();
      }

      for (final other in [null, 'Привет', 'пароль: A7K9M2', 'a7k9m2x']) {
        await comeBack(other);
        expect(bench.server.asked, isEmpty, reason: '$other');
      }
      await comeBack('A7K9M2');
      expect(clipboardReads, 0);
      expect(bench.server.asked, isEmpty);
      await tester.ensureVisible(button(ru.loginPaste));
      await tester.tap(button(ru.loginPaste));
      await tester.runAsync(Bench.calm);
      await tester.pump();
      expect(clipboardReads, 1);
      expect(bench.server.asked, isEmpty);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'A7K9M2');
      await tester.ensureVisible(button(ru.loginSubmit));
      await tester.tap(button(ru.loginSubmit));
      await tester.runAsync(Bench.calm);
      expect(bench.controller.signedIn, isTrue);
      await leave(tester, bench);
    });

    testWidgets('accessibility text field accepts set text and selection without reading clipboard', (tester) async {
      final bench = await open(tester);
      final handle = tester.ensureSemantics();
      try {
        final field = find.bySemanticsLabel(ru.loginCode);
        final node = tester.getSemantics(field);
        final semantics = node.getSemanticsData();
        expect(semantics.hasAction(SemanticsAction.setText), isTrue);
        expect(semantics.hasAction(SemanticsAction.setSelection), isTrue);
        tester.binding.renderViews.single.owner!.semanticsOwner!.performAction(node.id, SemanticsAction.setText, 'a7k');
        await tester.pump();
        final controller = tester.widget<EditableText>(find.byType(EditableText)).controller;
        expect(controller.text, 'A7K');
        tester.binding.renderViews.single.owner!.semanticsOwner!.performAction(node.id, SemanticsAction.setSelection, {'base': 1, 'extent': 2});
        await tester.pump();
        expect(controller.selection, const TextSelection(baseOffset: 1, extentOffset: 2));
        expect(clipboardReads, 0);
        expect(bench.server.asked, isEmpty);
      } finally {
        handle.dispose();
        await leave(tester, bench);
      }
    });

    testWidgets('кнопка открывает бота на экране приложения, ограничение по системам видно', (tester) async {
      final bench = await open(tester);
      await tester.ensureVisible(button(ru.loginGetCode));
      await tester.tap(button(ru.loginGetCode));
      expect(bench.engine.opened, ['https://t.me/fixture_gate_bot?start=app_login']);
      expect(find.textContaining('Happ'), findsOneWidget);
      await leave(tester, bench);
    });
  });

  group('главный экран', () {
    Future<Bench> open(WidgetTester tester, {CoreSystem system = CoreSystem.android, Size size = const Size(390, 844)}) async {
      final bench = Bench(system: system);
      await tester.runAsync(bench.boot);
      await show(tester, HomeScreen(controller: bench.controller), size: size);
      return bench;
    }

    testWidgets('кнопка проводит через все состояния', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final bench = await open(tester);
        expect(find.text(ru.stateOff), findsOneWidget);
        final hold = bench.engine.hold = Completer<void>();
        await tester.tap(find.byType(PowerButton));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text(ru.stateConnecting), findsOneWidget);
        expect(bench.engine.described['state'], 'connecting');
        hold.complete();
        await tester.runAsync(Bench.calm);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text(ru.stateOn), findsOneWidget);
        expect(find.text(ru.hintOn), findsOneWidget);
        expect(find.bySemanticsLabel('00:00:09'), findsOneWidget);
        bench.core.speed.add(const Traffic(150 * 1024, 1258291));
        await tester.runAsync(Bench.calm);
        await tester.pumpAndSettle();
        expect(find.textContaining('1,2 МБ/с', findRichText: true), findsOneWidget);
        expect(find.textContaining('150 КБ/с', findRichText: true), findsOneWidget);
        await tester.tap(find.byType(PowerButton));
        await tester.runAsync(Bench.calm);
        await tester.pumpAndSettle();
        expect(find.text(ru.stateOff), findsOneWidget);
        await leave(tester, bench);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('срок, устройства и локация на месте', (tester) async {
      final bench = await open(tester);
      expect(find.text('Автовыбор\u00a0∞'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(LocationCard),
          matching: find.byWidgetPredicate((w) => w is FlagIcon && w.group == LocationGroup.auto),
        ),
        findsOneWidget,
      );
      expect(find.text('до 02.10.2096'), findsOneWidget);
      expect(find.text('1 из 3'), findsOneWidget);
      await leave(tester, bench);
    });

    testWidgets('an expired account without a bot link offers a functional refresh rather than dead renewal', (tester) async {
      final b = Bench();
      final account = jsonDecode(b.vault.values['session']!) as Map<String, dynamic>;
      account['links'] = {};
      b.vault.values['session'] = jsonEncode(account);
      b.server.on('/fixture-token-1', [reply('subscription_expired')]);
      await tester.runAsync(b.boot);
      await show(tester, HomeScreen(controller: b.controller));
      expect(button(ru.renew), findsNothing);
      expect(find.text(ru.refreshAccessNote), findsOneWidget);
      final calls = b.server.asked.length;
      await tester.ensureVisible(button(ru.refresh));
      await tester.tap(button(ru.refresh));
      await tester.runAsync(Bench.calm);
      expect(b.server.asked.length, greaterThan(calls));
      expect(b.engine.opened, isEmpty);
      await leave(tester, b);
    });

    testWidgets('истёкшая подписка ведёт к продлению', (tester) async {
      final bench = Bench();
      bench.server.on('/fixture-token-1', [reply('subscription_expired')]);
      await tester.runAsync(bench.boot);
      await show(tester, HomeScreen(controller: bench.controller));
      expect(find.text(ru.expired), findsOneWidget);
      await tester.ensureVisible(button(ru.renew));
      await tester.tap(button(ru.renew));
      expect(bench.engine.opened, ['https://t.me/fixture_gate_bot?start=app_renew']);
      await leave(tester, bench);
    });

    testWidgets('paused subscription opens support, never a different renewal flow', (tester) async {
      final b = Bench();
      b.server.on('/fixture-token-1', [reply('subscription_paused')]);
      await tester.runAsync(b.boot);
      await show(tester, HomeScreen(controller: b.controller));
      expect(button(ru.renew), findsNothing);
      final support = button(ru.support);
      expect(support, findsWidgets);
      await tester.ensureVisible(support.first);
      await tester.tap(support.first);
      expect(b.engine.opened, [b.controller.session!.helpUrl]);
      await leave(tester, b);
    });

    for (final size in const [Size(320, 568), Size(390, 844), Size(844, 390), Size(1200, 800)]) {
      testWidgets('помещается на экране ${size.width.round()}×${size.height.round()}', (tester) async {
        final bench = await open(tester, size: size);
        await tester.runAsync(bench.controller.connect);
        await tester.runAsync(Bench.calm);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await leave(tester, bench);
      });
    }
  });

  group('локации', () {
    testWidgets('четыре группы в строгом порядке, внутри восемь профилей', (tester) async {
      final bench = Bench();
      await tester.runAsync(bench.boot);
      bench.engine.reachable.addAll({const Endpoint('se.test', 443): null, const Endpoint('se.test', 9443): null});
      await show(tester, LocationsScreen(controller: bench.controller), size: const Size(390, 1500));
      final groups = tester.widgetList<BoltText>(find.byType(BoltText)).map((widget) => widget.text).toList();
      expect(groups, ['⚡️ Авто', 'Россия ⚡️', 'Швеция', 'Финляндия']);
      final places = [for (final name in groups) tester.getTopLeft(title(name)).dy];
      expect(places, [...places]..sort());
      // Country accordions are intentionally collapsed; expanding each preserves all original routes.
      for (final group in LocationGroup.values.where((g) => g != LocationGroup.auto)) {
        final first = bench.controller.profiles!.of(group).first;
        expect(find.text(ru.routeName(first)), findsNothing);
        await tester.ensureVisible(title(group.title));
        await tester.tap(title(group.title));
        await tester.pump();
      }
      for (final profile in bench.controller.profiles!.profiles) {
        expect(find.text(profile.title.replaceAll(' ∞', '\u00a0∞')), findsOneWidget, reason: profile.tag);
      }
      await tester.runAsync(Bench.calm);
      await tester.pump();
      Finder inGroup(LocationGroup group, String text) =>
          find.descendant(of: find.byWidgetPredicate((widget) => widget is GroupCard && widget.group == group), matching: find.text(text));
      expect(inGroup(LocationGroup.finland, ru.online), findsOneWidget);
      expect(inGroup(LocationGroup.sweden, ru.offline), findsNWidgets(3), reason: 'группа и оба её профиля');
      expect(inGroup(LocationGroup.finland, '40 мс'), findsNWidgets(2));
      await leave(tester, bench);
    });

    testWidgets('выбор запоминается и возвращает на главный экран', (tester) async {
      final bench = Bench();
      await tester.runAsync(bench.boot);
      await show(tester, LocationsScreen(controller: bench.controller), size: const Size(390, 1500));
      await tester.runAsync(Bench.calm);
      await tester.pump();
      await tester.tap(title(LocationGroup.finland.title));
      await tester.pump();
      await tester.tap(find.text('Финляндия · Резерв\u00a0∞'));
      await tester.runAsync(Bench.calm);
      expect(bench.settings.value.selected, '🇫🇮 Финляндия · Резерв ∞');
      await leave(tester, bench);
    });
  });

  group('профиль', () {
    testWidgets('на Android нет настроек Windows', (tester) async {
      final bench = Bench();
      await tester.runAsync(bench.boot);
      await show(tester, ProfileScreen(controller: bench.controller), size: const Size(390, 1900));
      await tester.runAsync(Bench.calm);
      await tester.pump();
      expect(find.text('Дом'), findsOneWidget);
      expect(find.text('3 месяца'), findsOneWidget);
      expect(find.text(ru.mode), findsNothing);
      expect(find.text(ru.launchAtLogin), findsNothing);
      await leave(tester, bench);
    });

    testWidgets('на Windows есть режим и автозапуск, настройки сохраняются', (tester) async {
      final bench = Bench(system: CoreSystem.windows);
      await tester.runAsync(bench.boot);
      await show(tester, ProfileScreen(controller: bench.controller), size: const Size(480, 2000));
      await tester.runAsync(Bench.calm);
      await tester.pump();
      expect(find.text(ru.launchAtLogin), findsOneWidget);
      await tester.tap(find.text(ru.modeProxy));
      await tester.tap(find.text(ru.lanDirect));
      await tester.tap(find.text('English'));
      await tester.runAsync(Bench.calm);
      await tester.pump();
      final settings = bench.settings.value;
      expect((settings.mode, settings.lanDirect, settings.language), (TunnelMode.proxy, false, 'en'));
      expect(find.text(Strings.english.settings), findsOneWidget);
      await leave(tester, bench);
    });
  });

  group('приложение целиком', () {
    testWidgets('вход, главный экран и выход с подтверждением', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        tester.view
          ..physicalSize = const Size(1170, 5700)
          ..devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        final bench = Bench(signedIn: false);
        await tester.pumpWidget(StormGateApp(controller: bench.controller));
        await tester.runAsync(bench.boot);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(LoginScreen), findsOneWidget);
        await tester.enterText(find.byType(EditableText), 'A7K9M2');
        await tester.runAsync(Bench.calm);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(HomeScreen), findsOneWidget);
        await tester.tap(find.bySemanticsLabel(ru.profile));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(button(ru.signOut));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(ru.signOutTitle), findsOneWidget);
        await tester.tap(button(ru.cancel));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(bench.controller.signedIn, isTrue);
        await tester.tap(button(ru.signOut));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(button(ru.signOut).last);
        await tester.runAsync(Bench.calm);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(bench.vault.values, isEmpty);
        await leave(tester, bench);
      } finally {
        semantics.dispose();
      }
    });
  });

  testWidgets('новогодний слой выключается одним параметром', (tester) async {
    for (final winter in [true, false]) {
      await show(
        tester,
        Backdrop(
          winter: winter,
          child: Center(child: MetelBadge(size: 96, winter: winter)),
        ),
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  test('тексты на двух языках полны и нейтральны', () {
    final forbidden = RegExp(
      r'(?<![\p{L}])(?:LTE|ЛТЕ|bypass\w*|censor\w*|blocked|firewall|обход\p{L}*|блокиров\p{L}*|цензур\p{L}*)(?![\p{L}])',
      caseSensitive: false,
      unicode: true,
    );
    for (final strings in [Strings.russian, Strings.english]) {
      expect(strings.login.keys.toSet().length, strings.login.length);
      expect(strings.notices.keys, unorderedEquals(NoticeCode.values));
      for (final text in [
        ...strings.login.values,
        ...strings.notices.values,
        strings.lanDirect,
        strings.lanDirectNote,
        strings.loginSystems,
      ]) {
        expect(text, isNotEmpty);
        expect(forbidden.hasMatch(text), isFalse, reason: text);
      }
    }
    expect(RegExp('[А-Яа-я]').hasMatch([...Strings.english.login.values, ...Strings.english.notices.values].join()), isFalse);
    expect(EngineFailure.values, hasLength(5));
  });
}
