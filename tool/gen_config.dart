import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:jkh_app/parser.dart';
import 'package:jkh_app/vpn_config.dart';

Future<void> main() async {
  const base =
      'https://animeme.ru:8443/sub/djMsMSwxNzk1NjQyODMx.AaSNRJ-OCsK6WuT4AM5wfULTPelNyQD4E8MCu3I2ax8';
  final resp = await http.get(Uri.parse('$base?format=xray-json'), headers: {
    'User-Agent': 'Happ/3.0',
    'Accept': 'application/json',
    'X-HWID': 'test',
  });
  final servers = parseSubscription(utf8.decode(resp.bodyBytes));
  final real = servers.firstWhere((s) => !s.isBalancer);
  final balancer = servers.firstWhere((s) => s.isBalancer);
  final realConfig = tunnelConfig(real, windows: true);
  final balConfig = tunnelConfig(balancer, windows: true);
  File('_cfg_real.json')
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(realConfig));
  File('_cfg_bal.json')
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(balConfig));
  stdout.writeln('real: ${real.name}');
  stdout.writeln('balancer: ${balancer.name}');
  stdout.writeln('real inbounds: ${realConfig['inbounds']}');
}
