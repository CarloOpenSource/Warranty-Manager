# Vergleicht das bisherige mehrsprachige PP-OCRv5-Rec-Modell mit dem Latin-Modell.
#
# Rendert Testzeilen mit NotoSans, preprocessed wie das Plugin
# (Höhe 48, Seitenverhältnis, Normalisierung mean=0.5/scale=0.5) und dekodiert
# per Greedy-CTC (Index 0 = Blank, Zeichenliste 1-basiert, Leerzeichen am Ende).
#
# Aufruf:
#   tool\ocr_models\.venv\Scripts\python.exe tool\ocr_models\compare_rec.py
import os

import numpy as np
import onnxruntime as ort
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = r"C:\CarloDaten\Eigene_APPS\garantiemanager"
FONT = os.path.join(ROOT, "assets", "fonts", "NotoSans-Regular.ttf")
OLD_ONNX = os.path.join(ROOT, "tool", "ocr_models", "models", "rec.onnx")
OLD_DICT = os.path.join(ROOT, "tool", "ocr_models", "models", "ppocr_keys_v5_utf8.txt")
LATIN_ONNX = os.path.join(
    ROOT, "tool", "ocr_models", ".cache", "latin_PP-OCRv5_mobile_rec", "latin_rec.onnx")
LATIN_DICT = os.path.join(
    ROOT, "tool", "ocr_models", ".cache", "latin_PP-OCRv5_mobile_rec",
    "ppocr_keys_latin_utf8.txt")

# Testzeilen (Grundwahrheit) – Sonderzeichen aus DE/FR/ES.
LINES = [
    "Gesamtsumme 12,99 €",
    "Größe 42 – Müller & Söhne",
    "Crème brûlée – Maître",
    "Œuvre – Noël",
    "ESPAÑA – DISEÑO",
    "¿Qué tal? ¡Gracias!",
    "«Total» TTC 1'299.00 CHF",
    "WH-1000XM5",
    "Seriennummer: SN123456",
    "Garantie 2 ans – 24 mois",
    "Kühlschrank 499,00 €",
    "Télévision 349 €",
    "Aspiradora 129,00 €",
    "Facture n° 2026-001",
    "Rückgabe ausgeschlossen",
    "Réduction 10 %",
    "Precio final 89,90",
    "Rechnung Nr. 4711",
    "Öffnungszeiten 8–20 Uhr",
    "Ça coûte 5,50 €",
    "Filiale Zürich HB",
    "Málaga – 29 990",
    "Müsli Bio 3,49",
    "Fernseher 55 Zoll",
    "Lave-linge 449,00 €",
    "Lavadora 399 €",
    "Sonstiges 0,00",
    "Très satisfait !",
    "¡Muy bien!",
    "Grüße aus Österreich",
    "Coffee 3.50 USD",
    "Headphones WH-1000XM4",
    "Tablet 10.9 Zoll",
    "Wäschetrockner 520,00",
    "Écran 27 pouces",
    "Pantalla 24 pulgadas",
    "Quittung vom 13.12.2026",
    "Factura del 13.12.2026",
    "Recibo 13.12.2026",
    "Zwischensumme 1.234,56",
]

SPECIAL_CHARS = ["Ñ", "ñ", "î", "ï", "œ", "Œ", "ÿ", "ß", "ä", "ö", "ü",
                 "é", "è", "à", "ç", "€", "¿", "¡", "«", "»", "É", "È", "Â",
                 "Ê", "Î", "Ï", "Ô", "Ù", "Û", "Ú", "Á", "Í", "Ó"]


def load_dict(path):
    with open(path, encoding="utf-8") as f:
        chars = f.read().split("\n")
    # Leerzeichen wird vom Plugin am Ende ergänzt (useSpaceChar).
    return chars + [" "]


def render(text, to_blur=False):
    font = ImageFont.truetype(FONT, 32)
    bbox = font.getbbox(text)
    w = max(10, bbox[2] - bbox[0] + 8)
    h = 48
    img = Image.new("L", (w, h), 255)
    draw = ImageDraw.Draw(img)
    draw.text((4 - bbox[0], 4 - bbox[1]), text, font=font, fill=0)
    if to_blur:
        img = img.filter(ImageFilter.GaussianBlur(0.7))
    return img


def preprocess(img):
    # Auf Höhe 48 skalieren, Seitenverhältnis beibehalten (wie crnn_resize_img).
    target_h = 48
    scale = target_h / img.height
    target_w = min(3200, max(1, int(round(img.width * scale))))
    img = img.resize((target_w, target_h), Image.BILINEAR).convert("RGB")
    arr = np.asarray(img, dtype=np.float32) / 255.0
    arr = (arr - 0.5) / 0.5
    return arr.transpose(2, 0, 1)[None, ...]


def decode(pred, chars):
    # pred: [1, T, C] – Greedy-CTC
    out = []
    last = 0
    for t in range(pred.shape[1]):
        idx = int(np.argmax(pred[0, t]))
        if idx > 0 and idx != last:
            out.append(chars[idx - 1] if idx - 1 < len(chars) else "")
        last = idx
    return "".join(out)


def run_model(session, chars, img):
    x = preprocess(img)
    pred = session.run(None, {session.get_inputs()[0].name: x})[0]
    return decode(pred, chars)


def main():
    old = ort.InferenceSession(OLD_ONNX, providers=["CPUExecutionProvider"])
    latin = ort.InferenceSession(LATIN_ONNX, providers=["CPUExecutionProvider"])
    old_chars = load_dict(OLD_DICT)
    latin_chars = load_dict(LATIN_DICT)

    lines = []

    def out(s=""):
        lines.append(s)

    results = {"bisherig": [0, 0], "latin": [0, 0]}
    char_errors = {"bisherig": {}, "latin": {}}

    for line in LINES:
        for blurred in (False, True):
            img = render(line, to_blur=blurred)
            for name, sess, chars in (("bisherig", old, old_chars),
                                     ("latin", latin, latin_chars)):
                got = run_model(sess, chars, img)
                ok = got.strip() == line.strip()
                results[name][1] += 1
                if ok:
                    results[name][0] += 1
                else:
                    out(f"[{name}] erwartet: {line!r}")
                    out(f"[{name}] erkannt : {got!r}")
                for ch in SPECIAL_CHARS:
                    if ch in line and ch not in got:
                        char_errors[name][ch] = char_errors[name].get(ch, 0) + 1

    out()
    for name in results:
        hit, total = results[name]
        out(f"{name:9s}: {hit}/{total} exakte Zeilentreffer "
            f"({100 * hit / total:.0f} %)")
    out()
    out("Fehlende Sonderzeichen (Anzahl Zeilen):")
    for name in char_errors:
        out(f"  {name}: {char_errors[name]}")

    report = os.path.join(ROOT, "tool", "ocr_models", ".cache", "compare_report.txt")
    with open(report, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))
    print("Bericht:", report)


if __name__ == "__main__":
    main()
