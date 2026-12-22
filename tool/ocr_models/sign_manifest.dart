// Signiert tool/ocr_models/ocr_models.json mit Ed25519.
//
//   dart run tool/ocr_models/sign_manifest.dart generate
//   dart run tool/ocr_models/sign_manifest.dart sign
//
// "generate" erzeugt ein Schluesselpaar: der private Schluessel landet in
// tool/ocr_models/keys/ (gitignored, SICHERN!), der oeffentliche Schluessel
// wird ausgegeben und in lib/services/ocr/ocr_model_manager.dart eingetragen.
//
// Signiert wird kanonisch ueber die LF-Fassung der Datei: Auf Windows wird
// sie per Autocrlf mit CRLF ausgecheckt, im Repo (und auf Linux) liegt sie
// aber mit LF vor – eine Signatur ueber die CRLF-Bytes waere dort ungueltig.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

const String _manifestPath = 'tool/ocr_models/ocr_models.json';
const String _signaturePath = 'tool/ocr_models/ocr_models.json.sig';
const String _keyPath = 'tool/ocr_models/keys/ocr_signing_key.txt';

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
  final manifest =
      _normalizeLineEndings(File(_manifestPath).readAsBytesSync());
  final signature = await algorithm.sign(manifest, keyPair: keyPair);
  File(_signaturePath).writeAsStringSync(base64Encode(signature.bytes));
  stdout.writeln('Signatur geschrieben: $_signaturePath');
}
