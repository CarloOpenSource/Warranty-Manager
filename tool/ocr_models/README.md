# OCR-Modelle (separater Download)

Die OCR-Modelle liegen seit V1.4 nicht mehr in der APK. Sie werden als
GitHub-Release-Assets veröffentlicht und von der App in den internen
Speicher (`getApplicationSupportDirectory()/ocr_models`) geladen.

## Lokale Dateien

`tool/ocr_models/models/` (gitignored) enthält die Modelldateien:

| Datei | Größe | Zweck |
|---|---|---|
| `det.onnx` | 4'826'518 B | Text-Detection (immer nötig) |
| `latin_rec.onnx` | 8'044'961 B | Erkennung DE/EN/FR/ES |
| `latin_ppocr_keys_utf8.txt` | 2'615 B | Zeichensatz dazu |
| `rec.onnx` | 16'534'782 B | Mehrsprachig/Asiatisch (optional) |
| `ppocr_keys_v5_utf8.txt` | 74'011 B | Zeichensatz dazu |

Die App lädt sie zur Laufzeit herunter – sie sind bewusst nicht im Repo.

## Lokale Python-Skripte (Vergleich/Konvertierung)

`compare_rec.py`, `convert_latin_rec.py` und `extract_latin_dict.py`
brauchen eine lokale Python-Umgebung. Die exakten Paketversionen stehen in
`tool/ocr_models/requirements.txt`:

```powershell
cd tool/ocr_models
python -m venv .venv
.venv/Scripts/pip install -r requirements.txt
```

`.venv/`, `.cache/` und `models/` sind gitignored; die Anzeige der Caches in
der IDE ist zusätzlich in `.vscode/settings.json` deaktiviert.

## Manifest-Format (`ocr_models.json`)

```json
{
  "schema": 1,
  "packages": [
    {
      "id": "base_latin",
      "name": "Basis + Lateinische Sprachen (DE/EN/FR/ES)",
      "languages": ["de", "en", "fr", "es"],
      "version": "1.0.0",
      "requires": null,
      "files": [
        {
          "name": "det.onnx",
          "size": 4826518,
          "sha256": "<sha256>",
          "url": "https://github.com/CarloOpenSource/Warranty-Manager/releases/download/ocr-models-v1/det.onnx"
        }
      ]
    }
  ]
}
```

- `id`: stabile Kennung, z. B. `base_latin`, `multilingual`
- `name`: Anzeigename in der App
- `languages`: Sprachen des Pakets (Anzeige)
- `version`: Manifest-Version des Pakets – bei Änderungen erhöhen,
  damit die App ein Update erkennt
- `requires`: optional – Paket, das vorher installiert sein muss
- `files[].url`: direkte Download-URL (GitHub-Release-Asset)

Die App lädt das Manifest von:

```
https://github.com/CarloOpenSource/Warranty-Manager/releases/download/ocr-models-v1/ocr_models.json
```

(Definiert in `lib/services/ocr/ocr_model_manager.dart`.)

## Signieren des Manifests

Das Manifest wird mit Ed25519 signiert; der öffentliche Schlüssel ist in
`lib/services/ocr/ocr_model_manager.dart` eingebettet.

```powershell
# Einmalig: Schlüsselpaar erzeugen (private Key -> tool/ocr_models/keys/,
# gitignored – SICHERN! Der öffentliche Key wird ausgegeben und in
# ocr_model_manager.dart eingetragen.)
dart run tool/ocr_models/sign_manifest.dart generate

# Nach jeder Manifest-Änderung: Signatur erzeugen
dart run tool/ocr_models/sign_manifest.dart sign
```

`tool/ocr_models/ocr_models.json.sig` muss mit dem Manifest in dasselbe
Release hochgeladen werden. Ohne gültige Signatur ignoriert die App das
Manifest (sie behält die zwischengespeicherte Version).

## Veröffentlichen

1. Modelle lokal ablegen: `tool/ocr_models/models/`
2. Prüfsummen erzeugen und im Manifest eintragen:

```powershell
Get-ChildItem tool\ocr_models\models | ForEach-Object {
  "$($_.Name) $($_.Length) " + (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower()
}
```

3. `tool/ocr_models/ocr_models.json` aktualisieren (Größen, SHA-256,
   Version, URLs).
4. Release anlegen und Assets hochladen:

```powershell
gh release create ocr-models-v1 `
  tool\ocr_models\models\det.onnx `
  tool\ocr_models\models\latin_rec.onnx `
  tool\ocr_models\models\latin_ppocr_keys_utf8.txt `
  tool\ocr_models\models\rec.onnx `
  tool\ocr_models\models\ppocr_keys_v5_utf8.txt `
  tool\ocr_models\ocr_models.json `
  tool\ocr_models\ocr_models.json.sig `
  --title "OCR models v1" --notes "OCR-Modelle für Garantie Manager"
```

Bei einem Update: Dateien ersetzen (`gh release upload ocr-models-v1 <datei> --clobber`),
Version im Manifest erhöhen und das Manifest erneut hochladen. Die App lädt
nur die geänderten Pakete, die der Nutzer installiert hat.

## Hinweise

- Downloads werden per SHA-256 geprüft; erst danach wird die Datei
  umbenannt.
- Die App benötigt `INTERNET` (bereits im Manifest vorhanden).
- Modelle bleiben bei App-Updates erhalten (eigener Speicherordner).
