#!/bin/sh
# Build build/UtilityTray.app: release binary, Info.plist (every privacy usage key), signature.
# Signed with the "Utility Tray Local Signing" identity when it exists (scripts/make-signing-cert.sh),
# so a rebuild keeps the permissions you already gave; otherwise ad-hoc, which loses them on every rebuild.
# Automated checks set UTILITY_TRAY_SIGN_IDENTITY=- (ad-hoc, never touches the keychain, so no password
# prompt) and UTILITY_TRAY_BUILD_DIR to a scratch folder (so the installable build/ copy is left alone).
# A release build (.github/workflows/release.yml) sets UTILITY_TRAY_VERSION, and signs with the identity
# UTILITY_TRAY_SIGN_IDENTITY found in the keychain file UTILITY_TRAY_SIGN_KEYCHAIN.
set -eu
cd "$(dirname "$0")/.."
IDENTITY="${UTILITY_TRAY_SIGN_IDENTITY:-Utility Tray Local Signing}"
OUT="${UTILITY_TRAY_BUILD_DIR:-build}"
VERSION="${UTILITY_TRAY_VERSION:-0.1.0}"
BUILD=1

swift build -c release --arch arm64 >&2

BIN=""
for c in .build/out/Products/Release/UtilityTray .build/apple/Products/Release/UtilityTray .build/arm64-apple-macosx/release/UtilityTray; do
    if [ -f "$c" ]; then BIN=$c; break; fi
done
[ -n "$BIN" ] || { echo "error: built binary not found under .build" >&2; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
NEW="$TMP/UtilityTray.app"
mkdir -p "$NEW/Contents/MacOS"
cp "$BIN" "$NEW/Contents/MacOS/UtilityTray"

usage() { printf '  <key>%s</key><string>A plugin you enabled in Utility Tray uses %s.</string>\n' "$1" "$2"; }
{
    cat <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>me.agate.UtilityTray</string>
  <key>CFBundleName</key><string>Utility Tray</string>
  <key>CFBundleDisplayName</key><string>Utility Tray</string>
  <key>CFBundleExecutable</key><string>UtilityTray</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
PL
    usage NSBluetoothAlwaysUsageDescription "Bluetooth"
    usage NSAppleEventsUsageDescription "other apps (Automation)"
    usage NSCalendarsUsageDescription "your calendars"
    usage NSCalendarsFullAccessUsageDescription "your calendars"
    usage NSRemindersUsageDescription "your reminders"
    usage NSRemindersFullAccessUsageDescription "your reminders"
    usage NSContactsUsageDescription "your contacts"
    usage NSCameraUsageDescription "the camera"
    usage NSMicrophoneUsageDescription "the microphone"
    usage NSAudioCaptureUsageDescription "system audio recording"
    usage NSLocationUsageDescription "your location"
    usage NSLocationWhenInUseUsageDescription "your location"
    usage NSLocationAlwaysAndWhenInUseUsageDescription "your location"
    usage NSPhotoLibraryUsageDescription "your photo library"
    usage NSPhotoLibraryAddUsageDescription "your photo library"
    usage NSSpeechRecognitionUsageDescription "speech recognition"
    usage NSAppleMusicUsageDescription "your music and media library"
    usage NSDesktopFolderUsageDescription "your Desktop folder"
    usage NSDocumentsFolderUsageDescription "your Documents folder"
    usage NSDownloadsFolderUsageDescription "your Downloads folder"
    usage NSRemovableVolumesUsageDescription "removable drives"
    usage NSNetworkVolumesUsageDescription "network drives"
    usage NSFileProviderDomainUsageDescription "cloud storage folders such as Dropbox"
    usage NSLocalNetworkUsageDescription "your local network"
    usage NSSystemAdministrationUsageDescription "system administration"
    echo "</dict></plist>"
} >"$NEW/Contents/Info.plist"
/usr/bin/plutil -lint "$NEW/Contents/Info.plist" >/dev/null

if [ "$IDENTITY" = "-" ]; then
    /usr/bin/codesign --force --sign - "$NEW"
elif [ -n "${UTILITY_TRAY_SIGN_KEYCHAIN:-}" ]; then
    /usr/bin/codesign --force --keychain "$UTILITY_TRAY_SIGN_KEYCHAIN" --sign "$IDENTITY" "$NEW"
elif /usr/bin/security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
    /usr/bin/codesign --force --sign "$IDENTITY" "$NEW"
else
    echo "warning: ad-hoc signature: every rebuild asks for permissions again (run scripts/make-signing-cert.sh)" >&2
    /usr/bin/codesign --force --sign - "$NEW"
fi

mkdir -p "$OUT"
rm -rf "$OUT/UtilityTray.app"
mv "$NEW" "$OUT/UtilityTray.app"
echo "built $(cd "$OUT" && pwd)/UtilityTray.app"
