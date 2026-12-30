#!/bin/bash
# Baut den getrennten Leser für Chat- und Cowork-Sitzungen.
#   scripts/build-leser.sh         -> "build/AgentenDots Leser.app" (meldet an die eingerichtete App)
#   scripts/build-leser.sh test    -> build/AgentenDotsLeserTest.app (meldet an die Testfassung)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

case "${1:-prod}" in
    prod) NAME="AgentenDots Leser"; EXE="AgentenDotsLeser"; BUNDLE_ID="local.agentendots.leser"; FOLDER="AgentenDots"; MAIN_ID="local.agentendots"; SCHEME=1 ;;
    test) NAME="AgentenDotsLeserTest"; EXE="AgentenDotsLeserTest"; BUNDLE_ID="local.agentendots.leser.test"; FOLDER="AgentenDots-Test"; MAIN_ID="local.agentendots.test"; SCHEME=0 ;;
    *) echo "Usage: $0 [prod|test]" >&2; exit 2 ;;
esac

swift build -c release --product AgentenDotsLeser 2>&1 | grep -E "error|warning: |Build complete" || true
BIN="$(swift build -c release --show-bin-path)/AgentenDotsLeser"
[ -x "$BIN" ] || { echo "Build failed" >&2; exit 1; }

APP="$ROOT/build/$NAME.app"
# Prüfsumme des Programms vor dem Signieren. Daran erkennt scripts/install.sh, ob sich der Leser wirklich geändert
# hat. (Die signierte Datei taugt dafür nicht: Die Signatur ändert sie, auch wenn das Programm gleich bleibt.)
mkdir -p "$ROOT/build"
shasum -a 256 "$BIN" | cut -d' ' -f1 >"$ROOT/build/$NAME.sha256"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/symbol/AgentenDotsLeser.icns" "$APP/Contents/Resources/"
cp "$BIN" "$APP/Contents/MacOS/$EXE"

URLTYPES=""
if [ "$SCHEME" = "1" ]; then
    URLTYPES='    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>local.agentendots.leser</string>
        <key>CFBundleURLSchemes</key><array><string>agentendots-leser</string></array>
    </dict></array>'
fi

cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>AgentenDots Leser</string>
    <key>CFBundleExecutable</key><string>$EXE</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AgentenDotsLeser</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>APStateFolder</key><string>$FOLDER</string>
    <key>APMainBundleID</key><string>$MAIN_ID</string>
$URLTYPES
</dict>
</plist>
PLIST

# Keine Sandbox: Die Bedienungshilfen anderer Apps sind aus der Sandbox heraus nicht erreichbar.
# Dafür kann der Leser sonst nichts: kein Netzwerk, keine Unterprogramme, er schreibt nur in die Ereignisdatei.
# Signiert wird mit dem eigenen Zertifikat, wenn es eingerichtet ist (scripts/signatur.sh einrichten). Dann bleibt
# die Erlaubnis für die Bedienungshilfen über neue Fassungen hinweg bestehen. Sonst ohne feste Signatur.
IDENTITY="AgentenDots Signatur (lokal)"
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$IDENTITY\""; then SIGN="$IDENTITY"; else SIGN="-"; fi
codesign --force --sign "$SIGN" "$APP" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --strict "$APP"
[ "$SIGN" = "-" ] && echo "Built (no fixed signature): $APP" || echo "Built (fixed signature): $APP"
