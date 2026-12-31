#!/bin/bash
# Ein Befehl für alle automatischen Prüfungen:
#   1 Übersetzen ohne Warnungen   2 Tests der Logik   3 Tests des Hook-Skripts
#   4 Tests für das Eintragen in die Einstellungen    5 Quelltext ohne Netzwerk-Funktionen
#   6 Sandbox-Berechtigungen der App                  7 Laufende App: Selbsttests, dann Speicher, Verbindungen, Lecks
# Ohne Angabe läuft alles. Einzeln: "logik" (1 bis 5), "app" (6 und die Selbsttests aus 7), "messung" (Speicher und
# Rechenlast; braucht die gebaute Testfassung, zeigt etwa zwei Minuten lang ihre offene Insel und verträgt nichts nebenher).
# Mit "UNSICHTBAR=1" davor bleibt auch bei der Messung alles durchsichtig, wenn gerade jemand am Mac arbeitet.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUDGET_MB=30
fail=0
TEIL="${1:-alles}"
case "$TEIL" in alles|logik|app|messung) ;; *) echo "Aufruf: $0 [logik|app|messung]" >&2; exit 2 ;; esac
teil() { [ "$TEIL" = "alles" ] || [ "$TEIL" = "$1" ]; }
# Die Selbsttests öffnen ihre Fenster durchsichtig und ohne Klicks: Sie sollen niemanden stören, der gerade arbeitet.
still() { build/AgentenDotsTest.app/Contents/MacOS/AgentenDotsTest "$@" -language de --unsichtbar; }
step() { printf '\n== %s\n' "$1"; }
ok() { printf '  ok    %s\n' "$1"; }
bad() { printf '  FEHLER %s\n' "$1"; fail=$((fail + 1)); }

if teil logik; then
step "1 Übersetzen (Warnungen gelten als Fehler)"
if out=$(swift build 2>&1); then ok "übersetzt"; else echo "$out" | grep -E "error|warning" | head -20; bad "Übersetzen"; fi

step "2 Tests der Logik"
out=$(swift test 2>&1); rc=$?
echo "$out" | grep -E "✘|Test run with" | sed 's/^/  /'
[ "$rc" -eq 0 ] && ok "Logik-Tests" || bad "Logik-Tests"

step "3 Hook-Skript"
if out=$(Tests/hook-test.sh 2>/dev/null); then echo "$out" | tail -1 | sed 's/^/  /'; ok "Hook-Tests"; else echo "$out" | grep FEHLER; bad "Hook-Tests"; fi

step "4 Einstellungsdatei"
if out=$(Tests/settings-test.sh 2>/dev/null); then echo "$out" | tail -1 | sed 's/^/  /'; ok "Einstellungs-Tests"; else echo "$out" | grep FEHLER; bad "Einstellungs-Tests"; fi

step "5 Quelltext enthält keine Netzwerk- oder Prozess-Funktionen"
PATTERN='URLSession|URLRequest|NSURLConnection|NWConnection|NWListener|NWBrowser|import Network|import WebKit|WKWebView|CFSocket|CFStream|CFNetwork|socket\(|connect\(|bind\(|listen\(|getaddrinfo|Process\(|NSTask|NSAppleScript|posix_spawn|system\('
if hits=$(grep -rnE "$PATTERN" Sources/); then echo "$hits" | sed 's/^/  /'; bad "verbotene Funktion im Quelltext"; else ok "nichts gefunden"; fi
if grep -nE 'curl|wget|nc |/dev/tcp|ssh ' hook/hook.sh; then bad "Netzwerk-Befehl im Hook-Skript"; else ok "Hook-Skript ohne Netzwerk-Befehle"; fi
# Bedienungshilfen nutzt nur der getrennte Leser, nie die App selbst und nie die Logik.
if hits=$(grep -rlE 'AXUIElement|AXIsProcessTrusted|ApplicationServices' Sources/AgentenDots Sources/AgentenDotsCore); then echo "$hits" | sed 's/^/  /'; bad "Bedienungshilfen außerhalb des Lesers"; else ok "Bedienungshilfen nur im getrennten Leser"; fi
grep -q 'AXLandmarkRegion' Sources/AgentenDotsLeser/SidebarReader.swift && [ "$(grep -c 'isMainArea(element) { return' Sources/AgentenDotsLeser/SidebarReader.swift)" -eq 2 ] \
    && ok "Leser steigt nicht in den Hauptbereich mit der Unterhaltung hinab" || bad "Sperre für den Hauptbereich fehlt im Leser"

