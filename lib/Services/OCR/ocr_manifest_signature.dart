import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Prüft die Ed25519-Signatur des OCR-Manifests.
///
/// [manifestBytes] sind die exakten Bytes der `ocr_models.json`,
/// [signatureBase64] die detached Signatur (`ocr_models.json.sig`) und
/// [publicKeyBase64] der in der App eingebettete öffentliche Schlüssel.
///
/// Dieselbe Datei kann je nach Plattform mit CRLF (Windows-Checkout) oder
/// LF (Linux/macOS-Checkout, Repo-Blob) vorliegen. Deshalb wird neben den
/// unveränderten Bytes auch die auf LF normalisierte Fassung geprüft –
/// das akzeptiert sowohl neuere, kanonisch LF-signierte Manifeste als auch
/// ältere Release-Assets, deren Signatur über CRLF-Bytes erzeugt wurde.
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

/// Normalisiert CRLF- und CR-Zeilenenden zu LF.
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
