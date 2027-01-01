import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../state/controller.dart';
import 'controls.dart';
import 'theme.dart';
import 'vector.dart';

/// A small neutral Prosvet illustration. This is application initialization,
/// not a connection indicator. It has no animated success state and no timer.
class StartupScreen extends StatelessWidget {
  const StartupScreen({super.key, required this.controller});
  final AppController controller;

  static String label(BootStage stage, String language) {
    final ru = language == 'ru';
    return switch (stage) {
      BootStage.device => ru ? 'Готовим всё к работе' : 'Getting things ready',
      BootStage.account => ru ? 'Восстанавливаем ваш вход' : 'Restoring your sign-in',
      BootStage.restore => ru ? 'Проверяем состояние клиента' : 'Restoring app state',
      BootStage.ready => ru ? 'Готово' : 'Ready',
      BootStage.failed => ru ? 'Не удалось запустить' : 'The app could not start',
    };
  }

  @override
  Widget build(BuildContext context) {
    final language = controller.language;
    final failed = controller.bootStage == BootStage.failed;
    final phrase = label(controller.bootStage, language);
    final day = lightAppearance(context);
    final surface = Ice.night.onSurface(context);
    return ColoredBox(
      color: surface,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            final wide = math.max(90.0, math.min(254.0, bounds.maxWidth - 52));
            final compact = bounds.maxHeight < 620 || typeScale(context) > 1.35;
            final markWidth = math.min(
              wide,
              failed && compact
                  ? 122.0
                  : compact
                  ? 184.0
                  : 254.0,
            );
            final markHeight = markWidth * 192 / 224;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: bounds.maxHeight),
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(24, 28, 24, 28 + bounds.maxHeight * 0.065),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ExcludeSemantics(
                            child: TweenAnimationBuilder<double>(
                              key: ValueKey(controller.bootStage),
                              tween: Tween(begin: .84, end: 1),
                              duration: Motion.of(context, Motion.calm),
                              curve: Curves.easeOut,
                              child: RepaintBoundary(
                                child: CustomPaint(size: Size(markWidth, markHeight), painter: _StartupMark(day)),
                              ),
                              builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
                            ),
                          ),
                          Semantics(
                            container: true,
                            label: 'StormGate. $phrase',
                            liveRegion: true,
                            excludeSemantics: true,
                            child: Column(
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'StormGate',
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: Font.hero.copyWith(
                                      fontSize: 31,
                                      fontWeight: const FontWeight(560),
                                      letterSpacing: -1.2,
                                      color: Ice.text.onSurface(context),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  phrase,
                                  textAlign: TextAlign.center,
                                  style: Font.note.copyWith(
                                    fontWeight: const FontWeight(420),
                                    color: failed ? Ice.bad.onSurface(context) : Ice.muted.onSurface(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (failed) ...[
                            const SizedBox(height: 16),
                            Text(
                              language == 'ru' ? 'Локальные данные недоступны.' : 'Local app state is unavailable.',
                              textAlign: TextAlign.center,
                              style: Font.note.onSurface(context),
                            ),
                            const SizedBox(height: 20),
                            IceButton(
                              text: language == 'ru' ? 'Повторить' : 'Retry',
                              look: ButtonLook.pearl,
                              onTap: () => unawaited(controller.boot()),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 21 static lamellae, an arch and a reflection. Unlike the hero painter this
/// never creates an animation or does expensive background shading per frame.
class _StartupMark extends CustomPainter {
  const _StartupMark(this.day);
  final bool day;
  static final _cat = svgPath(
    'M70 62C66 46 64 26 66 10C76 16 85 24 91 32C97 30 103 30 109 32C115 24 124 16 134 10C136 26 134 46 130 62'
    'C131 72 127 82 119 89C118 96 122 104 128 113C140 131 150 155 153 184C155 206 152 226 146 238C160 241 178 240 192 233'
    'C200 229 206 223 210 216C213 221 211 229 204 236C192 248 172 252 150 252L52 252C46 246 44 232 45 214C46 176 56 138 72 113'
    'C78 104 82 96 81 89C73 82 69 72 70 62Z',
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 224, size.height / 192);
    const axis = 112.0, floor = 145.0;
    final edge = day ? const Color(0xFF1349EA) : const Color(0xFF81BFFB);
    final core = day ? const Color(0xFFBDEAFF) : const Color(0xFFE8F6FF);
    final ink = day ? const Color(0xFF0A1524) : const Color(0xFF091320);
    const glow = Rect.fromLTWH(9, 2, 206, 187);
    canvas.drawRect(
      glow,
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(axis, 105),
          94,
          [core.withValues(alpha: day ? .31 : .59), edge.withValues(alpha: day ? .13 : .25), edge.withValues(alpha: 0)],
          [0, .48, 1],
        ),
    );
    // Pearly light pools behind the narrow centre. The animal stays legible
    // against it, without turning the boot illustration into a verified VPN.
    canvas.drawRect(
      const Rect.fromLTWH(42, 43, 140, 146),
      Paint()
        ..shader = ui.Gradient.radial(const Offset(axis, 114), 61, [core.withValues(alpha: day ? .38 : .43), core.withValues(alpha: 0)]),
    );
    for (var i = -10; i <= 10; i++) {
      final t = i.abs() / 11, x = axis + i * 6.6;
      final height = 10 + 122 * math.pow(1 - t, .78).toDouble();
      final strength = .20 + .78 * math.pow(1 - t, .66).toDouble();
      final top = floor - height;
      final rib = .65 + (1 - t) * .64;
      final bar = Rect.fromLTRB(x - rib, top, x + rib, floor);
      canvas.drawRect(
        bar,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(x, top),
            Offset(x, floor),
            [
              edge.withValues(alpha: 0),
              edge.withValues(alpha: strength),
              core.withValues(alpha: strength),
              core.withValues(alpha: strength * .86),
            ],
            [0, .35, .78, 1],
          ),
      );
      final reach = height * .24;
      canvas.drawRect(
        Rect.fromLTRB(x - rib, floor, x + rib, floor + reach),
        Paint()
          ..shader = ui.Gradient.linear(Offset(x, floor), Offset(x, floor + reach), [
            edge.withValues(alpha: strength * .48),
            edge.withValues(alpha: 0),
          ]),
      );
    }
    const catHeight = 43.0, scale = catHeight / 252;
    const catAxis = axis + 7;
    void cat({required bool reflection}) {
      canvas.save();
      canvas.translate(catAxis - 100 * scale, floor + (reflection ? 0 : -catHeight));
      canvas.scale(scale, reflection ? -scale * .58 : scale);
      if (reflection) canvas.translate(0, -252);
      canvas.drawPath(_cat, Paint()..color = ink.withValues(alpha: reflection ? .29 : 1));
      if (!reflection) {
        canvas.drawPath(
          _cat,
          Paint()
            ..color = (day ? const Color(0xFF567EA5) : const Color(0xFFB5DEFA)).withValues(alpha: day ? .25 : .52)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.8,
        );
      }
      canvas.restore();
    }

    // Fade the actual mirrored silhouette into the ice.
    const reflectionBounds = Rect.fromLTWH(60, floor, 104, 33);
    canvas.saveLayer(reflectionBounds, Paint());
    cat(reflection: true);
    canvas.drawRect(
      reflectionBounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(const Offset(0, floor), const Offset(0, floor + 32), [
          const Color(0xFFFFFFFF),
          const Color(0x00FFFFFF),
        ]),
    );
    canvas.restore();
    cat(reflection: false);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StartupMark oldDelegate) => oldDelegate.day != day;
}
