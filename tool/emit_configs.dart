/// Пишет образцы конфигураций ядра: сборка проверяет их командой `sing-box check` той версии, что войдёт в приложение.
///
/// `dart run tool/emit_configs.dart каталог`
library;

import 'dart:convert';
import 'dart:io';

import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/subscription.dart';

void main(List<String> arguments) {
  final out = Directory(arguments.isEmpty ? 'build/configs' : arguments.first)..createSync(recursive: true);
  for (final source in ['subscription_full', 'subscription_partial', 'subscription_links']) {
    final data = jsonDecode(File('test/fixtures/$source.json').readAsStringSync()) as Map;
    final profiles = parseSubscription('${data['body']}').profiles!;
    for (final system in CoreSystem.values) {
      for (final mode in system == CoreSystem.windows ? TunnelMode.values : const [TunnelMode.tun]) {
        for (final lan in [true, false]) {
          final config = buildCoreConfig(
            profiles: profiles,
            selected: profiles.profiles.last.tag,
            mode: mode,
            system: system,
            lanDirect: lan,
            control: const ControlPort(41000, 'sample'),
            proxyPort: mode == TunnelMode.proxy ? 41001 : null,
          );
          final name = '$source-${system.name}-${mode.name}-${lan ? 'lan' : 'all'}.json';
          File('${out.path}/$name').writeAsStringSync(jsonEncode(config));
          stdout.writeln(name);
        }
      }
    }
  }
}
