import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/services/ocr/ocr_manifest_signature.dart';
import 'package:garantiemanager/services/ocr/ocr_model_manager.dart';

void main() {
  test('echtes Release-Manifest ist mit dem eingebetteten Key signiert',
      () async {
    final manifest = File('tool/ocr_models/ocr_models.json').readAsBytesSync();
    final signature =
        File('tool/ocr_models/ocr_models.json.sig').readAsStringSync();
    expect(OcrModelManager.manifestPublicKey, isNotEmpty);
    expect(
      await verifyManifestSignature(
        manifestBytes: manifest,
        signatureBase64: signature,
        publicKeyBase64: OcrModelManager.manifestPublicKey,
      ),
      isTrue,
    );
  });

  test('manipuliertes Manifest wird abgelehnt', () async {
    final manifest = File('tool/ocr_models/ocr_models.json').readAsBytesSync();
    final signature =
        File('tool/ocr_models/ocr_models.json.sig').readAsStringSync();
    final manipulated = [...manifest, 32];
    expect(
      await verifyManifestSignature(
        manifestBytes: manipulated,
        signatureBase64: signature,
        publicKeyBase64: OcrModelManager.manifestPublicKey,
      ),
      isFalse,
    );
  });

  test('falscher Schlüssel wird abgelehnt', () async {
    final algorithm = Ed25519();
    final keyPair =
        await algorithm.newKeyPairFromSeed(List<int>.filled(32, 9));
    final publicKey = await keyPair.extractPublicKey();
    final manifest = File('tool/ocr_models/ocr_models.json').readAsBytesSync();
    final signature =
        File('tool/ocr_models/ocr_models.json.sig').readAsStringSync();
    expect(
      await verifyManifestSignature(
        manifestBytes: manifest,
        signatureBase64: signature,
        publicKeyBase64: base64Encode(publicKey.bytes),
      ),
      isFalse,
    );
  });

  test('fehlende Signatur oder fehlender Key wird abgelehnt', () async {
    expect(
        await verifyManifestSignature(
            manifestBytes: [1, 2, 3], signatureBase64: '', publicKeyBase64: 'a'),
        isFalse);
    expect(
        await verifyManifestSignature(
            manifestBytes: [1, 2, 3],
            signatureBase64: 'abc',
            publicKeyBase64: ''),
        isFalse);
  });
}
