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
swift test --package-path "$ROOT/desktop" --disable-sandbox \
  --cache-path "$ROOT/.cache/swiftpm/cache" --config-path "$ROOT/.cache/swiftpm/config" \
  --security-path "$ROOT/.cache/swiftpm/security"
