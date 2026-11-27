import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:jkh_app/parser.dart';

Future<void> main() async {
  const base =
      'https://animeme.ru:8443/sub/djMsMSwxNzk1NjQyODMx.AaSNRJ-OCsK6WuT4AM5wfULTPelNyQD4E8MCu3I2ax8';
  final resp = await http.get(Uri.parse('$base?format=xray-json'), headers: {
    'User-Agent': 'Happ/3.0',
    'Accept': 'application/json',
    'X-HWID': 'test',
  });
  final servers = parseSubscription(utf8.decode(resp.bodyBytes));
  stdout.writeln('servers: ${servers.length}');
  for (final s in servers) {
    stdout.writeln('${s.isBalancer ? "BAL" : "SRV"} | ${s.name} | ${s.host}:${s.port}');
  }
  final real = servers.firstWhere((s) => !s.isBalancer);
  if (real.host != null && real.port != null) {
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(
        real.host!,
        real.port!,
        timeout: const Duration(seconds: 5),
      );
      sw.stop();
      socket.destroy();
      stdout.writeln('ping ${real.name}: ${sw.elapsedMilliseconds} ms');
    } catch (e) {
      stdout.writeln('ping ${real.name}: FAILED $e');
    }
  } else {
    stdout.writeln('ping ${real.name}: no host/port');
  }
}
