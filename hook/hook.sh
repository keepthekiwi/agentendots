#!/bin/sh
# AgentenDots-Hook: schreibt je Claude-Code-Ereignis eine kurze Zeile in die Ereignisdatei.
#
# Übernommen werden nur Ereignisname, Sitzungs-IDs, Werkzeugname, zwei Zähler, der Füllstand
# des Kontextfensters als Zahl, Modell und Reasoning-Stufe und woher die Sitzung kommt (bei VS Code und T3 Code zusätzlich der Projektordner,
# damit ein Klick das richtige VS-Code-Fenster öffnen kann; bei ChatGPT der Ordner als Titel).
# Bei Sitzungen der ChatGPT-App (Codex) kommen Modell und Stufe aus deren Protokoll unter ~/.codex/sessions, ebenso,
# ob T3 Code die Sitzung gestartet hat (dann zählt sie als Sitzung aus T3 Code).
# Prompts, Antworten und Werkzeug-Eingaben werden nicht gespeichert.
# Das Skript gibt nie etwas aus, öffnet keine Verbindung und endet immer mit Erfolg,
# damit es keinen Agenten aufhalten oder beeinflussen kann.
{
    # Herkunft: Wird das Skript von der ChatGPT-App (Codex) aufgerufen, steht "codex" als Argument dabei.
    # Sonst gelten nur Sitzungen aus der Claude-Desktop-App, aus Claude in VS Code und aus T3 Code.
    if [ "${1:-}" = "codex" ]; then
        origin="codex"
        host=""
    else
        origin="${CLAUDE_CODE_ENTRYPOINT:-}"
        host="${CLAUDE_CODE_HOST_SESSION_ID:-}"
        case "$origin" in
            claude-desktop|claude-vscode) ;;
            # Claude in T3 Code. Die Kennung der Claude-Desktop-App gilt dort nicht.
            t3-code) host="" ;;
            cli)
                # Claude im eingebauten Terminal von VS Code zählt als VS-Code-Sitzung.
                # Claude in anderen Terminals bleibt außen vor.
                if [ "${TERM_PROGRAM:-}" = "vscode" ]; then
                    origin="claude-vscode"
                    host=""
                else
                    [ "${AGENTENDOTS_ALLE:-}" = "1" ] || exit 0
                fi
                ;;
            *) [ "${AGENTENDOTS_ALLE:-}" = "1" ] || exit 0 ;;
        esac
    fi

    dir="${AGENTENDOTS_DIR:-$HOME/Library/Application Support/AgentenDots}"
    [ -d "$dir" ] || exit 0
    [ ! -L "$dir" ] || exit 0
    log="$dir/events.log"
    [ ! -L "$log" ] || exit 0
    umask 077

    # Erste Ausgabezeile: das Ereignis. Zweite: der Pfad zum Protokoll der Sitzung (nur für den Füllstand).
    out=$(/usr/bin/jq -rn --arg o "$origin" --arg h "$host" '
        def s(n): if type == "string" then .[0:n] else "" end;
        first(inputs) | ({
            v: 1,
            ts: now,
            e: (.hook_event_name | s(40)),
            s: (.session_id | s(80)),
            h: ($h | s(80)),
            t: (.tool_name | s(80)),
            n: (.notification_type | s(40)),
            a: (.agent_id | s(80)),
            at: (.agent_type | s(40)),
            r: (.reason | s(40)),
            q: (.tool_input | if type == "object" then (.ask | if type == "string" then length > 0 else false end) else false end),
            b: (.background_tasks | if type == "array" then length else 0 end),
            o: ($o | s(24)),
            d: (if $o == "claude-vscode" or $o == "codex" or $o == "t3-code" then (.cwd | s(512)) else "" end)
        } | tojson),
        ("T" + (.transcript_path | s(1024) | gsub("[\\n\\r]"; ""))),
        ("A" + (.agent_id | if type == "string" and test("^[A-Za-z0-9_-]{1,80}$") then . else "" end))' 2>/dev/null) || exit 0
    nl='
'
    line=${out%%"$nl"*}
    rest=${out#*"$nl"}
    transcript=${rest%%"$nl"*}
    transcript=${transcript#T}
    agent=${rest#*"$nl"}
    agent=${agent#A}
    case "$agent" in *[!A-Za-z0-9_-]*) agent="" ;; esac
    [ -n "$line" ] || exit 0

    # ChatGPT (Codex): Aus dem Protokoll der Sitzung unter ~/.codex/sessions kommen zwei Dinge.
    # 1. Welche App die Sitzung gestartet hat: Steht dort "T3 Code", zählt sie als Sitzung aus T3 Code.
    # 2. Modell und Reasoning-Stufe des laufenden Schritts (zwei kurze Kennungen, sonst nichts).
    if [ "$origin" = "codex" ]; then
        key='"s":"'
        sid=${line#*"$key"}
        sid=${sid%%\"*}
        case "$sid" in ""|*[!A-Za-z0-9_-]*) sid="" ;; esac
        croot="${AGENTENDOTS_CODEX:-$HOME/.codex/sessions}"
        roll=""
        case "$transcript" in
            *..*) ;;
            "$croot"/*.jsonl) roll="$transcript" ;;
        esac
        if [ -z "$roll" ] && [ -n "$sid" ]; then
            for f in "$croot"/*/*/*/rollout-*-"$sid".jsonl; do
                roll="$f"
                break
            done
        fi
        if [ -n "$roll" ] && [ -f "$roll" ] && [ ! -L "$roll" ]; then
            if /usr/bin/head -c 4000 "$roll" 2>/dev/null | /usr/bin/grep -q '"originator":"T3 Code"'; then
                key='"o":"codex"'
                case "$line" in
                    *"$key"*) line="${line%%"$key"*}\"o\":\"t3-code\"${line#*"$key"}" ;;
                esac
            fi
            case "$line" in
                *'"e":"Stop"'*|*'"e":"PostToolUse"'*|*'"e":"UserPromptSubmit"'*)
                    # Von hinten gelesen: Der erste Treffer ist der jüngste, der Rest des Protokolls bleibt ungelesen.
                    extra=$(/usr/bin/tail -r "$roll" 2>/dev/null | /usr/bin/grep -m1 '"type":"turn_context"' |
                        /usr/bin/jq -r '
                            .payload
                            | (.model | if type == "string" and test("^[A-Za-z0-9._/-]{1,60}$") then "\"m\":\"" + . + "\"" else "" end) as $m
                            | (.effort | if type == "string" and test("^[A-Za-z0-9_-]{1,12}$") then "\"ef\":\"" + . + "\"" else "" end) as $e
                            | [$m, $e] | map(select(. != "")) | join(",")' 2>/dev/null)
                    case "$extra" in
                        '"m":'*|'"ef":'*)
                            case "$extra" in
                                *[!A-Za-z0-9._/:,\"-]*) ;;
                                *) line="${line%\}},$extra}" ;;
                            esac
                            ;;
                    esac
                    ;;
            esac
        fi
    fi

    # Ordner von Claude Code. T3 Code startet Claude für andere Anbieter mit einem eigenen (zum Beispiel ~/.claude_openrouter).
    # Es zählen nur Ordner direkt im Benutzerordner, deren Name so beginnt.
    claude="$HOME/.claude"
    case "${CLAUDE_CONFIG_DIR:-}" in
        "$HOME"/.claude[_-]*)
            case "${CLAUDE_CONFIG_DIR#"$HOME"/}" in */*|*..*) ;; *) claude="$CLAUDE_CONFIG_DIR" ;; esac
            ;;
    esac

    # Jüngste Antwort des Modells mit Verbrauchsangaben aus dem letzten Stück eines Protokolls. Das Wort "usage" steht
    # auch in anderen Zeilen (Ergebnisse von Werkzeugen, Anhänge), deshalb zählt nur der Typ "assistant".
    last_usage() {
        /usr/bin/tail -c 400000 "$1" 2>/dev/null | /usr/bin/tail -r | /usr/bin/grep '"usage"' | /usr/bin/grep -m1 '"type":"assistant"'
    }

    # Füllstand des Kontextfensters, Modell und Reasoning-Stufe: nur am Ende eines Schritts des Haupt-Agenten,
    # nur aus dem Protokoll der Sitzung unter ~/.claude/projects (oder dem eigenen Ordner, siehe oben) und nur aus dessen letztem Stück.
    # Übernommen werden eine Zahl und zwei kurze Kennungen (zum Beispiel "claude-opus-5-5" und "medium"),
    # die nur aus Buchstaben, Ziffern, Punkt, Binde- und Unterstrich bestehen dürfen. Im Modellnamen ist auch
    # ein Schrägstrich erlaubt ("deepseek/deepseek-v4.1-flash"), so heißen Modelle anderer Anbieter.
    case "$line" in
        *'"a":""'*)
            case "$line" in
                *'"e":"Stop"'*|*'"e":"PostToolUse"'*|*'"e":"PostToolUseFailure"'*)
                    root="${AGENTENDOTS_PROTOKOLLE:-$claude/projects}"
                    case "$transcript" in
                        "$root"/*.jsonl)
                            case "$transcript" in *..*) transcript="" ;; esac
                            if [ -n "$transcript" ] && [ -f "$transcript" ] && [ ! -L "$transcript" ]; then
                                extra=$(last_usage "$transcript" |
                                    /usr/bin/jq -r '
                                        select((.message.usage | type) == "object") | (.message.usage | ((.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)) | floor) as $c
                                        | if $c >= 0 and $c < 1000000000 then
                                            "\"c\":\($c)"
                                            + (.message.model | if type == "string" and test("^[A-Za-z0-9._/-]{1,60}$") then ",\"m\":\"" + . + "\"" else "" end)
                                            + (.effort | if type == "string" and test("^[A-Za-z0-9_-]{1,12}$") then ",\"ef\":\"" + . + "\"" else "" end)
                                          else empty end' 2>/dev/null)
                                # Doppelte Sicherung: Der Zusatz darf nur aus den erlaubten Zeichen bestehen.
                                case "$extra" in
                                    '"c":'[0-9]*)
                                        case "$extra" in
                                            *[!A-Za-z0-9._/:,\"-]*) ;;
                                            *) line="${line%\}},$extra}" ;;
                                        esac
                                        ;;
                                esac
                            fi
                            ;;
                    esac
                    ;;
            esac
            ;;
        *)
            # Ereignis aus einem Subagenten: Art und Kurzbeschreibung aus dessen Begleitdatei, nach einem
            # Werkzeug zusätzlich Modell, Reasoning-Stufe und Füllstand aus dem letzten Stück seines Protokolls.
            # Gelesen wird nur unter ~/.claude/projects, im Ordner der eigenen Sitzung, ohne Verweise.
            root="${AGENTENDOTS_PROTOKOLLE:-$claude/projects}"
            case "$transcript" in *..*) transcript="" ;; esac
            case "$transcript" in
                "$root"/*.jsonl)
                    if [ -n "$agent" ]; then
                        base="${transcript%.jsonl}/subagents/agent-$agent"
                        meta=""
                        usage=""
                        case "$line" in
                            *'"e":"SubagentStart"'*|*'"e":"PreToolUse"'*|*'"e":"PostToolUse"'*|*'"e":"PostToolUseFailure"'*)
                                if [ -f "$base.meta.json" ] && [ ! -L "$base.meta.json" ]; then
                                    meta=$(/usr/bin/head -c 8192 "$base.meta.json" 2>/dev/null | /usr/bin/jq -c '
                                        def s(n): if type == "string" then .[0:n] else "" end;
                                        {at: (.agentType | s(40)), ad: (.description | s(60))}' 2>/dev/null)
                                fi
                                ;;
                        esac
                        case "$line" in
                            *'"e":"PostToolUse"'*|*'"e":"PostToolUseFailure"'*)
                                if [ -f "$base.jsonl" ] && [ ! -L "$base.jsonl" ]; then
                                    usage=$(last_usage "$base.jsonl" | /usr/bin/jq -c '
                                        def s(n): if type == "string" then .[0:n] else "" end;
                                        select((.message.usage | type) == "object") |
                                        {am: (.message.model | s(40)), ae: (.effort | s(12)),
                                         c: (.message.usage | ((.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)) | floor)}' 2>/dev/null)
                                fi
                                ;;
                        esac
                        if [ -n "$meta$usage" ]; then
                            merged=$(printf '%s\n%s\n%s\n' "$line" "$meta" "$usage" | /usr/bin/jq -c -s '
                                .[0] as $l | reduce .[1:][] as $x ($l; . + ($x | with_entries(select(.value != "" and .value != null))))' 2>/dev/null)
                            case "$merged" in '{'*'}') line=$merged ;; esac
                        fi
                    fi
                    ;;
            esac
            ;;
    esac

    size=$(/usr/bin/stat -f %z "$log" 2>/dev/null) || size=0
    if [ "${size:-0}" -gt 524288 ]; then
        # Nur einer rotiert, und nur wenn die Datei dann noch zu groß ist: Sonst überschriebe der zweite die eben
        # weggelegte Vorgeschichte. Alle anderen hängen einfach an. Eine liegengebliebene Sperre verfällt nach einer Minute.
        lock="$dir/rotation.lock"
        if /bin/mkdir "$lock" 2>/dev/null; then
            size=$(/usr/bin/stat -f %z "$log" 2>/dev/null) || size=0
            [ "${size:-0}" -gt 524288 ] && /bin/mv -f "$log" "$log.1" 2>/dev/null
            /bin/rmdir "$lock" 2>/dev/null
        elif [ -n "$(/usr/bin/find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
            /bin/rmdir "$lock" 2>/dev/null
        fi
    fi

    printf '%s\n' "$line" >>"$log"
} >/dev/null 2>&1
exit 0
