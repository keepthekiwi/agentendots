#!/bin/bash
# Entfernt AgentenDots wieder: Hooks aus den Einstellungen, App, Ereignisordner.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "1/3 Remove hooks from ~/.claude/settings.json"
python3 "$ROOT/scripts/settings_hooks.py" remove
python3 "$ROOT/scripts/settings_hooks.py" remove --others || true

if [ -f "$HOME/.codex/hooks.json" ]; then
    echo "    ChatGPT app: remove hooks from ~/.codex/hooks.json"
    python3 "$ROOT/scripts/settings_hooks.py" remove --codex
fi
rm -f "$HOME/.codex/hooks/agentendots.sh"

echo "2/3 Quit and delete the app"
pkill -f "AgentenDots.app/Contents/MacOS/AgentenDots" 2>/dev/null || true
rm -rf "$HOME/Applications/AgentenDots.app"
# Der Leser für Chat und Cowork. Seinen Eintrag unter Bedienungshilfen entfernst du in den Systemeinstellungen.
pkill -f "AgentenDots Leser.app/Contents/MacOS/AgentenDotsLeser" 2>/dev/null || true
rm -rf "$HOME/Applications/AgentenDots Leser.app"

echo "3/3 Delete the event folder"
rm -rf "$HOME/Library/Application Support/AgentenDots" "$HOME/Library/Application Support/AgentenDots-Test"

echo
echo "Removed. Only the sandbox folders ~/Library/Containers/local.agentendots* are left."
echo "They hold the settings of the app. macOS lets you delete them only in the Finder."
echo 'If "Start at login" was on, remove the entry under System Settings > General > Login Items.'
