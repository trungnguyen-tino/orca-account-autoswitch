#!/bin/bash
# Lays out "Orca Autoswitch.app" from a built binary: Info.plist, icon, and the Node scripts the app
# installs on start (Contents/Resources/scripts, tests left out; see AppInstaller.swift).
# Usage: assemble-app.sh <binary> <app path> [version]
set -euo pipefail
BIN=$1
APP=$2
VERSION=${3:-}
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/scripts"
cp "$BIN" "$APP/Contents/MacOS/OrcaAutoswitchMenuBar"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
cp "$HERE/AppIcon.icns" "$APP/Contents/Resources/"   # redraw with: swift make-app-icon.swift
for script in "$ROOT"/*.js; do
  [[ $script == *.test.js ]] || cp "$script" "$APP/Contents/Resources/scripts/"
done
cp "$ROOT/config.example.json" "$APP/Contents/Resources/scripts/"
if [[ -n $VERSION ]]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$VERSION" "$APP/Contents/Info.plist"
fi
