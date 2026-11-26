#!/bin/bash
#
#   CyberClean — uygulamayı ve DMG'yi derler (macOS'ta çalıştır)
#   Gerekenler: Xcode Komut Satırı Araçları (xcode-select --install)
#
#   ARCHS="arm64 x86_64" bash derle.sh   → hem Apple Silicon hem Intel (evrensel)
#
set -euo pipefail
cd "$(dirname "$0")"

NAME="CyberClean"
BUILD="build"
APP="$BUILD/$NAME.app"
DMG="$BUILD/$NAME.dmg"
ARCHS="${ARCHS:-$(uname -m)}"

command -v swiftc >/dev/null || { echo "swiftc yok — önce: xcode-select --install"; exit 1; }

rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
LOG="$BUILD/derleme.log"
: > "$LOG"

BINS=()
for ARCH in $ARCHS; do
  echo "▸ Derleniyor ($ARCH)…"
  OUT="$BUILD/$NAME-$ARCH"
  if ! swiftc -parse-as-library -O -swift-version 5 -module-name CyberClean \
    -target "$ARCH-apple-macos13.0" \
    Sources/*.swift -o "$OUT" >> "$LOG" 2>&1; then
    echo
    echo "✗ Derleme hatası ($ARCH). Hatalar:"
    grep -E "error:" "$LOG" | sort -u | head -n 40
    echo
    echo "Tam çıktı: $(pwd)/$LOG"
    if [ "${CI:-}" = "true" ]; then
      echo "──────── derleme.log ────────"
      cat "$LOG"
    fi
    exit 1
  fi
  BINS+=("$OUT")
done

if [ "${#BINS[@]}" -gt 1 ]; then
  lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/$NAME"
else
  mv "${BINS[0]}" "$APP/Contents/MacOS/$NAME"
fi
rm -f "$BUILD/$NAME"-*

echo "▸ Paketleniyor…"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/engine.sh "$APP/Contents/Resources/engine.sh"
chmod 755 "$APP/Contents/Resources/engine.sh"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --deep --sign - "$APP"

echo "▸ DMG hazırlanıyor…"
STAGE="$BUILD/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
# hdiutil ara sıra "Resource busy" verir; birkaç kez dene
for TRY in 1 2 3; do
  if hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"; then
    break
  fi
  [ "$TRY" = 3 ] && { echo "✗ DMG oluşturulamadı"; exit 1; }
  echo "  hdiutil tekrar deneniyor ($TRY)…"
  sleep 3
done
rm -rf "$STAGE"

echo "✓ Hazır: $(pwd)/$DMG"
lipo -info "$APP/Contents/MacOS/$NAME" 2>/dev/null || true
