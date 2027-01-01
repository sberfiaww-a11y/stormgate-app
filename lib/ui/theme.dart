import 'package:flutter/widgets.dart';

/// Цвета системы «Просвет». Здесь записана ночь, дневной двойник каждого цвета выдаёт [AppearanceColor.onSurface].
///
/// Поверхности различаются тоном: рамок, теней и градиентов у них нет. Свет есть только в воротах.
abstract final class Ice {
  /// Фон экрана и он же цвет стены вокруг ворот.
  static const Color night = Color(0xFF080C12);

  /// Карточка и панель.
  static const Color glass = Color(0xFF10161F);

  /// Приподнятый тон: выбранная строка, наведение. [tone] красит спокойную кнопку: днём на стене ей нужен тон темнее.
  static const Color raise = Color(0xFF1B2532);
  static const Color tone = Color(0xFF1D2734);
  static const Color toneHigh = Color(0xFF283548);

  /// Углубление: поле ввода, дорожка переключателя.
  static const Color well = Color(0xFF0A0F16);

  static const Color text = Color(0xFFF2F7FC);
  static const Color muted = Color(0xFFA9B8C8);
  static const Color dim = Color(0xFF8A9BAD);

  /// Единственный акцент: иконки, фокус, занятые места.
  static const Color accent = Color(0xFF9BD4FF);

  /// Главная кнопка: ночью жемчуг, днём обсидиан.
  static const Color pearl = Color(0xFFEEF6FF);
  static const Color pearlHigh = Color(0xFFFCFEFF);
  static const Color onPearl = Color(0xFF07111C);

  /// Состояния. Рядом всегда есть слово.
  static const Color ok = Color(0xFF7FE3C1);
  static const Color bad = Color(0xFFFFB1A6);
  static const Color badTone = Color(0xFF2B1D22);

  static const Color line = Color(0x17FFFFFF);
  static const Color none = Color(0x00000000);
}

/// Системная тема читается при построении, поэтому смена темы сразу доходит до каждого экрана и системных полос.
bool lightAppearance(BuildContext context) => MediaQuery.maybePlatformBrightnessOf(context) == Brightness.light;

extension AppearanceColor on Color {
  Color onSurface(BuildContext context) => lightAppearance(context) ? inDaylight : this;

  /// День собран отдельно, а не получен осветлением ночи.
  Color get inDaylight => switch (this) {
    Ice.night => const Color(0xFFE4E8ED),
    Ice.glass => const Color(0xFFFFFFFF),
    Ice.raise => const Color(0xFFDDE4EC),
    Ice.tone => const Color(0xFFD0D6DE),
    Ice.toneHigh => const Color(0xFFC2CAD4),
    Ice.well => const Color(0xFFF1F4F8),
    Ice.text => const Color(0xFF0A1524),
    Ice.muted => const Color(0xFF42556A),
    Ice.dim => const Color(0xFF566779),
    Ice.accent => const Color(0xFF0B47E0),
    Ice.pearl => const Color(0xFF0A1524),
    Ice.pearlHigh => const Color(0xFF1B2B40),
    Ice.onPearl => const Color(0xFFFFFFFF),
    Ice.ok => const Color(0xFF0B6B52),
    Ice.bad => const Color(0xFFA5342C),
    Ice.badTone => const Color(0xFFF6E1DF),
    Ice.line => const Color(0x1C0A1524),
    _ => this,
  };
}

extension AppearanceText on TextStyle {
  TextStyle onSurface(BuildContext context) => color == null ? this : copyWith(color: color!.onSurface(context));
}

/// Во сколько раз клиент увеличил текст.
double typeScale(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) / 16;

/// Иконки и ряды ламелей растут вместе с текстом, но не больше чем в полтора раза: их и так видно.
double glyphScale(BuildContext context) => typeScale(context).clamp(1.0, 1.5);

/// Узкий экран с крупным текстом: строки складываются в столбик.
bool compactType(BuildContext context) => MediaQuery.sizeOf(context).width < 520 && typeScale(context) > 1.3;

