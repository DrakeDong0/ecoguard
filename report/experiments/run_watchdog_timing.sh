#!/bin/bash
# Run from the source repository; this experiment controls only a child it creates.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RESULT="${1:-$ROOT/build/watchdog-timing-repeat.json}"
FIXTURE="$ROOT/build/desktop-tests/Workload.app/Contents/MacOS/Workload"
WATCHDOG="$ROOT/build/EcoGuard.app/Contents/MacOS/EcoGuardWatchdog"
if [[ ! -x "$FIXTURE" || ! -x "$WATCHDOG" ]]; then
  echo 'Build the disposable fixture with npm run test:desktop and the app with npm run build:desktop first.' >&2
  exit 1
fi
mkdir -p "$ROOT/build"
clang -Wall -Wextra -Werror -I "$ROOT/desktop/Sources/CResource/include" \
  "$ROOT/report/experiments/watchdog_timing.c" "$ROOT/desktop/Sources/CResource/CResource.c" \
  "$ROOT/desktop/Sources/CResource/ProcessActions.c" -o "$ROOT/build/watchdog-timing"
"$ROOT/build/watchdog-timing" "$FIXTURE" "$WATCHDOG" > "$RESULT"
printf 'One-minute watchdog observation saved to %s\n' "$RESULT"
