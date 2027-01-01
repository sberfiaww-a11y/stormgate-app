import 'dart:convert';
import 'dart:io';

import 'core_config.dart';

enum AppearanceMode { system, day, night }

/// Настройки без секретов. Лежат обычным файлом рядом с приложением.
class AppSettings {
  const AppSettings({
    this.language = '',
    this.appearance = AppearanceMode.system,
    this.autoConnect = false,
    this.logoutPending = false,
    this.lanDirect = true,
    this.mode = TunnelMode.tun,
    this.selected = '',
    this.favorites = const {},
    this.recent = const [],
    this.pinned = '',
    this.lastConnected = '',
  });

  /// Пусто: язык системы.
  final String language;
  final AppearanceMode appearance;
  final bool autoConnect;
  /// Durable, non-secret marker: never restore account while native/vault cleanup is incomplete.
  final bool logoutPending;
  final bool lanDirect;
  final TunnelMode mode;
  final String selected;

  /// Только названия профилей; адреса, параметры подключения и ключи не сохраняются.
  final Set<String> favorites;
  final List<String> recent;
  final String pinned, lastConnected;

  AppSettings copyWith({
    String? language,
    AppearanceMode? appearance,
    bool? autoConnect,
    bool? logoutPending,
    bool? lanDirect,
    TunnelMode? mode,
    String? selected,
    Set<String>? favorites,
    List<String>? recent,
    String? pinned,
    String? lastConnected,
  }) => AppSettings(
    language: language ?? this.language,
    appearance: appearance ?? this.appearance,
    autoConnect: autoConnect ?? this.autoConnect,
    logoutPending: logoutPending ?? this.logoutPending,
    lanDirect: lanDirect ?? this.lanDirect,
    mode: mode ?? this.mode,
    selected: selected ?? this.selected,
    recent: recent == null ? this.recent : List.unmodifiable(recent.take(6)),
    pinned: pinned ?? this.pinned,
    lastConnected: lastConnected ?? this.lastConnected,
    favorites: favorites == null ? this.favorites : Set.unmodifiable(favorites),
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
    final language = json['language'], selected = json['selected'], appearance = json['appearance'];
    return AppSettings(
      language: language == 'ru' || language == 'en' ? '$language' : '',
      appearance: AppearanceMode.values.firstWhere((mode) => mode.name == appearance, orElse: () => AppearanceMode.system),
      autoConnect: json['auto_connect'] == true,
      logoutPending: json['logout_pending'] == true,
      lanDirect: json['lan_direct'] != false,
      mode: json['mode'] == TunnelMode.proxy.name ? TunnelMode.proxy : TunnelMode.tun,
      selected: selected is String ? selected : '',
      recent: json['recent'] is List
          ? List.unmodifiable((json['recent'] as List).whereType<String>().where((s) => s.isNotEmpty).toSet().take(6))
          : const [],
      lastConnected: json['last_connected'] is String ? json['last_connected'] as String : '',
      pinned: json['pinned'] is String ? json['pinned'] as String : '',
      favorites: json['favorites'] is List
          ? Set.unmodifiable((json['favorites'] as List).whereType<String>().where((name) => name.isNotEmpty))
          : const {},
    );
  }

  String encode() => jsonEncode({
    'language': language,
    'appearance': appearance.name,
    'auto_connect': autoConnect,
    'logout_pending': logoutPending,
    'lan_direct': lanDirect,
    'mode': mode.name,
    'selected': selected,
    'favorites': favorites.toList(),
    'recent': recent,
    'pinned': pinned,
    'last_connected': lastConnected,
  });
}

abstract interface class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings, {bool durable = false});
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
    } on FileSystemException catch (error) {
      // Missing settings is a first launch; unreadable existing settings may
      // contain a pending logout marker, so a read error must not restore credentials.
      final code = error.osError?.errorCode;
      if (code == 2 || (Platform.isWindows && code == 3)) return const AppSettings();
      rethrow;
    }
  }

  @override
  Future<void> save(AppSettings settings, {bool durable = false}) {
    final result = _last.then((_) => _write(settings.encode(), durable: durable));
    _last = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _write(String text, {required bool durable}) async {
    try {
      await _file.parent.create(recursive: true);
      final draft = File('${_file.path}.new');
      await draft.writeAsString(text, flush: true);
      await draft.rename(_file.path);
    } on FileSystemException {
      if (durable) rethrow;
      // Настройка подействует до закрытия приложения. Ради неё работу не прерываем.
    }
  }
}
