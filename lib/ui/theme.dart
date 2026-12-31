import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// Цвета сайта и Mini App: «Арктическое стекло и обсидиан».
abstract final class Ice {
  static const Color night = Color(0xFF05070C);
  static const Color deep = Color(0xFF0A0F1A);
  static const Color text = Color(0xFFF4F7FC);
  static const Color muted = Color(0xFF94A5BE);
  static const Color dim = Color(0xFF8DA3C2);
  static const Color ice = Color(0xFFBAE6FD);
  static const Color cyan = Color(0xFF7DD3FC);
  static const Color ok = Color(0xFF34D399);
  static const Color mint = Color(0xFFA7F3D0);
  static const Color bad = Color(0xFFFDA4AF);
  static const Color badInk = Color(0xFFFECDD3);

  static const Color pearlTop = Color(0xFFFFFFFF);
  static const Color pearlLow = Color(0xFFE4F0FF);
  static const Color onPearl = Color(0xFF071120);

  static const Color glass = Color(0xD1101622);
  static const Color well = Color(0x6B03050A);
  static const Color edge = Color(0x1CDCECFF);
  static const Color edgeHigh = Color(0x57BEE1FF);
  static const Color line = Color(0x14DCECFF);
  static const Color tone = Color(0x0EFFFFFF);
  static const Color toneHigh = Color(0x1CFFFFFF);
  static const Color toneEdge = Color(0x1FFFFFFF);
}

abstract final class Motion {
  /// Те же кривые, что на сайте: спокойный вход и пружина с небольшим перелётом.
  static const Curve ease = Cubic(0.22, 0.8, 0.24, 1);
  static const Curve spring = Cubic(0.34, 1.56, 0.64, 1);
  static const Curve glide = Cubic(0.34, 1.35, 0.64, 1);

  static const Duration press = Duration(milliseconds: 90);
  static const Duration release = Duration(milliseconds: 400);
  static const Duration quick = Duration(milliseconds: 240);
  static const Duration calm = Duration(milliseconds: 420);

  /// Настоящая пружина для главной кнопки: она подхватывает скорость, с которой её отпустили.
  static const SpringDescription button = SpringDescription(mass: 1, stiffness: 380, damping: 21);
  static const SpringDescription glow = SpringDescription(mass: 1, stiffness: 60, damping: 16);

  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

abstract final class Font {
  static const TextStyle base = TextStyle(
    color: Ice.text,
    fontSize: 16,
    height: 1.4,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
    decoration: TextDecoration.none,
  );

  static const TextStyle display = TextStyle(fontSize: 27, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: -0.9);
  static const TextStyle title = TextStyle(fontSize: 19, height: 1.25, fontWeight: FontWeight.w600, letterSpacing: -0.45);
  static const TextStyle strong = TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w600, letterSpacing: -0.2);
  static const TextStyle note = TextStyle(fontSize: 14, height: 1.45, color: Ice.muted);
  static const TextStyle small = TextStyle(fontSize: 13, height: 1.3, color: Ice.muted);
  static const TextStyle clock = TextStyle(
    fontSize: 30,
    height: 1.1,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.4,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const TextStyle figure = TextStyle(
    fontSize: 21,
    height: 1.15,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.4,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}
