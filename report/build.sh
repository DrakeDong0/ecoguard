#!/bin/bash
set -euo pipefail
REPORT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUTPUT_DIR="$REPORT_DIR/../output/pdf"
mkdir -p "$OUTPUT_DIR"
cd "$REPORT_DIR"
if command -v tectonic >/dev/null 2>&1; then
  tectonic --keep-logs --outdir "$OUTPUT_DIR" main.tex
elif command -v latexmk >/dev/null 2>&1; then
  latexmk -pdf -interaction=nonstopmode -halt-on-error -outdir="$OUTPUT_DIR" main.tex
else
  echo 'Install Tectonic or a TeX distribution with latexmk, then run bash report/build.sh.' >&2
  exit 1
fi
mv "$OUTPUT_DIR/main.pdf" "$OUTPUT_DIR/EcoGuard-Final-Report.pdf"
printf 'Report: %s\n' "$OUTPUT_DIR/EcoGuard-Final-Report.pdf"
