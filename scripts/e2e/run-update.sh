#!/usr/bin/env bash
# Installs the new version over the old one, without deleting it, and checks that it opens
# (Tests/ClassTrackerUITests/UpdateTests.swift). Both are Release builds without Firebase settings, so nothing
# goes over the network and no test mode exists in them.
#
# Needs:
#   SIM              one simulator (on or off), never used before
#   OLD_APP          ClassTracker.app of the old version, built for the simulator
#   DERIVED_DATA, OUT   see lib.sh (the new version, built for testing)
set -uo pipefail
: "${SIM:?}" "${OLD_APP:?}"
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/lib.sh"

NEW_APP=$(ls -d "$DERIVED_DATA"/Build/Products/*-iphonesimulator/ClassTracker.app | head -1)
[ -d "$NEW_APP" ] && [ -d "$OLD_APP" ] || { echo "::error::One of the two apps isn't built"; exit 1; }
OLD_APP="$(cd "$OLD_APP" && pwd)"

fail() { echo "::error::$1"; xcrun simctl shutdown "$SIM"; exit 1; }
picture() { xcrun simctl io "$SIM" screenshot "$SHOTS/$1.png" >/dev/null 2>&1; }
# A picture of what a person sees once the app is open; fails when it stays blank (black, or the empty launch
# screen) for a minute.
expect_picture() {
  for _ in $(seq 1 20); do
    picture "$1"
    sips -s format bmp "$SHOTS/$1.png" --out "$OUT/logs/screen.bmp" >/dev/null
    if ! python3 "$HERE/is-blank.py" "$OUT/logs/screen.bmp"; then
      rm -f "$OUT/logs/screen.bmp"
      return
    fi
    sleep 3
  done
  fail "$2: the screen stays blank (picture $1.png)"
}
# Opens the app and remembers its process (a simulated app is an ordinary process on this Mac).
open_app() { PID=$(xcrun simctl launch "$SIM" "$APP_ID" | awk '{print $NF}'); echo "The app is process $PID"; }
is_running() { ps -p "$PID" >/dev/null; }

boot "$SIM"
xcrun simctl ui "$SIM" appearance light

echo "::group::The old version: setup, a class, my own classes"
# The same tests, started on the old app.
python3 "$HERE/xctestrun-for-app.py" "$XCTESTRUN" "$OLD_APP" "$(dirname "$XCTESTRUN")/old-app.xctestrun" || exit 1
ui_test update-1-old "$SIM" UpdateTests/test1_oldApp "$(dirname "$XCTESTRUN")/old-app.xctestrun"
status=$?
echo "::endgroup::"
[ "$status" -eq 0 ] || fail "Setting up the old version failed. See the FAILED picture."

echo "::group::Install the new version over it"
# Real data instead of the made-up Crews, as on the phone of somebody who joined a Crew.
BEFORE=$(xcrun simctl get_app_container "$SIM" "$APP_ID" data)
xcrun simctl terminate "$SIM" "$APP_ID" 2>/dev/null || true
xcrun simctl spawn "$SIM" defaults write "$BEFORE/Library/Preferences/$APP_ID" debug.useFakeData -bool false
xcrun simctl spawn "$SIM" defaults read "$BEFORE/Library/Preferences/$APP_ID"
open_app
sleep 3
expect_picture "old-90-opened-again" "The old version"
# Another app comes to the front: the old one goes to the background, as on a phone.
xcrun simctl launch "$SIM" com.apple.Preferences
sleep 5
xcrun simctl install "$SIM" "$NEW_APP" || fail "The new version couldn't be installed over the old one"
AFTER=$(xcrun simctl get_app_container "$SIM" "$APP_ID" data)
echo "Data before: $BEFORE"
echo "Data after:  $AFTER"
open_app
sleep 10
is_running || fail "The new version closed itself right after opening (a crash)"
expect_picture "new-00-first-open" "The new version, first opened"
# To the background and back.
xcrun simctl launch "$SIM" com.apple.Preferences
sleep 5
open_app
sleep 5
is_running || fail "The new version closed itself in the background"
expect_picture "new-00-second-open" "The new version, back from the background"
echo "::endgroup::"

echo "::group::The new version: what's on it"
ui_test update-2-new "$SIM" UpdateTests/test2_newApp "$XCTESTRUN"
status=$?
echo "::endgroup::"
turn_off update "$SIM"
[ "$status" -eq 0 ] || { echo "::error::The new version isn't right after updating. See the FAILED picture."; exit "$status"; }
echo "Updating in place works ($((SECONDS / 60)) min)."
