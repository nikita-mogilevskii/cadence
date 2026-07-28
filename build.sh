#!/bin/bash
# Builds Cadence.app without Xcode: SwiftPM release build + manual bundle + ad-hoc sign.
set -euo pipefail
cd "$(dirname "$0")"

# --product: the test target cannot compile in release (@testable needs
# testability), so build the two shipping products explicitly.
swift build -c release --product Cadence
swift build -c release --product CadenceCLI

APP="build/Cadence.app"
BIN_DIR="$(swift build -c release --product Cadence --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Cadence" "$APP/Contents/MacOS/Cadence"
# Target is CadenceCLI because APFS is case-insensitive and Sources/cadence
# would collide with Sources/Cadence. It ships under the name people type.
cp "$BIN_DIR/CadenceCLI" "$APP/Contents/MacOS/cadence"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Icon is optional: scripts/makeicon.swift generates build/AppIcon.icns
if [ -f "build/AppIcon.icns" ]; then
    cp "build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign - "$APP"
echo "Built $APP"

# Put `cadence` on PATH without sudo. ~/.local/bin is where claude and devin live.
LINK_DIR="$HOME/.local/bin"
mkdir -p "$LINK_DIR"
ln -sf "$PWD/$APP/Contents/MacOS/cadence" "$LINK_DIR/cadence"
echo "Linked $LINK_DIR/cadence"
case ":$PATH:" in
    *":$LINK_DIR:"*) ;;
    *) echo "Note: $LINK_DIR is not on your PATH; add it before running install-hooks." ;;
esac
