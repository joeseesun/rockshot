#!/bin/bash
# lint-architecture.sh - Enforce repo invariants that used to live only as prose in CLAUDE.md.
#
# Each check replaces a sentence an agent had to read and remember. If a check fails, the
# message says what to do; no doc lookup needed.
#
#   md-membership     Every *.md under Rockshot/ is a membershipException in project.pbxproj.
#                     The folder is a file-system-synchronized group, so a missing exception
#                     copies the Markdown file into Rockshot.app.
#   ui-no-database    Rockshot/Features/ never imports GRDB. Views reach data through Services/.
#   clipboard-access  NSPasteboard.accessBehavior is read only in ClipboardAccess.swift, the single
#                     exit for macOS 15.4+ clipboard privacy (onboarding, panel banner, settings).
#   license-upstream  LICENSE keeps the upstream Snapzy copyright line (BSD-3 requirement).
#   no-prod-print     Production Swift under Rockshot/ logs via DiagnosticLogger, not bare print().
#   ci-skip-ratchet   ROCKSHOT_CI_SKIP_TESTS in .github/workflows/ci.yml never grows above baseline.
#   unsafe-ratchet    nonisolated(unsafe) and @unchecked Sendable counts never grow above baseline.
#
# Usage: ./scripts/lint-architecture.sh        Exit codes: 0 clean, 1 violations found.

set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

FAILED=0
fail() {
  printf 'lint-architecture [%s] %s\n' "$1" "$2" >&2
  FAILED=1
}

# ============================================================
# md-membership
# ============================================================
PBXPROJ="Rockshot.xcodeproj/project.pbxproj"
while IFS= read -r md; do
  rel="${md#Rockshot/}"
  if ! grep -qF -- "$rel," "$PBXPROJ"; then
    fail md-membership "$md is copied into the app bundle. Add '$rel,' to membershipExceptions in $PBXPROJ."
  fi
done < <(find Rockshot -name '*.md' -not -path '*/.build/*' | sort)

# ============================================================
# ui-no-database
# ============================================================
while IFS= read -r hit; do
  fail ui-no-database "$hit — UI must not import GRDB; add a method to the matching Services/ store."
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+GRDB' Rockshot/Features || true)

# ============================================================
# clipboard-access
# ============================================================
while IFS= read -r hit; do
  fail clipboard-access "$hit — read clipboard privacy state through ClipboardAccess, not NSPasteboard directly."
done < <(grep -rn --include='*.swift' 'accessBehavior' Rockshot \
  | grep -v '^Rockshot/Services/ClipboardLibrary/ClipboardAccess.swift:' \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)

# ============================================================
# license-upstream
# ============================================================
if ! grep -qE '^Copyright \(c\) [0-9]{4}, Trong Duong Duc' LICENSE; then
  fail license-upstream "LICENSE lost the upstream Snapzy copyright line. BSD-3 requires keeping it."
fi

# ============================================================
# no-prod-print
# ============================================================
while IFS= read -r hit; do
  fail no-prod-print "$hit — use DiagnosticLogger.shared instead of bare print() in production code."
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*print\(' Rockshot \
  | grep -v '^Rockshot/Features/Onboarding/Managers/RockshotOnboardingPerfHarness.swift:' || true)

# ============================================================
# ci-skip-ratchet
# ============================================================
CI_SKIP_MAX=63
CI_SKIP_COUNT=$(awk '
  /ROCKSHOT_CI_SKIP_TESTS:/ { in_block=1; next }
  in_block && /^[[:space:]]*RockshotTests\// { count++; next }
  in_block && !/^[[:space:]]*$/ { in_block=0 }
  END { print count+0 }
' .github/workflows/ci.yml)
if [ "$CI_SKIP_COUNT" -gt "$CI_SKIP_MAX" ]; then
  fail ci-skip-ratchet "ROCKSHOT_CI_SKIP_TESTS grew to $CI_SKIP_COUNT (max $CI_SKIP_MAX). Fix the test or move it to scripts/verify-local-ui-tests.sh instead of expanding the skip list."
fi

# ============================================================
# unsafe-ratchet
# ============================================================
UNSAFE_NONISOLATED_MAX=17
UNCHECKED_SENDABLE_MAX=61
UNSAFE_NONISOLATED_COUNT=$(grep -ro --include='*.swift' 'nonisolated(unsafe)' Rockshot | wc -l | tr -d ' ')
UNCHECKED_SENDABLE_COUNT=$(grep -ro --include='*.swift' '@unchecked Sendable' Rockshot | wc -l | tr -d ' ')
if [ "$UNSAFE_NONISOLATED_COUNT" -gt "$UNSAFE_NONISOLATED_MAX" ]; then
  fail unsafe-ratchet "nonisolated(unsafe) count grew to $UNSAFE_NONISOLATED_COUNT (max $UNSAFE_NONISOLATED_MAX). Wrap mutable state in a lock-guarded helper instead of adding raw nonisolated(unsafe)."
fi
if [ "$UNCHECKED_SENDABLE_COUNT" -gt "$UNCHECKED_SENDABLE_MAX" ]; then
  fail unsafe-ratchet "@unchecked Sendable count grew to $UNCHECKED_SENDABLE_COUNT (max $UNCHECKED_SENDABLE_MAX). Prefer value types, actors, or @MainActor isolation."
fi

exit $FAILED
