#!/bin/bash
# Baut die App und signiert sie für die Sandbox.
#   scripts/build-app.sh         -> build/AgentenDots.app (die eigentliche App)
#   scripts/build-app.sh test    -> build/AgentenDotsTest.app (liest einen eigenen Testordner)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

case "${1:-prod}" in
    prod) NAME="AgentenDots"; BUNDLE_ID="local.agentendots"; FOLDER="AgentenDots"; PROJECTS=".claude/projects" ;;
    test) NAME="AgentenDotsTest"; BUNDLE_ID="local.agentendots.test"; FOLDER="AgentenDots-Test"; PROJECTS="Library/Application Support/AgentenDots-Test/projekte" ;;
    *) echo "Usage: $0 [prod|test]" >&2; exit 2 ;;
esac

# Scheitert der Build, endet das Skript hier. Sonst würde das vorige, noch vorhandene Programm verpackt und eingespielt.
OUT="$(swift build -c release --product AgentenDots 2>&1 && swift build -c release --product AgentenDotsNamen 2>&1)" || { printf '%s\n' "$OUT" | grep -E "error: |warning: " >&2 || printf '%s\n' "$OUT" | tail -20 >&2; echo "Build failed" >&2; exit 1; }
printf '%s\n' "$OUT" | grep -E "warning: |Build complete" || true
BIN="$(swift build -c release --show-bin-path)/AgentenDots"
HELFER_BIN="$(dirname "$BIN")/AgentenDotsNamen"
[ -x "$BIN" ] && [ -x "$HELFER_BIN" ] || { echo "Build failed" >&2; exit 1; }

APP="$ROOT/build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/symbol/AgentenDots.icns" "$APP/Contents/Resources/"
cp "$BIN" "$APP/Contents/MacOS/$NAME"

cat >"$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>AgentenDots</string>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AgentenDots</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>APStateFolder</key><string>$FOLDER</string>
</dict>
</plist>
EOF

# Sandbox ohne Netzwerk-Berechtigung. Lesen darf die App nur zwei Ordner und eine Datei:
# ihre Ereignisdatei, die Sitzungsdateien der Claude-App (für die Titel) und deren Liste offener Fenster.
ENT="$ROOT/build/$NAME.entitlements"
cat >"$ENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.temporary-exception.files.home-relative-path.read-only</key>
    <array>
        <string>/Library/Application Support/$FOLDER/</string>
        <string>/Library/Application Support/Claude/claude-code-sessions/</string>
        <string>/Library/Application Support/Claude/session-popouts.json</string>
    </array>
</dict>
</plist>
EOF

# Der Helfer zum Umbenennen (XPC-Dienst): eigene Sandbox, ebenfalls ohne Netzwerk. Schreiben darf er nur im Ordner der
# Sitzungen von Claude Code, die Testfassung nur in ihrem Testordner. macOS startet ihn bei Bedarf und nur für diese App.
HELFER="$APP/Contents/XPCServices/$BUNDLE_ID.namen.xpc"
mkdir -p "$HELFER/Contents/MacOS"
cp "$HELFER_BIN" "$HELFER/Contents/MacOS/AgentenDotsNamen"
cat >"$HELFER/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID.namen</string>
    <key>CFBundleName</key><string>AgentenDots Namen</string>
    <key>CFBundleExecutable</key><string>AgentenDotsNamen</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>APProjects</key><string>$PROJECTS</string>
    <key>XPCService</key><dict><key>ServiceType</key><string>Application</string></dict>
</dict>
</plist>
EOF
HELFER_ENT="$ROOT/build/$NAME-namen.entitlements"
cat >"$HELFER_ENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.temporary-exception.files.home-relative-path.read-write</key>
    <array><string>/$PROJECTS/</string></array>
</dict>
</plist>
EOF
codesign --force --sign - --entitlements "$HELFER_ENT" "$HELFER" 2>&1 | grep -v "replacing existing signature" || true

codesign --force --sign - --entitlements "$ENT" "$APP" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --strict "$APP"
echo "Built: $APP"
