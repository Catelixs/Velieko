#!/bin/zsh
# Generates Resources/AppIcon.icns from the Swift-drawn icon.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$ROOT/.build/icon.iconset"
mkdir -p "$TMP"

swift "$ROOT/Scripts/build-icon.swift" "$TMP"

iconutil -c icns "$TMP" -o "$ROOT/Resources/AppIcon.icns"
echo "Created $ROOT/Resources/AppIcon.icns"
