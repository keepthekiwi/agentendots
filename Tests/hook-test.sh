#!/bin/bash
# Prüft das Hook-Skript: Es darf nie etwas ausgeben, nie scheitern, nichts Fremdes schreiben
# und muss auch mit kaputten, riesigen und feindlichen Eingaben zurechtkommen.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../hook/hook.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/agentendots-hooktest.XXXXXX")"
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '  ok    %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FEHLER %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

newdir() { D="$WORK/$1"; mkdir -p "$D"; chmod 700 "$D"; LOG="$D/events.log"; }
# run <stdin-Datei>: führt den Hook wie die Claude-Desktop-App aus und merkt sich Ausgabe und Rückgabewert.
run() {
    OUT=$(CLAUDE_CODE_ENTRYPOINT=claude-desktop CLAUDE_CODE_HOST_SESSION_ID="${HOST-local_abc-123}" AGENTENDOTS_DIR="$D" "$HOOK" <"$1" 2>&1)
    RC=$?
}
lines() { [ -f "$LOG" ] && wc -l <"$LOG" | tr -d ' ' || echo 0; }

cat >"$WORK/normal.json" <<'EOF'
{"session_id":"0f6a2c1e-4444-4222-8333-444455556666","transcript_path":"/x/y.jsonl","cwd":"/tmp","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"echo GEHEIMES-PASSWORT-123"},"tool_use_id":"t1"}
EOF

echo "Hook-Skript"

newdir a; run "$WORK/normal.json"
check "normales Ereignis: Rückgabewert 0" '[ "$RC" -eq 0 ]'
check "normales Ereignis: keine Ausgabe" '[ -z "$OUT" ]'
check "normales Ereignis: genau eine Zeile" '[ "$(lines)" = "1" ]'
check "Zeile ist gültiges JSON mit den erwarteten Feldern" '/usr/bin/jq -e ".v == 1 and .e == \"PreToolUse\" and .t == \"Bash\" and .s == \"0f6a2c1e-4444-4222-8333-444455556666\" and .h == \"local_abc-123\" and .q == false and .b == 0 and (.ts > 1700000000)" "$LOG" >/dev/null'
check "keine Werkzeug-Eingaben in der Datei" '! grep -q "GEHEIMES" "$LOG"'

cat >"$WORK/subagent.json" <<'EOF2'
{"session_id":"0f6a2c1e-4444-4222-8333-444455556666","hook_event_name":"SubagentStart","agent_id":"agent-7","agent_type":"Explore","prompt":"GEHEIMER-AUFTRAG"}
EOF2
newdir sub; run "$WORK/subagent.json"
check "Subagent: Start wird mit Kennung und Art notiert, ohne den Auftrag" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && /usr/bin/jq -e ".e == \"SubagentStart\" and .a == \"agent-7\" and .at == \"Explore\"" "$LOG" >/dev/null && ! grep -q GEHEIMER "$LOG"'

# Subagent mit Begleitdatei und eigenem Protokoll: Beschreibung, Modell, Reasoning-Stufe und Füllstand kommen mit.
P="$WORK/proto"; mkdir -p "$P/proj/sid1/subagents"; : >"$P/proj/sid1.jsonl"
printf '%s' '{"agentType":"Explore","description":"Fakten sammeln","toolUseId":"GEHEIM-ID"}' >"$P/proj/sid1/subagents/agent-ag1.meta.json"
printf '%s\n' '{"type":"assistant","effort":"medium","message":{"content":"GEHEIMER-INHALT","model":"claude-opus-5-5","usage":{"input_tokens":1000,"cache_read_input_tokens":200000,"cache_creation_input_tokens":500}}}' >"$P/proj/sid1/subagents/agent-ag1.jsonl"
printf '{"session_id":"sid1","transcript_path":"%s","hook_event_name":"PostToolUse","tool_name":"Bash","agent_id":"ag1"}' "$P/proj/sid1.jsonl" >"$WORK/sub2.json"
newdir sub2; AGENTENDOTS_PROTOKOLLE="$P" run "$WORK/sub2.json"
check "Subagent: Beschreibung, Art, Modell, Reasoning und Füllstand stehen in der Zeile" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(lines)" = "1" ] && /usr/bin/jq -e ".ad == \"Fakten sammeln\" and .at == \"Explore\" and .am == \"claude-opus-5-5\" and .ae == \"medium\" and .c == 201500 and .a == \"ag1\" and .e == \"PostToolUse\"" "$LOG" >/dev/null'
printf 'kaputt{' >"$P/proj/sid1/subagents/agent-ag2.meta.json"; cp "$P/proj/sid1/subagents/agent-ag1.jsonl" "$P/proj/sid1/subagents/agent-ag2.jsonl"
sed 's/"ag1"/"ag2"/' "$WORK/sub2.json" >"$WORK/sub2b.json"; newdir sub2b; AGENTENDOTS_PROTOKOLLE="$P" run "$WORK/sub2b.json"
check "Subagent: kaputte Begleitdatei, die übrigen Angaben kommen trotzdem" '[ "$(lines)" = "1" ] && /usr/bin/jq -e ".c == 201500 and .am == \"claude-opus-5-5\" and (has(\"ad\") | not)" "$LOG" >/dev/null'
D="$WORK/sub2"; LOG="$D/events.log"
check "Subagent: keine Inhalte aus Protokoll oder Begleitdatei" '! grep -q GEHEIM "$LOG"'
printf '{"session_id":"sid1","transcript_path":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","agent_id":"ag1"}' "$P/proj/sid1.jsonl" >"$WORK/sub3.json"
newdir sub3; AGENTENDOTS_PROTOKOLLE="$P" run "$WORK/sub3.json"
check "Subagent: vor einem Werkzeug nur Beschreibung und Art, kein Blick ins Protokoll" '/usr/bin/jq -e ".ad == \"Fakten sammeln\" and (has(\"am\") | not) and (has(\"c\") | not)" "$LOG" >/dev/null'
printf '{"session_id":"sid1","transcript_path":"%s","hook_event_name":"PostToolUse","tool_name":"Bash","agent_id":"../../sid1"}' "$P/proj/sid1.jsonl" >"$WORK/sub4.json"
newdir sub4; AGENTENDOTS_PROTOKOLLE="$P" run "$WORK/sub4.json"
check "Subagent: feindliche Kennung führt nicht aus dem Ordner heraus" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(lines)" = "1" ] && /usr/bin/jq -e "(has(\"ad\") | not) and (has(\"c\") | not)" "$LOG" >/dev/null'
ln -s "$P/proj/sid1/subagents/agent-ag1.jsonl" "$P/proj/sid1/subagents/agent-link.jsonl"
printf '{"session_id":"sid1","transcript_path":"%s","hook_event_name":"PostToolUse","tool_name":"Bash","agent_id":"link"}' "$P/proj/sid1.jsonl" >"$WORK/sub5.json"
newdir sub5; AGENTENDOTS_PROTOKOLLE="$P" run "$WORK/sub5.json"
check "Subagent: Verweise werden nicht gelesen" '[ "$(lines)" = "1" ] && /usr/bin/jq -e "(has(\"am\") | not) and (has(\"c\") | not)" "$LOG" >/dev/null'
newdir a
LOG="$WORK/a/events.log"
check "Datei nur für den Besitzer lesbar" '[ "$(stat -f %Lp "$LOG")" = "600" ]'

newdir b
OUT=$(CLAUDE_CODE_ENTRYPOINT=cli TERM_PROGRAM=Apple_Terminal AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/normal.json" 2>&1); RC=$?
check "andere Programme (nicht Claude Desktop) werden ignoriert" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(lines)" = "0" ]'

newdir vsterm
OUT=$(CLAUDE_CODE_ENTRYPOINT=cli TERM_PROGRAM=vscode CLAUDE_CODE_HOST_SESSION_ID=local_fremd AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/normal.json" 2>&1); RC=$?
check "Claude im Terminal von VS Code: zählt als VS-Code-Sitzung, mit Projektordner" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(lines)" = "1" ] && /usr/bin/jq -e ".o == \"claude-vscode\" and .d == \"/tmp\" and .h == \"\"" "$LOG" >/dev/null'

newdir vs
OUT=$(CLAUDE_CODE_ENTRYPOINT=claude-vscode CLAUDE_CODE_HOST_SESSION_ID= AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/normal.json" 2>&1); RC=$?
OUT=$(CLAUDE_CODE_ENTRYPOINT=t3-code CLAUDE_CODE_HOST_SESSION_ID=local_fremd-1 AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/normal.json" 2>&1); RC=$?
check "T3 Code: Sitzung wird aufgenommen, mit Herkunft und Projektordner, ohne Kennung der Claude-App" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && tail -1 "$LOG" | /usr/bin/jq -e ".o == \"t3-code\" and .d == \"/tmp\" and .h == \"\" and .e == \"PreToolUse\"" >/dev/null && ! grep -q "GEHEIMES" "$LOG"'
OUT=$(CLAUDE_CODE_ENTRYPOINT=claude-vscode CLAUDE_CODE_HOST_SESSION_ID= AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/normal.json" 2>&1); RC=$?
check "VS Code: Sitzung wird aufgenommen, mit Herkunft und Projektordner" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && /usr/bin/jq -e ".o == \"claude-vscode\" and .d == \"/tmp\" and .h == \"\" and .e == \"PreToolUse\"" "$LOG" >/dev/null'
check "Claude Desktop: Herkunft wird vermerkt, der Ordner nicht gespeichert" '/usr/bin/jq -e ".o == \"claude-desktop\" and .d == \"\"" "$WORK/a/events.log" >/dev/null'

newdir cx
printf '{"session_id":"019b2f3e-aaaa-7bbb-8ccc-123456789abc","turn_id":"t1","transcript_path":null,"cwd":"/Users/x/Mein Projekt","hook_event_name":"PermissionRequest","model":"gpt","tool_name":"shell","tool_input":{"command":"GEHEIMES-KOMMANDO"}}' >"$WORK/codex.json"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_HOST_SESSION_ID=local_falsch AGENTENDOTS_DIR="$D" "$HOOK" codex <"$WORK/codex.json" 2>&1); RC=$?
check "ChatGPT: Ereignis wird aufgenommen, ohne Ausgabe" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(lines)" = "1" ]'
check "ChatGPT: Herkunft, Ordner und Kennung stimmen, keine Claude-ID, keine Inhalte" '/usr/bin/jq -e ".o == \"codex\" and .h == \"\" and .d == \"/Users/x/Mein Projekt\" and .e == \"PermissionRequest\" and .t == \"shell\" and .s == \"019b2f3e-aaaa-7bbb-8ccc-123456789abc\" and (has(\"c\") | not)" "$LOG" >/dev/null && ! grep -q GEHEIM "$LOG"'
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT AGENTENDOTS_DIR="$D" "$HOOK" irgendwas <"$WORK/codex.json" 2>&1); RC=$?
check "Unbekanntes Argument: wird wie ein fremdes Programm ignoriert" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(lines)" = "1" ]'

# ChatGPT: Modell und Stufe aus dem Protokoll der Sitzung. Von T3 Code gestartete Sitzungen zählen als T3 Code.
CX="$WORK/codex-sessions/2026/12/21"; mkdir -p "$CX"
SID="019b2f3e-aaaa-7bbb-8ccc-123456789abc"
cxfile() { # cxfile <Starter> <Modell> <Stufe>
    printf '{"type":"session_meta","payload":{"session_id":"%s","originator":"%s","base_instructions":"GEHEIME-ANWEISUNG"}}\n{"type":"turn_context","payload":{"model":"alt","effort":"low"}}\n{"type":"response_item","payload":{"text":"GEHEIMER-TEXT"}}\n{"type":"turn_context","payload":{"model":"%s","effort":"%s","cwd":"/x"}}\n' \
        "$SID" "$1" "$2" "$3" >"$CX/rollout-2026-12-21T16-24-19-$SID.jsonl"
}
cxrun() { # cxrun <Ereignis>
    printf '{"session_id":"%s","transcript_path":null,"cwd":"/Users/x/Projektordner","hook_event_name":"%s","model":"gpt","tool_name":"shell"}' "$SID" "$1" >"$WORK/cx.json"
    OUT=$(env -u CLAUDE_CODE_ENTRYPOINT AGENTENDOTS_DIR="$D" AGENTENDOTS_CODEX="$WORK/codex-sessions" "$HOOK" codex <"$WORK/cx.json" 2>&1); RC=$?
}
newdir cx2; cxfile "Codex Desktop" "gpt-6.3-astra" "high"; cxrun PostToolUse
check "ChatGPT: Modell und Stufe des letzten Schritts kommen aus dem Protokoll" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && /usr/bin/jq -e ".o == \"codex\" and .m == \"gpt-6.3-astra\" and .ef == \"high\" and .d == \"/Users/x/Projektordner\"" "$LOG" >/dev/null'
check "ChatGPT: aus dem Protokoll gelangt sonst nichts in die Datei" '! grep -q GEHEIM "$LOG"'
newdir cx3; cxfile "T3 Code" "gpt-6.3-astra" "high"; cxrun PostToolUse; cxrun PreToolUse
check "ChatGPT aus T3 Code: zählt als Sitzung aus T3 Code, mit Modell und Stufe" '[ "$(lines)" = "2" ] && /usr/bin/jq -es ".[0].o == \"t3-code\" and .[0].m == \"gpt-6.3-astra\" and .[0].ef == \"high\" and .[1].o == \"t3-code\" and (.[1] | has(\"m\") | not) and .[0].s == \"$SID\"" "$LOG" >/dev/null'
newdir cx4; cxfile "Codex Desktop" 'x\"; rm -rf ~' 'high$(id)'; cxrun Stop
check "ChatGPT: feindliche Angaben im Protokoll werden verworfen, die Zeile bleibt gültig" '[ "$RC" -eq 0 ] && [ "$(lines)" = "1" ] && /usr/bin/jq -e ".o == \"codex\" and (has(\"m\") | not) and (has(\"ef\") | not)" "$LOG" >/dev/null'
newdir cx5; rm -f "$CX"/*.jsonl; ln -s /etc/hosts "$CX/rollout-2026-12-21T16-24-19-$SID.jsonl"; cxrun Stop
check "ChatGPT: ein Verweis statt eines Protokolls wird nicht gelesen" '[ "$RC" -eq 0 ] && [ "$(lines)" = "1" ] && /usr/bin/jq -e ".o == \"codex\" and (has(\"m\") | not)" "$LOG" >/dev/null'
rm -f "$CX"/*.jsonl

# Modelle anderer Anbieter tragen einen Schrägstrich im Namen.
PX="$WORK/proto-x/projekt"; mkdir -p "$PX"
printf '{"type":"assistant","effort":"high","message":{"model":"deepseek/deepseek-v4.1-flash-1214","usage":{"input_tokens":7}}}\n' >"$PX/x.jsonl"
printf '{"session_id":"t3-sitzung","hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"/Users/x/Projektordner","transcript_path":"%s"}' "$PX/x.jsonl" >"$WORK/px.json"
newdir px
OUT=$(CLAUDE_CODE_ENTRYPOINT=t3-code AGENTENDOTS_DIR="$D" AGENTENDOTS_PROTOKOLLE="$WORK/proto-x" "$HOOK" <"$WORK/px.json" 2>&1); RC=$?
check "T3 Code: Modellname eines anderen Anbieters wird übernommen" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && /usr/bin/jq -e ".o == \"t3-code\" and .m == \"deepseek/deepseek-v4.1-flash-1214\" and .ef == \"high\" and .c == 7" "$LOG" >/dev/null'

# T3 Code startet Claude für andere Anbieter mit einem eigenen Ordner (CLAUDE_CONFIG_DIR). Auch dessen Protokolle zählen,
# aber nur direkt im Benutzerordner und nur mit passendem Namen.
H="$WORK/heim"
for o in .claude_anbieter woanders .claude_anbieter/tief; do
    mkdir -p "$H/$o/projects/projekt"; cp "$PX/x.jsonl" "$H/$o/projects/projekt/x.jsonl"
done
eigen() { # eigen <Name des Tests> <Ordner>
    newdir "$1"
    printf '{"session_id":"t3-eigen","hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"/tmp","transcript_path":"%s"}' "$H/$2/projects/projekt/x.jsonl" >"$WORK/eigen.json"
    OUT=$(HOME="$H" CLAUDE_CONFIG_DIR="$H/$2" CLAUDE_CODE_ENTRYPOINT=t3-code AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/eigen.json" 2>&1); RC=$?
}
eigen eigen1 .claude_anbieter
check "Eigener Claude-Ordner: Modell, Stufe und Füllstand kommen aus dessen Protokoll" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && /usr/bin/jq -e ".o == \"t3-code\" and .m == \"deepseek/deepseek-v4.1-flash-1214\" and .c == 7" "$LOG" >/dev/null'
eigen eigen2 woanders
check "Ordner mit anderem Namen: gemeldet wird, das Protokoll bleibt ungelesen" '[ "$RC" -eq 0 ] && /usr/bin/jq -e ".o == \"t3-code\" and (has(\"m\") | not)" "$LOG" >/dev/null'
eigen eigen3 .claude_anbieter/tief
check "Ordner weiter unten: das Protokoll bleibt ungelesen" '[ "$RC" -eq 0 ] && /usr/bin/jq -e "has(\"m\") | not" "$LOG" >/dev/null'

D="$WORK/gibtesnicht"; LOG="$D/events.log"; run "$WORK/normal.json"
check "fehlender Ordner: kein Fehler, nichts angelegt" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ ! -e "$D" ]'

newdir c; chmod 500 "$D"; run "$WORK/normal.json"
check "schreibgeschützter Ordner: kein Fehler, keine Ausgabe" '[ "$RC" -eq 0 ] && [ -z "$OUT" ]'
chmod 700 "$D"

newdir d
for input in '' 'kein json' '[1,2,3]' '42' '{"hook_event_name":' '{"hook_event_name":{"x":1},"session_id":[1]}'; do
    printf '%s' "$input" >"$WORK/in.txt"; run "$WORK/in.txt"
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] || bad "kaputte Eingabe »$input«: Rückgabewert/Ausgabe"
done
check "kaputte Eingaben: kein Fehler, höchstens harmlose Zeilen" '[ "$(lines)" -le 1 ]'
[ -f "$LOG" ] && check "auch die harmlose Zeile ist gültiges JSON" '/usr/bin/jq -e "." "$LOG" >/dev/null'

newdir e
cat >"$WORK/boese.json" <<EOF
{"session_id":"\$(touch $WORK/GEKAPERT)","hook_event_name":"Stop\`touch $WORK/GEKAPERT\`","tool_name":"a\"; touch $WORK/GEKAPERT; \"","reason":"zeile1\nzeile2","notification_type":"'; rm -rf /tmp/x; '"}
EOF
HOST='local_x"; touch '"$WORK"'/GEKAPERT; "' run "$WORK/boese.json"
check "feindliche Zeichen: kein Fehler, keine Ausgabe" '[ "$RC" -eq 0 ] && [ -z "$OUT" ]'
check "feindliche Zeichen: nichts wurde ausgeführt" '[ ! -e "$WORK/GEKAPERT" ]'
check "feindliche Zeichen: genau eine Zeile, gültiges JSON" '[ "$(lines)" = "1" ] && /usr/bin/jq -e "." "$LOG" >/dev/null'

newdir f
python3 - "$WORK/gross.json" <<'EOF'
import json, sys
json.dump({"session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "Write" + "x" * 5000,
           "tool_input": {"content": "A" * 1_500_000, "ask": "Soll ich weitermachen?"},
           "background_tasks": [{"type": "shell"}, {"type": "agent"}]}, open(sys.argv[1], "w"))
EOF
run "$WORK/gross.json"
check "1,5 MB Eingabe: eine kurze Zeile" '[ "$RC" -eq 0 ] && [ "$(lines)" = "1" ] && [ "$(wc -c <"$LOG")" -lt 700 ]'
check "Rückfrage und Hintergrundaufgaben werden erkannt, Werkzeugname gekürzt" '/usr/bin/jq -e ".q == true and .b == 2 and (.t | length) == 80" "$LOG" >/dev/null'

newdir g
for i in $(seq 1 50); do
    ( CLAUDE_CODE_ENTRYPOINT=claude-desktop CLAUDE_CODE_HOST_SESSION_ID="local_p$i" AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/normal.json" ) &
done
wait
check "50 gleichzeitige Aufrufe: 50 vollständige Zeilen" '[ "$(lines)" = "50" ] && [ "$(/usr/bin/jq -c "select(.v == 1)" "$LOG" 2>/dev/null | wc -l | tr -d " ")" = "50" ]'
check "50 gleichzeitige Aufrufe: jede Sitzung genau einmal" '[ "$(/usr/bin/jq -r .h "$LOG" | sort -u | wc -l | tr -d " ")" = "50" ]'

newdir h
head -c 600000 /dev/zero | tr '\0' 'x' >"$LOG"
run "$WORK/normal.json"
check "große Datei wird rotiert" '[ -f "$LOG.1" ] && [ "$(lines)" = "1" ] && [ "$(wc -c <"$LOG.1" | tr -d " ")" = "600000" ]'

newdir h2
head -c 600000 /dev/zero | tr '\0' 'x' >"$LOG"
for i in $(seq 1 30); do
    ( CLAUDE_CODE_ENTRYPOINT=claude-desktop CLAUDE_CODE_HOST_SESSION_ID="local_r$i" AGENTENDOTS_DIR="$D" "$HOOK" <"$WORK/normal.json" ) &
done
wait
check "30 gleichzeitige Aufrufe bei voller Datei: die Vorgeschichte bleibt, keine Zeile fehlt" '[ "$(head -c 600000 "$LOG.1" | tr -cd x | wc -c | tr -d " ")" = "600000" ] && [ "$(cat "$LOG.1" "$LOG" | grep -o "local_r[0-9]*" | sort -u | wc -l | tr -d " ")" = "30" ] && [ ! -e "$D/rotation.lock" ]'
newdir h3; mkdir "$D/rotation.lock"; touch -t 202001010000 "$D/rotation.lock"
head -c 600000 /dev/zero | tr '\0' 'x' >"$LOG"
run "$WORK/normal.json"; run "$WORK/normal.json"
check "liegengebliebene Sperre: Die nächste Meldung rotiert wieder" '[ -f "$LOG.1" ] && [ ! -e "$D/rotation.lock" ] && [ "$(lines)" = "1" ]'

newdir i
echo "unberührt" >"$WORK/ziel.txt"; ln -s "$WORK/ziel.txt" "$LOG"
run "$WORK/normal.json"
check "symbolischer Link statt Datei: nichts wird geschrieben" '[ "$RC" -eq 0 ] && [ "$(cat "$WORK/ziel.txt")" = "unberührt" ]'

mkdir -p "$WORK/echt"; ln -s "$WORK/echt" "$WORK/linkordner"
D="$WORK/linkordner"; LOG="$D/events.log"; run "$WORK/normal.json"
check "symbolischer Link statt Ordner: nichts wird geschrieben" '[ "$RC" -eq 0 ] && [ ! -e "$WORK/echt/events.log" ]'

newdir j
# Schnellste von vier Messreihen zu fünf Aufrufen: Fremde Last auf dem Mac kann den Wert nur erhöhen.
laufzeit() { # laufzeit <Befehl …>
    local best=99999 start ms
    for _ in 1 2 3 4; do
        start=$(python3 -c 'import time; print(time.time())')
        for _ in 1 2 3 4 5; do "$@"; done
        ms=$(python3 -c "import time; print(int((time.time() - $start) * 1000 / 5))")
        [ "$ms" -lt "$best" ] && best=$ms
    done
    echo "$best"
}
ms=$(laufzeit run "$WORK/normal.json")
check "Laufzeit je Aufruf unter 100 ms (gemessen: ${ms} ms)" '[ "$ms" -lt 100 ]'

# ---- Füllstand des Kontextfensters aus dem Protokoll der Sitzung
PROTO="$WORK/protokolle"; mkdir -p "$PROTO/projekt"
usage() { printf '{"type":"assistant","message":{"model":"x","content":"GEHEIMER-INHALT","usage":{"input_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"output_tokens":9}}}\n' "$1" "$2" "$3"; }
{ printf '{"type":"user","message":{"content":"GEHEIMER-INHALT usage"}}\n'; usage 10 1000 100; printf '{"type":"user","message":{"content":"zwischendrin"}}\n'; usage 2 747452 1234; printf '{"type":"call-started","name":"Bash"}\n'; } >"$PROTO/projekt/sitzung.jsonl"
ev_json() { printf '{"session_id":"s1","hook_event_name":"%s","tool_name":"Bash","transcript_path":"%s"%s}' "$1" "$2" "${3:-}" >"$WORK/c.json"; }
crun() { OUT=$(CLAUDE_CODE_ENTRYPOINT=claude-desktop CLAUDE_CODE_HOST_SESSION_ID=local_c AGENTENDOTS_DIR="$D" AGENTENDOTS_PROTOKOLLE="$PROTO" "$HOOK" <"$WORK/c.json" 2>&1); RC=$?; }
cval() { tail -1 "$LOG" | /usr/bin/jq -c '.c // "fehlt"'; }

newdir c1; ev_json Stop "$PROTO/projekt/sitzung.jsonl"; crun
check "Füllstand: jüngster Wert aus dem Protokoll wird als Zahl übernommen" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(cval)" = "748688" ]'
check "Füllstand: Zeile bleibt gültiges JSON, keine Inhalte aus dem Protokoll" '/usr/bin/jq -e ".v == 1 and .e == \"Stop\"" "$LOG" >/dev/null && ! grep -q "GEHEIM" "$LOG"'
# Modell und Reasoning-Stufe der Sitzung stehen im selben Stück des Protokolls.
mval() { tail -1 "$LOG" | /usr/bin/jq -c '[.m // "fehlt", .ef // "fehlt"]'; }
printf '%s\n' '{"type":"assistant","effort":"medium","message":{"model":"claude-opus-5-5","content":"GEHEIMER-INHALT","usage":{"input_tokens":5,"cache_read_input_tokens":1000,"cache_creation_input_tokens":0}}}' >"$PROTO/projekt/modell.jsonl"
ev_json Stop "$PROTO/projekt/modell.jsonl"; crun
check "Modell und Reasoning-Stufe der Sitzung kommen mit dem Füllstand" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(mval)" = "[\"claude-opus-5-5\",\"medium\"]" ] && [ "$(cval)" = "1005" ] && ! grep -q "GEHEIM" "$LOG"'
printf '{"type":"assistant","effort":"viel-zu-lange-stufe; touch %s/GEKAPERT2","message":{"model":"bö\\"se $(touch %s/GEKAPERT3)","usage":{"input_tokens":7}}}\n' "$WORK" "$WORK" >"$PROTO/projekt/modell-boese.jsonl"
ev_json Stop "$PROTO/projekt/modell-boese.jsonl"; crun
check "Modell und Reasoning-Stufe: unsinnige Werte fehlen einfach, der Füllstand bleibt, nichts wird ausgeführt" '[ "$RC" -eq 0 ] && [ "$(mval)" = "[\"fehlt\",\"fehlt\"]" ] && [ "$(cval)" = "7" ] && [ ! -e "$WORK/GEKAPERT2" ] && [ ! -e "$WORK/GEKAPERT3" ] && /usr/bin/jq -e . "$LOG" >/dev/null'
ev_json PreToolUse "$PROTO/projekt/sitzung.jsonl"; crun
check "Füllstand: beim Start eines Werkzeugs wird nicht gelesen" '[ "$(cval)" = "\"fehlt\"" ]'
ev_json PostToolUse "$PROTO/projekt/sitzung.jsonl" ',"agent_id":"sub1"'; crun
check "Füllstand: Unter-Agenten werden nicht gelesen" '[ "$(cval)" = "\"fehlt\"" ]'
ev_json PostToolUse "$PROTO/projekt/gibtesnicht.jsonl"; crun
check "Füllstand: fehlendes Protokoll stört nicht" '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(cval)" = "\"fehlt\"" ]'
cp "$PROTO/projekt/sitzung.jsonl" "$WORK/ausserhalb.jsonl"; ev_json Stop "$WORK/ausserhalb.jsonl"; crun
check "Füllstand: Dateien außerhalb des Protokollordners werden nicht gelesen" '[ "$(cval)" = "\"fehlt\"" ]'
ev_json Stop "$PROTO/projekt/../projekt/sitzung.jsonl"; crun
check "Füllstand: Pfade mit .. werden nicht gelesen" '[ "$(cval)" = "\"fehlt\"" ]'
ln -s "$WORK/ausserhalb.jsonl" "$PROTO/projekt/link.jsonl"; ev_json Stop "$PROTO/projekt/link.jsonl"; crun
check "Füllstand: symbolische Links werden nicht gelesen" '[ "$(cval)" = "\"fehlt\"" ]'
cp "$PROTO/projekt/sitzung.jsonl" "$PROTO/projekt/notizen.txt"; ev_json Stop "$PROTO/projekt/notizen.txt"; crun
check "Füllstand: nur Protokolldateien (.jsonl) werden gelesen" '[ "$(cval)" = "\"fehlt\"" ]'
ev_json Stop "/dev/zero"; start=$(date +%s); crun; dur=$(( $(date +%s) - start ))
check "Füllstand: Gerätedateien werden nicht gelesen, kein Hängen" '[ "$RC" -eq 0 ] && [ "$dur" -le 2 ] && [ "$(cval)" = "\"fehlt\"" ]'
{ usage 1 2 3; head -c 900000 /dev/zero | tr '\0' 'x'; printf '\n'; } >"$PROTO/projekt/gross.jsonl"; ev_json Stop "$PROTO/projekt/gross.jsonl"; crun
check "Füllstand: liegt der Wert zu weit hinten, fehlt er einfach" '[ "$RC" -eq 0 ] && [ "$(cval)" = "\"fehlt\"" ]'
{ usage 1 2 3; head -c 200000 /dev/zero | tr '\0' 'x'; printf '\n'; } >"$PROTO/projekt/mittel.jsonl"; ev_json Stop "$PROTO/projekt/mittel.jsonl"; crun
check "Füllstand: 200 KB vor dem Ende wird der Wert noch gefunden" '[ "$(cval)" = "6" ]'
{ usage 1 2 3; printf '{"type":"user","toolUseResult":{"usage":{"input_tokens":9}}}\n{"type":"attachment","text":"x","usage":1}\n'; } >"$PROTO/projekt/andere.jsonl"; ev_json Stop "$PROTO/projekt/andere.jsonl"; crun
check "Füllstand: Zeilen anderer Art mit dem Wort usage zählen nicht" '[ "$(cval)" = "6" ]'
printf '{"type":"assistant","message":{"content":"\"usage\"","x":{"usage":1}}}\n' >"$PROTO/projekt/ohne.jsonl"; ev_json Stop "$PROTO/projekt/ohne.jsonl"; crun
check "Füllstand: Antwort ohne Verbrauch ergibt keine Null" '[ "$(cval)" = "\"fehlt\"" ]'
printf '{"type":"assistant","message":{"usage":{"input_tokens":"viele; touch %s/GEKAPERT"}}}\n' "$WORK" >"$PROTO/projekt/boese.jsonl"; ev_json Stop "$PROTO/projekt/boese.jsonl"; crun
check "Füllstand: unsinnige Werte im Protokoll werden verworfen, nichts wird ausgeführt" '[ "$(cval)" = "\"fehlt\"" ] && [ ! -e "$WORK/GEKAPERT" ] && /usr/bin/jq -e . "$LOG" >/dev/null'
ev_json PostToolUse "$PROTO/projekt/sitzung.jsonl"; ms=$(laufzeit crun)
check "Füllstand: Laufzeit je Aufruf mit Protokoll unter 100 ms (gemessen: ${ms} ms)" '[ "$ms" -lt 100 ]'

newdir k
{ ( sleep 30 | CLAUDE_CODE_ENTRYPOINT=cli AGENTENDOTS_DIR="$D" "$HOOK" ) & } 2>/dev/null
slow=$!
sleep 0.5
check "fremdes Programm: Hook endet sofort, ohne auf Eingabe zu warten" '! pgrep -P "$slow" -f hook.sh >/dev/null'
{ pkill -P "$slow"; kill "$slow"; wait "$slow"; } 2>/dev/null

echo
echo "Hook-Tests: $pass bestanden, $fail fehlgeschlagen"
[ "$fail" -eq 0 ]
