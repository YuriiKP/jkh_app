import 'dart:convert';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart';

import 'config.dart';

enum UpdateState { idle, current, available, error }

class UpdateArtifact {
  final String url;
  final String sha256;
  final int size;
  const UpdateArtifact({
    required this.url,
    required this.sha256,
    required this.size,
  });
}

class UpdateResult {
  final UpdateState state;
  final String? version;
  final String? error;
  final UpdateArtifact? android;
  final UpdateArtifact? windows;
  const UpdateResult({
    this.state = UpdateState.idle,
    this.version,
    this.error,
    this.android,
    this.windows,
  });
}

/// Проверка обновлений по подписанному фиду `/api/latest.json`.
///
/// Схема доверия: RSA-SHA256 (PKCS#1 v1.5) подпись блока `payload` проверяется
/// открытым ключом `assets/update-public.pem`, затем сравнивается версия и
/// SHA-256 установщика.
class UpdateService {
  static const _channel = MethodChannel('ru.jkh.vpn/native');

  Future<UpdateResult> check() async {
    try {
      final response = await http
          .get(Uri.parse(kUpdateFeedUrl))
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }
      if (response.bodyBytes.length > 16000) {
        throw const FormatException('Feed too large');
      }

      final envelope =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final payload = base64Decode(envelope['payload'] as String);
      final signature = base64Decode(envelope['signature'] as String);

      final pem = await rootBundle.loadString('assets/update-public.pem');
      final key = CryptoUtils.rsaPublicKeyFromPem(pem);
      if (!_rsaSha256Verify(payload, signature, key)) {
        throw const FormatException('Подпись манифеста недействительна.');
      }

      final data = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
      final version = data['version'] as String? ?? '';
      final artifacts = data['artifacts'] as Map<String, dynamic>? ?? const {};
      final android = artifacts['android'] as Map<String, dynamic>?;
      final windows = artifacts['windows'] as Map<String, dynamic>?;

      return UpdateResult(
        state: _isNewer(version, kAppVersion)
            ? UpdateState.available
            : UpdateState.current,
        version: version,
        android: android == null ? null : _artifact(android),
        windows: windows == null ? null : _artifact(windows),
      );
    } catch (_) {
      return const UpdateResult(
        state: UpdateState.error,
        error: 'Не удалось проверить обновления.',
      );
    }
  }

  UpdateArtifact _artifact(Map<String, dynamic> map) {
    return UpdateArtifact(
      url: map['url'] as String? ?? '',
      sha256: map['sha256'] as String? ?? '',
      size: (map['size'] as num?)?.toInt() ?? 0,
    );
  }

  /// Скачивает установщик во временный каталог и сверяет SHA-256.
  Future<File> download(UpdateArtifact artifact) async {
    final dir = await getTemporaryDirectory();
    final name = Platform.isAndroid ? 'update.apk' : 'update.exe';
    final partial = File('${dir.path}/$name.part');
    final target = File('${dir.path}/$name');

    final response = await http
        .get(Uri.parse(artifact.url))
        .timeout(const Duration(minutes: 10));
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }
    final bytes = response.bodyBytes;
    if (bytes.length != artifact.size) {
      throw const FormatException('Неверный размер файла.');
    }
    if (_sha256(bytes) != artifact.sha256) {
      throw const FormatException('Неверная контрольная сумма.');
    }

    await partial.writeAsBytes(bytes, flush: true);
    await partial.rename(target.path);
    return target;
  }

  /// Установка: Android — через нативный канал (FileProvider + ACTION_VIEW),
  /// Windows — запуск установщика.
  Future<void> install(File file) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod('installApk', {'path': file.path});
    } else if (Platform.isWindows) {
      await Process.start(file.path, const [], runInShell: true);
    }
  }

  static bool _rsaSha256Verify(
    Uint8List message,
    Uint8List signature,
    RSAPublicKey key,
  ) {
    final signer = RSASigner(SHA256Digest(), '0609608648016503040201');
    signer.init(false, PublicKeyParameter<RSAPublicKey>(key));
    return signer.verifySignature(message, RSASignature(signature));
  }

  static String _sha256(List<int> bytes) {
    final digest = SHA256Digest()..process(Uint8List.fromList(bytes));
    return digest.toString();
  }

  static bool _isNewer(String next, String current) {
    final nextParts = next.split('.').map(int.tryParse).toList();
    final currentParts = current.split('.').map(int.tryParse).toList();
    for (var i = 0; i < nextParts.length && i < currentParts.length; i++) {
      final diff = (nextParts[i] ?? 0) - (currentParts[i] ?? 0);
      if (diff != 0) return diff > 0;
    }
    return nextParts.length > currentParts.length;
  }
}