fi

if teil app; then
step "6 App bauen und Sandbox prüfen"
scripts/build-app.sh prod >/dev/null 2>&1 && scripts/build-app.sh test >/dev/null 2>&1 || bad "App bauen"
for app in build/AgentenDots.app build/AgentenDotsTest.app; do
    ent=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - - 2>/dev/null)
    name=$(basename "$app")
    echo "$ent" | /usr/bin/jq -e '."com.apple.security.app-sandbox" == true' >/dev/null && ok "$name: Sandbox aktiv" || bad "$name: Sandbox fehlt"
    keys=$(echo "$ent" | /usr/bin/jq -r 'keys | join(" ")')
    [ "$keys" = "com.apple.security.app-sandbox com.apple.security.temporary-exception.files.home-relative-path.read-only" ] \
        && ok "$name: nur die zwei erwarteten Berechtigungen" || bad "$name: unerwartete Berechtigungen: $keys"
    echo "$ent" | grep -qiE 'network|files\.user-selected|files\.downloads|device\.|personal-information|automation|read-write' \
        && bad "$name: Netzwerk- oder weitergehende Berechtigung vorhanden" || ok "$name: keine Netzwerk-Berechtigung, kein Schreibzugriff"
    [ "$(echo "$ent" | /usr/bin/jq '."com.apple.security.temporary-exception.files.home-relative-path.read-only" | length')" = "3" ] \
        && ok "$name: Lesezugriff auf genau zwei Ordner und eine Datei" || bad "$name: Anzahl der lesbaren Orte"
    bin="$app/Contents/MacOS/$(basename "$app" .app)"
    otool -L "$bin" | grep -qE 'Network\.framework|WebKit|JavaScriptCore|CFNetwork' \
        && bad "$name: Netzwerk- oder Web-Bibliothek eingebunden" || ok "$name: keine Netzwerk- oder Web-Bibliothek eingebunden"
done
# Der Helfer zum Umbenennen: der Einzige mit Schreibzugriff, und nur auf einen Ordner.
for pair in "AgentenDots:.claude/projects" "AgentenDotsTest:Library/Application Support/AgentenDots-Test/projekte"; do
    name="${pair%%:*}"; xpc=$(ls -d "build/$name.app/Contents/XPCServices/"*.xpc 2>/dev/null)
    codesign -d --entitlements - --xml "$xpc" 2>/dev/null | plutil -convert json -o - - 2>/dev/null | /usr/bin/jq -e --arg ordner "/${pair#*:}/" \
        '. == {"com.apple.security.app-sandbox": true, "com.apple.security.temporary-exception.files.home-relative-path.read-write": [$ordner]}' >/dev/null \
        && ok "$name, Helfer: Sandbox aktiv, Schreibzugriff nur auf ${pair#*:}" || bad "$name, Helfer: unerwartete Berechtigungen"
    otool -L "$xpc/Contents/MacOS/"* | grep -qE 'Network\.framework|WebKit|JavaScriptCore|CFNetwork|AppKit' \
        && bad "$name, Helfer: unerwartete Bibliothek eingebunden" || ok "$name, Helfer: keine Netzwerk- oder Web-Bibliothek eingebunden"
done

# Der Leser für Chat und Cowork: läuft ohne Sandbox (nötig für die Bedienungshilfen), dafür ohne jede Netz-Bibliothek.
scripts/build-leser.sh prod >/dev/null 2>&1 && scripts/build-leser.sh test >/dev/null 2>&1 || bad "Leser bauen"
for app in "build/AgentenDots Leser.app" build/AgentenDotsLeserTest.app; do
    name=$(basename "$app")
    bin=$(ls "$app/Contents/MacOS/"* | head -1)
    codesign --verify --strict "$app" 2>/dev/null && ok "$name: Signatur gültig" || bad "$name: Signatur"
    otool -L "$bin" | grep -qE 'Network\.framework|WebKit|JavaScriptCore|CFNetwork' \
        && bad "$name: Netzwerk- oder Web-Bibliothek eingebunden" || ok "$name: keine Netzwerk- oder Web-Bibliothek eingebunden"
