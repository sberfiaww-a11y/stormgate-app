import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/app.dart';
import 'package:stormgate/l10n/strings.dart';

import 'support.dart';

void main() {
  for (final acceptStale in [false, true]) {
    testWidgets('a stale replacement answer cannot authorize or discard a later deep link ($acceptStale)', (tester) async {
      tester.view
        ..physicalSize = const Size(1170, 5700)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final bench = Bench(), c = bench.controller, strings = Strings.russian;
      await tester.pumpWidget(StormGateApp(controller: c));
      await tester.runAsync(bench.boot);

      Future<void> settle() async {
        await tester.runAsync(Bench.calm);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      List<String> exchanges() => [
        for (final call in bench.server.asked)
          if (call.uri.path == '/api/app/exchange') (call.body as Map)['code'] as String,
      ];

      await settle();
      bench.engine.openLink('stormgate://auth?code=A7K9M2');
      await settle();
      expect(find.text(strings.replaceTitle), findsOneWidget);
      bench.engine.openLink('stormgate://auth?code=C7K9M2');
      await settle();
      await tester.tap(find.text(acceptStale ? strings.replaceYes : strings.cancel).last);
      await settle();
      // The first answer belongs only to A. B is neither approved nor cancelled.
      expect(exchanges(), isEmpty);
      expect(c.replacementCode, 'C7K9M2');
      expect(find.text(strings.replaceTitle), findsOneWidget);
      await tester.tap(find.text(acceptStale ? strings.cancel : strings.replaceYes).last);
      await settle();

      expect(exchanges(), acceptStale ? isEmpty : ['C7K9M2']);
      expect(c.signedIn, isTrue);
      expect(c.replacementCode, isNull);
      expect(find.text(strings.replaceTitle), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });
  }
}
