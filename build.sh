#!/bin/bash
# Builds Cadence.app without Xcode: SwiftPM release build + manual bundle + ad-hoc sign.
set -euo pipefail
cd "$(dirname "$0")"

# --product Cadence: the test target cannot compile in release (@testable needs testability), so build only the app
swift build -c release --product Cadence

APP="build/Cadence.app"
BIN="$(swift build -c release --product Cadence --show-bin-path)/Cadence"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Cadence"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Icon is optional: Task 6 generates build/AppIcon.icns
if [ -f "build/AppIcon.icns" ]; then
    cp "build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign - "$APP"
echo "Built $APP"