done
[ "$(/usr/bin/plutil -extract APStateFolder raw build/AgentenDotsLeserTest.app/Contents/Info.plist 2>/dev/null)" = "AgentenDots-Test" ] \
    && ok "Leser der Testfassung schreibt in den Testordner" || bad "Leser der Testfassung: falscher Ordner"

step "7 Laufende Testfassung"
pkill -f "AgentenDotsTest.app/Contents/MacOS" 2>/dev/null; sleep 0.3
# Was mit den Fenstern der Claude-App zu tun hat, ist ab Werk aus. Die Selbsttests brauchen es eingeschaltet.
for s in ownWindows closeWindows showTidyButton; do defaults write local.agentendots.test "$s" -bool true; done
scripts/simulate.sh leeren >/dev/null
scripts/simulate.sh demo >/dev/null
report=$(still --bericht 2>/dev/null)
ram=$(echo "$report" | sed -n 's/^ram=\([0-9]*\) .*/\1/p'); temp=$(echo "$report" | sed -n 's/.* temp=\([0-9-]*\) .*/\1/p'); stufe=$(echo "$report" | sed -n 's/.* stufe=\(.*\)$/\1/p')
[ -n "$ram" ] && [ "$ram" -ge 1 ] && [ "$ram" -le 100 ] && ok "Arbeitsspeicher aus der Sandbox lesbar: $ram %" || bad "Arbeitsspeicher nicht lesbar"
platte=$(echo "$report" | sed -n 's/.* platte=\([0-9-]*\) .*/\1/p')
[ -n "$platte" ] && [ "$platte" != "-" ] && ok "Freier Festplattenspeicher aus der Sandbox lesbar: $platte GB" || bad "Freier Festplattenspeicher nicht lesbar"
if [ -n "$temp" ] && [ "$temp" != "-" ] && [ "$temp" -ge 10 ] && [ "$temp" -le 120 ]; then ok "Temperatur aus der Sandbox lesbar: $temp °C"
elif [ -n "$stufe" ] && [ "$stufe" != "-" ]; then ok "Temperatur nur als grobe Stufe lesbar: $stufe"
else bad "Temperatur weder in Grad noch als Stufe lesbar"; fi
fenster=$(echo "$report" | sed -n 's/^fenster=//p')
[ -n "$fenster" ] && [ "$fenster" != "-" ] && ok "Fensterliste der Claude-App aus der Sandbox lesbar: $fenster eigene Fenster" || bad "Fensterliste der Claude-App nicht lesbar"
echo "$report" | grep -q "sitzungen=5" && ok "App liest 5 simulierte Sitzungen" || bad "App liest die Ereignisse nicht: $(echo "$report" | tail -1)"
[ "$(echo "$report" | grep -c '^working')" = "3" ] && [ "$(echo "$report" | grep -c '^needsDecision')" = "1" ] && [ "$(echo "$report" | grep -c '^done')" = "1" ] \
    && ok "Zustände stimmen: 3 arbeiten, 1 wartet, 1 fertig" || bad "Zustände stimmen nicht"

drag=$(still --selbsttest-ziehen 2>/dev/null); rc=$?
echo "$drag" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$drag" | grep -c '^ok')" -ge 14 ] && ! echo "$drag" | grep -q '^FEHLER' || bad "Selbsttest Ziehen, Klick und Knöpfe"
after=$(still --bericht 2>/dev/null | grep -vE '^(sitzungen|ram|kontext|knoepfe|grau|gruppen|modelle|fenster)=' | cut -f2 | paste -sd, -)
[ -n "$after" ] && [ "reihenfolge=$after" = "$(echo "$drag" | grep '^reihenfolge=')" ] \
    && ok "Reihenfolge bleibt nach einem Neustart erhalten" || bad "Reihenfolge nach Neustart: $after"

# Einstellungen: stehen unter der Anzeige, bleiben stehen, lassen sich ziehen, merken sich die Stelle nicht.
prefs=$(still --selbsttest-einstellungen 2>/dev/null); rc=$?
echo "$prefs" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$prefs" | grep -c '^ok')" -ge 14 ] && ! echo "$prefs" | grep -q '^FEHLER' || bad "Selbsttest Einstellungen"

