# Extrahiert die Zeichenliste (character_dict) aus einer PaddleOCR inference.yml
# und beschreibt die ONNX-Modelle (Ein-/Ausgabeform).
import os

import onnxruntime as ort

BASE = r"C:\CarloDaten\Eigene_APPS\garantiemanager\tool\ocr_models\.cache\latin_PP-OCRv5_mobile_rec"
YML = os.path.join(BASE, "inference.yml")
DICT_OUT = os.path.join(BASE, "ppocr_keys_latin_utf8.txt")


def extract_dict(yml_path, out_path):
    lines = open(yml_path, encoding="utf-8").read().split("\n")
    start = next(i for i, l in enumerate(lines) if l.strip() == "character_dict:")
    chars = []
    for line in lines[start + 1:]:
        if not line.startswith("  - "):
            break
        v = line[4:]
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "'\"":
            v = v[1:-1].replace("''", "'")
        chars.append(v)
    with open(out_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(chars))
    return chars


def describe(path, label):
    sess = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
    inp = sess.get_inputs()[0]
    out = sess.get_outputs()[0]
    print(f"{label}: input={inp.name} {inp.shape}  output={out.name} {out.shape}")


if __name__ == "__main__":
    chars = extract_dict(YML, DICT_OUT)
    print(f"Latin-Zeichenliste: {len(chars)} Eintraege -> {DICT_OUT}")
    describe(os.path.join(BASE, "latin_rec.onnx"), "latin_rec")
    old = r"C:\CarloDaten\Eigene_APPS\garantiemanager\tool\ocr_models\models\rec.onnx"
    if os.path.exists(old):
        describe(old, "bisheriges rec")
