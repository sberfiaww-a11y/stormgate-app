import 'dart:convert';
import 'dart:io';

import 'core_config.dart';

/// Настройки без секретов. Лежат обычным файлом рядом с приложением.
class AppSettings {
  const AppSettings({
    this.language = '',
    this.autoConnect = false,
    this.lanDirect = true,
    this.mode = TunnelMode.tun,
    this.selected = '',
  });

  /// Пусто: язык системы.
  final String language;
  final bool autoConnect;
  final bool lanDirect;
  final TunnelMode mode;
  final String selected;

  AppSettings copyWith({String? language, bool? autoConnect, bool? lanDirect, TunnelMode? mode, String? selected}) => AppSettings(
        language: language ?? this.language,
        autoConnect: autoConnect ?? this.autoConnect,
        lanDirect: lanDirect ?? this.lanDirect,
        mode: mode ?? this.mode,
        selected: selected ?? this.selected,
      );

  static AppSettings decode(String? text) {
    const fallback = AppSettings();
    if (text == null) return fallback;
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return fallback;
    }
    if (json is! Map) return fallback;
    final language = json['language'], selected = json['selected'];
    return AppSettings(
      language: language == 'ru' || language == 'en' ? '$language' : '',
      autoConnect: json['auto_connect'] == true,
      lanDirect: json['lan_direct'] != false,
      mode: json['mode'] == TunnelMode.proxy.name ? TunnelMode.proxy : TunnelMode.tun,
      selected: selected is String ? selected : '',
    );
  }

  String encode() => jsonEncode({
        'language': language,
        'auto_connect': autoConnect,
        'lan_direct': lanDirect,
        'mode': mode.name,
        'selected': selected,
      });
}

abstract interface class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

/// Запись через временный файл: обрыв питания не оставит половину настроек.
class FileSettingsStore implements SettingsStore {
  FileSettingsStore(String directory) : _file = File('$directory${Platform.pathSeparator}settings.json');

  final File _file;
  Future<void> _last = Future.value();

  @override
  Future<AppSettings> load() async {
    try {
      return AppSettings.decode(await _file.readAsString());
    } on FileSystemException {
      return const AppSettings();
    }
  }

  @override
  Future<void> save(AppSettings settings) => _last = _last.then((_) => _write(settings.encode()));

  Future<void> _write(String text) async {
    try {
      await _file.parent.create(recursive: true);
      final draft = File('${_file.path}.new');
      await draft.writeAsString(text, flush: true);
      await draft.rename(_file.path);
    } on FileSystemException {
      // Настройка подействует до закрытия приложения. Ради неё работу не прерываем.
    }
  }
}
