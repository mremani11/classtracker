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

# Tests that need "this week" to have something in it run the app in a time zone where it's between 17:00 and
# 18:00 now, whatever the hour here. The week can't end halfway through, and on a Monday the made-up Crews already
# have classes and photos. Sets HOURS_FROM_UTC. The app gets it from TendanceApp.launch.
use_afternoon() {
  local hour
  hour=$((10#$(date -u +%H)))
  HOURS_FROM_UTC=$((17 - hour))
  [ "$HOURS_FROM_UTC" -le 14 ] || HOURS_FROM_UTC=$((HOURS_FROM_UTC - 24))
  # These names count the other way: Etc/GMT-3 is three hours ahead of UTC.
  APP_TIME_ZONE=$(printf 'Etc/GMT%+d' $((-HOURS_FROM_UTC)))
  export TEST_RUNNER_E2E_TIME_ZONE=$APP_TIME_ZONE
  echo "The app runs in $APP_TIME_ZONE, where it's $(TZ=$APP_TIME_ZONE date '+%A %H:%M')"
}

# Turns a phone on (or waits until it is). It keeps the runner busy for minutes after that; the tests pass
# during it, and it never got quiet in the time worth waiting, so nothing waits for it.
boot() {
  local sim=$1 start=$SECONDS
  xcrun simctl boot "$sim" 2>/dev/null || true
  xcrun simctl bootstatus "$sim" -b | tail -1
  echo "Booted after $((SECONDS - start)) s"
  # No "Speed up your typing" page over the keyboard the first time it comes up.
  xcrun simctl spawn "$sim" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
}

# Keeps the app's own log (TrackingLog: sync errors, created Crews...) and turns the phone off. Its
# data stays on disk.
turn_off() {
  local name=$1 sim=$2
  sleep 2
  cp "$(app_log "$sim")" "$OUT/logs/$name-tracking-log.jsonl" 2>/dev/null || true
  xcrun simctl shutdown "$sim" || true
}

# The app's own log (TrackingLog) on this phone; nothing before the app was ever opened.
app_log() {
  find "$HOME/Library/Developer/CoreSimulator/Devices/$1/data/Containers/Shared" -name tracking-log.jsonl 2>/dev/null | head -1
}

# The app's process on this phone, if it's open.
app_pid() { pgrep -f "$1/.*/ClassTracker.app/ClassTracker" | head -1; }

# While a test runs: every second the app's state and the CPU time it has used, and how busy the Mac is
# (logs/<name>-app-cpu.txt: time, UTC, process, state, CPU time, load). When the app is stuck: a loop uses
# about a second of CPU per second, an app that waits nearly none. On a very busy Mac a loop gets little too: then only
# the look at its threads tells.
watch_cpu() {
  local name=$1 sim=$2 pid="" line
  while sleep 1; do
    line=$([ -n "$pid" ] && ps -o pid=,state=,time= -p "$pid")
    if [ -z "$line" ]; then pid=$(app_pid "$sim"); continue; fi
    echo "$(date -u '+%s %H:%M:%S') $line $(sysctl -n vm.loadavg)"
  done >> "$OUT/logs/$name-app-cpu.txt"
}

# still_stuck <name> <when, from the app's log>: how long the app was stuck at the end, and the CPU time it used.
still_stuck() {
  local since
  since=$(jq -rn --arg t "$2" '$t | fromdateiso8601')
  awk -v since="$since" '
    function seconds(t,  part, n, i, sum) { n = split(t, part, ":"); for (i = 1; i <= n; i++) sum = sum * 60 + part[i]; return sum }
    $1 >= since { if (!first) { first = $1; pid = $3; before = seconds($5) } if ($3 == pid) { last = $1; after = seconds($5) } }
    END {
      if (last > first) printf "at least %d s, and used %.1f s of CPU time in the last %d s", last - since, after - before, last - first
      else printf "for an unknown time (no CPU times of it)"
    }' "$OUT/logs/$1-app-cpu.txt"
}

# While a test runs: writes down what every thread of the app is doing (logs/<name>-app-threads-<n>.txt)
# when the app says it's stuck (UITestHooks.watchMainThread), or the test takes a FAILED picture. At most 6.
watch_app() {
  local name=$1 sim=$2 start log pid stuck now n=0 failed=false why
  start=$(mktemp)
  # What earlier phases wrote doesn't count.
  log=$(app_log "$sim")
  stuck=$(grep -c main_thread_stuck "$log" 2>/dev/null || true)
  stuck=${stuck:-0}
  while sleep 1; do
    why=""
    log=$(app_log "$sim")
    now=$(grep -c main_thread_stuck "$log" 2>/dev/null || true)
    if [ "${now:-0}" -gt "$stuck" ]; then stuck=$now; why=stuck; fi
    if [ "$failed" = false ] && [ -n "$(find "$SHOTS" -name '*FAILED*' -newer "$start" -print -quit)" ]; then failed=true; why=failed; fi
    [ -n "$why" ] || continue
    pid=$(app_pid "$sim")
    [ -n "$pid" ] || continue
    n=$((n + 1))
    # Few looks, and the names of the functions read first, while the app is still there. A longer one once took a busy
    # Mac two minutes, and the next time the app was stuck went by unseen.
    sample "$pid" 1 10 -mayDie -file "$OUT/logs/$name-app-threads-$n-$why.txt" >/dev/null 2>&1
    uptime >> "$OUT/logs/$name-app-threads-$n-$why.txt"
    [ "$n" -lt 6 ] || return
  done
}

# Reads `log show`: leaves out what XCTest itself wrote, with all the lines of each message. Its lists of the whole
# screen are thousands of lines, and pushed the app's own out.
without_xctest() { awk '/^[0-9]+-[0-9]+-[0-9]+ [0-9]+:/ { keep = !/com\.apple\.dt\.xctest/ } keep'; }

# keyboard_log <name> <simulator> <seconds> <since>: each touch and what the keyboard did in the last <seconds>, to
# logs/<name>-keyboard-log.txt, in UTC as in the tests' own messages. Fails, and says why, when it can't be used: there's
# always something of KeyboardArbiter in it when a field was tapped, and something from after <since> (UTC).
keyboard_log() {
  local file="$OUT/logs/$1-keyboard-log.txt" errors why=""
  errors=$(mktemp)
  SIMCTL_CHILD_TZ=UTC xcrun simctl spawn "$2" log show --last "$(($3 / 60 + 1))m" --style compact --predicate \
    'process == "ClassTracker" AND (subsystem == "com.apple.KeyboardArbiter" OR category IN {"EventDispatch", "KeyboardSceneDelegate", "InputSessionChange"} OR eventMessage BEGINSWITH "send gesture actions" OR eventMessage BEGINSWITH "send control actions")' \
    2>"$errors" | without_xctest > "$file" || why="reading it failed: $(head -c 300 "$errors" | tr '\n' ' ')"
  if [ -z "$why" ]; then
    if ! grep -q "com.apple.KeyboardArbiter" "$file"; then
      why="it has no lines of KeyboardArbiter"
    elif ! awk -v since="$4" '/^[0-9]+-/ && $1 " " $2 >= since { found = 1 } END { exit !found }' "$file"; then
      why="its times don't fit the test, which began at $4 UTC"
    fi
  fi
  rm -f "$errors"
  if [ -n "$why" ]; then echo "iOS's keyboard log can't be used: $why"; return 1; fi
  echo "iOS's keyboard log: $(grep -c "com.apple.KeyboardArbiter" "$file") lines of KeyboardArbiter, $(grep -c "send control actions" "$file") control actions, from $(awk '/^[0-9]+-/ { print $1, $2; exit }' "$file") UTC"
}

# focus_excused <keyboard log> <test log>: for every LOST FOCUS iOS itself took the keyboard focus away, between that tap
# and that message. It says so when it lost its keyboard (run 51938077207). Without that a tap gave a field no focus, as
# in run 52302234608: that can be the app's fault, so it fails the test.
focus_excused() {
  local message from to
  while read -r message; do
    from=${message:12:23} to=${message:39:23}
    awk -v from="$from" -v to="$to" '
      /handleKeyboardChange: resignFirstResponder/ { at = $1 " " $2; if (at >= from && at <= to) taken = 1 }
      END { exit !taken }' "$1" || return 1
  done < <(grep -o "LOST FOCUS: .*" "$2")
}

# ui_test <name> <simulator> <Class/test> <.xctestrun> [VAR=value ...]: runs one UI test on a phone that is
# on; its exit code is xcodebuild's, or 1 for a lost keyboard focus that iOS's log doesn't explain. With
# CHECK_KEYBOARD_LOG set that log is read anyway, to know that it can be.
ui_test() {
  local name=$1 sim=$2 test=$3 run=$4 status watcher cpu_watcher last lost found readable=false began=$SECONDS since
  since=$(date -u '+%Y-%m-%d %H:%M:%S')
  shift 4
  watch_app "$name" "$sim" &
  watcher=$!
  watch_cpu "$name" "$sim" &
  cpu_watcher=$!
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
  kill "$watcher" "$cpu_watcher" 2>/dev/null; wait "$watcher" "$cpu_watcher" 2>/dev/null
  grep -o "LOST TAP: .*" "$OUT/logs/$name.log" | sed 's/^/::warning::/' || true
  grep -o "LOST FOCUS: .*" "$OUT/logs/$name.log" | sed 's/^/::warning::/' || true
  grep -oE "(SLOW SWIPE|LATE QUESTION): .*" "$OUT/logs/$name.log" | sed 's/^/::warning::/' || true
  lost=$(grep -c "LOST FOCUS: " "$OUT/logs/$name.log" || true)
  if [ "$status" -ne 0 ] || [ "${lost:-0}" -gt 0 ] || [ -n "${CHECK_KEYBOARD_LOG:-}" ]; then
    if found=$(keyboard_log "$name" "$sim" $((SECONDS - began)) "$since"); then readable=true; echo "$found"; else echo "::warning::$found"; fi
  fi
  if [ "${lost:-0}" -gt 0 ]; then
    if [ "$readable" = false ]; then
      echo "::error::A tap gave a field no keyboard focus, and why is unknown. $found"
      [ "$status" -ne 0 ] || status=1
    elif ! focus_excused "$OUT/logs/$name-keyboard-log.txt" "$OUT/logs/$name.log"; then
      echo "::error::A tap gave a field no keyboard focus, and iOS's log doesn't say that iOS took it away then. This can happen to a person too. See the focus-lost pictures, and $name-keyboard-log.txt in the logs artifact."
      [ "$status" -ne 0 ] || status=1
    fi
  fi
  if [ "$status" -ne 0 ]; then
    last=$(grep main_thread "$(app_log "$sim")" 2>/dev/null | tail -1)
    if [[ "$last" == *main_thread_stuck* ]]; then
      echo "::error::The app was still stuck when the test ended: $(still_stuck "$name" "$(jq -r .t <<<"$last")"). About as much CPU time as time: it was working all along, most likely a loop. Much less: it waited, or got few turns on a busy Mac, which doesn't rule out a loop. Where it was: $name-app-threads-…txt; the CPU time and the Mac's load: $name-app-cpu.txt (logs artifact)."
    fi
    xcrun simctl spawn "$sim" log show --last 5m --style compact --predicate 'process == "ClassTracker"' \
      2>/dev/null | without_xctest | tail -20000 > "$OUT/logs/$name-system-log.txt" || true
  fi
  return "$status"
}
