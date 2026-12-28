#!/usr/bin/env bash
# Runs the two-phone end-to-end story (Tests/ClassTrackerUITests/E2EScenarioTests.swift), one
# phase at a time, on simulator A or B. Each simulator keeps the app's data between phases.
# Values that cross phones (Lab Rats' invite code) are read from the Firestore emulator's REST API
# (`Authorization: Bearer owner` bypasses the rules) and handed to the next phase as a
# TEST_RUNNER_* environment variable. It also checks what reached Firestore: the post, the comment and the
# reaction, both drawn signatures, and what each Crew's summary of the class says (Lab Rats: the photo id;
# Roomies: hasClassPhoto, no photo id). At the end Ana deletes the photo: both docs must go, and Lab Rats'
# summary must then say what Roomies' does.
#
# Needs: the app built with `xcodebuild build-for-testing` into $DERIVED_DATA, the Auth and
# Firestore emulators running (firebase/firebase.json), and these variables:
#   SIM              one simulator (on or off), never used before; the second phone is a copy of it
#   DERIVED_DATA, OUT   see lib.sh
set -uo pipefail
: "${SIM:?}"
source "$(dirname "$0")/lib.sh"

PROJECT_ID=demo-tendance
FS="http://127.0.0.1:8080/v1/projects/$PROJECT_ID/databases/(default)/documents"
CREW_A="Lab Rats"
CREW_B="Roomies"
CLASS_NAME="E2E Lab"
# As in Tests/ClassTrackerUITests/TendanceScreens.swift.
CAPTION="Lab day with the whole crew"
COMMENT="Great shot, see you next class"
REACTION="🔥"

fs_get() { curl -sfg -H "Authorization: Bearer owner" "$FS/$1"; }

# Posting failed: is the photo lost, or does it still go out when Ana opens the app again?
look_for_the_photo() {
  local before after
  before=$(captions)
  boot "$SIM_A"
  SIMCTL_CHILD_TZ=$APP_TIME_ZONE xcrun simctl launch "$SIM_A" "$APP_ID" -uitest
  sleep 45
  after=$(captions)
  if grep -qF "$CAPTION" <<<"$after"; then
    grep -qF "$CAPTION" <<<"$before" && echo "::notice::Ana's photo had reached Firestore all the same." \
      || echo "::notice::Ana's photo reached Firestore after opening the app again."
  else
    echo "::error::Ana's photo didn't reach Firestore, not even 45 s after opening the app again."
  fi
  turn_off 3-A-opened-again "$SIM_A"
}

# The class the app added (UITestHooks.addClassInProgress) starts 5 minutes before the app's own time: that shows
# whether it really runs in the time zone it was given.
check_time_zone() {
  local right
  right=$(grep '"uitest.class_added"' "$OUT/logs/3-A-tracking-log.jsonl" | tail -1 \
    | jq --argjson hours "$HOURS_FROM_UTC" \
      '((((.t | fromdateiso8601) / 60 | floor) + $hours * 60 - 5 - .start) % 1440 + 1440) % 1440 <= 2')
  if [ "$right" = true ]; then
    echo "The app runs in $APP_TIME_ZONE"
  else
    echo "::warning::The app didn't run in $APP_TIME_ZONE: a run over the end of the week can fail"
  fi
}

captions() { fs_get "groups/$LAB/feed?pageSize=100" | jq -r '.documents[]?.fields.caption.stringValue // empty'; }

