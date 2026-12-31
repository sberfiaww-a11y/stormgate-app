import 'dart:ui';

/// Читает строку `d` из SVG. Знак, иконки и флаги взяты со страниц сервиса без пересчёта координат.
/// Поддержаны команды, которые там встречаются: M L H V C Q A Z и их относительные формы.
Path svgPath(String data) {
  final path = Path();
  final reader = _Reader(data);
  var command = '';
  var x = 0.0, y = 0.0, startX = 0.0, startY = 0.0;
  while (reader.more) {
    final next = reader.command();
    if (next != null) {
      command = next;
    } else if (command == 'M' || command == 'm') {
      command = command == 'M' ? 'L' : 'l'; // пары после первой точки продолжают линию
    }
    final relative = command == command.toLowerCase();
    final originX = relative ? x : 0.0, originY = relative ? y : 0.0;
    switch (command.toUpperCase()) {
      case 'M':
        x = originX + reader.number();
        y = originY + reader.number();
        startX = x;
        startY = y;
        path.moveTo(x, y);
      case 'L':
        x = originX + reader.number();
        y = originY + reader.number();
        path.lineTo(x, y);
      case 'H':
        x = originX + reader.number();
        path.lineTo(x, y);
      case 'V':
        y = originY + reader.number();
        path.lineTo(x, y);
      case 'C':
        final x1 = originX + reader.number(), y1 = originY + reader.number();
        final x2 = originX + reader.number(), y2 = originY + reader.number();
        x = originX + reader.number();
        y = originY + reader.number();
        path.cubicTo(x1, y1, x2, y2, x, y);
      case 'Q':
        final x1 = originX + reader.number(), y1 = originY + reader.number();
        x = originX + reader.number();
        y = originY + reader.number();
        path.quadraticBezierTo(x1, y1, x, y);
      case 'A':
        final radius = Radius.elliptical(reader.number(), reader.number());
        final rotation = reader.number();
        final large = reader.flag(), sweep = reader.flag();
        x = originX + reader.number();
        y = originY + reader.number();
        path.arcToPoint(Offset(x, y), radius: radius, rotation: rotation, largeArc: large, clockwise: sweep);
      case 'Z':
        path.close();
        x = startX;
        y = startY;
      default:
        throw FormatException('Команда «$command» в рисунке не поддержана');
    }
  }
  return path;
}

class _Reader {
  _Reader(this._data);

  static final RegExp _gap = RegExp(r'[\s,]*');
  static final RegExp _number = RegExp(r'[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?');
  static final RegExp _letter = RegExp('[A-Za-z]');

  final String _data;
  int _at = 0;

  void _skip() => _at = _gap.matchAsPrefix(_data, _at)!.end;

  bool get more {
    _skip();
    return _at < _data.length;
  }

  String? command() {
    _skip();
    final found = _letter.matchAsPrefix(_data, _at);
    if (found == null) return null;
    _at = found.end;
    return found[0];
  }

  double number() {
    _skip();
    final found = _number.matchAsPrefix(_data, _at);
    if (found == null) throw FormatException('Ожидалось число', _data, _at);
    _at = found.end;
    return double.parse(found[0]!);
  }

  /// Признаки дуги пишут слитно с соседними числами: `0 0 1-1 1` и `001-1`.
  bool flag() {
    _skip();
    if (_at >= _data.length) throw FormatException('Ожидался признак дуги', _data, _at);
    return _data[_at++] == '1';
  }
}
