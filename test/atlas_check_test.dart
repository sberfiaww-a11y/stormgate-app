// Independent acceptance tests for the actual StormGate widget tree.
// All services, storage, account, route probes and engine events come from Bench.
// No production endpoints, native tunnel or payment services are used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/app.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/l10n/strings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/state/controller.dart';
import 'package:stormgate/ui/home_screen.dart';
import 'package:stormgate/ui/gate.dart';
import 'package:stormgate/ui/locations_screen.dart';
import 'package:stormgate/ui/power_button.dart';
import 'package:stormgate/ui/profile_screen.dart';

import 'support.dart';

Future<void> tick(WidgetTester t) async {
  await t.runAsync(Bench.calm);
  await t.pump();
  await t.pump(const Duration(milliseconds: 430));
}

/// A delayed third response from the route that was active before a hot selection.
class _LateNegative extends FakeCore {
  _LateNegative(this.stale);
  final String stale;
  int calls = 0;
  final lastResult = Completer<int?>();
  @override
  Future<int?> delay(String tag) async {
    if (tag != stale) return 61;
    calls++;
    return calls < 3 ? null : await lastResult.future;
  }
}

class Rig {
  Rig(this.t, this.b, this.s);
  final WidgetTester t;
  final Bench b;
  final Strings s;
  final capture = GlobalKey();
  static Future<Rig> open(
    WidgetTester t, {
    int width = 390,
    double scale = 1,
    String lang = 'ru',
    Brightness theme = Brightness.dark,
  }) async {
    final b = Bench(system: width >= 880 ? CoreSystem.windows : CoreSystem.android);
    b.settings.value = AppSettings(language: lang);
    // Fake account expires one month after the deterministic fixture clock, not the distant sentinel in protocol fixtures.
    final raw = reply('subscription_full'), expiry = DateTime.utc(2027, 1, 31).millisecondsSinceEpoch ~/ 1000;
    final headers = {...raw.headers};
    final account = jsonDecode(utf8.decode(base64Decode(headers['x-stormgate-account']!))) as Map<String, dynamic>;
    account['expires_at'] = expiry;
    headers['x-stormgate-account'] = base64Encode(utf8.encode(jsonEncode(account)));
    headers['subscription-userinfo'] = headers['subscription-userinfo']!.replaceAll('4000000000', '$expiry');
    b.server.on('/fixture-token-1', [HttpReply(200, raw.body, headers)]);
    final shadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = shadows);
    final rig = Rig(t, b, Strings.of(lang));
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width.toDouble(), width < 768 ? 844 : 900);
    t.platformDispatcher.platformBrightnessTestValue = theme;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await t.runAsync(b.boot);
    final endpoints = {for (final p in b.controller.profiles!.profiles) ...p.endpoints};
    for (final (i, e) in endpoints.indexed) {
      b.engine.reachable[e] = i == 2 ? null : 31 + i * 19;
    }
    await t.pumpWidget(
      RepaintBoundary(
        key: rig.capture,
        child: StormGateApp(controller: b.controller),
      ),
    );
    await tick(t);
    return rig;
  }

  Future<void> tap(Finder f) async {
    expect(f, findsOneWidget);
    if (f.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(f);
      await t.pump();
    }
    await t.tap(f);
    await tick(t);
    expect(t.takeException(), isNull);
  }

  Future<void> close() async {
    await t.pumpWidget(const SizedBox());
    b.controller.dispose();
  }

  Future<void> shot(String name) async {
    final dir = Platform.environment['STORMGATE_ATLAS_QA_PNG'];
    if (dir == null) return;
    final paint = capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final img = await paint.toImage(pixelRatio: 1.5);
      try {
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
        await File('$dir/$name.png').writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      } finally {
        img.dispose();
      }
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = Platform.environment['STORMGATE_ATLAS_QA_FONT_DIR'];
    if (fonts == null) return;
    final loader = FontLoader('Roboto');
    for (final weight in ['Regular', 'Bold']) {
      final bytes = await File('$fonts/OpenSans-$weight.ttf').readAsBytes();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
    final monoFile = Platform.environment['STORMGATE_ATLAS_QA_MONO'];
    if (monoFile != null) {
      final mono = FontLoader('monospace');
      final bytes = await File(monoFile).readAsBytes();
      mono.addFont(Future.value(ByteData.sublistView(bytes)));
      await mono.load();
    }
  });
  testWidgets('native on has no success colour, timer or confirmed label until the selected route replies', (t) async {
    final rig = await Rig.open(t), c = rig.b.controller, s = rig.s;
    final result = rig.b.core.hold = Completer<void>();
    await rig.tap(find.bySemanticsLabel(s.connect));
    expect(c.link, LinkState.on);
    expect(find.text(s.routeChecking), findsOneWidget);
    expect(find.text(s.stateOn), findsNothing);
    expect(find.byType(SessionClock), findsNothing);
    expect(find.byType(SessionPanel), findsNothing);
    expect(t.widget<PowerButton>(find.byType(PowerButton)).pose, same(GatePose.checking));
    expect(find.bySemanticsLabel(s.disconnect), findsOneWidget);
    result.complete();
    await tick(t);
    expect(find.text(s.stateOn), findsOneWidget);
    expect(find.byType(SessionClock), findsOneWidget);
    expect(t.widget<PowerButton>(find.byType(PowerButton)).pose, same(GatePose.opened));
    await rig.close();
  });

  testWidgets('unverified route offers a real retry and retains disconnect in English', (t) async {
    final rig = await Rig.open(t, width: 1280, lang: 'en'), s = rig.s;
    await t.runAsync(() => rig.b.controller.configure(rig.b.controller.settings.copyWith(mode: TunnelMode.proxy)));
    rig.b.core.knowsProfile = false;
    await rig.tap(find.bySemanticsLabel(s.connect));
    expect(find.text(s.routeUnverified), findsOneWidget);
    expect(find.text(s.proxyRouteUnverifiedNote), findsOneWidget);
    expect(find.text(s.routeUnverifiedNote), findsNothing);
    expect(find.text(s.stateOn), findsNothing);
    expect(find.byType(SessionClock), findsNothing);
    expect(t.widget<PowerButton>(find.byType(PowerButton)).pose, same(GatePose.unverified));
    rig.b.core.knowsProfile = true;
    await rig.tap(find.bySemanticsLabel(s.retryRoute));
    expect(rig.b.controller.routeVerified, isTrue);
    expect(rig.b.engine.started, hasLength(1));
    expect(find.text(s.retryRoute), findsNothing);
    await rig.close();
  });

  for (final width in [360, 390, 768, 1280, 1440]) {
    for (final theme in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('Atlas responsive: ${width}px ${theme.name} at ${scale}x', (t) async {
          final rig = await Rig.open(t, width: width, theme: theme, scale: scale, lang: theme == Brightness.dark ? 'ru' : 'en');
          final s = rig.s;
          expect(t.takeException(), isNull);
          expect(find.text(s.stateOff), findsOneWidget);
          expect(find.bySemanticsLabel(s.connect), findsOneWidget);
          final button = find.byType(PowerButton);
          final target = t.getRect(button);
          expect(target.size.shortestSide, greaterThanOrEqualTo(44));
          expect(target.left, greaterThanOrEqualTo(0));
          expect(target.right, lessThanOrEqualTo(width.toDouble()));
          expect(t.widget<PowerButton>(button).state, LinkState.off);
          expect(find.byType(LocationsScreen), width >= 880 && scale == 1 ? findsOneWidget : findsNothing);
          if (scale == 1 && (width == 390 || width == 1280)) await rig.shot('qa-home-$width-${theme.name}');
          if (width == 360 && scale == 2) {
            await rig.shot('qa-home-360-large-${theme.name}');
            await rig.tap(find.byType(LocationCard));
            expect(find.byType(LocationsScreen), findsOneWidget);
            expect(find.byType(EditableText), findsOneWidget);
            await rig.tap(find.bySemanticsLabel(s.back));
          }
          expect(rig.b.engine.started, isEmpty);
          expect(rig.b.engine.opened, isEmpty);
          await rig.close();
        });
      }
    }
  }
  testWidgets('Actual engine states govern Cancel/Retry/Connected/Restore, not UI timers', (t) async {
    final rig = await Rig.open(t);
    final b = rig.b, s = rig.s;
    final power = find.byType(PowerButton);
    final held = b.engine.hold = Completer<void>();
    await rig.tap(power);
    expect(b.controller.link, LinkState.connecting);
    expect(find.text(s.stateConnecting), findsOneWidget);
    expect(find.bySemanticsLabel(s.cancel), findsOneWidget);
    expect(find.byType(SessionPanel), findsNothing);
    await t.pump(const Duration(seconds: 20));
    expect(find.text(s.stateOn), findsNothing);
    await rig.shot('qa-connecting');
    await rig.tap(power);
    expect(b.controller.link, LinkState.off);
    expect(b.engine.stops, 1);
    await t.runAsync(() async {
      held.complete();
      await Bench.calm();
    });
    await tick(t);
    expect(b.controller.link, LinkState.off, reason: 'a late result must not undo Cancel');
    b.engine.hold = null;
    b.engine.failures.add(EngineFailure.coreMissing);
    await rig.tap(power);
    expect(b.controller.link, LinkState.off);
    expect(find.text(s.error), findsOneWidget);
    expect(find.bySemanticsLabel(s.retry), findsOneWidget);
    await rig.shot('qa-error');
    await rig.tap(power);
    expect(b.controller.link, LinkState.on);
    expect(find.bySemanticsLabel(s.disconnect), findsOneWidget);
    expect(find.byType(SessionPanel), findsOneWidget);
    expect(find.text(s.error), findsNothing);
    await t.runAsync(() async {
      b.engine.emit(const EngineEvent(LinkState.connecting));
      await Bench.calm();
    });
    await tick(t);
    expect(find.text(s.reconnect), findsOneWidget);
    expect(find.bySemanticsLabel(s.cancel), findsOneWidget);
    expect(find.byType(SessionPanel), findsNothing);
    await rig.shot('qa-reconnecting');
    await rig.tap(power);
    expect(b.controller.link, LinkState.off);
    await rig.close();
  });
  testWidgets('Fallback remains absent until a same-country route responds; quick return uses the last verified route', (t) async {
    final rig = await Rig.open(t), b = rig.b, c = b.controller, s = rig.s;
    final rows = c.profiles!.of(LocationGroup.sweden), primary = rows.first, backup = rows.last;
    final other = c.profiles!.of(LocationGroup.finland).first;
    expect(c.pingOf(primary).state, PingState.unknown);
    expect(c.alternative, isNull);
    await t.runAsync(() => c.select(primary));
    b.core.delays = {primary.tag: null, backup.tag: 65, other.tag: 11};
    b.core.fallbackDelay = null;
    await rig.tap(find.byType(PowerButton));
    expect(c.link, LinkState.on);
    expect(c.routeSilent, isTrue);
    expect(c.settings.lastConnected, isEmpty, reason: 'engine on without a responding route is not a verified route');
    expect(c.alternative, isNull);
    await t.runAsync(c.measure);
    await tick(t);
    expect(c.alternative?.tag, backup.tag, reason: 'faster route in another country is not a substitute');
    expect(find.text(s.alternativeNote), findsOneWidget);
    await rig.tap(find.bySemanticsLabel(s.routeName(backup)));
    expect(c.selected?.tag, backup.tag);
    expect(c.routeSilent, isFalse);
    expect(c.settings.lastConnected, backup.tag);
    expect(b.engine.started.length, 1, reason: 'working hot select preserves session');
    await rig.tap(find.byType(PowerButton));
    expect(c.link, LinkState.off);
    await t.runAsync(() => c.select(other));
    await tick(t);
    await rig.tap(find.text('Подключить последний маршрут'));
    expect(c.link, LinkState.on);
    expect(c.selected?.tag, backup.tag);
    expect(b.engine.started.length, 2);
    expect(c.settings.recent.first, backup.tag);
    await rig.shot('qa-last-route-confirmed');
    await rig.close();
  });

  testWidgets('A late negative result from the previous route cannot overwrite the verified current one', (t) async {
    final rig = await Rig.open(t);
    final b = rig.b, c = b.controller, previous = c.selected!, next = c.profiles!.of(LocationGroup.finland).first;
    final fake = _LateNegative(previous.tag);
    b.cores.add(fake);
    await rig.tap(find.byType(PowerButton));
    for (var i = 0; i < 5 && fake.calls < 3; i++) {
      await tick(t);
    }
    expect(fake.calls, 3);
    await t.runAsync(() => c.select(next));
    await tick(t);
    expect(c.pingOf(next).milliseconds, 61);
    expect(c.routeSilent, isFalse);
    await t.runAsync(() async {
      fake.lastResult.complete(null);
      await Bench.calm();
    });
    await tick(t);
    expect(c.pingOf(next).state, PingState.reached);
    expect(c.routeSilent, isFalse);
    expect(c.settings.lastConnected, next.tag);
    expect(find.text(rig.s.hintSilent), findsNothing);
    await rig.close();
  });

  testWidgets('Keyboard enters profile; diagnostic preview is immutable, safe, explicit export only', (t) async {
    final rig = await Rig.open(t, width: 1280, lang: 'en', theme: Brightness.light);
    final b = rig.b, s = rig.s;
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await tick(t);
    expect(find.byType(ProfileScreen), findsOneWidget);
    b.controller.journal.add(
      'fixture-private-name stage.example.invalid https://example.invalid?token=sampleAuthorization 0123456789abcdef',
    );
    final list = find.descendant(of: find.byType(ProfileScreen), matching: find.byType(ListView));
    // Diagnostics may be lazily built well below the fold. Scroll exactly as a user would.
    for (var i = 0; i < 9 && find.text(s.diagnosticTitle).hitTestable().evaluate().isEmpty; i++) {
      await t.drag(list, const Offset(0, -280));
      await t.pump(const Duration(milliseconds: 250));
    }
    await rig.tap(find.text(s.diagnosticTitle));
    expect(find.byType(DiagnosticsScreen), findsOneWidget);
    final report = t.widget<DiagnosticsScreen>(find.byType(DiagnosticsScreen)).report.text;
    expect(report, contains('state: off'));
    expect(report, isNot(contains(RegExp(r'fixture-private-name|stage\.example|sampleAuthorization|0123456789abcdef|https?://'))));
    expect(b.engine.exported, isEmpty, reason: 'opening preview must not save or share');
    await rig.shot('qa-diagnostics');
    b.controller.journal.add('unreviewed additional fixture update');
    await rig.tap(find.text(s.saveReport));
    expect(b.engine.exported, report);
    expect(b.engine.opened, isEmpty);
    await rig.close();
  });
  testWidgets('Desktop route search and distinct measured, missing and unavailable states; route stays beside control', (t) async {
    final rig = await Rig.open(t, width: 1440, theme: Brightness.light, lang: 'en');
    final b = rig.b, s = rig.s, c = b.controller;
    final loc = find.byType(LocationsScreen);
    expect(loc, findsOneWidget);
    final pg = c.profiles!.of(LocationGroup.sweden);
    expect(pg.length, greaterThanOrEqualTo(2));
    final a = pg.first, other = pg.last;
    // Populated from fixture probe results; unlike a cosmetic UI value, not every row shares a fake ping.
    b.core.delays = {a.tag: null, other.tag: 23};
    b.core.fallbackDelay = 81;
    await rig.tap(find.byType(PowerButton));
    expect(c.link, LinkState.on);
    final hold = b.core.hold = Completer<void>();
    await rig.tap(find.bySemanticsLabel(s.measureLabel));
    expect(c.measuring, isTrue);
    expect(c.pingOf(other).state, PingState.measuring);
    await t.runAsync(() async {
      hold.complete();
      await Bench.calm();
    });
    await tick(t);
    expect(c.pingOf(a).state, PingState.silent);
    expect(c.pingOf(other).milliseconds, 23);
    final search = find.byType(EditableText);
    await t.enterText(search, 'Sweden');
    await tick(t);
    expect(find.text(s.routeName(a)), findsOneWidget);
    expect(find.text(s.routeName(other)), findsOneWidget);
    await rig.tap(find.bySemanticsLabel('${s.saveLocation}: ${s.routeName(other)}'));
    expect(t.getSize(find.bySemanticsLabel(s.favorites)).height, greaterThanOrEqualTo(44));
    await rig.tap(find.bySemanticsLabel(s.favorites));
    await rig.tap(find.bySemanticsLabel('${s.pin}: ${s.routeName(other)}'));
    expect(c.settings.pinned, other.tag);
    expect(c.settings.favorites, contains(other.tag));
    expect(find.text(s.pinned), findsOneWidget);
    final row = find.descendant(of: loc, matching: find.bySemanticsLabel(s.routeName(other)));
    await rig.tap(row);
    expect(c.selected?.tag, other.tag);
    expect(c.settings.recent.first, other.tag);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(SessionPanel), findsOneWidget);
    expect(b.engine.started.length, 1);
    await rig.tap(find.bySemanticsLabel(s.recent));
    expect(find.descendant(of: loc, matching: find.text(s.routeName(other))), findsOneWidget);
    await t.enterText(search, 'no-route-by-this-name');
    await tick(t);
    expect(find.text(s.noResults), findsOneWidget);
    await rig.close();
  });
}
