#!/usr/bin/env bash
# Runs the two-phone end-to-end scenario (Tests/ClassTrackerUITests/E2EScenarioTests.swift), one
# phase at a time, on simulator A or B. Each simulator keeps the app's data between phases.
# Values that cross phones (Lab Rats' invite code) are read from the Firestore emulator's REST API
# (`Authorization: Bearer owner` bypasses the rules) and handed to the next phase as a
# TEST_RUNNER_* environment variable. At the end it checks what each Crew's summary of the class
# says in Firestore (Lab Rats: the photo id; Roomies: hasClassPhoto, no photo id).
#
# Needs: the app built with `xcodebuild build-for-testing` into $DERIVED_DATA, the Auth and
# Firestore emulators running (firebase/firebase.json), and these variables:
#   SIM_A, SIM_B     simulator UDIDs (shut down; turned on one at a time)
#   DERIVED_DATA     the derived data path used by build-for-testing
#   OUT              output folder (screenshots/, results/, logs)
set -uo pipefail

: "${SIM_A:?}" "${SIM_B:?}" "${DERIVED_DATA:?}" "${OUT:?}"

PROJECT_ID=demo-tendance
FS="http://127.0.0.1:8080/v1/projects/$PROJECT_ID/databases/(default)/documents"
CREW_A="Lab Rats"
CREW_B="Roomies"
CLASS_NAME="E2E Lab"
# As in Tests/ClassTrackerUITests/TendanceScreens.swift.
CAPTION="Lab day with the whole crew"
COMMENT="Great shot, see you next class"
REACTION="🔥"
mkdir -p "$OUT/screenshots" "$OUT/results" "$OUT/logs"
# Absolute: the test runner on the simulator writes the PNGs here.
SHOTS="$(cd "$OUT/screenshots" && pwd)"

fs_get() { curl -sfg -H "Authorization: Bearer owner" "$FS/$1"; }

# Turns a phone on and waits until it has settled: a fresh boot keeps the runner's few cores busy
# for a while, and a test started then times out.
boot() {
  local sim=$1 idle start=$SECONDS
  xcrun simctl boot "$sim" 2>/dev/null || true
  xcrun simctl bootstatus "$sim" -b | tail -1
  echo "Booted after $((SECONDS - start)) s"
  for _ in $(seq 1 20); do
    idle=$(top -l 2 -n 0 -s 3 | awk '/CPU usage/ {v=$7} END {sub(/%/, "", v); print int(v)}')
    [ "${idle:-0}" -ge 50 ] && break
    sleep 5
  done
  echo "Settled after $((SECONDS - start)) s (CPU ${idle:-?}% idle)"
}

# Keeps the app's own log (TrackingLog: sync errors, created Crews...) and turns the phone off. Its
# data stays on disk for its next phase.
turn_off() {
  local name=$1 sim=$2
  sleep 3
  find "$HOME/Library/Developer/CoreSimulator/Devices/$sim/data/Containers/Shared" \
    -name tracking-log.jsonl -exec cp {} "$OUT/logs/$name-tracking-log.jsonl" \; 2>/dev/null || true
  xcrun simctl shutdown "$sim" || true
}

