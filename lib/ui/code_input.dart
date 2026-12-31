import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/login_code.dart';
import 'theme.dart';

/// Шесть ячеек кода. Ввод принимает одно невидимое поле под ними: так работают системная клавиатура, вставка целиком,
/// Ctrl+V и чтение вслух, а знаки всё равно видны по одному.
class CodeInput extends StatefulWidget {
  const CodeInput({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.onFilled,
    this.failed = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;

  /// Введены все знаки.
  final ValueChanged<String> onFilled;
  final bool failed;
  final bool enabled;

  @override
  State<CodeInput> createState() => _CodeInputState();
}

class _CodeInputState extends State<CodeInput> with SingleTickerProviderStateMixin {
  final GlobalKey<EditableTextState> _field = GlobalKey();
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  String _reported = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_edited);
    widget.focusNode.addListener(_redraw);
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _edited() {
    final text = widget.controller.text;
    _redraw();
    if (text.length < loginCodeLength) _reported = '';
    if (text.length == loginCodeLength && text != _reported) {
      _reported = text;
      widget.onFilled(text);
    }
  }

  @override
  void didUpdateWidget(CodeInput old) {
    super.didUpdateWidget(old);
    if (widget.failed && !old.failed && !Motion.reduced(context)) unawaited(_shake.forward(from: 0));
  }

  @override
  void dispose() {
    widget.controller.removeListener(_edited);
    widget.focusNode.removeListener(_redraw);
    _shake.dispose();
    super.dispose();
  }

  void _focus() {
    if (!widget.enabled) return;
    widget.focusNode.requestFocus();
    _field.currentState?.requestKeyboard(); // клавиатуру могли закрыть, не снимая фокуса
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.controller.text;
    return Semantics(
      container: true,
      textField: true,
      label: widget.label,
      value: text,
      excludeSemantics: true,
      onTap: _focus,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focus,
        child: AnimatedBuilder(
          animation: _shake,
          builder: (context, child) => Transform.translate(
            offset: Offset(math.sin(_shake.value * math.pi * 5) * 9 * (1 - _shake.value), 0),
            child: child,
          ),
          child: Stack(children: [
            Row(children: [
              for (var place = 0; place < loginCodeLength; place++) ...[
                if (place > 0) SizedBox(width: place == loginCodeLength ~/ 2 ? 14 : 7),
                Expanded(
                  child: _Cell(
                    sign: place < text.length ? text[place] : '',
                    active: widget.focusNode.hasFocus && place == math.min(text.length, loginCodeLength - 1),
                    failed: widget.failed,
                  ),
                ),
              ],
            ]),
            Positioned.fill(
              child: IgnorePointer(
                child: EditableText(
                  key: _field,
                  controller: widget.controller,
                  focusNode: widget.focusNode,
                  readOnly: !widget.enabled,
                  showCursor: false,
                  style: const TextStyle(fontSize: 1, color: Color(0x00000000)),
                  cursorColor: const Color(0x00000000),
                  backgroundCursorColor: const Color(0x00000000),
                  selectionColor: const Color(0x00000000),
                  keyboardType: TextInputType.visiblePassword,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  autocorrect: false,
                  enableSuggestions: false,
                  inputFormatters: const [CodeFormatter()],
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Набранное по одному очищается, вставленное целиком разбирается: подойдёт и код, и ссылка, и сообщение бота.
class CodeFormatter extends TextInputFormatter {
  const CodeFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final pasted = newValue.text.length - oldValue.text.length > 1;
    final text = (pasted ? loginCodeFrom(newValue.text) : null) ?? cleanLoginInput(newValue.text);
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.sign, required this.active, required this.failed});

  final String sign;
  final bool active;
  final bool failed;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: Motion.quick,
        curve: Motion.ease,
        height: 60,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          color: failed ? const Color(0x1AFDA4AF) : Ice.well,
          border: Border.all(
            color: failed
                ? const Color(0x80FDA4AF)
                : active
                    ? Ice.cyan
                    : sign.isEmpty
                        ? Ice.toneEdge
                        : Ice.edgeHigh,
            width: active ? 1.6 : 1,
          ),
          boxShadow: active && !failed ? const [BoxShadow(color: Color(0x337DD3FC), blurRadius: 18)] : null,
        ),
        child: AnimatedSwitcher(
          duration: Motion.release,
          switchInCurve: Motion.spring,
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (child, animation) => ScaleTransition(scale: Tween<double>(begin: 0.5, end: 1).animate(animation), child: child),
          child: Text(
            sign,
            key: ValueKey(sign),
            style: Font.display.copyWith(fontSize: 26, letterSpacing: 0, color: failed ? Ice.badInk : Ice.text),
          ),
        ),
      );
}
