# Utility Tray

Website: https://honghao.me/utility-tray/ (source in `site/`, published by `.github/workflows/site.yml`).

A macOS menu bar app whose menu is made of plugins. Each plugin is a folder with a `plugin.json` and
scripts; each menu item runs a shell command.

Why an app: macOS privacy permissions (Bluetooth, Dropbox and other cloud folders, Documents, Calendar...)
belong to an app, and a command started by that app is judged as that app. So you allow Utility Tray once,
and every plugin command gets that access, with no Terminal and no typing.

A plugin can add three things:

- **Actions**: menu items that run a command. The first plugin restarts Bluetooth, for the day the keyboard
  will not reconnect but the mouse still works.
- **Jobs**: commands that run on a schedule (daily at a time, every N hours, or cron), with Run now, an
  Auto on/off switch and the last result in the menu.
- **A menu built by a script**: the script prints lines, each line is a menu item. The `processes` plugin
  lists your busiest processes this way; click one to quit it.

The `config-sync` plugin uses the first two: it backs up the folders in a list you write (to Dropbox, another
folder or a server), every night and on a click.

Everything is also in a window: **Settings…** in the menu.

Adding or changing a plugin never needs a rebuild, so macOS never asks again.

## Install

Needs macOS 13 or later on Apple Silicon. Pick one of two ways.

### A. Download a release

