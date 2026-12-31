#!/bin/bash
# Prüft das Eintragen und Entfernen der Hooks an Kopien, nie an der echten Einstellungsdatei.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
TOOL="$HERE/../scripts/settings_hooks.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/agentendots-settingstest.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
check() { if eval "$2"; then pass=$((pass + 1)); printf '  ok    %s\n' "$1"; else fail=$((fail + 1)); printf '  FEHLER %s\n' "$1"; fi; }
canon() { /usr/bin/jq -S . "$1"; }

echo "Einstellungsdatei"

F="$WORK/a.json"
cat >"$F" <<'EOF'
{
  "model": "opus",
  "permissions": {"allow": ["Bash(ls:*)"], "deny": ["Read(~/geheim/**)"]},
  "hooks": {
    "Stop": [{"hooks": [{"type": "command", "command": "echo fremd"}]}],
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "echo auch-fremd"}]}]
  },
  "env": {"X": "ä ö ü"}
}
EOF
cp "$F" "$WORK/a.orig"
python3 "$TOOL" add --file "$F" >/dev/null; rc=$?
check "Eintragen: Erfolg" '[ "$rc" -eq 0 ]'
check "Datei ist gültiges JSON" '/usr/bin/jq -e . "$F" >/dev/null'
check "alle 15 Ereignisse eingetragen" 'python3 "$TOOL" status --file "$F" | grep -q "15 of 15"'
check "fremde Hooks unverändert vorhanden" '/usr/bin/jq -e ".hooks.Stop[0].hooks[0].command == \"echo fremd\" and .hooks.PreToolUse[0].matcher == \"Bash\"" "$F" >/dev/null'
check "übrige Einstellungen unverändert" '[ "$(/usr/bin/jq -S "del(.hooks)" "$F")" = "$(/usr/bin/jq -S "del(.hooks)" "$WORK/a.orig")" ]'
check "Eintrag läuft im Hintergrund mit Zeitgrenze" '/usr/bin/jq -e ".hooks.Stop[1].hooks[0] | .async == true and .timeout == 5 and .type == \"command\"" "$F" >/dev/null'
check "Sicherungskopie angelegt und gleich dem Original" 'cmp -s "$WORK/a.orig" "$(ls "$F".agentendots-sicherung-* | head -1)"'

cp "$F" "$WORK/a.once"
out=$(python3 "$TOOL" add --file "$F")
check "zweites Eintragen ändert nichts" '[ "$out" = "Nothing to do" ] && cmp -s "$F" "$WORK/a.once"'

python3 "$TOOL" remove --file "$F" >/dev/null
check "Entfernen stellt den Ausgangsinhalt wieder her" '[ "$(canon "$F")" = "$(canon "$WORK/a.orig")" ]'

F="$WORK/neu/settings.json"
python3 "$TOOL" add --file "$F" >/dev/null
check "fehlende Datei wird angelegt" 'python3 "$TOOL" status --file "$F" | grep -q "15 of 15"'
python3 "$TOOL" remove --file "$F" >/dev/null
check "nach dem Entfernen bleibt ein leeres Objekt" '[ "$(/usr/bin/jq -c . "$F")" = "{}" ]'

F="$WORK/kaputt.json"
printf '{"model": "opus",,}' >"$F"; cp "$F" "$WORK/kaputt.orig"
python3 "$TOOL" add --file "$F" >/dev/null 2>&1; rc=$?
check "ungültiges JSON: Abbruch, Datei unberührt, keine Sicherungskopie" '[ "$rc" -ne 0 ] && cmp -s "$F" "$WORK/kaputt.orig" && ! ls "$F".agentendots-sicherung-* >/dev/null 2>&1'

F="$WORK/liste.json"
printf '[1,2,3]' >"$F"; cp "$F" "$WORK/liste.orig"
python3 "$TOOL" add --file "$F" >/dev/null 2>&1; rc=$?
check "unerwarteter Aufbau: Abbruch, Datei unberührt" '[ "$rc" -ne 0 ] && cmp -s "$F" "$WORK/liste.orig"'

F="$WORK/hooksfalsch.json"
printf '{"hooks": "nein"}' >"$F"; cp "$F" "$WORK/hooksfalsch.orig"
python3 "$TOOL" add --file "$F" >/dev/null 2>&1; rc=$?
check "hooks ist kein Objekt: Abbruch, Datei unberührt" '[ "$rc" -ne 0 ] && cmp -s "$F" "$WORK/hooksfalsch.orig"'

F="$WORK/rechte.json"
printf '{}' >"$F"; chmod 600 "$F"
python3 "$TOOL" add --file "$F" >/dev/null
check "Dateirechte bleiben erhalten" '[ "$(stat -f %Lp "$F")" = "600" ]'

