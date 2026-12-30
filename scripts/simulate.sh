#!/bin/bash
# Schickt simulierte Ereignisse durch das echte Hook-Skript in den Testordner.
#   scripts/simulate.sh demo [id1 id2 …]   fünf Sitzungen wie im Entwurf (3 arbeiten, 1 wartet, 1 fertig)
#   scripts/simulate.sh dauer <Sekunden>   Dauerlast für den Langzeittest
#   scripts/simulate.sh t3                 drei Unterhaltungen aus T3 Code (eine arbeitet, eine wartet auf eine Freigabe,
#                                          eine läuft dort über die ChatGPT-App)
#   scripts/simulate.sh cowork             drei Sitzungen aus Chat und Cowork (eine arbeitet, eine wartet, eine fertig)
#   scripts/simulate.sh cowork-code [Zustand]  danach: Die Claude-App wechselt in den Modus "Code". Der Leser beendet die
#                                          drei Sitzungen und meldet die Sammelzeile (Standard: wartet; sonst "arbeitet")
#   scripts/simulate.sh cowork-zurueck     danach: zurück in Chat und Cowork, nur noch eine Sitzung arbeitet
#   scripts/simulate.sh ruhig [Minuten]    eine fertige Sitzung, die seit so vielen Minuten ruhig ist (Standard: 20)
#   scripts/simulate.sh namen              Sitzungsdateien und Protokoll zu den Demo-Sitzungen 1 und 2, zum Umbenennen
#                                          (die App liest sie nur mit "--testsitzungen"; Sitzung 2 hat kein Protokoll)
#   scripts/simulate.sh titel [en|de]      Sitzungsdateien mit Titeln zu allen fünf Demo-Sitzungen, für Bilder der Liste
#   scripts/simulate.sh leeren             Testdatei löschen
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${AGENTENDOTS_TESTDIR:-$HOME/Library/Application Support/AgentenDots-Test}"
mkdir -p "$DIR"; chmod 700 "$DIR"

send() { # send <host> <Ereignis> [Werkzeug] [Zusatz-JSON]
    printf '{"session_id":"sim-%s","hook_event_name":"%s","tool_name":"%s"%s}' "${1#local_}" "$2" "${3:-}" "${4:-}" |
        CLAUDE_CODE_ENTRYPOINT=claude-desktop CLAUDE_CODE_HOST_SESSION_ID="$1" AGENTENDOTS_DIR="$DIR" "$ROOT/hook/hook.sh"
}

