#!/usr/bin/env bash
# Posts a photo 12 times in a row, each time right after opening the app (Tests/ClassTrackerUITests/PostingStressTests.swift).
# Needs SIM and the emulators, as run-scenario.sh does.
set -uo pipefail
: "${SIM:?}"
source "$(dirname "$0")/lib.sh"
boot "$SIM"
ui_test posting "$SIM" PostingStressTests/testPostManyPhotos "$XCTESTRUN"
status=$?
echo "Photos that reached Firestore:"
FS="http://127.0.0.1:8080/v1/projects/demo-tendance/databases/(default)/documents"
for group in $(curl -sfg -H "Authorization: Bearer owner" "$FS/groups?pageSize=100" | jq -r '.documents[]?.name | split("/") | last'); do
  curl -sfg -H "Authorization: Bearer owner" "$FS/groups/$group/feed?pageSize=100" \
    | jq -r --arg g "$group" '.documents[]? | "  \($g): \(.fields.caption.stringValue // "no caption")"'
done
turn_off posting "$SIM"
exit "$status"