/// С этой ширины сцена и правая панель стоят рядом.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 880 && typeScale(context) < 1.62;

/// Ширина правой панели широкого окна.
double paneWidth(BuildContext context) => (MediaQuery.sizeOf(context).width * 0.35).clamp(392.0, 500.0);

abstract final class Motion {
  /// Быстрый вход и долгое замедление: так расходятся створки.
  static const Curve ease = Cubic(0.22, 0.8, 0.24, 1);
  static const Curve open = Cubic(0.2, 0.72, 0.18, 1);
  static const Curve close = Cubic(0.5, 0, 0.2, 1);

  static const Duration press = Duration(milliseconds: 110);
  static const Duration release = Duration(milliseconds: 160);
  static const Duration quick = Duration(milliseconds: 220);
  static const Duration calm = Duration(milliseconds: 300);

  static const Duration gateOpen = Duration(milliseconds: 920);
  static const Duration gateClose = Duration(milliseconds: 620);

  /// Свет проходит за ламелями туда и обратно.
  static const Duration gateSweep = Duration(milliseconds: 3200);

  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// Длительность с учётом системной настройки: без движения сразу виден конечный кадр.
  static Duration of(BuildContext context, Duration duration) => reduced(context) ? Duration.zero : duration;
}

/// Один переменный шрифт. Ось `SHRP` делает заголовки и цифры острыми, а текст оставляет мягким.
abstract final class Font {
  static const String family = 'Geologica';

  /// Знаков вроде «∞» в шрифте нет, их рисует системный.
  static const List<String> fallback = ['Segoe UI', 'Roboto', 'Noto Sans'];

  static const List<FontVariation> _sharp = [FontVariation('SHRP', 100)];
  static const List<FontVariation> _soft = [FontVariation('SHRP', 0)];
  static const List<FontFeature> _even = [FontFeature.tabularFigures()];

  static const TextStyle base = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _soft,
    color: Ice.text,
    fontSize: 16,
    height: 1.4,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
    leadingDistribution: TextLeadingDistribution.even,
    decoration: TextDecoration.none,
  );

  /// Состояние соединения: самое крупное слово на экране.
  static const TextStyle hero = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _sharp,
    fontSize: 40,
    height: 1.08,
    fontWeight: FontWeight(530),
    letterSpacing: -1.6,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle display = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _sharp,
    fontSize: 28,
    height: 1.12,
    fontWeight: FontWeight(530),
    letterSpacing: -1,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle title = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _sharp,
    fontSize: 19,
    height: 1.2,
    fontWeight: FontWeight(530),
    letterSpacing: -0.6,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle strong = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _soft,
    fontSize: 16,
    height: 1.3,
    fontWeight: FontWeight(500),
    letterSpacing: -0.25,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle button = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _soft,
    fontSize: 16.5,
    height: 1.25,
    fontWeight: FontWeight(540),
    letterSpacing: -0.25,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle note = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _soft,
    fontSize: 15,
    height: 1.42,
    letterSpacing: -0.1,
    color: Ice.muted,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle small = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _soft,
    fontSize: 13.5,
    height: 1.35,
    color: Ice.dim,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Часы сеанса. Цифры одной ширины, иначе строка дышала бы каждую секунду.
  static const TextStyle clock = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _sharp,
    fontFeatures: _even,
    fontSize: 22,
    height: 1.2,
    fontWeight: FontWeight(500),
    letterSpacing: -0.2,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Скорость и другие крупные числа.
  static const TextStyle figure = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _sharp,
    fontFeatures: _even,
    fontSize: 22,
    height: 1.15,
    fontWeight: FontWeight(510),
    letterSpacing: -0.6,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Число внутри текста: задержка, места, дата.
  static const TextStyle count = TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontVariations: _soft,
    fontFeatures: _even,
    fontSize: 14.5,
    height: 1.3,
    fontWeight: FontWeight(500),
    letterSpacing: -0.1,
    leadingDistribution: TextLeadingDistribution.even,
  );
}
