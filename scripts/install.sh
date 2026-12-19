#!/bin/sh
# Install build/UtilityTray.app into ~/Applications, start it now and at every login, and copy in the
# repo's plugins you do not have yet (it never overwrites one). Safe to run again. Undo: sh scripts/uninstall.sh
set -eu
cd "$(dirname "$0")/.."
LABEL=me.agate.UtilityTray
APP_SRC=build/UtilityTray.app
APP="$HOME/Applications/UtilityTray.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
PLUGINS="$HOME/.config/utility-tray/plugins"
GUI="gui/$(id -u)"

[ -x "$APP_SRC/Contents/MacOS/UtilityTray" ] || { echo "No $APP_SRC: run sh scripts/bundle.sh first."; exit 1; }

launchctl bootout "$GUI/$LABEL" 2>/dev/null || true
mkdir -p "$HOME/Applications"
rm -rf "$APP"
cp -R "$APP_SRC" "$APP"

mkdir -p "$PLUGINS"
for dir in plugins/*/; do
    [ -d "$dir" ] || continue
    name=$(basename "$dir")
    if [ -e "$PLUGINS/$name" ]; then
        echo "kept your $PLUGINS/$name"
    else
        cp -R "$dir" "$PLUGINS/$name"
        echo "added plugin $name"
    fi
done

mkdir -p "$HOME/Library/LaunchAgents"
cat >"$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/UtilityTray</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
PL
/usr/bin/plutil -lint "$PLIST" >/dev/null
launchctl bootstrap "$GUI" "$PLIST"
echo "installed $APP (starts at login)"
echo "Click the tray icon in the menu bar, review and enable each new plugin."
