import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:pointycastle/export.dart';

void main() {
  final key = CryptoUtils.rsaPublicKeyFromPem(
    File('assets/update-public.pem').readAsStringSync(),
  );
  final envelope =
      jsonDecode(File('dist/latest.json').readAsStringSync()) as Map<String, dynamic>;
  final payload = base64Decode(envelope['payload'] as String);
  final signature = base64Decode(envelope['signature'] as String);

  final signer = RSASigner(SHA256Digest(), '0609608648016503040201');
  signer.init(false, PublicKeyParameter<RSAPublicKey>(key));
  final ok = signer.verifySignature(payload, RSASignature(signature));
  stdout.writeln(ok ? 'SIGNATURE OK' : 'SIGNATURE FAIL');

  final tampered = Uint8List.fromList(payload)..[0] ^= 0xFF;
  final okTampered = signer.verifySignature(tampered, RSASignature(signature));
  stdout.writeln(okTampered ? 'TAMPER FAIL (should be false)' : 'TAMPER REJECTED OK');

  if (!ok || okTampered) exit(1);
}
