#!/bin/bash
# Build the menu bar app, install it to ~/Applications/Orca Autoswitch.app and (re)launch it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="$HOME/Applications/Orca Autoswitch.app"
pkill -x OrcaAutoswitchMenuBar || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/OrcaAutoswitchMenuBar "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
open "$APP"
echo "Installed: $APP"
