#!/usr/bin/env bash
# A picture of every main screen with fake data, in light or in dark mode
# (Tests/ClassTrackerUITests/ScreenTourTests.swift).
#
# Needs: LOOK (light or dark), SIM (one simulator, on or off, never used before) and DERIVED_DATA, OUT (see lib.sh).
set -uo pipefail
: "${SIM:?}" "${LOOK:?}"
case "$LOOK" in light|dark) ;; *) echo "::error::LOOK is light or dark, not '$LOOK'"; exit 1 ;; esac
source "$(dirname "$0")/lib.sh"

use_afternoon
boot "$SIM"
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
# A made-up timetable among the phone's photos, for "Use a screenshot".
xcrun simctl addmedia "$SIM" "$(dirname "$0")/made-up-timetable.png" || true
xcrun simctl ui "$SIM" appearance "$LOOK"
echo "The phone is set to: $(xcrun simctl ui "$SIM" appearance)"
xcrun simctl uninstall "$SIM" "$APP_ID" 2>/dev/null || true
failed=0
if ui_test "screens-$LOOK" "$SIM" "ScreenTourTests/testTour_$LOOK" "$XCTESTRUN"; then
  echo "Done at $((SECONDS / 60)) min"
else
  failed=1
  echo "::error::Some screens in $LOOK mode couldn't be opened. See the $LOOK-…-FAILED pictures."
fi
turn_off "screens-$LOOK" "$SIM"
exit "$failed"
