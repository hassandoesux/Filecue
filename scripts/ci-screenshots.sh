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
  sleep "${WAIT:-8}"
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
WAIT=30 shot 15-cue-results -cueIntroSeen YES -FileCueStartCue "invoices from Northwind"
WAIT=30 shot 16-cue-photos -cueIntroSeen YES -FileCueStartCue "photos from the Lisbon offsite"
WAIT=30 shot 17-cue-no-matches -cueIntroSeen YES -FileCueStartCue "spreadsheets mentioning Lisbon in Work"
WAIT=12 shot 18-cue-ai-not-ready -cueIntroSeen YES -aiModel missing-model:1b -aiAutoDownload NO -FileCueStartCue "invoices from last month"
shot 21-tidy-duplicates -FileCueStartTidy YES -tidyTab duplicates -autoTrashCopies NO
shot 22-tidy-sizes -FileCueStartTidy YES -tidyTab sizes
shot 23-tidy-activity -FileCueStartTidy YES -tidyTab activity
WAIT=45 shot 24-cue-answer -cueIntroSeen YES -FileCueStartCue "How much was invoice 1041?"
WAIT=30 shot 25-cue-insurance-card -cueIntroSeen YES -FileCueStartCue "health insurance card"
shot 26-settings-search-reading -FileCueOpenSettings YES -settingsTab search
shot 19-settings-ai -FileCueOpenSettings YES -settingsTab ai
shot 20-settings-ai-not-ready -FileCueOpenSettings YES -settingsTab ai -aiModel missing-model:1b -aiAutoDownload NO

# First launch, before any folder is added.
mv "$SUPPORT/library.json" "$SUPPORT/library.saved.json"
shot 09-welcome
mv "$SUPPORT/library.saved.json" "$SUPPORT/library.json"

pkill -x FileCue 2>/dev/null
ls -la "$OUT"
