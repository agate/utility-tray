# Adding a plugin

A plugin is a folder `plugins/<id>/` with a `plugin.json` and, usually, a script or two. Add one by pull
request. Once it is merged, everyone sees it in **Get plugins…**.

## Steps

1. Copy `plugins/bluetooth-restart/` (a plain action) or `plugins/processes/` (a menu built by a script) to
   `plugins/<your-id>/` and edit it. `README.md` lists every `plugin.json` field.
2. Try it for real: copy the folder to `~/.config/utility-tray/plugins/<your-id>/`, then review and enable it
   from the menu.
3. Run `swift run utility-tray-lint --write`. It checks every plugin with the same parser the app uses, and
   rewrites `plugins/index.json` (the list Get plugins… reads). Commit that file too.
4. Run `swift test` and `shellcheck plugins/<your-id>/*.sh`.
5. Open the pull request. CI runs the same checks.

`schema/plugin.schema.json` gives your editor completion and catches most mistakes while you type.

## Rules a plugin must follow

A plugin runs with every privacy permission the user has given Utility Tray, so the review is strict.

- **No `sudo`**, and nothing that asks for an administrator password.
- **Honest `permissions`.** List every privacy permission the scripts touch (`bluetooth`, `dropbox`,
  `documents`, `calendar`, `automation`...). The user reads this list before enabling.
- **Honest `requires`.** List every command that is not part of macOS (`blueutil`, `jq`...). Do not install
  anything for the user.
- **No hidden downloads.** A script must not fetch and run code. If it talks to the network at all, the
  `description` says to where and why.
- **Small and readable.** The user reads every file before enabling. Plain `sh`, no minified or encoded text,
  no binaries (Get plugins refuses a file that is not plain text), no hidden files, no symlinks.
- **Leave things as you found them.** If a script turns something off, a `trap` turns it back on, also when
  the script is killed at its timeout (see `plugins/bluetooth-restart/restart.sh`).
- **Stay in your folders.** Write only to `$UTILITY_TRAY_DATA_DIR`, or to what the plugin is plainly for.
- **Destructive items ask first**: `"confirm": true` on an action, `confirm="..."` on a menu line.
- **A check for anything non-trivial**: a script under `checks/` that runs your script against fakes. Never
  call the real tool from a check.

## What a script gets

- It runs as `/bin/zsh -lc <run>` in the plugin's folder, with stdin closed.
- `UTILITY_TRAY=1`, `UTILITY_TRAY_PLUGIN_DIR`, `UTILITY_TRAY_DATA_DIR` (a writable folder of the plugin's own),
  `UTILITY_TRAY_REASON` (`click`, `schedule`, `catch-up`, `retry`, `menu` or `test`).
- Print `UTILITY_TRAY_STATUS: <text>` to set the one-line result shown in the menu. The last one wins.
- Exit 0 is success. `okExitCodes` and `skipExitCodes` change that. The first line of stderr goes into the
  failure notification.
- At the timeout the script and everything it started get SIGTERM, then SIGKILL 5 seconds later.

## Menu lines

A `menu` script prints one line per menu item:

```
Title | key=value key="two words"
---
-- An item one submenu deeper
```

| Key | |
|---|---|
| `run` | Command to run on click, in the plugin's folder |
| `confirm` | A question to ask before running |
| `terminal=true` | Run it in a Terminal window |
| `refresh=true` | Rebuild the menu when the command finishes |
| `disabled=true` | Grey the item out |
| `color` | Text colour, `#rrggbb` |
| `sfimage` | An SF Symbol name for the item's icon |
| `tooltip` | Shown on hover |

`---` is a separator. Each leading `--` puts the item one submenu deeper, under the item above it. A line
without `run` is a plain label.

Text that came from somewhere else (a process name, a file name) can contain `|` or quotes: strip or replace
them before printing, as `plugins/processes/menu.sh` does.