case "${1:-demo}" in
    demo)
        shift || true
        ids=("$@")
        while [ "${#ids[@]}" -lt 5 ]; do ids+=("local_demo-$(( ${#ids[@]} + 1 ))"); done
        send "${ids[0]}" UserPromptSubmit;  send "${ids[0]}" PreToolUse Bash
        send "${ids[0]}" SubagentStart "" ',"agent_id":"sub-a","agent_type":"general-purpose"'
        send "${ids[0]}" SubagentStart "" ',"agent_id":"sub-b","agent_type":"Explore"'
        send "${ids[1]}" UserPromptSubmit;  send "${ids[1]}" PostToolUse Read
        send "${ids[2]}" UserPromptSubmit;  send "${ids[2]}" PreToolUse Bash; send "${ids[2]}" PermissionRequest Bash
        send "${ids[3]}" UserPromptSubmit;  send "${ids[3]}" PreToolUse Edit
        send "${ids[4]}" UserPromptSubmit;  send "${ids[4]}" PostToolUse Bash; send "${ids[4]}" Stop
        echo "5 simulierte Sitzungen geschrieben nach $DIR"
        ;;
    dauer)
        end=$(( $(date +%s) + ${2:-60} ))
        n=0
        while [ "$(date +%s)" -lt "$end" ]; do
            h="local_dauer-$(( RANDOM % 12 ))"
            case $(( RANDOM % 9 )) in
                0) send "$h" UserPromptSubmit ;;
                1|2|3) send "$h" PreToolUse Bash ;;
                4|5) send "$h" PostToolUse Bash ;;
                6) send "$h" PermissionRequest Bash ;;
                7) send "$h" Stop ;;
                8) send "$h" SessionEnd "" ',"reason":"other"' ;;
            esac
            n=$(( n + 1 ))
        done
        echo "$n Ereignisse geschrieben"
        ;;
    t3)
        # T3 Code startet Claude mit eigener Kennung und ohne Kennung der Claude-Desktop-App.
        t3send() { # t3send <Sitzung> <Ordner> <Ereignis> [Werkzeug]
            printf '{"session_id":"%s","hook_event_name":"%s","tool_name":"%s","cwd":"%s"}' "$1" "$3" "${4:-}" "$2" |
                CLAUDE_CODE_ENTRYPOINT=t3-code CLAUDE_CODE_HOST_SESSION_ID= AGENTENDOTS_DIR="$DIR" "$ROOT/hook/hook.sh"
        }
        t3send sim-t3-eins /Users/test/Projekte/Angebot UserPromptSubmit
        t3send sim-t3-eins /Users/test/Projekte/Angebot PreToolUse Read
        t3send sim-t3-zwei /Users/test/Projekte/Website UserPromptSubmit
        t3send sim-t3-zwei /Users/test/Projekte/Website PreToolUse Bash
        t3send sim-t3-zwei /Users/test/Projekte/Website PermissionRequest Bash
        # Eine dritte Unterhaltung läuft in T3 Code über die ChatGPT-App (Codex). Dass T3 Code sie gestartet hat und
        # mit welchem Modell sie läuft, steht in ihrem Protokoll.
        CX="$DIR/codex-sitzungen/2026/12/21"; mkdir -p "$CX"
        printf '{"type":"session_meta","payload":{"session_id":"sim-t3-codex","originator":"T3 Code"}}\n{"type":"turn_context","payload":{"model":"gpt-6.3-astra","effort":"high"}}\n' \
            >"$CX/rollout-2026-12-21T10-00-00-sim-t3-codex.jsonl"
        for e in UserPromptSubmit PostToolUse; do
            printf '{"session_id":"sim-t3-codex","transcript_path":null,"hook_event_name":"%s","tool_name":"shell","cwd":"/Users/test/Projekte/Gutachten"}' "$e" |
                env -u CLAUDE_CODE_ENTRYPOINT AGENTENDOTS_DIR="$DIR" AGENTENDOTS_CODEX="$DIR/codex-sitzungen" "$ROOT/hook/hook.sh" codex
        done
        echo "3 simulierte Unterhaltungen aus T3 Code geschrieben nach $DIR"
        ;;
    cowork|cowork-code|cowork-zurueck)
        # Der Leser schreibt seine Zeilen selbst (nicht über den Hook). Alle Zeilen eines Lesevorgangs tragen
        # dieselbe Uhrzeit, so wie beim echten Leser.
        NOW="$(date +%s).5"
        cw() { # cw <Kennung> <Titel> <Ereignis>
            printf '{"a":"","at":"","b":0,"ct":"%s","d":"","e":"%s","h":"","n":"","o":"claude-cowork","q":false,"r":"other","s":"cowork-%s","t":"","ts":%s,"v":1}\n' \
                "$2" "$3" "$1" "$NOW" >>"$DIR/events.log"
        }
        mkdir -p "$DIR"
        case "$1" in
            cowork)
                # Drei Sitzungen aus Chat und Cowork.
                cw 1111111111111111 "Texte prüfen" UserPromptSubmit
                cw 2222222222222222 "Reise buchen" PermissionRequest
                cw 3333333333333333 "Feier planen" UserPromptSubmit
                cw 3333333333333333 "Feier planen" Stop
                echo "3 simulierte Sitzungen aus Chat und Cowork geschrieben nach $DIR"
                ;;
            cowork-code)
                # Wechsel in den Modus "Code": alle Einzelzeilen enden, im selben Lesevorgang folgt die Sammelzeile.
                for id in 1111111111111111 2222222222222222 3333333333333333; do cw "$id" "" SessionEnd; done
                [ "${2:-wartet}" = "arbeitet" ] && cw modus-0bfa6794191afed7 "Chat und Cowork" UserPromptSubmit \
                    || cw modus-0bfa6794191afed7 "Chat und Cowork" PermissionRequest
                echo "Wechsel in den Modus Code geschrieben nach $DIR"
                ;;
            cowork-zurueck)
                # Zurück in Chat und Cowork: Die Sammelzeile endet, der frische Stand folgt.
                cw modus-0bfa6794191afed7 "" SessionEnd
                cw 1111111111111111 "Texte prüfen" UserPromptSubmit
                echo "Wechsel zurück in Chat und Cowork geschrieben nach $DIR"
                ;;
        esac
        ;;
    ruhig)
        # Das Hook-Skript schreibt immer die aktuelle Uhrzeit. Für eine alte Sitzung werden die zwei Zeilen
        # deshalb direkt geschrieben, in genau der Form des Hook-Skripts.
        t=$(( $(date +%s) - ${2:-20} * 60 ))
        for e in UserPromptSubmit Stop; do
            /usr/bin/jq -cn --argjson ts "$t" --arg e "$e" \
                '{v:1,ts:$ts,e:$e,s:"sim-ruhig",h:"local_demo-ruhig",t:"",n:"",a:"",at:"",r:"",q:false,b:0,o:"claude-desktop",d:""}' >>"$DIR/events.log"
            t=$(( t + 5 ))
        done
        echo "1 ruhige Sitzung geschrieben nach $DIR"
        ;;
    namen)
        S="$DIR/sitzungen/konto/raum"; P="$DIR/projekte/-Users-test-Angebot"
        rm -rf "$DIR/sitzungen" "$DIR/projekte"; mkdir -p "$S" "$P"
        ID="0f6a2c1e-1111-4222-8333-444455556666"
        printf '{"sessionId":"local_demo-1","cliSessionId":"%s","title":"Angebot"}' "$ID" >"$S/local_demo-1.json"
        printf '{"sessionId":"local_demo-2","cliSessionId":"%s","title":"Website"}' "0f6a2c1e-2222-4222-8333-444455556666" >"$S/local_demo-2.json"
        printf '{"type":"user"}\n' >"$P/$ID.jsonl"
        echo "2 Sitzungsdateien und 1 Protokoll geschrieben nach $DIR"
        ;;
    titel)
        S="$DIR/sitzungen/konto/raum"; rm -rf "$DIR/sitzungen"; mkdir -p "$S"
        if [ "${2:-en}" = de ]; then titel=("Angebot schreiben" "Website überarbeiten" "Rechnungen sortieren" "Fehler im Login suchen" "Vertrag prüfen")
        else titel=("Write the proposal" "Redesign the website" "Sort the invoices" "Find the login bug" "Check the contract"); fi
        for i in 1 2 3 4 5; do
            printf '{"sessionId":"local_demo-%s","cliSessionId":"0f6a2c1e-%s%s%s%s-4222-8333-444455556666","title":"%s"}' "$i" "$i" "$i" "$i" "$i" "${titel[$((i-1))]}" >"$S/local_demo-$i.json"
        done
        echo "5 Sitzungsdateien geschrieben nach $DIR"
        ;;
    leeren)
        rm -f "$DIR/events.log" "$DIR/events.log.1"
        rm -rf "$DIR/codex-sitzungen" "$DIR/sitzungen" "$DIR/projekte"
        echo "Testdatei gelöscht"
        ;;
    *) echo "Aufruf: $0 demo|dauer <Sekunden>|t3|cowork|ruhig [Minuten]|namen|titel [en|de]|leeren" >&2; exit 2 ;;
esac
