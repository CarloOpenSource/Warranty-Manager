import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Verifies the Ed25519 signature of the OCR manifest.
///
/// [manifestBytes] are the exact bytes of `ocr_models.json`,
/// [signatureBase64] the detached signature (`ocr_models.json.sig`) and
/// [publicKeyBase64] the public key embedded in the app.
///
/// The same file may exist with CRLF (Windows checkout) or
/// LF (Linux/macOS checkout, repo blob) depending on the platform. Therefore
/// besides the unchanged bytes, the LF-normalized version is also verified –
/// this accepts both newer, canonically LF-signed manifests and
/// older release assets whose signature was produced over CRLF bytes.
Future<bool> verifyManifestSignature({
  required List<int> manifestBytes,
  required String signatureBase64,
  required String publicKeyBase64,
}) async {
  if (publicKeyBase64.isEmpty || signatureBase64.isEmpty) return false;
  try {
    final publicKey = SimplePublicKey(
      base64Decode(publicKeyBase64.trim()),
      type: KeyPairType.ed25519,
    );
    final signature = Signature(
      base64Decode(signatureBase64.trim()),
      publicKey: publicKey,
    );
    final algorithm = Ed25519();
    if (await algorithm.verify(manifestBytes, signature: signature)) {
      return true;
    }
    return await algorithm.verify(
      _normalizeLineEndings(manifestBytes),
      signature: signature,
    );
  } catch (_) {
    return false;
  }
}

/// Normalizes CRLF and CR line endings to LF.
List<int> _normalizeLineEndings(List<int> bytes) {
  final normalized = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte == 13) {
      normalized.add(10);
      if (i + 1 < bytes.length && bytes[i + 1] == 10) i++;
    } else {
      normalized.add(byte);
    }
  }
  return normalized;
}
