# AgentenDots

**Sieh, welcher Agent dich braucht.**

[Website](https://keepthekiwi.github.io/agentendots/) | [English](README.md)

AgentenDots zeigt für jede Sitzung von Claude und ChatGPT einen Punkt, neben der Kamera deines Macs oder auf dem Schreibtisch. Ein Klick auf den Punkt bringt dich zur Sitzung.

![Die offene Liste: fünf Sitzungen, geordnet unter den Linien „Kunden“ und „Eigene Projekte“](docs/img/liste-de.webp)

- **Gelb:** Der Agent arbeitet.
- **Orange mit Ring:** Er wartet auf dich, weil er eine Frage hat oder eine Freigabe braucht.
- **Grün:** Er ist fertig. Nach 15 ruhigen Minuten wird der Punkt grau. Die Zeit kannst du ändern.

Fährst du mit der Maus auf die Punkte, öffnet sich die Liste.

## Was du damit machen kannst

- **Mit Linien ordnen.** Lass die Maus zwischen zwei Sitzungen stehen, bis eine Linie erscheint, und klick sie an. Tipp einen Namen ein und drück Enter. Ohne Namen bleibt es eine schlichte Linie. Mit einem Doppelklick benennst du sie um, durch Ziehen verschiebst du sie, und das × entfernt sie. Sind die Sitzungen unter ihr geschlossen, verschwindet sie von selbst. Sitzungen, die du noch nicht einsortiert hast, sammeln sich ganz unten unter einer Linie „Neu“.
- **Reihenfolge ändern.** Zieh Sitzungen nach oben oder unten.
- **Bescheid bekommen.** Klick mit der rechten Maustaste auf einen Punkt. Ein lila Ring heißt jedes Mal, zwei Ringe heißen einmal. Ist die Sitzung fertig, erscheint neben der Kamera „ready“.
- **Sitzungen umbenennen.** Doppelklick auf den Namen. Das geht bei Claude-Code-Sitzungen in der Claude-App, die den neuen Namen innerhalb etwa einer halben Minute übernimmt.
- **Mehr über eine Sitzung sehen.** In der offenen Liste stehen die App, das Modell, die Reasoning-Stufe und wie voll das Kontextfenster ist (100 % sind 1 Million Tokens). Gibt es Subagenten, zeigt die Maus auf der Zeile sie samt Laufzeit.
- **Punkte ausblenden.** Klick auf das Auge. Mit der rechten Maustaste wählst du, wie lange und auf welchen Bildschirmen.
- **Einen Bildschirm schwarz machen.** Hast du zwei Bildschirme, klick auf das Bildschirm-Symbol: Der zweite wird schwarz, nur die Punkte bleiben. Wählst du eine Sitzung, wird er wieder hell, bis du ihn 10 Sekunden nicht benutzt. Mit der rechten Maustaste wählst du Bildschirm und Wartezeit.
- **Nach dem Mac sehen.** Arbeitsspeicher, Temperatur und freier Speicherplatz stehen unten in der Liste.

Fast alles davon lässt sich in den Einstellungen abschalten (Zahnrad in der offenen Liste). Dort stellst du auch die Sprache auf Deutsch um.

## Welche Sitzungen erscheinen

| Wo | Was du wissen solltest |
|---|---|
| Claude-App, Modus „Code“ | Ein Klick auf den Punkt öffnet die Sitzung. |
| Claude Code in VS Code | Erweiterung und eingebautes Terminal. Ein Klick öffnet den Projektordner. |
| ChatGPT-App | Der Agent (Codex). Bestätige die Hooks einmal in der ChatGPT-App unter Einstellungen > Hooks. |
| T3 Code | Alle Unterhaltungen teilen sich eine Zeile. Mit der Maus darauf siehst du sie einzeln. Die Zeile steht am Ende der Liste, unter einer Trennlinie „T3“. Nur „Neu“ kommt noch danach. |
| Claude Chat und Cowork (Beta) | Anfangs aus. Das Auslesen klappt noch nicht zuverlässig und braucht die Bedienungshilfen. |

Claude-Code-Sitzungen in anderen Terminals erscheinen nicht.

## Voraussetzungen

- macOS 15 oder neuer. Getestet mit macOS 27 auf Apple-Chips, nicht auf Intel-Macs.
- Swift 6.2 oder neuer, aus Xcode 26 oder den Command Line Tools (`xcode-select --install`).

Auf Bildschirmen ohne Kamera-Aussparung funktioniert es auch.

## Installieren

```bash
git clone https://github.com/keepthekiwi/agentendots.git
cd agentendots
scripts/install.sh
```

Das Skript baut zwei Apps und legt sie in `~/Applications`. Es erstellt den Ordner `~/Library/Application Support/AgentenDots` und trägt Hooks in `~/.claude/settings.json` ein, ebenso in dieselbe Datei weiterer Claude-Code-Ordner wie `~/.claude_openrouter`, die T3 Code für andere Anbieter nutzt. Nutzt du die ChatGPT-App, kommen außerdem Hooks in `~/.codex/hooks.json` und ein Startskript in `~/.codex/hooks` dazu. Deine eigenen Einträge bleiben, wie sie sind, und von jeder Einstellungsdatei entsteht vorher daneben eine Sicherungskopie.

Sitzungen, die schon laufen, erscheinen mit ihrer nächsten Aktivität. Für eine neue Version gib `git pull` ein und starte `scripts/install.sh` noch einmal.

`scripts/uninstall.sh` entfernt die Apps, die Hooks und die Daten. Die Einstellungen der App bleiben in `~/Library/Containers`. Dort lässt macOS das Löschen nur im Finder zu.

## Die zweite App

„AgentenDots Leser“ ist eine eigene kleine App für die Funktionen, die eine Erlaubnis für die Bedienungshilfen brauchen. Nutzt du sie nicht, musst du ihr nichts erlauben. Das sind:

- Chat und Cowork
- aktiven Claude-Sitzungen ein eigenes Fenster geben
- dieses Fenster zusammen mit dem Punkt schließen
- Fenster aufräumen

Alle sind aus, bis du sie einschaltest. Erlaube dann „AgentenDots Leser“ unter Systemeinstellungen > Datenschutz & Sicherheit > Bedienungshilfen. In macOS 27 heißt die Seite „Umgehen von Schutzfunktionen für System und Apps“. Ändert ein Update den Leser, musst du ihn neu erlauben.

## Datenschutz

AgentenDots hat kein Konto, kein Tracking und keine Update-Prüfung. Die Haupt-App läuft in Apples App-Sandbox und darf nicht ins Netz. Der Leser und das Hook-Skript laufen außerhalb der Sandbox, öffnen aber ebenfalls keine Verbindungen.

Das Hook-Skript `hook/hook.sh` schreibt für jedes Ereignis eine Zeile in `~/Library/Application Support/AgentenDots/events.log`, die nur dein Benutzerkonto lesen kann. Darin stehen:

- Uhrzeit und Name des Ereignisses und warum eine Sitzung endete
- die Kennungen der Sitzung und ihrer Subagenten
- der Name des benutzten Tools, etwa „Bash“, aber nicht, was es tun sollte
- Art und Kurzbeschreibung eines Subagenten
- die Zahl der Hintergrundaufgaben und ob eine Frage offen ist
- wie voll das Kontextfenster ist, das Modell und die Reasoning-Stufe
- die App, in der die Sitzung läuft, bei VS Code, T3 Code und ChatGPT auch der Projektordner

Modell und Füllstand liest das Skript aus dem Protokoll der Sitzung. Deine Eingaben, die Antworten und Dateiinhalte speichert es nie.

Für die Titel liest die App die Sitzungsdateien der Claude-App. Benennst du eine Sitzung um, schreibt ein kleiner Helfer den neuen Namen nach `~/.claude/projects`, so wie es `/rename` in Claude Code macht.

## Gut zu wissen

AgentenDots ist ein privates Projekt und gehört nicht zu Anthropic oder OpenAI. Es nutzt Links, Dateien und Menüs ihrer Apps, die nicht dokumentiert sind. Nach einem Update dieser Apps kann deshalb etwas nicht mehr gehen. [Melde es dann bitte auf GitHub](https://github.com/keepthekiwi/agentendots/issues).

## Für Entwickler

AgentenDots ist in Swift mit AppKit geschrieben und braucht keine weiteren Pakete. `swift test` startet die Tests der Logik, `scripts/check.sh` prüft zusätzlich eine Testfassung der App mit simulierten Sitzungen. Die Kommentare im Code sind auf Deutsch.

## Danke sagen

AgentenDots ist kostenlos. Wenn es dir hilft, freue ich mich über einen Stern auf GitHub oder [einen Kaffee über PayPal](https://paypal.me/keepthekiwi).

## Lizenz

[GPL-3.0](LICENSE)
