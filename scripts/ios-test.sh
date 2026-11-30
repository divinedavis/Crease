#!/usr/bin/env bash
# Build and run the iOS UI test suite against real data.
#
#   ./scripts/ios-test.sh [simulator name]
set -euo pipefail

SIM="${1:-iPhone 17 Pro}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS="$ROOT/apps/ios"
# Xcode 27.1+ (iOS 27 SDK): exports DEVELOPER_DIR, or stops with a clear message.
# shellcheck disable=SC1091
source "$ROOT/scripts/xcode27.sh"

# Derived data must live outside ~/Desktop: it is iCloud-synced, which stamps
# extended attributes onto the build product, and codesign then rejects it with
# "resource fork, Finder information, or similar detritus not allowed".
DD="${CREASE_DERIVED_DATA:-/tmp/crease-dd}"

echo "==> minting a session for the test customer"
: "${CREASE_TEST_PASSWORD:?set CREASE_TEST_PASSWORD (keychain: crease-test-password)}"
# ios-session.mjs prints exports; if it failed, eval silently produces nothing
# and the script dies later on an unbound variable instead of saying why.
# --with-refresh because Session.swift only injects a test session when both
# halves are present; the flag exists so nothing else prints the refresh token.
SESSION_ENV="$(node "$ROOT/scripts/ios-session.mjs" --with-refresh)" || {
  echo "could not mint a session — is CREASE_TEST_PASSWORD correct?" >&2
  exit 1
}
eval "$SESSION_ENV"
: "${UITEST_ACCESS_TOKEN:?session minting returned no token}"

echo "==> generating project"
(cd "$IOS" && xcodegen generate >/dev/null)
xattr -cr "$IOS" 2>/dev/null || true

# xcodebuild refuses to overwrite an existing result bundle, so a second run
# fails for a reason that has nothing to do with the tests.
rm -rf "$DD/TestResults.xcresult"

# By UDID: under Xcode 27 a name-only destination means "that name on the
# newest runtime", and iOS 27.1 has no "iPhone 17 Pro" (2026-10-17).
SIM_ID=$(xcrun simctl list devices available | grep "    $SIM (" | grep -oE '[0-9A-F-]{36}' | head -1)
[ -n "$SIM_ID" ] || { echo "no simulator named '$SIM'" >&2; exit 1; }
echo "==> testing on $SIM ($SIM_ID)"
# xcodebuild forwards only variables prefixed TEST_RUNNER_ into the test
# runner's environment; a bare NAME=value sets a build setting instead, which
# the tests never see.
cd "$IOS"
export TEST_RUNNER_UITEST_ACCESS_TOKEN="$UITEST_ACCESS_TOKEN"
export TEST_RUNNER_UITEST_REFRESH_TOKEN="$UITEST_REFRESH_TOKEN"

xcodebuild test \
  -project Crease.xcodeproj \
  -scheme Crease \
  -destination "platform=iOS Simulator,id=$SIM_ID" \
  -derivedDataPath "$DD" \
  -resultBundlePath "$DD/TestResults.xcresult" \
  -skip-testing:CreaseUITests/MarketingScreenshots \
  2>&1 | grep -E "Test Case '.*(passed|failed)|error:|TEST (SUCCEEDED|FAILED)" || true

echo "==> result bundle: $DD/TestResults.xcresult"