XCTESTRUN=$(ls "$DERIVED_DATA"/Build/Products/*.xctestrun | head -1)
[ -n "$XCTESTRUN" ] || { echo "::error::No .xctestrun file: was the app built for testing?"; exit 1; }

# phase <name> <simulator> <test method> [VAR=value ...]
# Only this phase's phone is on: the runner can't carry two.
phase() {
  local name=$1 sim=$2 test=$3 status
  shift 3
  echo "::group::Phase $name ($test)"
  boot "$sim"
  for attempt in 1 2; do
    rm -rf "$OUT/results/$name.xcresult"
    env "$@" TEST_RUNNER_E2E_SCREENSHOT_DIR="$SHOTS" \
      xcodebuild test-without-building \
        -xctestrun "$XCTESTRUN" \
        -destination "platform=iOS Simulator,id=$sim" \
        -only-testing:"ClassTrackerUITests/E2EScenarioTests/$test" \
        -resultBundlePath "$OUT/results/$name.xcresult" \
        -collect-test-diagnostics never \
        2>&1 | tee "$OUT/logs/$name.log" | xcbeautify --renderer github-actions
    status=${PIPESTATUS[0]}
    # 70: xcodebuild couldn't find the simulator, so no test ran. Anything else is a real result.
    [ "$status" -eq 70 ] && [ "$attempt" -eq 1 ] || break
    echo "xcodebuild didn't see the simulator; trying once more"
    sleep 20
  done
  turn_off "$name" "$sim"
  echo "::endgroup::"
  if [ "$status" -ne 0 ]; then
    echo "::error::Phase $name ($test) failed. Screenshots and the result bundle are in the artifacts."
    exit "$status"
  fi
  echo "Phase $name passed at $((SECONDS / 60)) min"
}

# expect_doc <collection path> <text> <what>: the phone's write must have reached the emulator
# before the other phone looks for it.
expect_doc() {
  for _ in $(seq 1 10); do
    if fs_get "$1?pageSize=100&mask.fieldPaths=text&mask.fieldPaths=caption&mask.fieldPaths=emoji" \
      | jq -r '.. | strings' | grep -F "$2" >/dev/null; then
      echo "In Firestore: $3"; return 0
    fi
    sleep 2
  done
  echo "::error::Never reached Firestore: $3"
  exit 1
}

group_id() {
  fs_get "groups?pageSize=100" \
    | jq -r --arg n "$1" '.documents[]? | select(.fields.name.stringValue == $n) | .name | split("/") | last' \
    | head -1
}

phase 1-A "$SIM_A" test1_A_setupAndCreateCrews

CODE=""
for _ in $(seq 1 15); do
  CODE=$(fs_get "groups?pageSize=100" \
    | jq -r --arg n "$CREW_A" '.documents[]? | select(.fields.name.stringValue == $n) | .fields.inviteCode.stringValue' \
    | head -1)
  [ -n "$CODE" ] && [ "$CODE" != "null" ] && break
  sleep 2
done
if [ -z "$CODE" ] || [ "$CODE" = "null" ]; then
  echo "::error::No '$CREW_A' group with an invite code in the Firestore emulator after phase 1"
  fs_get "groups?pageSize=100" | tee "$OUT/logs/groups.json"
  exit 1
fi
echo "Lab Rats' invite code: $CODE"

phase 2-B "$SIM_B" test2_B_joinLabRats TEST_RUNNER_E2E_INVITE_CODE="$CODE"
LAB=$(group_id "$CREW_A")
ROOM=$(group_id "$CREW_B")
phase 3-A "$SIM_A" test3_A_postPhotoToLabRatsOnly
expect_doc "groups/$LAB/feed" "$CAPTION" "Ana's photo post in Lab Rats"
phase 4-B "$SIM_B" test4_B_reactAndComment
expect_doc "groups/$LAB/comments" "$COMMENT" "Ben's comment in Lab Rats"
expect_doc "groups/$LAB/reactions" "$REACTION" "Ben's reaction in Lab Rats"
phase 5-A "$SIM_A" test5_A_seesCommentAndRoomiesAttendance

# What each Crew's copy of Ana's class summary says (CrewFanout, docs/firebase.md).
echo "::group::Firestore check: the class summary in each Crew"
summary() {
  fs_get "groups/$1/summaries?pageSize=100" \
    | jq -c --arg c "$CLASS_NAME" '[.documents[]? | select(.fields.classLabel.stringValue == $c) | .fields] | first // empty'
}
ok=false
for _ in $(seq 1 20); do
  LAB_SUMMARY=$(summary "$LAB")
  ROOM_SUMMARY=$(summary "$ROOM")
  if [ -n "$LAB_SUMMARY" ] && [ -n "$ROOM_SUMMARY" ]; then ok=true; break; fi
  sleep 3
done
echo "Lab Rats: $LAB_SUMMARY"
echo "Roomies:  $ROOM_SUMMARY"
printf '{"labRats": %s, "roomies": %s}\n' "${LAB_SUMMARY:-null}" "${ROOM_SUMMARY:-null}" > "$OUT/logs/summaries.json"
echo "::endgroup::"
if [ "$ok" != true ]; then
  echo "::error::Ana's $CLASS_NAME summary is missing from one of the Crews in Firestore"
  exit 1
fi
if [ "$(jq -r '.photoId.stringValue // empty' <<<"$LAB_SUMMARY")" = "" ]; then
  echo "::error::Lab Rats' summary should carry the photo id"
  exit 1
fi
if [ "$(jq -r '.photoId.stringValue // empty' <<<"$ROOM_SUMMARY")" != "" ] \
   || [ "$(jq -r '.hasClassPhoto.booleanValue // false' <<<"$ROOM_SUMMARY")" != "true" ]; then
  echo "::error::Roomies' summary should have hasClassPhoto: true and no photo id"
  exit 1
fi
echo "Firestore check passed: Lab Rats has the photo, Roomies only knows Ana took one."
echo "Scenario passed."