# Namen per Doppelklick ändern: Klick und Doppelklick, Enter und Esc, der Helfer samt Dateien im Testordner, Schalter.
scripts/simulate.sh namen >/dev/null
namen=$(still --selbsttest-namen --testsitzungen --ohne-maus 2>/dev/null); rc=$?
echo "$namen" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$namen" | grep -c '^ok')" -ge 19 ] && ! echo "$namen" | grep -q '^FEHLER' || bad "Selbsttest Namen ändern"
sleep 0.5; pgrep -f "AgentenDotsTest.app/Contents/XPCServices" >/dev/null && bad "Helfer läuft nach dem Umbenennen weiter" || ok "Helfer beendet sich nach dem Umbenennen"

# Trennlinien: Vorschlag, Klick, Name, Ziehen, (×), Schalter, Insel und breites Widget.
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh demo >/dev/null
linien=$(still --selbsttest-linien --ohne-maus 2>/dev/null); rc=$?
echo "$linien" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$linien" | grep -c '^ok')" -ge 25 ] && ! echo "$linien" | grep -q '^FEHLER' || bad "Selbsttest Trennlinien"
# T3 Code steht von selbst am Ende, unter der Linie "T3".
scripts/simulate.sh t3 >/dev/null
t3=$(still --selbsttest-t3 --ohne-maus 2>/dev/null); rc=$?
echo "$t3" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$t3" | grep -c '^ok')" -ge 13 ] && ! echo "$t3" | grep -q '^FEHLER' || bad "Selbsttest T3 Code am Ende"
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh demo >/dev/null

# Speicher: Nach dem Schließen geben die Einstellungen ihren Platz wieder her (vorher blieben rund 30 MB liegen).
speicher=$(build/AgentenDotsTest.app/Contents/MacOS/AgentenDotsTest --selbsttest-speicher --ohne-maus 2>/dev/null)
s_start=$(echo "$speicher" | sed -n 's/^start=//p'); s_liste=$(echo "$speicher" | sed -n 's/^nach_liste=//p'); s_einst=$(echo "$speicher" | sed -n 's/^nach_einstellungen=//p')
python3 -c "import sys; sys.exit(0 if float('$s_liste') - float('$s_start') <= 12 and float('$s_einst') - float('$s_liste') <= 10 and float('$s_einst') <= 35 else 1)" 2>/dev/null \
    && ok "Speicher nach dem Schließen: Start ${s_start} MB, Liste ${s_liste} MB (höchstens 12 mehr), Einstellungen ${s_einst} MB (höchstens 10 mehr)" || bad "Speicher nach dem Schließen: Liste ${s_liste:-?} MB, Einstellungen ${s_einst:-?} MB"


# T3 Code: Drei Unterhaltungen stehen unter einer einzigen Zeile. Wartet eine davon, zeigt die Zeile das.
# Die dritte läuft in T3 Code über die ChatGPT-App: Sie gehört trotzdem zu T3 Code und zeigt Modell und Stufe.
scripts/simulate.sh t3 >/dev/null
t3=$(still --bericht 2>/dev/null)
[ "$(echo "$t3" | grep -c 'sim-t3')" = "0" ] && echo "$t3" | grep -q "^needsDecision	gruppe_t3	T3 Code$" \
    && [ "$(echo "$t3" | sed -n 's/^gruppen=//p')" = "gruppe_t3:3:Angebot|Website|Gutachten" ] && echo "$t3" | grep -q "^sitzungen=6$" \
    && echo "$t3" | grep -q "^modelle=.*Gutachten=GPT 6.3 Astra · Hoch" \
    && ok "T3 Code: drei Unterhaltungen unter einer Zeile, die Zeile zeigt „wartet“, ChatGPT-Sitzung mit Modell und Stufe" || bad "T3 Code: $(echo "$t3" | grep -E 't3|gruppen|sitzungen' | tr '\n' ' ')"
