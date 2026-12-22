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
#   SIM_A, SIM_B     simulator UDIDs (booted)
#   DERIVED_DATA     the derived data path used by build-for-testing
#   OUT              output folder (screenshots/, results/, logs)
set -uo pipefail

: "${SIM_A:?}" "${SIM_B:?}" "${DERIVED_DATA:?}" "${OUT:?}"

PROJECT_ID=demo-tendance
FS="http://127.0.0.1:8080/v1/projects/$PROJECT_ID/databases/(default)/documents"
CREW_A="Lab Rats"
CREW_B="Roomies"
CLASS_NAME="E2E Lab"
mkdir -p "$OUT/screenshots" "$OUT/results" "$OUT/logs"
# Absolute: the test runner on the simulator writes the PNGs here.
SHOTS="$(cd "$OUT/screenshots" && pwd)"

fs_get() { curl -sfg -H "Authorization: Bearer owner" "$FS/$1"; }

# phase <name> <simulator> <test method> [VAR=value ...]
phase() {
  local name=$1 sim=$2 test=$3
  shift 3
  echo "::group::Phase $name ($test)"
  # The app's own log (Firestore logging is on in test mode), for diagnosing sync problems.
  # Filtered in logd (Firebase and the E2E lines only): a full debug stream slows the phone down.
  xcrun simctl spawn "$sim" log stream --level debug --style compact \
    --predicate 'process == "ClassTracker" AND (subsystem BEGINSWITH "com.google.firebase" OR eventMessage CONTAINS "E2E")' \
    > "$OUT/logs/$name-app.log" 2>&1 &
  local logger=$!
  env "$@" TEST_RUNNER_E2E_SCREENSHOT_DIR="$SHOTS" \
    xcodebuild test-without-building \
      -project ClassTracker.xcodeproj \
      -scheme ClassTrackerE2E \
      -destination "platform=iOS Simulator,id=$sim" \
      -derivedDataPath "$DERIVED_DATA" \
      -clonedSourcePackagesDirPath SourcePackages \
      -only-testing:"ClassTrackerUITests/E2EScenarioTests/$test" \
      -resultBundlePath "$OUT/results/$name.xcresult" \
      -collect-test-diagnostics never \
      2>&1 | tee "$OUT/logs/$name.log" | xcbeautify --renderer github-actions
  local status=${PIPESTATUS[0]}
  kill "$logger" 2>/dev/null || true
  echo "::endgroup::"
  if [ "$status" -ne 0 ]; then
    echo "::error::Phase $name ($test) failed. Screenshots and the result bundle are in the artifacts."
    exit "$status"
  fi
  echo "Phase $name passed"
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
phase 3-A "$SIM_A" test3_A_postPhotoToLabRatsOnly
phase 4-B "$SIM_B" test4_B_reactAndComment
phase 5-A "$SIM_A" test5_A_seesCommentAndRoomiesAttendance

# What each Crew's copy of Ana's class summary says (CrewFanout, docs/firebase.md).
echo "::group::Firestore check: the class summary in each Crew"
LAB=$(group_id "$CREW_A")
ROOM=$(group_id "$CREW_B")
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
