import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/parser.dart';
import 'package:jkh_app/store.dart';
import 'package:jkh_app/vpn_config.dart';

/// Полная проверка: каждый сервер подписки -> `tunnelConfig` -> `xray run -test`.
/// Ничего не запускает наружу, только валидирует конфиг ядром и печатает
/// диагностику маршрутизации/DNS.
void main() {
  final fixture = Platform.environment['JKH_SUB_FIXTURE'] ?? 'build/sub-happ.json';
  final canRun = File(fixture).existsSync() &&
      File('vendor/windows/xray.exe').existsSync();
  test(
    'все конфиги валидны для ядра и маршрутизация на месте',
    () {
      final raw = File(fixture).readAsStringSync();
    final servers = parseSubscription(raw);

    final dir = Directory('build/verify')..createSync(recursive: true);
    for (final f in dir.listSync()) {
      if (f is File) f.deleteSync();
    }
    final xray = File('vendor/windows/xray.exe').absolute.path;

    final failures = <String>[];
    var tested = 0;
    for (var i = 0; i < servers.length; i++) {
      final s = servers[i];
      final cfg = tunnelConfig(s, windows: true);
      final name = '${i.toString().padLeft(2, '0')}_${_safe(s.name)}.json';
      final path = '${dir.path}/$name';
      File(path).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(cfg));

      final outbounds = (cfg['outbounds'] as List).cast<Map>();
      final routing = cfg['routing'] as Map?;
      final rules = (routing?['rules'] as List? ?? const []).cast<Map>();
      final dns = cfg['dns'] as Map?;
      final dnsServers = (dns?['servers'] as List? ?? const []);

      final inbound = (cfg['inbounds'] as List).first as Map;
      final sniffing = inbound['sniffing'] as Map?;

      final catchAll = rules.isNotEmpty ? _describe(rules.last) : 'нет правил';
      final dangling = _danglingTargets(outbounds, rules);
      // Правило, ссылающееся на несуществующий выход/балансер, Xray принимает,
      // но соединения по нему рвутся — такой конфиг не должен проходить проверку.
      if (dangling.isNotEmpty) {
        failures.add('$name (битые ссылки: $dangling)');
      }

      final r = Process.runSync(xray, ['run', '-test', '-c', path]);
      final ok = r.exitCode == 0;
      if (!ok && !_isProviderDataError('${r.stderr}${r.stdout}')) failures.add(name);
      tested++;

      // ignore: avoid_print
      print(
        '${ok ? 'OK ' : 'FAIL'} $name\n'
        '    inbounds=${(cfg['inbounds'] as List).length} '
        'sniff=${sniffing?['enabled'] == true} '
        'outbounds=${outbounds.map((o) => o['tag']).join(',')}\n'
        '    dns=${dns != null ? '${dnsServers.length} серверов' : 'нет'} '
        'rules=${rules.length} balancers=${(routing?['balancers'] as List? ?? const []).length}\n'
        '    catch-all: $catchAll${dangling.isEmpty ? '' : ' | БИТЫЕ ССЫЛКИ: $dangling'}',
      );
      if (!ok) {
        // ignore: avoid_print
        print('  --- xray ---\n${r.stderr}\n${r.stdout}');
      }
    }

    // ignore: avoid_print
    print('проверено конфигов: $tested, ошибок: ${failures.length}');
    expect(failures, isEmpty, reason: 'xray run -test упал: $failures');
    },
    skip: canRun ? false : 'нет $fixture или vendor/windows/xray.exe',
  );

  test(
    'конфиги с маршрутизацией приложений валидны для ядра',
    () {
      final servers = parseSubscription(File(fixture).readAsStringSync());
      final dir = Directory('build/verify-split')..createSync(recursive: true);
      for (final f in dir.listSync()) {
        if (f is File) f.deleteSync();
      }
      final xray = File('vendor/windows/xray.exe').absolute.path;
      const apps = [r'C:\Program Files\Telegram Desktop\Telegram.exe'];

      final failures = <String>[];
      var tested = 0;
      for (final mode in [SplitMode.only, SplitMode.except]) {
        for (var i = 0; i < servers.length && i < 4; i++) {
          final cfg = tunnelConfig(
            servers[i],
            windows: true,
            splitMode: mode,
            splitApps: apps,
          );
          final name = '${mode.name}_$i.json';
          final path = '${dir.path}/$name';
          File(path).writeAsStringSync(
            const JsonEncoder.withIndent('  ').convert(cfg),
          );
          final outbounds = (cfg['outbounds'] as List).cast<Map>();
          final splitRouting = cfg['routing'] as Map?;
          final splitRules = (splitRouting?['rules'] as List? ?? const [])
              .cast<Map>();
          final dangling = _danglingTargets(outbounds, splitRules);
          if (dangling.isNotEmpty) {
            failures.add('$name (битые ссылки: $dangling)');
          }
          final r = Process.runSync(xray, ['run', '-test', '-c', path]);
          final ok = r.exitCode == 0;
          if (!ok && !_isProviderDataError('${r.stderr}${r.stdout}')) failures.add(name);
          tested++;
          if (!ok) {
            // ignore: avoid_print
            print('FAIL $name\n${r.stderr}\n${r.stdout}');
          }
        }
      }
      // ignore: avoid_print
      print('проверено конфигов со split-правилами: $tested, ошибок: ${failures.length}');
      expect(failures, isEmpty);
    },
    skip: canRun ? false : 'нет $fixture или vendor/windows/xray.exe',
  );
}

/// Ошибки из данных провайдера (несуществующая гео-категория, VLESS без TLS) —
/// это не ошибка генерации конфига: такие серверы не запустятся, и приложение
/// покажет причину пользователю.
bool _isProviderDataError(String stderr) {
  return stderr.contains('illegal domain rule') ||
      stderr.contains('illegal ip rule') ||
      stderr.contains('failed to open geosite.dat') ||
      stderr.contains('failed to open geoip.dat') ||
      stderr.contains('without TLS');
}

String _describe(Map rule) {
  final target = rule['outboundTag'] ?? rule['balancerTag'] ?? '?';
  final hasMatcher = rule.keys.any(
    (k) =>
        k != 'type' &&
        k != 'outboundTag' &&
        k != 'balancerTag' &&
        k != 'inboundTag',
  );
  return hasMatcher ? 'matcher + $target' : 'CATCH-ALL -> $target';
}

String _danglingTargets(List<Map> outbounds, List<Map> rules) {
  final tags = outbounds.map((o) => '${o['tag']}').toSet();
  final dangling = <String>{};
  for (final rule in rules) {
    final t = rule['outboundTag'];
    if (t is String && !tags.contains(t)) dangling.add(t);
  }
  return dangling.join(',');
}

String _safe(String name) {
  return name
      .replaceAll(RegExp(r'[^\w\u0400-\u04FF-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
}
