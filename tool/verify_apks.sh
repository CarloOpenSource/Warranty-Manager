#!/usr/bin/env bash
# Prüft die vier Release-APKs (Universal + drei ABI-Splits) auf ihre nativen
# Bibliotheken und versionCodes.
#
# Aufruf (aus dem Projekt-Root oder direkt):
#   bash tool/verify_apks.sh [APK-Ordner]
#
# Erwartet die APKs aus:
#   flutter build apk --release --split-per-abi
#   flutter build apk --release            (Universal)
#
# Beendet sich mit Fehlercode 1, wenn eine Prüfung fehlschlägt.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

APK_DIR="${1:-build/app/outputs/flutter-apk}"
UNIVERSAL="$APK_DIR/app-release.apk"
ARM64="$APK_DIR/app-arm64-v8a-release.apk"
V7A="$APK_DIR/app-armeabi-v7a-release.apk"
X64="$APK_DIR/app-x86_64-release.apk"

FAIL=0
err() { echo "FEHLER: $*" >&2; FAIL=1; }

for f in "$UNIVERSAL" "$ARM64" "$V7A" "$X64"; do
  [ -f "$f" ] || { err "APK fehlt: $f (erst bauen)"; }
done
[ "$FAIL" -eq 0 ] || exit 1

# aapt für die versionCodes finden (PATH, SDK oder android/local.properties).
AAPT="${AAPT:-$(command -v aapt 2>/dev/null || true)}"
if [ -z "$AAPT" ]; then
  SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
  if [ -z "$SDK_DIR" ] && [ -f android/local.properties ]; then
    SDK_DIR=$(sed -n 's/^sdk\.dir=//p' android/local.properties | sed 's/\\\\/\//g' | tr -d '\r')
  fi
  if [ -n "$SDK_DIR" ] && [ -d "$SDK_DIR/build-tools" ]; then
    AAPT=$(ls -1 "$SDK_DIR"/build-tools/*/aapt.exe "$SDK_DIR"/build-tools/*/aapt 2>/dev/null | sort -V | tail -1)
  fi
fi

libs_of() { unzip -l "$1" 2>/dev/null | awk 'NF>=4 {print $4}' | grep '^lib/' | sort; }
has_lib() { libs_of "$1" | grep -Fqx "$2"; }
has_any() { libs_of "$1" | grep -Eq "$2"; }
requires() {
  local apk="$1" pattern="$2" desc="$3"
  has_any "$apk" "$pattern" || err "$(basename "$apk"): $desc fehlt ($pattern)"
}
forbids() {
  local apk="$1" pattern="$2" desc="$3"
  if has_any "$apk" "$pattern"; then
    err "$(basename "$apk"): $desc vorhanden ($(libs_of "$apk" | grep -E "$pattern" | tr '\n' ' '))"
  fi
}

# ── Universal-APK: alle drei ABIs mit Flutter-Libs ──────────────────────
for abi in arm64-v8a armeabi-v7a x86_64; do
  requires "$UNIVERSAL" "^lib/$abi/libflutter\.so$" "libflutter.so für $abi"
  requires "$UNIVERSAL" "^lib/$abi/libapp\.so$" "libapp.so für $abi"
done
forbids "$UNIVERSAL" '^lib/(armeabi-v7a|x86_64)/lib(Native|onnxruntime)' \
  "OCR-Bibliothek in Nicht-arm64-ABI"

# ── arm64-Split: Flutter + OCR ───────────────────────────────────────────
for lib in libflutter.so libapp.so libNative.so libonnxruntime.so; do
  requires "$ARM64" "^lib/arm64-v8a/$lib$" "$lib für arm64-v8a"
done
forbids "$ARM64" '^lib/(armeabi-v7a|x86_64)/' "Native Lib einer fremden ABI"

# ── 32-bit-ARM-Split: Flutter, kein OCR ─────────────────────────────────
for lib in libflutter.so libapp.so; do
  requires "$V7A" "^lib/armeabi-v7a/$lib$" "$lib für armeabi-v7a"
done
forbids "$V7A" '^lib/(arm64-v8a|x86_64)/' "Native Lib einer fremden ABI"
forbids "$V7A" 'lib(Native|onnxruntime)' "OCR-Bibliothek"

# ── x86_64-Split: Flutter, kein OCR ─────────────────────────────────────
for lib in libflutter.so libapp.so; do
  requires "$X64" "^lib/x86_64/$lib$" "$lib für x86_64"
done
forbids "$X64" '^lib/(arm64-v8a|armeabi-v7a)/' "Native Lib einer fremden ABI"
forbids "$X64" 'lib(Native|onnxruntime)' "OCR-Bibliothek"

# ── Tabelle ─────────────────────────────────────────────────────────────
vc() {
  [ -n "$AAPT" ] || { echo "-"; return; }
  "$AAPT" dump badging "$1" 2>/dev/null | sed -n "s/^package:.*versionCode='\([0-9]*\)'.*/\1/p"
}
abis_of() {
  libs_of "$1" | sed -n 's#^lib/\([^/]*\)/libflutter\.so$#\1#p' | paste -sd, -
}
ocr_of() {
  libs_of "$1" | grep -E 'lib(Native|onnxruntime)' | sed -n 's#^lib/\([^/]*\)/.*#\1#p' | sort -u | paste -sd, -
}

echo
printf "%-32s %10s  %-28s %s\n" "APK" "versionCode" "libflutter.so (ABIs)" "OCR-Libs"
printf "%-32s %10s  %-28s %s\n" "--------------------------------" "----------" "----------------------------" "--------"
for apk in "$UNIVERSAL" "$ARM64" "$V7A" "$X64"; do
  printf "%-32s %10s  %-28s %s\n" "$(basename "$apk")" "$(vc "$apk")" \
    "$(abis_of "$apk")" "$(ocr_of "$apk")"
done

# ── versionCodes prüfen ─────────────────────────────────────────────────
if [ -n "$AAPT" ]; then
  U_CODE=$(vc "$UNIVERSAL")
  if [ -z "$U_CODE" ]; then
    err "versionCode der Universal-APK nicht lesbar"
  else
    BASE=$((U_CODE % 1000))
    check_split() {
      local apk="$1" offset="$2" code
      code=$(vc "$apk")
      if [ -z "$code" ]; then
        err "$(basename "$apk"): versionCode nicht lesbar"
        return
      fi
      [ $((code % 1000)) -eq "$BASE" ] || \
        err "$(basename "$apk"): Build-Nummer $((code % 1000)) != Basis $BASE"
      [ $((code - U_CODE)) -eq "$offset" ] || \
        err "$(basename "$apk"): ABI-Offset $((code - U_CODE)) != $offset"
    }
    check_split "$V7A" 1000
    check_split "$ARM64" 2000
    check_split "$X64" 4000
  fi
else
  echo "Hinweis: aapt nicht gefunden – versionCode-Prüfung übersprungen."
fi

echo
if [ "$FAIL" -ne 0 ]; then
  echo "Prüfung FEHLGESCHLAGEN." >&2
  exit 1
fi
echo "Alle APK-Prüfungen bestanden."
