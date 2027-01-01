import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../state/controller.dart';
import 'controls.dart';
import 'theme.dart';
import 'gate.dart';

/// A neutral Prosvet launch illustration. This is application initialization,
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
            final largeText = typeScale(context) > 1.35;
            final compact = bounds.maxHeight < 620 || largeText;
            final desktop = bounds.maxWidth >= 760 && !compact;
            final markLimit = failed
                ? (compact ? (largeText ? 122.0 : 154.0) : 300.0)
                : (largeText ? 220.0 : (compact ? 270.0 : (desktop ? 480.0 : 350.0)));
            // A launch illustration, not a tray badge. Use the viewport while
            // keeping room for startup text and the error action.
            final markWidth = math.min(
              math.max(0.0, bounds.maxWidth - 48),
              math.min(markLimit, bounds.maxHeight * (failed ? .45 : (largeText ? .44 : .62))),
            );
            final markHeight = markWidth * 192 / 224;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: bounds.maxHeight),
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(24, 28, 24, 28 + bounds.maxHeight * 0.065),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: failed ? 380 : 520),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ExcludeSemantics(
                            child: TweenAnimationBuilder<double>(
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
                                      fontSize: compact || failed ? 31 : (desktop ? 40 : 34),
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
                                    fontSize: desktop && !failed ? 17 : 15,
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

/// The main screen's wall, ice and silhouette without a connection colour or timer.
class _StartupMark extends CustomPainter {
  const _StartupMark(this.day);
  final bool day;

  @override
  void paint(Canvas canvas, Size size) {
    // Keep the startup illustration neutral; the night scene needs a little more backlight.
    final pose = GatePose(open: day ? .12 : .25, slit: 3.2);
    final bounds = Offset.zero & size;
    final frame = GateFrame(
      size: size,
      x: size.width / 2,
      base: size.height * .71,
      high: size.height * .62,
      wide: size.width * (day ? .13 : .145),
      pitch: size.width / 45,
      cat: size.height * (day ? .204 : .245),
      catX: day ? .44 : .22,
    );
    canvas.saveLayer(bounds, Paint());
    GateDrawing(frame: frame, pose: pose, light: GateLight.of(pose, day: day)).paint(canvas);
    // Fade all edges of the scene, including the reflection below the horizon.
    canvas.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.radial(
          bounds.center,
          size.height / 2,
          const [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00000000)],
          const [0, .57, 1],
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StartupMark oldDelegate) => oldDelegate.day != day;
}
