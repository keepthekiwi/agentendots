#!/usr/bin/env python3
"""Trägt die AgentenDots-Hooks in die Claude-Code-Einstellungen ein oder entfernt sie wieder.

    settings_hooks.py add    [--file PFAD]
    settings_hooks.py remove [--file PFAD]
    settings_hooks.py status [--file PFAD]

Mit --others statt --file gilt der Befehl für alle weiteren Claude-Ordner im Benutzerordner (siehe other_files).

Regeln:
- Fremde Einträge bleiben unverändert. Es wird nur ergänzt bzw. nur Eigenes entfernt.
- Ist die Datei kein gültiges JSON, wird nichts geschrieben.
- Vor jeder Änderung entsteht eine Sicherungskopie daneben.
- Geschrieben wird erst in eine Zwischendatei, dann wird sie in einem Schritt ersetzt.
"""
import glob
import json
import os
import shutil
import sys
import tempfile
import time

MARKER = "Application Support/AgentenDots/hook.sh"
COMMAND = '"$HOME/Library/Application Support/AgentenDots/hook.sh"'
EVENTS = [
    "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
    "PermissionRequest", "PermissionDenied", "Notification",
    "Stop", "StopFailure", "Interrupt", "Elicitation", "ElicitationResult", "SessionEnd",
    "SubagentStart", "SubagentStop",
]

# Mit --codex gilt alles für die ChatGPT-App (Codex): Datei ~/.codex/hooks.json.
# Dort steht ein kleines Startskript ohne Leerzeichen im Pfad, das unser Hook-Skript mit "codex" aufruft.
CODEX_MARKER = ".codex/hooks/agentendots.sh"
CODEX_EVENTS = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "Interrupt", "SessionEnd"]


def use_codex():
    global MARKER, COMMAND, EVENTS
    MARKER = CODEX_MARKER
    COMMAND = os.path.expanduser("~/.codex/hooks/agentendots.sh")
    EVENTS = CODEX_EVENTS


# Die ChatGPT-App erlaubt für diese beiden Ereignisse höchstens wenige Sekunden und keinen Hintergrund-Modus.
CODEX_SHORT_EVENTS = {"SessionEnd", "Interrupt"}


def other_files():
    """Einstellungsdateien weiterer Claude-Ordner, zum Beispiel ~/.claude_openrouter.

    T3 Code startet Claude für andere Anbieter mit einem eigenen Ordner (CLAUDE_CONFIG_DIR). Hooks aus ~/.claude gelten
    dort nicht. Es zählen nur echte Ordner, die Claude Code schon benutzt hat (sie enthalten .claude.json).
    """
    home = os.path.expanduser("~")
    folders = sorted(glob.glob(os.path.join(home, ".claude_*")) + glob.glob(os.path.join(home, ".claude-*")))
    files = [os.path.join(f, "settings.json") for f in folders
             if os.path.isdir(f) and not os.path.islink(f) and os.path.isfile(os.path.join(f, ".claude.json"))]
    # Ein Verweis führt womöglich auf die Hauptdatei, dort stehen die Hooks schon.
    return [f for f in files if not os.path.islink(f)]


def our_entry(event=None):
    # async: läuft im Hintergrund und kann den Agenten nicht aufhalten. timeout: Sicherheitsnetz in Sekunden.
    if MARKER == CODEX_MARKER and event in CODEX_SHORT_EVENTS:
        return {"hooks": [{"type": "command", "command": COMMAND, "timeout": 1}]}
    return {"hooks": [{"type": "command", "command": COMMAND, "async": True, "timeout": 5}]}


def is_ours(entry):
    if not isinstance(entry, dict):
        return False
    hooks = entry.get("hooks")
    if not isinstance(hooks, list):
        return False
    return any(isinstance(h, dict) and MARKER in str(h.get("command", "")) for h in hooks)


def load(path):
    if not os.path.exists(path):
        return {}, False
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    if not text.strip():
        return {}, True
    data = json.loads(text)
    if not isinstance(data, dict):
        raise ValueError("Die Einstellungsdatei enthält kein JSON-Objekt")
    return data, True


def save(path, data, existed):
    folder = os.path.dirname(path) or "."
    os.makedirs(folder, exist_ok=True)
    if existed:
        backup = f"{path}.agentendots-sicherung-{time.strftime('%Y%m%d-%H%M%S')}"
        shutil.copy2(path, backup)
        print(f"Backup: {backup}")
    fd, tmp = tempfile.mkstemp(prefix=".settings-", suffix=".tmp", dir=folder)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        if existed:
            shutil.copymode(path, tmp)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def add(data):
    hooks = data.setdefault("hooks", {})
    if not isinstance(hooks, dict):
        raise ValueError('Der Eintrag "hooks" ist kein Objekt')
    changed = False
    for event in EVENTS:
        entries = hooks.setdefault(event, [])
        if not isinstance(entries, list):
            raise ValueError(f'Der Eintrag "hooks.{event}" ist keine Liste')
        wanted = our_entry(event)
        ours = [e for e in entries if is_ours(e)]
        if ours == [wanted]:
            continue
        # Fehlt der Eintrag oder ist er veraltet: eigenen Eintrag ersetzen, fremde bleiben an ihrem Platz.
        hooks[event] = [e for e in entries if not is_ours(e)] + [wanted]
        changed = True
    return changed


def remove(data):
    hooks = data.get("hooks")
    if not isinstance(hooks, dict):
        return False
    changed = False
    for event in list(hooks.keys()):
        entries = hooks[event]
        if not isinstance(entries, list):
            continue
        kept = [e for e in entries if not is_ours(e)]
        if len(kept) != len(entries):
            changed = True
            if kept:
                hooks[event] = kept
            else:
                del hooks[event]
    if changed and not hooks:
        del data["hooks"]
    return changed


def status(data):
    hooks = data.get("hooks") if isinstance(data.get("hooks"), dict) else {}
    return [e for e in EVENTS if any(is_ours(x) for x in hooks.get(e, []) if isinstance(hooks.get(e), list))]


def main(argv):
    if len(argv) < 2 or argv[1] not in ("add", "remove", "status"):
        print(__doc__)
        return 2
    if "--others" in argv:
        # Eine unlesbare Datei hält die übrigen nicht auf.
        results = []
        for file in other_files():
            if argv[1] == "remove" and not os.path.exists(file):
                continue
            print(f"{file}:")
            results.append(main([argv[0], argv[1], "--file", file]))
        return max(results, default=0)
    path = os.path.expanduser("~/.claude/settings.json")
    if "--codex" in argv:
        use_codex()
        path = os.path.expanduser("~/.codex/hooks.json")
    if "--file" in argv:
        path = argv[argv.index("--file") + 1]
    try:
        data, existed = load(path)
    except (ValueError, OSError) as e:
        print(f"Stopped, nothing changed: {path} is not readable ({e})", file=sys.stderr)
        return 1

    if argv[1] == "status":
        present = status(data)
        print(f"{len(present)} of {len(EVENTS)} hooks present")
        return 0 if len(present) == len(EVENTS) else 3

    try:
        changed = add(data) if argv[1] == "add" else remove(data)
    except ValueError as e:
        print(f"Stopped, nothing changed: {e}", file=sys.stderr)
        return 1
    if not changed:
        print("Nothing to do")
        return 0
    save(path, data, existed)
    print("Hooks added" if argv[1] == "add" else "Hooks removed")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
