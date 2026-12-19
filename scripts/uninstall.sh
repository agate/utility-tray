#!/bin/sh
# Stop Utility Tray and remove the app and its login job. Your plugins, state and log stay.
set -eu
LABEL=me.agate.UtilityTray
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/UtilityTray.app"
echo "removed Utility Tray. Kept:"
echo "  plugins  $HOME/.config/utility-tray/plugins"
echo "  state    $HOME/Library/Application Support/UtilityTray"
echo "  log      $HOME/Library/Logs/UtilityTray"
