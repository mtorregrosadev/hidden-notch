#!/bin/bash
# Read-only process sampling plus repository-approved non-hosted builds/tests.
# Never launches Hidden Bar or changes system permissions or settings.
set -u
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 2
cd "$root" || exit 2
mode="${1:-}"
case "$mode" in build|unit|probe-build|metrics) ;; *) echo 'usage: bash run-safe.sh build|unit|probe-build|metrics [app PID for metrics]' >&2; exit 2 ;; esac
out="$(mktemp -d "${TMPDIR:-/tmp}/hidden-overflow-qa.XXXXXXXX")" || exit 2
printf 'Results directory: %s\n' "$out"
{
  date -u '+UTC %Y-%m-%dT%H:%M:%SZ'
  sw_vers
  uname -m
  xcodebuild -version
  printf 'commit: '; git rev-parse HEAD
  printf 'workspace changes: '; git status --porcelain | wc -l | tr -d ' '
  printf '\nmode: %s\n' "$mode"
} > "$out/environment.txt" 2>&1
case "$mode" in
  build)
    xcodebuild -project 'Hidden Bar.xcodeproj' -scheme 'Hidden Bar' -configuration Debug-Direct \
      -derivedDataPath "$out/derived-data" CODE_SIGNING_ALLOWED=NO build > "$out/build.log" 2>&1
    rc=$?
    ;;
  unit)
    # The script explicitly excludes the app-hosted HiddenTests target.
    HIDDEN_TEST_DD="$out/tests" scripts/test.sh --unit-only --serial > "$out/unit.log" 2>&1
    rc=$?
    ;;
  probe-build)
    # Compile only. Running the probe requires an explicitly supervised test.
    xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -parse-as-library \
      hidden/Features/NotchOverflow/StatusItemCapture.swift \
      docs/verification/interactive-overflow-poc/Probe.swift \
      -o "$out/hidden-overflow-probe" > "$out/probe-build.log" 2>&1
    rc=$?
    ;;
  metrics)
    pid="${2:-}"
    case "$pid" in ''|*[!0-9]*) echo 'metrics requires the PID of an already running app' >&2; exit 2 ;; esac
    [ "$pid" -gt 0 ] || { echo 'PID must be positive' >&2; exit 2; }
    # The user selects the process. Detect a changed process identity where possible.
    window_pid="$(pgrep -x WindowServer | head -n 1)"
    app_identity="$(ps -p "$pid" -o comm= -o lstart=)"
    window_identity=""
    [ -z "$window_pid" ] || window_identity="$(ps -p "$window_pid" -o comm= -o lstart= 2>/dev/null)"
    [ -n "$app_identity" ] || { echo 'app process not found' >&2; exit 1; }
    rc=0
    for n in 1 2 3; do
      {
        date -u '+UTC %Y-%m-%dT%H:%M:%SZ'
        for pair in app window; do
          if [ "$pair" = app ]; then target="$pid"; expected="$app_identity"; else target="$window_pid"; expected="$window_identity"; fi
          if [ -z "$target" ] || [ -z "$expected" ]; then echo "$pair ps: unavailable; footprint: unavailable"; continue; fi
          current="$(ps -p "$target" -o comm= -o lstart=)"
          if [ "$current" != "$expected" ] || [ -z "$current" ]; then echo "$pair ps: unavailable (process changed); footprint: unavailable"; [ "$pair" != app ] || rc=1; continue; fi
          printf '%s ps: ' "$pair"
          ps -p "$target" -o pid=,etime=,%cpu=,rss= || { echo 'unavailable'; [ "$pair" != app ] || rc=1; }
          if footprint -p "$target" > "$out/footprint-$pair-$n.txt" 2>&1; then
            echo "$pair footprint: available"
            head -n 3 "$out/footprint-$pair-$n.txt"
          else
            echo "$pair footprint: unavailable (see footprint-$pair-$n.txt)"
          fi
        done
      } > "$out/sample-$n.txt"
      [ "$n" -eq 3 ] || sleep 2
    done
    ;;
esac
printf '%s\n' "$rc" > "$out/exit-code.txt"
echo "Exit: $rc"
exit "$rc"
