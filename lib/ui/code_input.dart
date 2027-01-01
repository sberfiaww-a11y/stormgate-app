import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/login_code.dart';
import 'controls.dart';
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
    this.well = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;

  /// Введены все знаки.
  final ValueChanged<String> onFilled;
  final bool failed;
  final bool enabled;

  /// Поле стоит на панели, а не на стене: пустые ячейки углублены.
  final bool well;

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
    if (widget.enabled && isLoginCode(text) && text != _reported) {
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

  void _setText(String text) {
    if (!widget.enabled) return;
    final value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    widget.controller.value = const CodeFormatter().formatEditUpdate(widget.controller.value, value);
  }

  void _setSelection(TextSelection selection) {
    if (!widget.enabled || !selection.isValid) return;
    final length = widget.controller.text.length;
    widget.controller.selection = TextSelection(
      baseOffset: selection.baseOffset.clamp(0, length).toInt(),
      extentOffset: selection.extentOffset.clamp(0, length).toInt(),
    );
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
      enabled: widget.enabled,
      readOnly: !widget.enabled,
      focused: widget.focusNode.hasFocus,
      focusable: widget.enabled,
      onTap: widget.enabled ? _focus : null,
      onFocus: widget.enabled ? _focus : null,
      onPaste: widget.enabled ? () => _field.currentState?.pasteText(SelectionChangedCause.toolbar) : null,
      onSetText: widget.enabled ? _setText : null,
      onSetSelection: widget.enabled ? _setSelection : null,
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
                    well: widget.well,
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
    if (text == newValue.text && newValue.selection.isValid) return newValue;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.sign, required this.active, required this.failed, required this.well});

  final String sign;
  final bool active;
  final bool failed;
  final bool well;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: active && !failed ? FocusRing(Ice.accent.onSurface(context), 13) : null,
    child: AnimatedContainer(
      duration: Motion.of(context, Motion.quick),
      curve: Motion.ease,
      height: 60,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: (failed
                ? Ice.badTone
                : sign.isNotEmpty
                ? Ice.raise
                : well
                ? Ice.well
                : Ice.glass)
            .onSurface(context),
      ),
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.release),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeOut,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: Tween<double>(begin: 0.86, end: 1).animate(animation), child: child),
        ),
        child: FittedBox(
          key: ValueKey(sign),
          fit: BoxFit.scaleDown,
          child: Text(
            sign,
            style: Font.display.copyWith(fontSize: 27, letterSpacing: 0, color: (failed ? Ice.bad : Ice.text).onSurface(context)),
          ),
        ),
      ),
    ),
  );
}