# Chat und Cowork (Beta) ist ab Werk aus: Ohne eigene Wahl erscheint keine der drei Sitzungen.
# Die Prüfungen danach schalten es mit "-showCowork YES" nur für den jeweiligen Start ein.
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh cowork >/dev/null
aus=$(still --bericht 2>/dev/null)
! echo "$aus" | grep -q "cowork" && echo "$aus" | grep -q "^sitzungen=0$" \
    && ok "Chat und Cowork (Beta) ab Werk aus: keine Zeile" || bad "Chat und Cowork ab Werk aus: $(echo "$aus" | grep -E 'cowork|sitzungen' | tr '\n' ' ')"
# Eingeschaltet und ohne Bündeln (Standard) steht jede der drei Sitzungen in ihrer eigenen Zeile.
einzeln=$(still -showCowork YES --bericht 2>/dev/null)
[ "$(echo "$einzeln" | grep -c '	cli_cowork-')" = "3" ] && ! echo "$einzeln" | grep -q "gruppe_cowork" \
    && echo "$einzeln" | grep -q "^needsDecision	cli_cowork-2222222222222222	Reise buchen$" && echo "$einzeln" | grep -q "^sitzungen=3$" \
    && ok "Chat und Cowork einzeln: drei Sitzungen in drei Zeilen, keine Sammelzeile" || bad "Chat und Cowork einzeln: $(echo "$einzeln" | grep -E 'cowork|gruppen|sitzungen' | tr '\n' ' ')"
# Die Claude-App wechselt in den Modus "Code": Der Leser beendet die Einzelzeilen und meldet die Sammelzeile.
# Die Einzelzeilen bleiben mit ihrem letzten Stand stehen und tragen "Stand HH:MM". Die Sammelzeile entfällt,
# weil eine der Zeilen ihren Zustand ("wartet") schon zeigt. Zurück in Chat und Cowork gilt der frische Stand.
sleep 1.2; scripts/simulate.sh cowork-code >/dev/null
code=$(still -showCowork YES --bericht 2>/dev/null)
[ "$(echo "$code" | grep -c '	cli_cowork-[123]')" = "3" ] && ! echo "$code" | grep -q "cowork-modus" && echo "$code" | grep -q "^sitzungen=3$" \
    && echo "$code" | grep -q "^working	cli_cowork-1111111111111111	Texte prüfen$" \
    && echo "$code" | grep -qE "^modelle=Texte prüfen=Stand [0-9]{1,2}:[0-9]{2},Reise buchen=Stand [0-9]{1,2}:[0-9]{2},Feier planen=Stand [0-9]{1,2}:[0-9]{2}$" \
    && ok "Chat und Cowork im Modus Code: drei Zeilen bleiben mit letztem Stand und Uhrzeit stehen" || bad "Chat und Cowork im Modus Code: $(echo "$code" | grep -E 'cowork|modelle|sitzungen' | tr '\n' ' ')"
sleep 1.2; scripts/simulate.sh cowork-zurueck >/dev/null
back=$(still -showCowork YES --bericht 2>/dev/null)
echo "$back" | grep -q "^working	cli_cowork-1111111111111111	Texte prüfen$" && echo "$back" | grep -q "^sitzungen=1$" && echo "$back" | grep -q "^modelle=$" \
    && ok "Zurück in Chat und Cowork: frischer Stand, die verschwundenen Sitzungen sind weg" || bad "Zurück in Chat und Cowork: $(echo "$back" | grep -E 'cowork|modelle|sitzungen' | tr '\n' ' ')"
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh cowork >/dev/null
# Ungelesene Cowork-Antworten ausgeschaltet: Die fertige Sitzung fehlt, die arbeitende und die wartende bleiben.
ohne=$(still -showCowork YES -showUnreadCowork NO --bericht 2>/dev/null)
! echo "$ohne" | grep -q "cli_cowork-3333" && echo "$ohne" | grep -q "^sitzungen=2$" \
    && ok "Ungelesene Cowork-Antworten aus: „fertig“ fehlt, „arbeitet“ und „wartet“ bleiben" || bad "Ungelesene Cowork-Antworten aus: $(echo "$ohne" | grep -E 'cowork|sitzungen' | tr '\n' ' ')"
