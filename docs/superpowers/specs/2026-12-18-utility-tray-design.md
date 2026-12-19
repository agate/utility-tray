# Utility Tray: design

Date: 2026-12-18. Status: approved by the user 2026-12-18 (UI mockups: https://claude.ai/artifact/SChpakTQYtgJNiLc2WrAAD).

## Why

macOS has two kinds of permission. File permissions are the usual Unix ones. Privacy permissions (TCC:
Bluetooth, Dropbox and other File Provider folders, Documents, Calendar, and so on) are granted to an *app*, and
a command started by that app is judged as that app. A shell script or a cron job has no app above it, so macOS
either blocks it or asks again every time the program file changes (every Claude Code update, for example).

MacConfigSyncer (an earlier menu bar app, built 2026-12-16) proved the fix for one job: a small
menu bar app with a fixed identity, allowed once, that runs `sync.sh`; `sync.sh` and everything it starts get the
app's access.

Utility Tray is the general version: one menu bar app, allowed once, whose menu is made of plugins. A plugin is
a folder with a manifest and scripts. Adding or changing a plugin never needs a rebuild, so macOS never asks
again.

The first reason it exists: the user's Bluetooth keyboard sometimes does not connect. The mouse still works, so
one click in the menu bar must restart Bluetooth (`blueutil`), with no Terminal and no typing. The second: a few
personal maintenance jobs (find and kill a stuck background process, the daily config sync), like a personal
CleanMyMac.

Other people should be able to add plugins by pull request.

## Goals

1. Click a menu item, a command runs in the background with the app's privacy permissions.
2. Plugins are folders on disk. Adding, changing or removing one takes effect without a rebuild or a restart.
3. A plugin can also run on a schedule (cron-like), with a timeout, no overlap with itself, catch-up after
   sleep, an on/off switch, the last result shown, and a notification on failure.
4. A plugin can build part of the menu at run time (a script prints the items), so a menu can list e.g. the
   current heavy processes and kill the one clicked.
5. A settings window to add and edit simple plugins (name, command, schedule, timeout, ask-first) without
   writing files by hand. It reads and writes the same files an agent or a person would edit.
6. The app's `Info.plist` declares every privacy usage key, so any plugin can trigger the normal macOS "Allow?"
   prompt on first use. Declaring grants nothing and asks nothing at launch.
7. A permissions view: each privacy permission, its status where macOS lets an app read it, a button that
   triggers the prompt where one exists, and a button that opens the right System Settings pane otherwise.
8. The repo carries a catalog of plugins (`plugins/`). Anyone adds one by pull request, following
   `CONTRIBUTING.md`; CI checks every manifest. The app can install a catalog plugin.
9. The config sync becomes a plugin, and MacConfigSyncer is retired.

## Non-goals

- Commands that need an admin password (`sudo`). Without a keyboard they cannot be typed anyway. Later, maybe.
- A plugin store with ratings, accounts, or automatic plugin updates.
- Signing with an Apple Developer ID, notarization, or a Homebrew cask. The app is built locally with an ad-hoc
  signature for now (see Open questions).
- Full SwiftBar/xbar compatibility. The dynamic-menu text format borrows their syntax, so many simple plugins
  port by hand, but dropping in an xbar plugin file unchanged is not promised.
- Windows or Linux.

## Anti-goals (a failure even if it works)

- Adding or changing a plugin needs a rebuild (a rebuild is a new program to macOS: every permission is asked
  again).
- Any permission prompt at app launch. Prompts appear only when a plugin uses something, or when the user clicks
  Request in the permissions view.
- A catalog plugin installed or updated without the user clicking, or installed without first showing its
  scripts and the permissions it says it needs.
- A background run that hangs forever on a prompt or a stuck command.
- The rescue path (Restart Bluetooth) needing the keyboard.

## Constraints

- macOS 13 or later, Apple Silicon (the user's Mac). Swift, SwiftUI for windows, AppKit `NSStatusItem` for the
  menu. No third-party Swift dependencies unless one saves real work.
- Bundle id `me.agate.UtilityTray`. No hardened runtime, not sandboxed (a sandboxed app cannot run arbitrary
  shell commands). Signed with a self-signed code-signing certificate made once in the user's login keychain
  ("Utility Tray Local Signing"), not ad-hoc: macOS ties privacy permissions to the signing identity, so a
  rebuild signed with the same certificate usually keeps them, where an ad-hoc rebuild loses all of them.
  `scripts/bundle.sh` falls back to ad-hoc (with a warning) when the certificate is missing, so contributors can
  build without it. (Builder's call, accepted: creating the certificate is a one-time step the user confirms.)
- Commands run through `/bin/zsh -lc` so the user's PATH (Homebrew in `/opt/homebrew/bin`) works. A plugin's
  working directory is its own folder.
- A rebuild may still cost a round of permission prompts (always with ad-hoc signing), so the app binary should
  change rarely and all behavior that may change often lives in plugins.
- Permissions with no `Info.plist` key (Full Disk Access, Accessibility, Screen Recording, Input Monitoring)
  cannot be prompted for; the permissions view opens their System Settings pane and says what to do.

## Approaches

| | What | Trade-off |
|---|---|---|
| **A (picked by the user)** | Build our own app, borrowing SwiftBar's idea that a script's output can be menu items | Full control of `Info.plist` (Bluetooth), a settings window, and the scheduling MacConfigSyncer already has. More to build |
| B | Use SwiftBar as is | Free, mature, has a plugin repo. But no settings window, no Bluetooth usage key in its `Info.plist` (macOS kills `blueutil` started by it; the only workaround opens a Terminal window), and no documented timeout, catch-up after sleep, or overlap rule |
| C | Cron or launchd jobs plus a launcher like Raycast | Cron has no app identity, so it is blocked from Dropbox; Raycast needs the keyboard |

Scheduling inside approach A: the app schedules runs itself (a timer that checks every minute and on wake), as
MacConfigSyncer does. Rejected: launchd agents per job (every config change rewrites system files; harder to
debug) and cron (no app identity).

Settings storage: the settings window edits the plugin files. Rejected: an app-private database (agents could
not add plugins, Dropbox could not back them up).

## Decided with the user

- Name: Utility Tray. A search found no Mac app by that name.
- Source in `~/workspaces/utility-tray`.
- Approach A, the app does its own scheduling, the settings window edits the same files.
- Declare all privacy usage keys up front; the user allows each one only when it is first needed.
- Others contribute plugins by pull request.
- MacConfigSyncer's sync becomes part of this app.
- Bluetooth rescue restarts all of Bluetooth, even though the mouse is Bluetooth too: the MacBook's built-in
  trackpad is the fallback if both drop. The commands are joined with `;`, not `&&`, so the power-on always runs.
- The repo is public on the user's personal GitHub account (`agate`). Others build from source; no signed
  download.

## The design

### Plugin

A plugin is a folder. Its manifest is `plugin.json`:

```json
{
  "id": "bluetooth-restart",
  "name": "Restart Bluetooth",
  "description": "Turn Bluetooth off and on, for when the keyboard will not connect.",
  "author": "agate",
  "version": "1.0.0",
  "icon": "keyboard",
  "permissions": ["bluetooth"],
  "requires": ["blueutil"],
  "actions": [
    { "title": "Restart Bluetooth", "run": "./restart.sh", "timeout": "30s" }
  ]
}
```

- `actions`: menu items. Each has `title`, `run` (a command line, run in the plugin folder), optional
  `timeout` (default 60s), `confirm` (ask before running), `terminal` (run in a Terminal window instead).
- `jobs`: scheduled runs. Each has `id`, `title`, `run`, `schedule`, optional `timeout` (default 30m). A job also
  appears in the menu with Run now, its on/off switch, and its last result.
- `menu`: optional dynamic part: `{ "run": "./menu.sh", "refresh": "on-open" | "5m" }`. The script prints menu
  lines (format below); they appear under the plugin's submenu.
- `okExitCodes` (on an action or job, optional, default `[0]`): exit codes that count as success. Any other
  code is a failure. `skipExitCodes` (optional): codes that mean "skipped, not a failure" (logged, icon unchanged).
- `permissions`: which privacy permissions the plugin expects (shown before install and in the permissions view).
  Informational: the app's declared keys cover all of them.
- `requires`: commands that must be on PATH; a missing one shows as a disabled item with a hint
  (e.g. `brew install blueutil`).
- `settings` (optional, later): values the user fills in, passed as environment variables.

Schedule strings: `daily HH:MM [HH:MM ...]`, `every N(m|h)` (at least 5m), or a 5-field cron expression.

A run can set the one-line result shown in the menu ("Last: today 03:17, 5 of 5 OK") by printing a line
`UTILITY_TRAY_STATUS: <text>` to stdout; the last such line wins. Without one, the result is OK or the exit code.

Runs get environment variables: `UTILITY_TRAY=1`, `UTILITY_TRAY_PLUGIN_DIR`, `UTILITY_TRAY_DATA_DIR` (a writable
folder per plugin), `UTILITY_TRAY_REASON` (`click`, `schedule`, `catch-up`, `menu`).

### Dynamic menu lines

One item per line, SwiftBar-like: `Title | key=value key=value`. `---` is a separator. A line starting with
`--` is a child of the line above (a submenu). Keys: `run` (a command line, run in the plugin folder), `confirm`
(text of the question), `terminal=true`, `refresh=true` (rebuild the menu after), `disabled=true`, `color`,
`sfimage` (an SF Symbol name), `tooltip`. The menu script has a 10s timeout; on failure the submenu shows the
error.

### Where things live

- The repo's catalog: `plugins/<id>/` in the source tree.
- The user's installed plugins: `~/.config/utility-tray/plugins/<id>/` (short, easy for agents to edit). The
  app watches this folder and reloads within 2 seconds of a change.
- **Trust gate.** Whatever runs from this folder gets every permission the user granted the app, so a plugin the
  app has never seen does not run by itself. It appears in the menu under "New plugin: <name> — review…";
  review shows its manifest, scripts and `permissions`, and Enable turns it on. Until then none of its actions,
  menu script or jobs run. Plugins made in the settings window or installed from the catalog with a click are
  enabled by that click. Enabled ids live in `state.json`. (Our call; later hardening could re-ask when an
  enabled plugin's files change.) A plugin with a bad manifest shows as one
  disabled item with the error and does not stop the others.
- App state (job on/off, last runs): `~/Library/Application Support/UtilityTray/state.json`.
- Log: `~/Library/Logs/UtilityTray/` (one file, rotated): every run's start, output, exit code, duration.

### Running

One runner for clicks, jobs, and menu scripts: start `/bin/zsh -lc <run>` in the plugin folder with the
environment above; collect stdout and stderr; stop it (SIGTERM, then SIGKILL after 5s) at its timeout; log it.
The same action or job never runs twice at once: a second start while one runs is refused and said so. Different
plugins run in parallel. A failed click shows a notification with the first line of stderr. A failed job turns
the icon into a warning state until the next good run.

Scheduling: port MacConfigSyncer's logic (`src/Core.swift`): a timer checks every minute and on wake; a run
missed while asleep or while the app was off runs once soon after; a job switched off still runs on Run now.

### Menu

```
Restart Bluetooth
Processes            ▸  (dynamic: heavy processes, click one to quit it)
Config sync          ▸  Run now / Auto: daily 03:17 ✓ / Last: today 03:17, OK
──────────
Settings…  (plugins, permissions)
Show log…
Get plugins…
Quit
```

The status item icon is drawn in code (a template image). Starts at login (a login launchd job, as
MacConfigSyncer's `install.sh` does); restarts itself after a crash.

### Settings window

Two tabs.

- **Plugins**: list on the left (installed plugins, enabled checkbox each), details on the right. For a simple
  plugin (only actions and jobs) the details are an editor: name, command, schedule (picker: none, daily at,
  every), timeout, ask first, Run now with its output shown below. Save writes `plugin.json`. A plugin with a
  dynamic menu or extra scripts shows its manifest read-only with "Open folder". "+" makes a new simple plugin.
- **Permissions**: every privacy permission, with status where macOS reports it (Bluetooth, notifications,
  Accessibility, Calendar, Contacts, Camera, Microphone, Location...), a Request button where a prompt exists,
  and Open System Settings for the rest. Lists which plugins say they need each one.

### Info.plist privacy keys

All `NS*UsageDescription` keys macOS has for a Mac app, each with a one-line reason ("A plugin you installed
uses Bluetooth."), at least: Bluetooth, AppleEvents, Calendars (and full access), Reminders (and full access),
Contacts, Camera, Microphone, Location, Photo Library, Speech Recognition, Desktop, Documents, Downloads,
Removable Volumes, Network Volumes, File Provider domains (Dropbox), Local Network. The builder checks the
current list in Apple's docs.

### Catalog and contributions

- `plugins/<id>/plugin.json` plus scripts, one folder per plugin, in this repo.
- `CONTRIBUTING.md`: how to write a plugin, the manifest fields, the menu line format, the review rules (no
  network downloads at run time without saying so, no `sudo`, `permissions` filled in honestly).
- CI (GitHub Actions): validate every manifest against a JSON Schema (`schema/plugin.schema.json`), run
  `shellcheck` on shell scripts, check ids are unique and match folder names.
- Get plugins…: the app reads `plugins/index.json` (generated by CI) from the repo on GitHub (default
  `https://github.com/agate/utility-tray`, overridable by a `catalogURL` in `~/.config/utility-tray/settings.json`
  so moving the repo needs no rebuild), shows each plugin
  with its description, permissions, and scripts, and Install copies the folder into the user's plugins folder.
  Nothing installs or updates without a click.

### Starter plugins

1. `bluetooth-restart`: `blueutil -p 0; sleep 1; blueutil -p 1` (joined with `;` so the power-on always runs),
   with a check that `blueutil` exists. The script also traps SIGTERM to run `blueutil -p 1` before it exits, so
   a timeout kill does not leave Bluetooth off.
2. `processes`: dynamic menu of the top 10 processes by CPU and by memory (from `ps`); click one, confirm, it
   gets SIGTERM, then SIGKILL after 5s if still there. Detecting "not responding" apps is left out: no public
   API reports it.
3. `config-sync`: a job that runs its own `sync.sh` on its schedule, with Run now,
   an action that opens `sync.conf`, and an action that runs `sync.sh --check`. Our calls:
   - `sync.sh` and `sync.conf` stay in Dropbox (the new-Mac story needs them there).
   - The schedule moves to the plugin's `plugin.json`; the `schedule` line is removed from `sync.conf`, and
     `sync.sh` ignores one if present.
   - `sync.sh` prints `UTILITY_TRAY_STATUS: n of m OK`; its exit 2 (another run holds the lock) is a
     `skipExitCodes` entry.
   - Dropped on purpose: checking `sync.conf` on every save, and the per-line green/red log view. The log window
     shows the raw output instead.
   - `sync.conf` gets a line that backs up `~/.config/utility-tray/` to Dropbox.
   - This plugin is local only (it names a personal Dropbox path): `scripts/install.sh` seeds it; it is not in
     the public catalog.
   After it works, MacConfigSyncer's `uninstall.sh` removes the old app.

### Build and install

SwiftPM package: `UtilityTrayCore` (no AppKit: manifests, schedules, menu-line parser, runner, state) and
`UtilityTray` (the app). `scripts/bundle.sh` makes `build/UtilityTray.app` (Info.plist, ad-hoc signature);
`scripts/install.sh` copies it to `~/Applications`, writes the login job, and starts it. Rebuilding warns that
macOS will ask for permissions again.

### Phases

1. Core and menu: manifests, actions, runner, log, Info.plist keys, bundle and install, `bluetooth-restart`.
   After this phase the keyboard rescue works.
2. Jobs and dynamic menus: scheduling, notifications, log window, `processes`, `config-sync`.
3. Settings window: plugin editor and permissions view.
4. Catalog: schema, CI, `CONTRIBUTING.md`, Get plugins…; retire MacConfigSyncer.

### Tests

Core logic is unit-tested (`swift test`): manifest parsing and errors, schedule next-run and catch-up, menu-line
parsing, runner timeout and no-overlap (with real child processes), state load and save. The built app gets a
smoke test script, as MacConfigSyncer's `tests/test_app.sh` does.

## Left to the builder

- Exact Swift types, file split, icon drawing, log rotation size.
- The JSON Schema details beyond the fields above.
- Whether the folder watcher uses FSEvents or a polling timer.

## Open questions

None. Distribution (build from source) and the repo (public, personal account `agate`) were answered on
2026-12-18.
