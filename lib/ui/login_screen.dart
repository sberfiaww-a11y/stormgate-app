import 'dart:async';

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
import 'glyphs.dart';
import 'metel.dart';
import 'theme.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.controller, required this.strings, this.bot = botUsername});

  final AppController controller;
  final Strings strings;
  final String bot;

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

  String _explain(LoginFailure failure) => fill(widget.strings.login[failure.error] ?? '', {
        'minutes': ((failure.retryAfter?.inSeconds ?? 60) / 60).ceil(),
      });

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings, failure = _failure;
    final link = botLoginLink(widget.bot);
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Center(child: MetelBadge(size: 104)),
              const SizedBox(height: 26),
              Semantics(
                header: true,
                child: Text(strings.loginTitle, textAlign: TextAlign.center, style: Font.display),
              ),
              const SizedBox(height: 10),
              Text(strings.loginText, textAlign: TextAlign.center, style: Font.note.copyWith(fontSize: 15)),
              const SizedBox(height: 28),
              CodeInput(
                controller: _code,
                focusNode: _focus,
                label: strings.loginCode,
                failed: failure != null,
                enabled: !_busy,
                onFilled: (code) => unawaited(_submit(code)),
              ),
              AnimatedSize(
                duration: Motion.quick,
                curve: Motion.ease,
                alignment: Alignment.topCenter,
                child: failure == null
                    ? const SizedBox(width: double.infinity, height: 16)
                    : Padding(
                        padding: const EdgeInsets.only(top: 14, bottom: 16),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(_explain(failure),
                              textAlign: TextAlign.center, style: Font.strong.copyWith(color: Ice.bad, fontSize: 15)),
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
              const SizedBox(height: 26),
              Text(strings.loginSystems, textAlign: TextAlign.center, style: Font.small),
              if (seasonWinter) ...[
                const SizedBox(height: 14),
                Text(strings.newYear, textAlign: TextAlign.center, style: Font.small.copyWith(color: Ice.ice)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
