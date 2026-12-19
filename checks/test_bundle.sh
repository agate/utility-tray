#!/bin/sh
# Builds the app bundle and checks its Info.plist and signature.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
# Ad-hoc into a scratch folder: no keychain password prompt, and build/ (what install.sh copies) is untouched.
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
export UTILITY_TRAY_SIGN_IDENTITY=- UTILITY_TRAY_BUILD_DIR="$OUT"
APP="$OUT/UtilityTray.app"
PLIST="$APP/Contents/Info.plist"

fail() { echo "FAIL: $*"; exit 1; }

sh "$HERE/scripts/bundle.sh" >/dev/null || fail "scripts/bundle.sh failed"
[ -x "$APP/Contents/MacOS/UtilityTray" ] || fail "no executable in the bundle"

value() { /usr/bin/plutil -extract "$1" raw "$PLIST" 2>/dev/null; }

[ "$(value CFBundleIdentifier)" = "me.agate.UtilityTray" ] || fail "CFBundleIdentifier is '$(value CFBundleIdentifier)'"
[ "$(value CFBundleExecutable)" = "UtilityTray" ] || fail "CFBundleExecutable"
[ "$(value LSUIElement)" = "true" ] || fail "LSUIElement is not true"
[ "$(value LSMinimumSystemVersion)" = "13.0" ] || fail "LSMinimumSystemVersion"

# A release build passes its version in; without one the bundle says 0.1.0.
[ "$(value CFBundleShortVersionString)" = "0.1.0" ] || fail "default version is '$(value CFBundleShortVersionString)'"
UTILITY_TRAY_VERSION=9.8.7 sh "$HERE/scripts/bundle.sh" >/dev/null 2>&1 || fail "scripts/bundle.sh with a version failed"
[ "$(value CFBundleShortVersionString)" = "9.8.7" ] || fail "UTILITY_TRAY_VERSION ignored: '$(value CFBundleShortVersionString)'"

for key in NSBluetoothAlwaysUsageDescription NSAppleEventsUsageDescription NSCalendarsUsageDescription \
    NSCalendarsFullAccessUsageDescription NSRemindersUsageDescription NSRemindersFullAccessUsageDescription \
    NSContactsUsageDescription NSCameraUsageDescription NSMicrophoneUsageDescription NSLocationUsageDescription \
    NSLocationWhenInUseUsageDescription NSPhotoLibraryUsageDescription NSSpeechRecognitionUsageDescription \
    NSAppleMusicUsageDescription NSDesktopFolderUsageDescription NSDocumentsFolderUsageDescription \
    NSDownloadsFolderUsageDescription NSRemovableVolumesUsageDescription NSNetworkVolumesUsageDescription \
    NSFileProviderDomainUsageDescription NSLocalNetworkUsageDescription NSSystemAdministrationUsageDescription \
    NSAudioCaptureUsageDescription NSLocationAlwaysAndWhenInUseUsageDescription NSPhotoLibraryAddUsageDescription; do
    [ -n "$(value "$key")" ] || fail "missing $key"
done

/usr/bin/codesign --verify --strict "$APP" 2>/dev/null || fail "codesign --verify failed"
/usr/bin/codesign -dv "$APP" 2>&1 | grep -q "Signature=adhoc" || fail "the check build was not signed ad-hoc"
echo PASS