# Ausblenden über das Menü am Statustext, Ausblendliste in den Einstellungen, wieder einblenden.
hide=$(still -showCowork YES --selbsttest-ausblenden --ohne-maus 2>/dev/null); rc=$?
echo "$hide" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$hide" | grep -c '^ok')" -ge 12 ] && ! echo "$hide" | grep -q '^FEHLER' || bad "Selbsttest Ausblenden"
# Augen-Knopf: Hauptbildschirm schwarz, Menü mit Dauer und Bildschirmwahl, Ende nach Ablauf, Schalter.
auge=$(still -showCowork YES --selbsttest-auge --ohne-maus 2>/dev/null); rc=$?
echo "$auge" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$auge" | grep -c '^ok')" -ge 17 ] && ! echo "$auge" | grep -q '^FEHLER' || bad "Selbsttest Augen-Knopf"
# Fokus-Knopf: Bildschirm schwarz, hell nach der Wahl einer Sitzung, wieder schwarz nach der Pause, Menü, Schalter.
# Mit nur einem Bildschirm gibt es den Knopf nicht, dann bleibt eine einzige Prüfung.
fokus=$(still --selbsttest-fokus --ohne-maus 2>/dev/null); rc=$?
echo "$fokus" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && echo "$fokus" | grep -q '^ok' && ! echo "$fokus" | grep -q '^FEHLER' || bad "Selbsttest Fokus-Knopf"
# Mit Bündeln ("-groupCowork YES" gibt den Schalter für diesen Start vor): Drei Sitzungen stehen unter einer Zeile.
# Die Liste daneben bleibt offen, solange die Maus darauf steht, und ein Klick meldet die Sitzung.
cw=$(still -showCowork YES -groupCowork YES --bericht 2>/dev/null)
echo "$cw" | grep -q "^needsDecision	gruppe_cowork	Chat und Cowork$" \
    && [ "$(echo "$cw" | sed -n 's/^gruppen=//p')" = "gruppe_cowork:3:Texte prüfen|Reise buchen|Feier planen" ] && echo "$cw" | grep -q "^sitzungen=1$" \
    && ok "Chat und Cowork gebündelt: drei Sitzungen unter einer Zeile, die Zeile zeigt „wartet“" || bad "Chat und Cowork gebündelt: $(echo "$cw" | grep -E 'cowork|gruppen|sitzungen' | tr '\n' ' ')"
liste=$(still -showCowork YES -groupCowork YES --selbsttest-liste --ohne-maus 2>/dev/null); rc=$?
echo "$liste" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$liste" | grep -c '^ok')" -ge 9 ] && ! echo "$liste" | grep -q '^FEHLER' || bad "Selbsttest Liste der Sammelzeile"
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh demo >/dev/null
# Schließen samt Fenster (× und Rechtsklick) und der Knopf "Fenster aufräumen", mit vorgegebener Fensterliste.
zu=$(still --selbsttest-fenster --ohne-maus 2>/dev/null); rc=$?
echo "$zu" | grep -E "^(ok|FEHLER)" | sed 's/^/  /'
[ "$rc" -eq 0 ] && [ "$(echo "$zu" | grep -c '^ok')" -ge 12 ] && ! echo "$zu" | grep -q '^FEHLER' || bad "Selbsttest Fenster schließen"
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh demo >/dev/null


# Grauer Punkt: Eine fertige Sitzung, die seit 20 Minuten ruhig ist, bekommt den Vorschlag "×" und einen grauen Punkt.
# Eine eben erst fertig gewordene Sitzung bleibt grün.
scripts/simulate.sh ruhig 20 >/dev/null
grau=$(still --bericht 2>/dev/null | sed -n 's/^grau=//p')
[ "$grau" = "local_demo-ruhig" ] && ok "Grauer Punkt nur bei der Sitzung, für die das Schließen vorgeschlagen wird" || bad "Grauer Punkt: erwartet local_demo-ruhig, gemeldet: ${grau:-nichts}"
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh demo >/dev/null

# Leser für Chat und Cowork: einmal echt lesen. Geht nur, wenn die Claude-App läuft und dieses Terminal die
# Bedienungshilfen nutzen darf. Sonst wird der Schritt übersprungen. Geschrieben wird dabei nichts.
leser=$(build/AgentenDotsLeserTest.app/Contents/MacOS/AgentenDotsLeserTest --einmal 2>/dev/null); rc=$?
if [ "$rc" -eq 0 ] && echo "$leser" | grep -q "^modus"; then
    ok "Leser liest die Seitenleiste der Claude-App ($(echo "$leser" | sed -n 's/^lesbar=true //p'), $(echo "$leser" | sed -n 's/^einträge=\([0-9]*\).*/\1/p') Einträge, $(echo "$leser" | sed -n 's/^zeilen=//p') Cowork-Zeilen)"
