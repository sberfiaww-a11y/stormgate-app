import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/app.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/l10n/strings.dart';
import 'package:stormgate/ui/home_screen.dart';
import 'package:stormgate/ui/locations_screen.dart';
import 'package:stormgate/ui/profile_screen.dart';
import 'package:stormgate/ui/power_button.dart';
import 'package:stormgate/ui/theme.dart';

import 'render_ux_preview.dart' show Preview;
import 'support.dart';

Future<void> _ready(WidgetTester t) async {
  await t.runAsync(Bench.calm);
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
}

void main() {
  test('saved places are backward compatible and survive a settings round trip', () {
    expect(AppSettings.decode('{"selected":"🇸🇪 place"}').favorites, isEmpty);
    expect(AppSettings.decode('{"favorites":false}').favorites, isEmpty);
    final s = AppSettings.decode('{"favorites":["one","one",5,"","two"]}');
    expect(s.favorites, {'one', 'two'});
    expect(AppSettings.decode(s.copyWith(language: 'en').encode()).favorites, s.favorites);
  });

  for (final lang in ['ru', 'en']) {
    testWidgets('open app → bookmark → filter → reopen → remove ($lang)', (t) async {
      final semantics = t.ensureSemantics();
      final bench = Bench();
      t.view
        ..physicalSize = const Size(420, 860)
        ..devicePixelRatio = 1;
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);

      final s = Strings.of(lang);
      bench.settings.value = AppSettings(language: lang);
      await t.runAsync(bench.boot);
      await t.pumpWidget(StormGateApp(controller: bench.controller));
      await _ready(t);
      Future<void> tap(Finder f) async {
        if (f.hitTestable().evaluate().isEmpty) await t.ensureVisible(f);
        await t.tap(f);
        await _ready(t);
      }

      Future<void> open() => tap(find.byType(LocationCard));
      await open();
      await tap(find.bySemanticsLabel(s.favorites));
      expect(find.text(s.noFavorites), findsOneWidget);
      await tap(find.text(s.showAllLocations));
      final item = bench.controller.profiles!.profiles.first;
      final save = find.bySemanticsLabel('${s.saveLocation}: ${s.routeName(item)}');
      final node = t.getSemantics(save);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      await tap(save);
      expect(bench.settings.value.favorites, {item.tag});
      expect(bench.engine.started, isEmpty, reason: 'bookmarking must not start or change a tunnel');
      await tap(find.bySemanticsLabel(s.favorites));
      expect(find.byType(GroupCard), findsOneWidget);
      await tap(find.text(s.routeName(item)));
      expect(find.byType(HomeScreen), findsOneWidget);
      await open();
      await tap(find.bySemanticsLabel(s.favorites));
      await tap(find.bySemanticsLabel('${s.unsaveLocation}: ${s.routeName(item)}'));
      expect(find.text(s.noFavorites), findsOneWidget);
      expect(bench.settings.value.favorites, isEmpty);
      await tap(find.bySemanticsLabel(s.back));
      await tap(find.bySemanticsLabel(s.support));
      expect(bench.engine.opened.last, contains('fixture_support'));
      await t.pumpWidget(const SizedBox());
      bench.controller.dispose();
      semantics.dispose();
    });
  }

  testWidgets('320 px, enlarged type, keyboard activation and live system-theme switch', (t) async {
    final bench = Bench();
    t.view
      ..physicalSize = const Size(320, 710)
      ..devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await t.runAsync(bench.boot);
    await t.pumpWidget(StormGateApp(controller: bench.controller));
    await _ready(t);
    expect(t.takeException(), isNull);
    expect(DefaultTextStyle.of(t.element(find.byType(HomeScreen))).style.color, Ice.text);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await _ready(t);
    final ctx = t.element(find.byType(HomeScreen));
    expect(DefaultTextStyle.of(ctx).style.color, Ice.text.onSurface(ctx));
    final contrast = (Ice.glass.onSurface(ctx).computeLuminance() + 0.05) / (Ice.muted.onSurface(ctx).computeLuminance() + 0.05);
    expect(contrast, greaterThan(4.5));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await _ready(t);
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    bench.controller.dispose();
  });

  testWidgets('same tap target before and after connect, and readable locations at 200%', (t) async {
    final bench = Bench();
    t.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.runAsync(bench.boot);
    await t.pumpWidget(StormGateApp(controller: bench.controller));
    await _ready(t);
    final button = find.byType(PowerButton);
    final initial = t.getCenter(button);
    await t.tap(button);
    await _ready(t);
    expect(t.getCenter(button), initial);
    t.view.physicalSize = const Size(320, 568);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    await _ready(t);
    await t.ensureVisible(find.byType(LocationCard));
    await t.tap(find.byType(LocationCard));
    await _ready(t);
    expect(find.byType(LocationsScreen), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    bench.controller.dispose();
  });


  for (final bookmark in [false, true]) {
    testWidgets('latency reorder cannot retarget existing gesture (bookmark=$bookmark)', (t) async {
      final preview = await Preview.open(t, 'route-pointer', size: const Size(1280, 900));
      final bench = preview.bench, c = bench.controller, s = Strings.russian;
      await preview.connect();
      final first = preview.route(LocationGroup.finland), second = preview.route(LocationGroup.finland, 1);
      final previous = c.selected!.tag;
      expect(previous, isNot(first.tag));
      expect(previous, isNot(second.tag));
      final hold = bench.core.hold = Completer<void>();
      bench.core.delays = {...bench.core.delays, first.tag: 120, second.tag: 20};
      await preview.run(() async => unawaited(c.measure()));
      expect(c.measuring, isTrue);
      await t.tap(find.bySemanticsLabel('${s.sort}: ${s.sortDefault}'));
      await preview.settle();
      final group = find.byKey(const ValueKey('group-finland'));
      await t.ensureVisible(group);
      await t.tap(group);
      await preview.settle();
      final a = find.text(s.routeName(first)), b = find.text(s.routeName(second));
      final target = find.bySemanticsLabel(bookmark ? '${s.saveLocation}: ${s.routeName(first)}' : s.routeName(first));
      await t.ensureVisible(target);
      await preview.settle();
      expect(t.getTopLeft(a).dy, lessThan(t.getTopLeft(b).dy));
      final pointer = await t.startGesture(t.getCenter(target));
      await t.pump(const Duration(milliseconds: 150));
      hold.complete();
      await preview.settle();
      expect(c.measuring, isFalse);
      expect(t.getTopLeft(a).dy, greaterThan(t.getTopLeft(b).dy));
      await pointer.up();
      await preview.settle();
      if (bookmark) {
        expect(c.settings.favorites, anyOf(isEmpty, equals({first.tag})));
        expect(c.selected?.tag, previous);
      } else {
        expect(c.selected?.tag, anyOf(previous, first.tag));
        expect(bench.core.chosen, isNot(contains(second.tag)));
      }
      final next = find.bySemanticsLabel(bookmark ? '${s.saveLocation}: ${s.routeName(second)}' : s.routeName(second));
      await t.ensureVisible(next);
      await t.tap(next);
      await preview.settle();
      if (bookmark) {
        expect(c.settings.favorites, contains(second.tag));
      } else {
        expect(c.selected?.tag, second.tag);
      }
      await preview.close();
    });
  }
  testWidgets('private bookmarks are cleared on sign out', (t) async {
    final bench = Bench();
    await t.runAsync(bench.boot);
    await t.runAsync(() => bench.controller.toggleFavorite(bench.controller.profiles!.profiles.first));
    expect(bench.settings.value.favorites, hasLength(1));
    await t.runAsync(bench.controller.signOut);
    expect(bench.settings.value.favorites, isEmpty);
    bench.controller.dispose();
  });
}
