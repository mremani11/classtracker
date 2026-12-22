# Shared by run-scenario.sh, run-update.sh and run-screenshots.sh (source it). Needs:
#   DERIVED_DATA     the derived data path used by `xcodebuild build-for-testing`
#   OUT              output folder (screenshots/, results/, logs/)
: "${DERIVED_DATA:?}" "${OUT:?}"

APP_ID=com.classtracker.app
mkdir -p "$OUT/screenshots" "$OUT/results" "$OUT/logs"
# Absolute: the test runner on the simulator writes the PNGs here.
SHOTS="$(cd "$OUT/screenshots" && pwd)"

XCTESTRUN=$(ls "$DERIVED_DATA"/Build/Products/*.xctestrun 2>/dev/null | head -1)
[ -n "$XCTESTRUN" ] || { echo "::error::No .xctestrun file: was the app built for testing?"; exit 1; }

# Turns a phone on (or waits until it is) and gives it a moment. A fresh boot keeps the runner's few
# cores busy for minutes; the tests have been shown to pass during that, so it isn't waited out.
boot() {
  local sim=$1 idle start=$SECONDS
  xcrun simctl boot "$sim" 2>/dev/null || true
  xcrun simctl bootstatus "$sim" -b | tail -1
  echo "Booted after $((SECONDS - start)) s"
  # No "Speed up your typing" page over the keyboard the first time it comes up.
  xcrun simctl spawn "$sim" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
  for _ in 1 2 3; do
    idle=$(top -l 2 -n 0 -s 3 | awk '/CPU usage/ {v=$7} END {sub(/%/, "", v); print int(v)}')
    [ "${idle:-0}" -ge 40 ] && break
    sleep 3
  done
  echo "Went on after $((SECONDS - start)) s (CPU ${idle:-?}% idle)"
}

# Keeps the app's own log (TrackingLog: sync errors, created Crews...) and turns the phone off. Its
# data stays on disk.
turn_off() {
  local name=$1 sim=$2
  sleep 2
  find "$HOME/Library/Developer/CoreSimulator/Devices/$sim/data/Containers/Shared" \
    -name tracking-log.jsonl -exec cp {} "$OUT/logs/$name-tracking-log.jsonl" \; 2>/dev/null || true
  xcrun simctl shutdown "$sim" || true
}

# ui_test <name> <simulator> <Class/test> <.xctestrun> [VAR=value ...]: runs one UI test on a phone that is
# on; its exit code is xcodebuild's.
ui_test() {
  local name=$1 sim=$2 test=$3 run=$4 status
  shift 4
  for attempt in 1 2; do
    rm -rf "$OUT/results/$name.xcresult"
    env "$@" TEST_RUNNER_E2E_SCREENSHOT_DIR="$SHOTS" \
      xcodebuild test-without-building \
        -xctestrun "$run" \
        -destination "platform=iOS Simulator,id=$sim" \
        -only-testing:"ClassTrackerUITests/$test" \
        -resultBundlePath "$OUT/results/$name.xcresult" \
        -collect-test-diagnostics never \
        2>&1 | tee "$OUT/logs/$name.log" | xcbeautify --renderer github-actions
    status=${PIPESTATUS[0]}
    # 70: xcodebuild couldn't find the simulator, so no test ran. Anything else is a real result.
    [ "$status" -eq 70 ] && [ "$attempt" -eq 1 ] || break
    echo "xcodebuild didn't see the simulator; trying once more"
    sleep 20
  done
  return "$status"
}