else
    printf '  --    Leser nicht geprüft (Claude-App läuft nicht oder Bedienungshilfen nicht erlaubt)\n'
fi

fi

if teil messung; then
[ "$TEIL" = "messung" ] && step "7 Laufende Testfassung: Speicher und Rechenlast"
pkill -f "AgentenDotsTest.app/Contents/MacOS" 2>/dev/null
scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh demo >/dev/null
# Zwölf Sekunden warten, damit der Start nicht in die Messung der Rechenlast fällt (siehe unten).
# Die Liste der Subagenten ist dabei offen: Ihre Laufzeiten ticken im Sekundentakt und zählen in der Messung mit.
open -g build/AgentenDotsTest.app --args --zeige-aufgeklappt --zeige-subagenten ${UNSICHTBAR:+--unsichtbar}
sleep 12
PID=$(pgrep -f "AgentenDotsTest.app/Contents/MacOS" | head -1)
if [ -z "$PID" ]; then
    bad "Testfassung startet nicht"
else
    mem() { footprint -p "$PID" 2>/dev/null | awk '/phys_footprint:/ {print $2; exit}'; }
    # Rechenzeit des Prozesses in Hundertstelsekunden (für den Akku-Test).
    cpu() { ps -p "$PID" -o time= | awk -F'[:.]' '{ if (NF == 3) print ($1 * 60 + $2) * 100 + $3; else print (($1 * 60 + $2) * 60 + $3) * 100 + $4 }'; }
    # Akku, Liste offen: Systemwerte werden alle fünf Sekunden gelesen. Erlaubt ist höchstens 1 % Rechenlast.
    # Ist der Mac sonst stark beschäftigt, zählt das System der App zusätzliche Rechenzeit zu (Auslagern, Warten).
    # Darum bis zu drei Messfenster: Es gilt das niedrigste, denn fremde Last kann den Wert nur erhöhen.
    best=""; tries=0
    for _ in 1 2 3; do
        tries=$((tries + 1)); c1=$(cpu); sleep 20; c2=$(cpu); d=$((c2 - c1))
        if [ -z "$best" ] || [ "$d" -lt "$best" ]; then best=$d; fi
        [ "$best" -le 20 ] && break
    done
    load=$(python3 -c "print(round($best / 20, 2))")
    [ "$best" -le 20 ] && ok "Akku, Liste offen: ${load} % Rechenlast über 20 s (Grenze 1 %, Messfenster: $tries)" || bad "Akku, Liste offen: ${load} % Rechenlast im besten von $tries Messfenstern (Grenze 1 %)"
    # a) Aufgeklappte Insel in Ruhe.
    mb=$(mem)
    [ -n "$mb" ] && [ "${mb%.*}" -le "$BUDGET_MB" ] && ok "Speicher, Liste offen, in Ruhe: ${mb} MB (Grenze ${BUDGET_MB} MB)" || bad "Speicher in Ruhe: ${mb:-unbekannt} MB (Grenze ${BUDGET_MB} MB)"
    # b) Offene Liste wird mehrmals pro Sekunde neu gezeichnet. macOS behält dabei die letzten Bilder
    #    einige Sekunden. Gemessen wird während der Last. Davon sind rund 50 MB Grafikspeicher
    #    des Systems, der nach ein bis zwei Sekunden wieder frei ist (Grenze 120 MB) ...
    scripts/simulate.sh dauer 6 >/dev/null & last=$!
    peak=0
    while kill -0 "$last" 2>/dev/null; do m=$(mem); m=${m%.*}; [ "${m:-0}" -gt "$peak" ] && peak=$m; sleep 0.3; done
    [ "$peak" -gt 0 ] || peak=""
    [ -n "$peak" ] && [ "${peak%.*}" -le 120 ] && ok "Speicher, Liste offen, unter Dauerfeuer: ${peak} MB (Grenze 120 MB)" || bad "Spitze unter Dauerfeuer: ${peak:-unbekannt} MB (Grenze 120 MB)"
    # c) ... und danach von selbst wieder verschwinden. Nach dem Dauerfeuer stehen rund zwölf Zeilen
    #    in der offenen Liste auf zwei Bildschirmen, deshalb gilt hier eine etwas höhere Grenze.
    AFTER_MB=40
    for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 3; mb=$(mem); [ -n "$mb" ] && [ "${mb%.*}" -le "$BUDGET_MB" ] && break; done
    [ -n "$mb" ] && [ "${mb%.*}" -le "$AFTER_MB" ] && ok "Speicher danach wieder: ${mb} MB (Grenze ${AFTER_MB} MB bei zwölf offenen Zeilen)" || bad "Speicher fällt nicht zurück: ${mb:-unbekannt} MB"
    conns=$(lsof -a -i -p "$PID" 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')
    [ "$conns" = "0" ] && ok "keine Netzwerkverbindungen offen" || bad "$conns Netzwerkverbindungen offen"
    sandboxed=$(ps -p "$PID" -o pid= >/dev/null 2>&1 && [ -d "$HOME/Library/Containers/local.agentendots.test" ] && echo ja || echo nein)
    [ "$sandboxed" = "ja" ] && ok "läuft im Sandbox-Container" || bad "kein Sandbox-Container"
    if leakout=$(leaks "$PID" 2>&1); then
        ok "keine Speicherlecks ($(echo "$leakout" | grep -E '^Process [0-9]+: [0-9]+ leaks' | sed 's/^Process [0-9]*: //'))"
    else
        if echo "$leakout" | grep -qE '^Process [0-9]+: [1-9][0-9]* leaks'; then echo "$leakout" | grep -E 'leaks for|ROOT LEAK' | head -5; bad "Speicherlecks gefunden"
        else printf '  --    Leck-Prüfung nicht möglich (%s)\n' "$(echo "$leakout" | head -1 | cut -c1-80)"; fi
    fi
    kill "$PID" 2>/dev/null
    sleep 0.5
    # Akku, Normalzustand: Insel zugeklappt, fünf Sitzungen, nichts passiert. Erlaubt ist höchstens 0,5 % Rechenlast.
    scripts/simulate.sh leeren >/dev/null; scripts/simulate.sh demo >/dev/null
    # Erst zwölf Sekunden warten: Auf einem stark ausgelasteten Mac zieht sich der Start hin und
    # würde sonst als Leerlauf mitgemessen.
    # "--ohne-maus": siehe scripts/soak.sh. Gemessen wird hier ausdrücklich die zugeklappte Insel.
    open -g build/AgentenDotsTest.app --args --ohne-maus ${UNSICHTBAR:+--unsichtbar}; sleep 12
    PID=$(pgrep -f "AgentenDotsTest.app/Contents/MacOS" | head -1)
    if [ -n "$PID" ]; then
        c1=$(cpu); sleep 20; c2=$(cpu)
        load=$(python3 -c "print(round(($c2 - $c1) / 20, 2))")
        python3 -c "import sys; sys.exit(0 if ($c2 - $c1) <= 10 else 1)" && ok "Akku, Insel zu, Leerlauf: ${load} % Rechenlast über 20 s (Grenze 0,5 %)" || bad "Akku, Leerlauf: ${load} % Rechenlast (Grenze 0,5 %)"
        mb=$(mem); [ -n "$mb" ] && [ "${mb%.*}" -le "$BUDGET_MB" ] && ok "Speicher im Normalzustand: ${mb} MB (Grenze ${BUDGET_MB} MB)" || bad "Speicher im Normalzustand: ${mb:-unbekannt} MB"
        kill "$PID" 2>/dev/null
    else
        bad "Testfassung startet nicht (Leerlauf-Messung)"
    fi
fi
fi
[ "$TEIL" = "logik" ] || scripts/simulate.sh leeren >/dev/null

printf '\n'
if [ "$fail" -eq 0 ]; then echo "ALLE PRÜFUNGEN BESTANDEN$([ "$TEIL" = "alles" ] || echo " (Teil: $TEIL)")"; else echo "$fail PRÜFUNG(EN) FEHLGESCHLAGEN"; fi
exit "$fail"
