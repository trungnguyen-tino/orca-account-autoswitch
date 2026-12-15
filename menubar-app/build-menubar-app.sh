#!/bin/bash
# Build the menu bar app, install it to ~/Applications/Orca Autoswitch.app and (re)launch it.
# On start the app installs the bundled scripts and launch agents (AppInstaller.swift).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="$HOME/Applications/Orca Autoswitch.app"
pkill -x OrcaAutoswitchMenuBar || true
./assemble-app.sh .build/release/OrcaAutoswitchMenuBar "$APP"
codesign --force --sign - "$APP"
# Re-register so Finder/Apps/Spotlight drop the cached blank icon of the previous bundle
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
open "$APP"
echo "Installed: $APP"
