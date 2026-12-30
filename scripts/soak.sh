#!/bin/bash
# Dauerlauf: schickt minutenlang simulierte Ereignisse an die Testfassung und misst alle 5 Sekunden den Speicher.
# Schlägt fehl, wenn der Speicher nach der Einschwingphase um mehr als 3 MB wächst
# oder zu irgendeinem Zeitpunkt über der Grenze von 30 MB liegt (auch kurze Spitzen zählen).
#   scripts/soak.sh [Minuten]   (Standard: 5)
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MIN="${1:-5}"
APP=build/AgentenDotsTest.app
[ -d "$APP" ] || scripts/build-app.sh test >/dev/null

pkill -f "AgentenDotsTest.app/Contents/MacOS" 2>/dev/null; sleep 0.3
scripts/simulate.sh leeren >/dev/null
# "--ohne-maus": Die Insel der Testfassung liegt genau über der echten Insel. Ohne den Schalter klappt sie mit auf,
# sobald die Maus über der echten Insel steht, und der Dauerlauf misst dann die offene Liste statt der zugeklappten Insel.
open -g "$APP" --args --ohne-maus
sleep 2
PID=$(pgrep -f "AgentenDotsTest.app/Contents/MacOS" | head -1)
[ -n "$PID" ] || { echo "Testfassung startet nicht"; exit 1; }

scripts/simulate.sh dauer $(( MIN * 60 )) >"$ROOT/build/soak-events.txt" 2>&1 &
SIM=$!
mem() { footprint -p "$PID" 2>/dev/null | awk '/phys_footprint:/ {print $2; exit}'; }

echo "Dauerlauf $MIN Minuten, PID $PID"
printf '%8s  %10s\n' "Sekunde" "Speicher"
samples=()
STEPS=$(( MIN * 12 ))
sleep 5
for i in $(seq 1 "$STEPS"); do
    m=$(mem)
    [ -n "$m" ] || { echo "App ist abgestürzt oder beendet"; kill "$SIM" 2>/dev/null; exit 1; }
    samples+=("$m")
    [ $(( i % 6 )) -eq 0 ] && printf '%8s  %7s MB\n' $(( i * 5 )) "$m"
    [ "$i" -lt "$STEPS" ] && sleep 5
done
wait "$SIM" 2>/dev/null
cat "$ROOT/build/soak-events.txt"
conns=$(lsof -a -i -p "$PID" 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')
cpu=$(ps -p "$PID" -o %cpu= | tr -d ' ')
kill "$PID" 2>/dev/null
scripts/simulate.sh leeren >/dev/null

base=${samples[2]:-${samples[0]}}
last=${samples[${#samples[@]}-1]}
growth=$(python3 -c "print(round(float('$last') - float('$base'), 1))")
peak=$(python3 -c "print(max(float(x) for x in '${samples[*]}'.split()))")
echo "Höchstwert: $peak MB, Wachstum nach der Einschwingphase: $growth MB, Netzwerkverbindungen: $conns, CPU am Ende: $cpu %"
python3 -c "import sys; sys.exit(0 if float('$growth') <= 3 and float('$peak') <= 30 and '$conns' == '0' else 1)" && echo "DAUERLAUF BESTANDEN" || { echo "DAUERLAUF FEHLGESCHLAGEN"; exit 1; }
