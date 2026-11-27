import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Пинг сервера: время установления TCP-соединения.
///
/// На web недоступно (`dart:io`), поэтому возвращается `null`.
Future<int?> pingServer(Server server) async {
  if (kIsWeb) return null;
  final host = server.host;
  final port = server.port;
  if (host == null || port == null) return null;
  try {
    final stopwatch = Stopwatch()..start();
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 5),
    );
    stopwatch.stop();
    socket.destroy();
    return stopwatch.elapsedMilliseconds;
  } catch (_) {
    return null;
  }
}

/// Превращает ISO-код страны (например `DE`) в флаг-эмодзи 🇩🇪.
String flagEmoji(String code) {
  if (code.length != 2) return '';
  final units = code.toUpperCase().codeUnits;
  return String.fromCharCodes(units.map((c) => 0x1F1E6 + (c - 0x41)));
}
