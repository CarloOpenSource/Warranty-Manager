// Signiert tool/ocr_models/ocr_models.json mit Ed25519.
//
//   dart run tool/ocr_models/sign_manifest.dart generate
//   dart run tool/ocr_models/sign_manifest.dart sign
//
// "generate" erzeugt ein Schluesselpaar: der private Schluessel landet in
// tool/ocr_models/keys/ (gitignored, SICHERN!), der oeffentliche Schluessel
// wird ausgegeben und in lib/Services/OCR/ocr_model_manager.dart eingetragen.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

const String _manifestPath = 'tool/ocr_models/ocr_models.json';
const String _signaturePath = 'tool/ocr_models/ocr_models.json.sig';
const String _keyPath = 'tool/ocr_models/keys/ocr_signing_key.txt';

Future<void> main(List<String> args) async {
  final command = args.isEmpty ? 'sign' : args.first;
  final algorithm = Ed25519();
  final keyFile = File(_keyPath);

  if (command == 'generate') {
    final keyPair = await algorithm.newKeyPair();
    final seed = await keyPair.extractPrivateKeyBytes();
    final publicKey = await keyPair.extractPublicKey();
    keyFile.parent.createSync(recursive: true);
    keyFile.writeAsStringSync('${base64Encode(seed)}\n');
    stdout.writeln('Privater Schluessel: $_keyPath  (SICHERN!)');
    stdout.writeln('Oeffentlicher Schluessel (in ocr_model_manager.dart):');
    stdout.writeln(base64Encode(publicKey.bytes));
    return;
  }

  if (!keyFile.existsSync()) {
    stderr.writeln('Kein Schluessel vorhanden: erst "generate" ausfuehren.');
    exit(1);
  }
  final seed = base64Decode(keyFile.readAsStringSync().trim());
  final keyPair = await algorithm.newKeyPairFromSeed(seed);
  final manifest = File(_manifestPath).readAsBytesSync();
  final signature = await algorithm.sign(manifest, keyPair: keyPair);
  File(_signaturePath).writeAsStringSync(base64Encode(signature.bytes));
  stdout.writeln('Signatur geschrieben: $_signaturePath');
}
