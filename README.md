# AgentenDots

**See which agent needs you.**

[Website](https://keepthekiwi.github.io/agentendots/) | [Deutsch](README.de.md)

AgentenDots shows a dot for every Claude and ChatGPT session, next to your Mac’s camera or on the desktop. Click a dot to go to that session.

![The open list: five sessions, sorted under the lines “Clients” and “Own projects”](docs/img/liste-en.webp)

- **Yellow:** the agent is working.
- **Orange with a ring:** it’s waiting for you, because it has a question or needs permission.
- **Green:** it’s done. After 15 quiet minutes the dot turns gray. You can change the time.

Move the mouse to the dots to open the list.

## What you can do

- **Sort with lines.** Rest the mouse between two sessions until a line appears, then click it. Type a name and press Enter, or just press Enter for a plain line. Double-click a line to rename it, drag it to move it, and click its × to remove it. A line disappears once the sessions below it are closed. Sessions you have not sorted yet collect at the very bottom, under a line named “New”.
- **Change the order.** Drag sessions up or down.
- **Get told when it’s done.** Right-click a dot. One purple ring means every time, two rings mean once. When the session is done, “ready” appears next to the camera.
- **Rename sessions.** Double-click the name. This works for Claude Code sessions in the Claude app, which picks up the new name within about half a minute.
- **See more about a session.** The open list shows the app it runs in, the model, the reasoning effort and how full the context window is (100% is 1 million tokens). If there are subagents, hover over the row to see them with their running times.
- **Hide the dots.** Click the eye. Right-click it to choose for how long and on which displays.
- **Turn a display black.** With two displays, click the screen icon and the second one goes black, dots excepted. Pick a session and it lights up again, until you stop using that display for 10 seconds. Right-click to choose the display and the delay.
- **Check on your Mac.** Memory, temperature and free disk space are at the bottom of the list.

Almost all of this can be switched off in the settings (the gear in the open list). The interface is in English or German.

## Which sessions appear

| Where | What to know |
|---|---|
| Claude app, Code mode | Click a dot to open the session. |
| Claude Code in VS Code | The extension and the built-in terminal. Click a dot to open the project folder. |
| ChatGPT app | The agent (Codex). Confirm the hooks once in the ChatGPT app under Settings > Hooks. |
| T3 Code | All conversations share one row. Hover over it to see them one by one. The row stays at the end of the list, under a divider named “T3”. Only “New” comes after it. |
| Claude Chat and Cowork (beta) | Off by default. Reading them isn’t reliable yet and needs the Accessibility permission. |

Claude Code sessions in other terminals don’t appear.

## Requirements

- macOS 15 or later. Tested on macOS 27 with Apple silicon, not on Intel Macs.
- Swift 6.2 or later, from Xcode 26 or its Command Line Tools (`xcode-select --install`).

It also works on displays without a camera notch.

## Install

```bash
git clone https://github.com/keepthekiwi/agentendots.git
cd agentendots
scripts/install.sh
```

The script builds two apps and puts them in `~/Applications`. It creates `~/Library/Application Support/AgentenDots` and adds hooks to `~/.claude/settings.json`, and to the same file in other Claude Code folders such as `~/.claude_openrouter`, which T3 Code uses for other providers. If you use the ChatGPT app, it also adds hooks to `~/.codex/hooks.json` and a start script to `~/.codex/hooks`. Your own entries stay as they are, and each settings file is backed up next to the original first.

Sessions that are already running appear with their next activity. To update, run `git pull` and `scripts/install.sh` again.

`scripts/uninstall.sh` removes the apps, the hooks and the data. The app’s settings stay in `~/Library/Containers`, where macOS only lets you delete them in the Finder.

## The second app

“AgentenDots Leser” (German for “reader”) is a separate small app for the features that need the Accessibility permission. If you don’t use them, you don’t have to give it any permission. They are:

- Chat and Cowork
- giving active Claude sessions their own window
- closing that window along with the dot
- tidying up windows

All of them are off until you turn them on. Then allow “AgentenDots Leser” under System Settings > Privacy & Security > Accessibility. In macOS 27 this page has a longer name about bypassing protections for system and apps. After an update that changes the reader, you have to allow it again.

## Privacy

AgentenDots has no account, no tracking and no update check. The main app runs in Apple’s app sandbox without permission to go online. The reader and the hook script run outside the sandbox and don’t open any connections either.

For each event, the hook script `hook/hook.sh` writes one line to `~/Library/Application Support/AgentenDots/events.log`, readable only by your user account. It contains:

- the time and the name of the event, and why a session ended
- the IDs of the session and its subagents
- the name of the tool in use, such as “Bash”, but not what it was asked to do
- the type and short description of a subagent
- the number of background tasks, and whether a question is open
- how full the context window is, the model and the reasoning effort
- which app the session runs in, and for VS Code, T3 Code and ChatGPT the project folder

The script reads the session’s own log to get the model and the context window. It never saves your prompts, the answers or the contents of files.

The app also reads the session files of the Claude app to show the titles. When you rename a session, a small helper writes the new name to `~/.claude/projects`, the same way `/rename` does in Claude Code.

## Good to know

AgentenDots is a personal project and has no connection to Anthropic or OpenAI. It uses links, files and menus of their apps that aren’t documented, so an update of those apps can break things. If that happens, please [open an issue](https://github.com/keepthekiwi/agentendots/issues).

## For developers

AgentenDots uses Swift and AppKit and has no dependencies. `swift test` runs the unit tests, and `scripts/check.sh` also checks a test version of the app with simulated sessions. The code comments are in German.

## Say thanks

AgentenDots is free. If it helps you, I’d be happy about a star on GitHub or [a coffee through PayPal](https://paypal.me/keepthekiwi).

## License

[GPL-3.0](LICENSE)
