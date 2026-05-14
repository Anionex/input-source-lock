#!/usr/bin/env bash
set -euo pipefail

APP_NAME="Input Source Lock"

osascript -e "tell application \"$APP_NAME\" to quit" 2>/dev/null || true
rm -rf "/Applications/$APP_NAME.app"

echo "Removed /Applications/$APP_NAME.app"
