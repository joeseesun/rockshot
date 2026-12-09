#!/bin/bash
# verify-local-ui-tests.sh - Run high-risk UI/hotkey/selection test suites that headless CI skips.
#
# Uses ~/Library/Caches/rockshot-test-derived-data (outside ~/Documents so TCC never blocks dyld)
# and removes the temporary Debug test host afterwards so it can never hijack global shortcuts.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA="$HOME/Library/Caches/rockshot-test-derived-data"

cleanup() {
  rm -rf "$DERIVED_DATA/Build/Products/Debug/Rockshot Debug.app"
}
trap cleanup EXIT

cd "$ROOT_DIR"

echo "==> Running lint-architecture.sh"
./scripts/lint-architecture.sh

echo "==> Running local UI/hotkey/selection/DB verification suites"
xcodebuild test \
  -project Rockshot.xcodeproj \
  -scheme Rockshot \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED_DATA" \
  -parallel-testing-enabled NO \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="" \
  -only-testing:RockshotTests/InlineAreaAnnotateSessionTests \
  -only-testing:RockshotTests/AreaSelectionSessionLifecycleTests \
  -only-testing:RockshotTests/AreaSelectionMultiMonitorReconciliationTests \
  -skip-testing:RockshotTests/AreaSelectionMultiMonitorReconciliationTests/testIsMouseOver_evaluatesFrameAndVisibility \
  -only-testing:RockshotTests/HotkeyUnregistrationTests \
  -only-testing:RockshotTests/CaptureEventTapControllerTests \
  -only-testing:RockshotTests/Issue690InputLockRegressionTests \
  -only-testing:RockshotTests/DatabaseManagerTests \
  -only-testing:RockshotTests/CaptureHistoryStoreTests \
  -only-testing:RockshotTests/AppIdentityManagerTests
