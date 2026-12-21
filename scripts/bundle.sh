#!/bin/bash
# Builds a release binary and wraps it in a real macOS .app bundle.
#
# Why a bundle at all? A bare executable works, but macOS needs an .app with
# an Info.plist for: hiding the Dock icon (LSUIElement), asking for calendar
# permission (the usage-description string), and launching from Finder/Login Items.
set -euo pipefail

cd "$(dirname "$0")/.."
APP="dist/PetScheduler.app"

swift build -c release --scratch-path .build-release --product PetScheduler
BIN="$(swift build -c release --scratch-path .build-release --show-bin-path)/PetScheduler"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PetScheduler"

# App icon: render the emoji at every size, then pack into .icns.
ICONSET=".build-release/AppIcon.iconset"
rm -rf "$ICONSET"
swift scripts/make-icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                 <string>PetScheduler</string>
    <key>CFBundleDisplayName</key>          <string>Pet Scheduler</string>
    <key>CFBundleIdentifier</key>           <string>local.petscheduler</string>
    <key>CFBundleExecutable</key>           <string>PetScheduler</string>
    <key>CFBundleIconFile</key>             <string>AppIcon</string>
    <key>CFBundlePackageType</key>          <string>APPL</string>
    <key>CFBundleShortVersionString</key>   <string>0.1.0</string>
    <key>CFBundleVersion</key>              <string>1</string>
    <key>LSMinimumSystemVersion</key>       <string>14.0</string>
    <!-- Menu bar app: no Dock icon, no app menu. -->
    <key>LSUIElement</key>                  <true/>
    <!-- Shown when the app first asks to read/write your calendars (milestone 7b). -->
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Pet Scheduler reads your events to find free time and adds scheduled work blocks to a "Pet Scheduler" calendar.</string>
</dict>
</plist>
PLIST

# Ad-hoc signature ("-" = no developer account). Enough to run on this Mac;
# friends would need right-click → Open (see DESIGN.md §8 distribution note).
codesign --force --sign - "$APP"

echo "Built $APP"
