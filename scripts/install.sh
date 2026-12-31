#!/bin/bash
# Richtet AgentenDots ein:
#   1. App nach ~/Applications kopieren
#   2. Ordner für die Ereignisdatei anlegen und das Hook-Skript hineinlegen
#   3. Hooks in ~/.claude/settings.json ergänzen (mit Sicherungskopie)
#   4. Leser für Chat und Cowork einrichten (eigenes kleines Programm, braucht einmalig deine Erlaubnis
#      unter Systemeinstellungen > Datenschutz & Sicherheit > Bedienungshilfen)
#   5. App starten
# Rückgängig machen: scripts/uninstall.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="$ROOT/build/AgentenDots.app"
APP_DST="$HOME/Applications/AgentenDots.app"
STATE="$HOME/Library/Application Support/AgentenDots"

[ -x /usr/bin/jq ] || { echo "Stopped: /usr/bin/jq is missing. It comes with macOS 15 and later." >&2; exit 1; }
# Immer neu bauen: Sonst würde nach einer Änderung am Quelltext eine alte Fassung eingespielt. Ohne Änderung dauert es Sekunden.
"$ROOT/scripts/build-app.sh" prod

echo "1/5 App to $APP_DST"
LAEUFT="AgentenDots.app/Contents/MacOS/AgentenDots"
pkill -f "$LAEUFT" 2>/dev/null || true
# Warten, bis sie wirklich beendet ist: Die neue Fassung beendet sich sofort wieder, solange die alte noch läuft.
for _ in $(seq 1 50); do pgrep -f "$LAEUFT" >/dev/null 2>&1 || break; sleep 0.1; done
mkdir -p "$HOME/Applications"
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"

echo "2/5 Folder and hook script in $STATE"
mkdir -p "$STATE"
chmod 700 "$STATE"
cp "$ROOT/hook/hook.sh" "$STATE/hook.sh"
chmod 700 "$STATE/hook.sh"

echo "3/5 Hooks in ~/.claude/settings.json (a backup is kept next to it)"
python3 "$ROOT/scripts/settings_hooks.py" add
# Weitere Claude-Ordner, zum Beispiel ~/.claude_openrouter: T3 Code nutzt sie für andere Anbieter. Klappt es dort nicht, geht es trotzdem weiter.
python3 "$ROOT/scripts/settings_hooks.py" add --others || true

# ChatGPT-App (Codex), falls vorhanden: kleines Startskript ohne Leerzeichen im Pfad und Hooks in ~/.codex/hooks.json.
# Die ChatGPT-App führt neue Hooks erst aus, nachdem du sie dort bestätigt hast (Einstellungen > Hooks).
if [ -d "$HOME/.codex" ]; then
    echo "    ChatGPT app: start script and hooks in ~/.codex. Confirm them once in the ChatGPT app: Settings > Hooks"
    mkdir -p "$HOME/.codex/hooks"
    cat >"$HOME/.codex/hooks/agentendots.sh" <<'WRAP'
#!/bin/sh
# AgentenDots: meldet Ereignisse der ChatGPT-App an die lokale Anzeige. Gibt nichts aus, endet immer mit Erfolg.
exec "$HOME/Library/Application Support/AgentenDots/hook.sh" codex
WRAP
    chmod 700 "$HOME/.codex/hooks/agentendots.sh"
    python3 "$ROOT/scripts/settings_hooks.py" add --codex
fi

echo "4/5 AgentenDots Leser (the reader, only used for the features that need Accessibility)"
LESER_SRC="$ROOT/build/AgentenDots Leser.app"
LESER_DST="$HOME/Applications/AgentenDots Leser.app"
LESER_LAEUFT="AgentenDots Leser.app/Contents/MacOS/AgentenDotsLeser"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$ROOT/scripts/build-leser.sh" prod >/dev/null
# macOS knüpft die Erlaubnis für die Bedienungshilfen an die Signatur des Lesers. Ohne festes Zertifikat gilt sie
# für genau eine Fassung des Programms. Deshalb wird der Leser nur ersetzt, wenn sich sein Programm wirklich geändert
# hat (Prüfsumme vor dem Signieren, siehe scripts/build-leser.sh). Nach einem Austausch musst du sie neu erteilen,
# außer beide Fassungen tragen das eigene Zertifikat (scripts/signatur.sh einrichten).
signiert() {
    # Erst die ganze Ausgabe holen, dann suchen: Eine Suche, die früh abbricht, ließe den Befehl davor scheitern.
    local info
    info="$(codesign -dvv "$1" 2>&1 || true)"
    case "$info" in *"Authority=AgentenDots Signatur (lokal)"*) return 0 ;; esac
    return 1
}
STAMP="$STATE/leser.sha256"
NEU="$(cat "$ROOT/build/AgentenDots Leser.sha256" 2>/dev/null || true)"
if [ -d "$LESER_DST" ] && [ -n "$NEU" ] && [ "$(cat "$STAMP" 2>/dev/null || true)" = "$NEU" ]; then
    echo "    unchanged, its permission stays"
else
    vorher_fest=nein; [ -d "$LESER_DST" ] && signiert "$LESER_DST" && vorher_fest=ja
    pkill -f "$LESER_LAEUFT" 2>/dev/null || true
    rm -rf "$LESER_DST"
    cp -R "$LESER_SRC" "$LESER_DST"
    [ -n "$NEU" ] && printf '%s\n' "$NEU" >"$STAMP"
    if signiert "$LESER_DST" && [ "$vorher_fest" = "ja" ]; then
        echo "    replaced, fixed signature: its permission stays"
    else
        echo "    new. If you want Chat and Cowork or the window features, allow \"AgentenDots Leser\" (not \"AgentenDots\") under"
        echo "    System Settings > Privacy & Security > Accessibility. Remove an old entry with \"−\" first."
    fi
fi
[ -x "$LSREGISTER" ] && { "$LSREGISTER" -u "$LESER_SRC" >/dev/null 2>&1 || true; "$LSREGISTER" -f "$LESER_DST" >/dev/null 2>&1 || true; }

echo "5/5 Start the app"
# Ein weiterlaufender Leser meldet unveränderte Zeilen nicht noch einmal. Die neue App startet ihn frisch.
pkill -f "$LESER_LAEUFT" 2>/dev/null || true
for _ in $(seq 1 30); do pgrep -f "$LESER_LAEUFT" >/dev/null 2>&1 || break; sleep 0.1; done
open -g "$APP_DST"

echo
echo "Done. Dots appear as soon as you send a task in a Claude session."
echo "Sessions that are already running show up with their next activity."
