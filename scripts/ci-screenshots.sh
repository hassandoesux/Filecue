#!/bin/bash
# Launches build/FileCue.app with demo folders and saves screenshots to build/screenshots.
# Used by CI so the UI can be checked without a Mac at hand.
set -uo pipefail
cd "$(dirname "$0")/.."

DEMO="$HOME/FileCueDemo"
OUT=build/screenshots
SUPPORT="$HOME/Library/Application Support/FileCue"
mkdir -p "$OUT"
python3 scripts/make-demo-folders.py "$DEMO"

shot() {
  local name=$1; shift
  pkill -x FileCue 2>/dev/null; sleep 1
  open -n build/FileCue.app --args "$@"
  sleep 8
  screencapture -x "$OUT/$name.png" && echo "saved $name"
}

shot 01-home
shot 02-work-grid -FileCueStartFolder "$DEMO/Work" -viewMode grid
shot 03-offsite-selected -FileCueStartFolder "$DEMO/Work/Offsite" -viewMode grid -FileCueSelect "$DEMO/Work/Offsite/Lisbon day 3.png"
shot 04-invoices-list -FileCueStartFolder "$DEMO/Work/Invoices" -viewMode list
shot 05-search -FileCueStartSearch invoice
shot 06-home-dark -AppleInterfaceStyle Dark
shot 07-work-grid-dark -AppleInterfaceStyle Dark -FileCueStartFolder "$DEMO/Work" -viewMode grid
shot 08-missing-folder -FileCueStartFolder "$DEMO/Work/Gone"
shot 10-settings-general -FileCueOpenSettings YES -settingsTab general
shot 11-settings-appearance -FileCueOpenSettings YES -settingsTab appearance
shot 12-settings-appearance-dark -FileCueOpenSettings YES -settingsTab appearance -theme dark
shot 13-work-grid-large-dark -theme dark -iconSize large -FileCueStartFolder "$DEMO/Work" -viewMode grid
shot 14-settings-search -FileCueOpenSettings YES -settingsTab search

# First launch, before any folder is added.
mv "$SUPPORT/library.json" "$SUPPORT/library.saved.json"
shot 09-welcome
mv "$SUPPORT/library.saved.json" "$SUPPORT/library.json"

pkill -x FileCue 2>/dev/null
ls -la "$OUT"
