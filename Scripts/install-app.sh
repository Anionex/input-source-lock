#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_PATH="$("$ROOT_DIR/Scripts/build-app.sh")"
DEST="/Applications/Input Source Lock.app"

rm -rf "$DEST"
cp -R "$APP_PATH" "$DEST"
open "$DEST"

echo "Installed and opened $DEST"