# ---- ChatGPT-App (Codex): eigene Datei, eigene Ereignisse
F="$WORK/codex/hooks.json"
python3 "$TOOL" add --codex --file "$F" >/dev/null; rc=$?
check "ChatGPT: fehlende hooks.json wird angelegt, sieben Ereignisse" '[ "$rc" -eq 0 ] && python3 "$TOOL" status --codex --file "$F" | grep -q "7 of 7"'
check "ChatGPT: Eintrag zeigt auf das Startskript, läuft im Hintergrund mit Zeitgrenze" '/usr/bin/jq -e ".hooks.Stop[0].hooks[0] | (.command | endswith(\"/.codex/hooks/agentendots.sh\")) and .async == true and .timeout == 5 and .type == \"command\"" "$F" >/dev/null'
check "ChatGPT: Sitzungsende und Abbruch ohne Hintergrund-Modus, mit einer Sekunde Zeitgrenze" '/usr/bin/jq -e "[.hooks.SessionEnd[0].hooks[0], .hooks.Interrupt[0].hooks[0]] | all(.timeout == 1 and (has(\"async\") | not))" "$F" >/dev/null'
/usr/bin/jq '.hooks.SessionEnd[0].hooks[0].timeout = 5 | .hooks.SessionEnd[0].hooks[0].async = true' "$F" >"$F.alt" && mv "$F.alt" "$F"
python3 "$TOOL" add --codex --file "$F" >/dev/null
check "ChatGPT: ein veralteter eigener Eintrag wird ersetzt, nicht verdoppelt" '/usr/bin/jq -e "(.hooks.SessionEnd | length) == 1 and .hooks.SessionEnd[0].hooks[0].timeout == 1" "$F" >/dev/null'
check "ChatGPT: keine Ereignisse, die es dort nicht gibt" '[ "$(/usr/bin/jq -r ".hooks | keys | join(\",\")" "$F")" = "Interrupt,PermissionRequest,PostToolUse,PreToolUse,SessionEnd,Stop,UserPromptSubmit" ]'
F="$WORK/codex2.json"
printf '{"description":"meins","hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/local/bin/fremd"}]}]}}' >"$F"; cp "$F" "$WORK/codex2.orig"
python3 "$TOOL" add --codex --file "$F" >/dev/null
check "ChatGPT: fremde Hooks und Beschreibung bleiben" '/usr/bin/jq -e ".description == \"meins\" and .hooks.Stop[0].hooks[0].command == \"/usr/local/bin/fremd\" and (.hooks.Stop | length) == 2" "$F" >/dev/null'
python3 "$TOOL" remove --codex --file "$F" >/dev/null
check "ChatGPT: Entfernen stellt den Ausgangsinhalt wieder her" '[ "$(canon "$F")" = "$(canon "$WORK/codex2.orig")" ]'
F="$WORK/a.once"
python3 "$TOOL" remove --codex --file "$F" >/dev/null
check "ChatGPT: Entfernen lässt die Claude-Einträge unberührt" 'python3 "$TOOL" status --file "$F" | grep -q "15 of 15"'

# Weitere Claude-Ordner im Benutzerordner (--others), an einem künstlichen Benutzerordner.
H="$WORK/heim"
mkdir -p "$H/.claude" "$H/.claude_eins" "$H/.claude-zwei" "$H/.claude_leer" "$H/.claude_kaputt" "$H/.claude_verweis"
for o in .claude_eins .claude-zwei .claude_kaputt .claude_verweis; do echo '{}' >"$H/$o/.claude.json"; done
echo '{"model":"x"}' >"$H/.claude-zwei/settings.json"; echo '{kaputt' >"$H/.claude_kaputt/settings.json"; echo '{}' >"$H/.claude/settings.json"
ln -s "$H/.claude/settings.json" "$H/.claude_verweis/settings.json"; ln -s "$H/.claude_eins" "$H/.claude_link"
HOME="$H" python3 "$TOOL" add --others >/dev/null 2>&1; rc=$?
check "Weitere Ordner: Hooks stehen in jedem, auch ohne vorhandene Datei" 'python3 "$TOOL" status --file "$H/.claude_eins/settings.json" | grep -q "15 of 15" && python3 "$TOOL" status --file "$H/.claude-zwei/settings.json" | grep -q "15 of 15" && /usr/bin/jq -e ".model == \"x\"" "$H/.claude-zwei/settings.json" >/dev/null'
check "Weitere Ordner: ungenutzte, kaputte und verwiesene Dateien bleiben unberührt" '[ "$rc" -ne 0 ] && [ ! -e "$H/.claude_leer/settings.json" ] && [ "$(cat "$H/.claude_kaputt/settings.json")" = "{kaputt" ] && [ -L "$H/.claude_verweis/settings.json" ] && [ "$(cat "$H/.claude/settings.json")" = "{}" ]'
HOME="$H" python3 "$TOOL" remove --others >/dev/null 2>&1
check "Weitere Ordner: Entfernen nimmt nur die eigenen Einträge" '[ "$(/usr/bin/jq -c . "$H/.claude-zwei/settings.json")" = "{\"model\":\"x\"}" ] && [ "$(/usr/bin/jq -c . "$H/.claude_eins/settings.json")" = "{}" ]'

echo
echo "Einstellungs-Tests: $pass bestanden, $fail fehlgeschlagen"
[ "$fail" -eq 0 ]