1. Get `UtilityTray-vX.Y.Z.zip` from the [latest release](https://github.com/agate/utility-tray/releases/latest)
   and unzip it.
2. Move `UtilityTray.app` to your Applications folder and open it.
3. macOS blocks it the first time, because the app is not notarized by Apple (that needs a paid developer
   account). Allow it once: **System Settings > Privacy & Security**, scroll down, click **Open Anyway**.
   Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/UtilityTray.app`
4. Its icon appears in the menu bar. Click it, choose **Get plugins…**, and install the plugins you want.
5. To start it at every login: **System Settings > General > Login Items**, click **+**, pick Utility Tray.

A zip is built by GitHub Actions from the tagged source (`.github/workflows/release.yml`), so you can check
what you run. After you update to a newer release, macOS may ask for each permission one more time.

### B. Build it yourself

Needs Xcode or the Swift toolchain. This way also starts the app at login for you and restarts it if it
crashes.

```sh
git clone https://github.com/agate/utility-tray.git
cd utility-tray
sh scripts/make-signing-cert.sh   # once: a local signing identity (asks for your login password once)
sh scripts/bundle.sh              # builds build/UtilityTray.app
sh scripts/install.sh             # copies it to ~/Applications, starts it now and at every login
```

`install.sh` also copies this repo's plugins (`plugins/`) into your plugins folder, never overwriting one you
already have. Remove the app with `sh scripts/uninstall.sh`; your plugins, state and log stay.

The first `bundle.sh` after that asks once whether `codesign` may use the key: type your login password and
click **Always Allow**, or it asks again on every build.

Without the signing identity, `bundle.sh` signs ad-hoc and warns: then every rebuild is a new program to
macOS, and it asks for every permission again.

### Permissions

The app declares every privacy permission macOS has, but declaring grants nothing: macOS asks "Allow?" the
first time a plugin uses one. Denied by mistake? System Settings > Privacy & Security, find Utility Tray,
switch it on. Full Disk Access, Accessibility and Screen Recording have no prompt; switch them on there.

## Plugins

Your plugins live in `~/.config/utility-tray/plugins/<id>/`. The app watches that folder: an added, edited
or removed plugin shows up in the menu within 2 seconds.

**New plugins do not run by themselves.** A plugin the app has not seen before appears as
"New plugin: <name> — review…". Review shows what it adds and what it runs; Enable turns it on. An enabled
plugin runs with every permission you have given Utility Tray, so enable only what you have read. Delete a
plugin and add it back, and it is reviewed again.

### plugin.json

```json
{
  "id": "bluetooth-restart",
  "name": "Restart Bluetooth",
  "description": "Turn Bluetooth off and on, for when the keyboard will not connect.",
  "author": "agate",
  "version": "1.0.0",
  "permissions": ["bluetooth"],
  "requires": ["blueutil"],
  "actions": [
    { "title": "Restart Bluetooth", "run": "./restart.sh", "timeout": "30s" }
  ]
}
```

| Field | |
|---|---|
| `id` | Lower-case letters, digits and `-`; must equal the folder name |
| `name` | Shown as the submenu title when the plugin adds more than one item |
| `description`, `author`, `version` | Shown in review |
| `icon` | An [SF Symbol](https://developer.apple.com/sf-symbols/) name such as `keyboard`, shown on the plugin's item in the menu |
| `permissions` | Which privacy permissions it expects, shown in review (informational) |
| `requires` | Commands that must be on PATH; a missing one greys out the actions with a hint |
| `actions` | Menu items |
| `jobs` | Scheduled commands |
| `menu` | A script that prints the plugin's menu |

A plugin needs at least one of `actions`, `jobs` and `menu`.

Each action:

| Field | |
|---|---|
| `title` | The menu item |
| `run` | A command line, run as `/bin/zsh -lc <run>` in the plugin's folder |
| `timeout` | `30s`, `5m`, `1h`; default `60s`. At the timeout the command and everything it started get SIGTERM, then SIGKILL 5 s later |
| `confirm` | `true`: ask before running |
| `terminal` | `true`: run it in a Terminal window instead |
| `okExitCodes` | Exit codes that count as success; default `[0]` |
| `skipExitCodes` | Exit codes that mean "skipped", not a failure |
| `icon` | An SF Symbol name for this item; optional |

Icons: a plugin that adds one item shows that item's `icon`, or the plugin's. A plugin that adds several
shows the plugin's `icon` on its submenu, and each item inside shows only its own. A line printed by a menu
script takes `sfimage=` instead. The app's own items (Settings…, Show log…, Get plugins…, About, Quit) have
no icons. `utility-tray-lint` rejects a name that is not an SF Symbol.

A run gets `UTILITY_TRAY=1`, `UTILITY_TRAY_PLUGIN_DIR`, `UTILITY_TRAY_DATA_DIR` (a writable folder of its
own) and `UTILITY_TRAY_REASON` (`click`, `schedule`, `catch-up`, `retry`, `menu` or `test`). The same action never
runs twice at once. A failed run posts a notification with the first line of stderr.

A run can set its one-line result by printing `UTILITY_TRAY_STATUS: <text>`; the last such line wins. It
shows as the menu item's tooltip ("Last: ... · ok · Bluetooth is on").

### Jobs

```json
"jobs": [
  { "id": "sync", "title": "Sync configs to Dropbox", "run": "sh ~/sync.sh",
    "schedule": "daily 03:17", "timeout": "30m", "skipExitCodes": [2] }
]
```

| Field | |
|---|---|
| `id` | Lower-case letters, digits and `-`; unique inside the plugin |
| `title` | The submenu's title |
| `run`, `okExitCodes`, `skipExitCodes`, `icon` | As for an action |
| `schedule` | `daily 03:17`, `daily 09:00 21:00`, `every 30m`, `every 6h` (5 minutes to 7 days), or a 5-field cron expression such as `0 9 * * 1-5` |
| `timeout` | Default `30m` |

The app itself is the scheduler: it looks once a minute, and again when the Mac wakes (so `every 5m` can be
up to a minute late). A run missed while the Mac slept or the app was closed runs once when it is back
(reason `catch-up`), not once per missed slot.

A job never runs just because it is new: after you add it, change its schedule, or switch it (or its plugin)
back on, it waits for its next slot. If the app dies while a job runs, the job is repeated once at the next
start (reason `retry`), never more than once, so a job that restarts the Mac cannot loop.
Each job's submenu has **Run now**, **Auto** (the schedule on or off) and the last result. The tray icon
shows a warning mark while a job's last run failed.

### A menu built by a script

```json
"menu": { "run": "./menu.sh", "refresh": "on-open" }
```

`refresh` is `on-open` (the default: the script runs each time the menu opens) or a duration such as `5m`
(the script runs when the menu opens, but not again within 5 minutes; nothing runs while the menu is closed).
The script has 10 seconds; a clicked line's command has 60. If the script fails, the menu shows the error
and no items.
The script prints one line per item, `Title | run="./quit.sh 123" confirm="Quit it?" refresh=true`;
`CONTRIBUTING.md` has the whole format.

## Settings window

**Settings…** in the menu opens a window with four tabs:

- **Plugins**: every plugin with an on/off switch and what it adds. **+** makes a simple one (one
  command, optionally on a schedule) without touching a file; a simple plugin is edited the same way, with
  **Run now** to try the command and see its output. A plugin with scripts opens in Finder instead.
- **Permissions**: every macOS privacy permission, whether Utility Tray has it, which plugins say they use
  it, a **Request** button where macOS has a prompt, and a button to the right page of System Settings.
- **Get plugins**: the plugins in this repo. It shows every file of a plugin before you install it, and
  installs exactly those bytes. A plugin with a file that is not plain text cannot be installed from here.
  Installing with that click also enables it.
- **Log**: the last runs and their output.

## Where things are

| | |
|---|---|
| Plugins | `~/.config/utility-tray/plugins/` |
| Settings (optional; `{"catalogURL": "https://..."}` reads Get plugins from another place) | `~/.config/utility-tray/settings.json` |
| Reviewed and switched-off plugins, job switches, last results | `~/Library/Application Support/UtilityTray/state.json` |
| Plugin data folders | `~/Library/Application Support/UtilityTray/data/<id>/` |
| Log (Show log in the menu) | `~/Library/Logs/UtilityTray/utility-tray.log` |

## Develop

```sh
swift test                           # the core logic
swift run utility-tray-lint          # every plugin in plugins/, and that plugins/index.json matches them
sh checks/test_bundle.sh             # the built app's Info.plist and signature
sh checks/test_bluetooth_restart.sh  # the Bluetooth plugin, against a fake blueutil
sh checks/test_processes.sh          # the processes plugin, against processes the check starts itself
sh checks/test_config_sync.sh        # the config-sync plugin, against temp folders
```

To add a plugin for everyone, see `CONTRIBUTING.md`. The design and plans are in `docs/superpowers/`.

The website in `site/` is plain HTML and CSS with no build step. Every visible string is written twice, in
English (`lang="en"`) and Chinese (`lang="zh"`); the drawings in `site/art/` come from `python3 scripts/gen_site_art.py` (the tray icon itself comes from the
icon generator of the honghao.me site). Never edit those SVG files by hand.

## Releases

Publish a release on GitHub (a tag such as `v0.2.0`) and `.github/workflows/release.yml` builds the app with
that version, zips it and attaches `UtilityTray-v0.2.0.zip` to the release. Run the workflow by hand to rebuild
the zip of a release that already exists.

By default the zip is signed ad-hoc. To sign every release with one fixed certificate, so that users keep
their permissions across updates, the repository owner runs `sh scripts/make-release-cert.sh` once: it stores
a self-signed certificate in the repository's Actions secrets.

## License

MIT. See `LICENSE`.
