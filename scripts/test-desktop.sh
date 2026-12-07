#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Native sampler tests require macOS 13 or later and Apple Command Line Tools." >&2
  exit 1
fi
mkdir -p "$ROOT/.cache/clang" "$ROOT/.cache/swiftpm/cache" "$ROOT/.cache/swiftpm/config" "$ROOT/.cache/swiftpm/security"
export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.cache/clang"
FIXTURE="$ROOT/build/desktop-tests/Workload.app/Contents"
mkdir -p "$FIXTURE/MacOS"
clang -Wall -Wextra -Werror -I "$ROOT/desktop/Sources/CResource/include" \
  "$ROOT/desktop/Tests/Fixtures/ActionFixture.c" "$ROOT/desktop/Sources/CResource/CResource.c" \
  "$ROOT/desktop/Sources/CResource/ProcessActions.c" -o "$FIXTURE/MacOS/Workload"
cat > "$FIXTURE/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Workload</string>
  <key>CFBundleIdentifier</key><string>org.example.EcoGuardWorkload</string>
  <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
export ECOGUARD_ACTION_FIXTURE="$FIXTURE/MacOS/Workload"
swift test --package-path "$ROOT/desktop" --disable-sandbox \
  --cache-path "$ROOT/.cache/swiftpm/cache" --config-path "$ROOT/.cache/swiftpm/config" \
  --security-path "$ROOT/.cache/swiftpm/security"
