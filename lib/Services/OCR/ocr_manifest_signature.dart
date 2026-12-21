import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Prüft die Ed25519-Signatur des OCR-Manifests.
///
/// [manifestBytes] sind die exakten Bytes der `ocr_models.json`,
/// [signatureBase64] die detached Signatur (`ocr_models.json.sig`) und
/// [publicKeyBase64] der in der App eingebettete öffentliche Schlüssel.
Future<bool> verifyManifestSignature({
  required List<int> manifestBytes,
  required String signatureBase64,
  required String publicKeyBase64,
}) async {
  if (publicKeyBase64.isEmpty || signatureBase64.isEmpty) return false;
  try {
    final publicKey = SimplePublicKey(
      base64Decode(publicKeyBase64),
      type: KeyPairType.ed25519,
    );
    final signature = Signature(
      base64Decode(signatureBase64),
      publicKey: publicKey,
    );
    return await Ed25519().verify(manifestBytes, signature: signature);
  } catch (_) {
    return false;
  }
}
