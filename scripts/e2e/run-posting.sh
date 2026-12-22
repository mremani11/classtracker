#!/usr/bin/env bash
# Posts a photo 15 times in a row, each time right after opening the app (Tests/ClassTrackerUITests/PostingStressTests.swift).
# Needs SIM and the emulators, as run-scenario.sh does.
set -uo pipefail
: "${SIM:?}"
source "$(dirname "$0")/lib.sh"
boot "$SIM"
ui_test posting "$SIM" PostingStressTests/testPostManyPhotos "$XCTESTRUN"
status=$?
turn_off posting "$SIM"
exit "$status"
