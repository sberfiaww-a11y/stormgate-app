import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../config.dart';
import '../core/auth_api.dart';
import '../core/format.dart';
import '../core/login_code.dart';
import '../l10n/strings.dart';
import '../state/controller.dart';
import 'code_input.dart';
import 'controls.dart';
import 'gate.dart';
import 'glyphs.dart';
import 'metel.dart';
import 'theme.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.controller, required this.strings, this.bot = botUsername, this.entered = false});

  final AppController controller;
  final Strings strings;
  final String bot;

  /// Сервер принял код: форма уходит, створки расходятся, и открывается главный экран.
  final bool entered;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _code = TextEditingController();
  final FocusNode _focus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  LoginFailure? _failure;
  bool _busy = false;

  /// Код, который сервер уже отклонил. Второй раз из буфера обмена он сам не подставится.
  String _refused = '';

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_peek()));
    _code.addListener(_edited);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _offer();
      unawaited(_peek());
    });
  }

  @override
  void didUpdateWidget(LoginScreen old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _offer();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _edited() {
    if (_failure != null && _code.text.length < loginCodeLength) setState(() => _failure = null);
  }

  /// Приложение открыли ссылкой из бота: код подставляется, и вход начинается сразу.
  void _offer() {
    final code = widget.controller.offeredCode;
    if (code != null && !_busy) _put(code);
  }

  void _put(String code) => _code.value = TextEditingValue(text: code, selection: TextSelection.collapsed(offset: code.length));

  /// Клиент вернулся из Telegram со скопированным кодом. Берём только точный код: чужой текст из буфера не читаем дальше.
  Future<void> _peek() async {
    if (_busy || _code.text.isNotEmpty) return;
    try {
      if (!await Clipboard.hasStrings()) return;
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
      if (!mounted || _busy || _code.text.isNotEmpty || text == _refused || !isLoginCode(text)) return;
      _put(text);
    } on PlatformException {
      // Буфер занят другой программой. Код можно ввести вручную.
    }
  }

  Future<void> _paste() async {
    String text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } on PlatformException {
      text = '';
    }
    if (!mounted) return;
    final code = loginCodeFrom(text);
    if (code == null) return _focus.requestFocus();
    if (code == _code.text) {
      await _submit(code);
    } else {
      _put(code);
    }
  }

  Future<void> _submit(String code) async {
    if (_busy || !isLoginCode(code)) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    _focus.unfocus();
    final failure = await widget.controller.login(code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failure = failure;
    });
    if (failure?.error == LoginError.invalidCode) {
      _refused = code;
      _code.clear();
      setState(() => _failure = failure);
      _focus.requestFocus();
    }
  }

  String _explain(LoginFailure failure) =>
      fill(widget.strings.login[failure.error] ?? '', {'minutes': ((failure.retryAfter?.inSeconds ?? 60) / 60).ceil()});

  @override
  Widget build(BuildContext context) => isWide(context) ? _wide(context) : _tall(context);

  GatePose get _pose => widget.entered ? GatePose.welcome : GatePose.closed;

  /// Форма под воротами. Когда открыта клавиатура, сцена уступает ей место, а поле и кнопка остаются на виду.
  Widget _tall(BuildContext context) {
    final view = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context), keys = MediaQuery.viewInsetsOf(context).bottom;
    final tight = view.height < 720, extra = (typeScale(context) - 1) * 190;
    final above = tight ? 34.0 : 50.0;
    final below = (keys > 0 ? 262.0 : (tight ? 360.0 : 388.0)) + extra;
    final base = math.max(safe.top + 56 + 110, view.height - math.max(safe.bottom, keys) - above - below);
    final scene = Size(view.width, base + (tight ? 70 : 96));
    return SizedBox.expand(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: keys),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              child: GateScene(
                frame: GateFrame.fit(
                  scene,
                  base: base,
                  top: safe.top + (tight ? 20 : 30),
                  pixel: MediaQuery.devicePixelRatioOf(context),
                ),
                pose: _pose,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, base + above, 20, safe.bottom + 14),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: _form(context)),
              ),
            ),
            Positioned(left: 20, top: safe.top + (tight ? 6 : 8), child: _brand()),
          ],
        ),
      ),
    );
  }

  /// Та же сцена и та же правая панель, что на главном экране: после входа меняется только содержимое панели.
  Widget _wide(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, room) {
              final base = math.max(240.0, room.maxHeight - 168);
              return Stack(
                children: [
                  GateScene(
                    frame: GateFrame.fit(
                      room.biggest,
                      base: base,
                      top: safe.top + 34,
                      pixel: MediaQuery.devicePixelRatioOf(context),
                    ),
                    pose: _pose,
                  ),
                  Positioned(left: 28, top: safe.top + 20, child: _brand()),
                ],
              );
            },
          ),
        ),
        SizedBox(
          width: paneWidth(context),
          child: ColoredBox(
            color: Ice.glass.onSurface(context),
            child: SafeArea(
              left: false,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
                  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: _form(context, panel: true)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _brand() => Brand(line: seasonWinter ? widget.strings.newYear : '');

  Widget _form(BuildContext context, {bool panel = false}) {
    final strings = widget.strings, failure = _failure, link = botLoginLink(widget.bot);
    return IgnorePointer(
      ignoring: widget.entered,
      child: AnimatedOpacity(
        opacity: widget.entered ? 0 : 1,
        duration: Motion.of(context, Motion.calm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(strings.loginTitle, textAlign: TextAlign.center, style: Font.hero.copyWith(fontSize: 33, letterSpacing: -1.3)),
            ),
            const SizedBox(height: 8),
            Center(child: BalancedText(strings.loginText, style: Font.note.onSurface(context))),
            const SizedBox(height: 22),
            CodeInput(
              controller: _code,
              focusNode: _focus,
              label: strings.loginCode,
              failed: failure != null,
              enabled: !_busy && !widget.entered,
              well: panel,
              onFilled: (code) => unawaited(_submit(code)),
            ),
            AnimatedSize(
              duration: Motion.of(context, Motion.quick),
              curve: Motion.ease,
              alignment: Alignment.topCenter,
              child: failure == null
                  ? const SizedBox(width: double.infinity, height: 16)
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Semantics(
                        liveRegion: true,
                        child: Center(
                          heightFactor: 1,
                          child: BalancedText(
                            _explain(failure),
                            style: Font.note.copyWith(color: Ice.bad.onSurface(context), fontWeight: const FontWeight(480)),
                          ),
                        ),
                      ),
                    ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _code,
              builder: (context, value, _) => value.text.isEmpty && !_busy
                  ? IceButton(text: strings.loginPaste, glyph: Glyph.paste, look: ButtonLook.pearl, onTap: () => unawaited(_paste()))
                  : IceButton(
                      text: strings.loginSubmit,
                      look: ButtonLook.pearl,
                      busy: _busy,
                      onTap: isLoginCode(value.text) ? () => unawaited(_submit(value.text)) : null,
                    ),
            ),
            const SizedBox(height: 10),
            IceButton(
              text: strings.loginGetCode,
              glyph: Glyph.message,
              onTap: link.isEmpty ? null : () => unawaited(widget.controller.open(link)),
            ),
            const SizedBox(height: 18),
            Center(child: BalancedText(strings.loginSystems, style: Font.small.onSurface(context))),
          ],
        ),
      ),
    );
  }
}