# phase <name> <simulator> <test method> [VAR=value ...]
# Only this phase's phone is on: the runner can't carry two.
phase() {
  local name=$1 sim=$2 test=$3 status
  shift 3
  echo "::group::Phase $name ($test)"
  boot "$sim"
  ui_test "$name" "$sim" "E2EScenarioTests/$test" "$XCTESTRUN" "$@"
  status=$?
  turn_off "$name" "$sim"
  echo "::endgroup::"
  if [ "$status" -ne 0 ]; then
    echo "::error::Phase $name ($test) failed. Screenshots and the result bundle are in the artifacts."
    [ "$name" = 3-A ] && look_for_the_photo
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

# expect_signature <n>: that many finger drawings on Lab Rats' bet.
expect_signature() {
  # Firestore's REST API gives the drawing as base64 in bytesValue.
  for _ in $(seq 1 10); do
    [ "$(fs_get "groups/$LAB/signatures?pageSize=100" | jq '[.documents[]? | select(.fields.strokes.bytesValue // "" | length > 40)] | length')" = "$1" ] \
      && { echo "In Firestore: $1 drawn signature(s)"; return 0; }
    sleep 2
  done
  echo "::error::Expected $1 drawn signature(s) in Firestore"
  fs_get "groups/$LAB/signatures?pageSize=100"
  exit 1
}

group_id() {
  fs_get "groups?pageSize=100" \
    | jq -r --arg n "$1" '.documents[]? | select(.fields.name.stringValue == $n) | .name | split("/") | last' \
    | head -1
}

# A phone's very first start takes minutes. It's done once: the second phone is a copy of the first.
SIM_A=$SIM
boot "$SIM_A"
xcrun simctl shutdown "$SIM_A"
SIM_B=$(xcrun simctl clone "$SIM_A" "E2E Phone B") || { echo "::error::Couldn't copy the simulator"; exit 1; }
echo "Two phones ready at $((SECONDS / 60)) min"

use_afternoon
# It types in fields: also shows that iOS's keyboard log can be read, for the day a field loses its focus.
CHECK_KEYBOARD_LOG=1 phase 1-A "$SIM_A" test1_A_setupAndCreateCrews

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
# However often Ana had to tap: one Crew for each name.
CREWS=$(fs_get "groups?pageSize=100" | jq -r '[.documents[]?.fields.name.stringValue] | sort | join(", ")')
if [ "$CREWS" != "$CREW_A, $CREW_B" ]; then
  echo "::error::Expected one $CREW_A and one $CREW_B in Firestore, found: $CREWS"
  exit 1
fi

phase 2-B "$SIM_B" test2_B_joinLabRats TEST_RUNNER_E2E_INVITE_CODE="$CODE"
LAB=$(group_id "$CREW_A")
ROOM=$(group_id "$CREW_B")
phase 3-A "$SIM_A" test3_A_postPhotoToLabRatsOnly
check_time_zone
expect_doc "groups/$LAB/feed" "$CAPTION" "Ana's photo post in Lab Rats"
expect_signature 1
# What each Crew's copy of Ana's class summary says (CrewFanout, docs/firebase.md),
# before her app is opened again: the photo alone sends it.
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

phase 4-B "$SIM_B" test4_B_reactCommentAndSign
expect_doc "groups/$LAB/comments" "$COMMENT" "Ben's comment in Lab Rats"
expect_doc "groups/$LAB/reactions" "$REACTION" "Ben's reaction in Lab Rats"
expect_signature 2
phase 5-A "$SIM_A" test5_A_seesCommentAndRoomiesAttendance

phase 6-B "$SIM_B" test6_B_opensAnaPage

phase 7-A "$SIM_A" test7_A_deletePhoto
echo "::group::Firestore check: the deleted photo"
left() { fs_get "groups/$LAB/$1?pageSize=100&mask.fieldPaths=takenAt&mask.fieldPaths=caption" | jq '.documents // [] | length'; }
for _ in $(seq 1 20); do
  POSTS=$(left feed)
  PHOTOS=$(left photos)
  LAB_SUMMARY=$(summary "$LAB")
  GONE=false
  if [ "$POSTS" = 0 ] && [ "$PHOTOS" = 0 ] \
     && [ "$(jq -r '.photoId.stringValue // empty' <<<"$LAB_SUMMARY")" = "" ] \
     && [ "$(jq -r '.hasClassPhoto.booleanValue // false' <<<"$LAB_SUMMARY")" = "true" ]; then GONE=true; break; fi
  sleep 3
done
echo "Lab Rats: $POSTS post(s), $PHOTOS photo(s), summary $LAB_SUMMARY"
echo "::endgroup::"
if [ "$GONE" != true ]; then
  echo "::error::After deleting, Lab Rats should have no post and no photo, and a summary with hasClassPhoto: true and no photo id"
  exit 1
fi
echo "Firestore check passed: the photo is gone from Lab Rats, and Ana's class still counts there."
phase 8-B "$SIM_B" test8_B_photoIsGone
echo "The whole story passed in $((SECONDS / 60)) min."
