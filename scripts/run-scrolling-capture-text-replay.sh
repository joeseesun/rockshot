#!/bin/bash
# Replay deterministic CoreText pages through the manual scrolling stitcher.
#   ./scripts/run-scrolling-capture-text-replay.sh
#   ./scripts/run-scrolling-capture-text-replay.sh p=article p=cards s=jump
#   REUSE=1 ./scripts/run-scrolling-capture-text-replay.sh p=duplicate

set -euo pipefail

if [[ "$(uname -s)" != Darwin ]] || ! command -v swiftc >/dev/null 2>&1; then
  echo "Text replay requires macOS and Swift (Xcode Command Line Tools)." >&2
  exit 1
fi

cd "$(dirname "$0")/.."
out=.build/scroll-text
src=Rockshot/Services/Capture/ScrollingCapture
bench=scripts/swift-tools/scrolling-capture-accuracy
mkdir -p "$out"

if [[ "${REUSE:-0}" != 1 || ! -x "$out/text-replay" ]]; then
  swiftc -O -parse-as-library -module-cache-path "$PWD/$out/cache" \
    "$bench/scrolling-capture-text-replay.swift" \
    "$bench/scrolling-capture-accuracy-support.swift" \
    "$src"/ScrollingCapture{Stitcher,StickyEdges,EdgeDimmingDetector,OffsetVerifier,Overlap,GlobalMatcher}.swift \
    -o "$out/text-replay"
fi
exec "$out/text-replay" "$@"
