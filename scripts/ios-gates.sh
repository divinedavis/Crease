#!/usr/bin/env bash
# Apple's four quality checks, run by testflight.sh before every upload
# (owner, 2026-10-02/03: "make sure we do 1-4 before any push to test flight",
# and they must follow the app as features come and go).
#
#   1. Swift Testing  — the @Test suites in CreaseTests must run (and pass)
#   2. XCUITest       — the whole UI suite, incl. AccessibilityAuditTests
#                       (performAccessibilityAudit on every screen it reaches)
#   3. XCTMetric      — PerformanceTests, judged by ios-perf-gate.py against
#                       the median of the last 5 passing ships
#   4. MetricKit      — the subscriber is still wired; the Xcode Organizer's
#                       field numbers for recent builds are printed
# plus ios-coverage-gate.py: every screen under Features/ is executed by a test,
# and gate 5: the Siri / Shortcuts / Spotlight intents (AppIntentsTesting) and
# the VoiceOver test, on their own iOS 27.1 simulator (CreaseIntents scheme).
#
#   ./scripts/ios-gates.sh            # all of it (testflight.sh runs this)
#   ./scripts/ios-gates.sh intents    # gate 5 only
#   SIM_ID=<udid> ./scripts/ios-gates.sh
#   CREASE_INTENTS_IOS=27.1           # the runtime gate 5 runs on (default 27.1)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS="$ROOT/apps/ios"
# Xcode 27.1+ (iOS 27 SDK): exports DEVELOPER_DIR, or stops with a clear message.
# shellcheck disable=SC1091
source "$ROOT/scripts/xcode27.sh"
STAGE="${1:-all}"
case "$STAGE" in all|intents) ;; *) echo "usage: ios-gates.sh [all|intents]" >&2; exit 2 ;; esac
DD="${CREASE_DERIVED_DATA:-/tmp/crease-dd}"
# The automatic DerivedData cleanup can delete this between runs, and the gate
# logs are written into it before xcodebuild would create it.
mkdir -p "$DD"
PY="${PY:-$HOME/.venvs/spendcap/bin/python}"

SIM_ID="${SIM_ID:-$(xcrun simctl list devices available -j | python3 -c "import json,sys
d=json.load(sys.stdin)
print(next(iter([v['udid'] for r in d['devices'].values() for v in r if v.get('name')=='iPhone 17 Pro']), ''))")}"
[ -n "$SIM_ID" ] || { echo "no iPhone 17 Pro simulator" >&2; exit 1; }
if [ "$STAGE" = "all" ]; then
  xcrun simctl boot "$SIM_ID" 2>/dev/null || true
  xcrun simctl bootstatus "$SIM_ID" -b >/dev/null 2>&1 || true
fi

# Gate 5. AppIntentsTesting cannot load on an iOS 26 simulator, so these run
# on their own iOS 27.1 one — and only one simulator at a time on this Mac:
# the main one is shut down first, this one is shut down after, pass or fail.
intents_gate() {
  echo "==> gate 5: Siri intents + VoiceOver on iOS ${CREASE_INTENTS_IOS:-27.1}"
  local want="${CREASE_INTENTS_IOS:-27.1}" runtime sim27 log="$DD/intents.log" status passed
  runtime=$(xcrun simctl list runtimes -j | python3 -c "import json,sys
want=sys.argv[1]
r=[x['identifier'] for x in json.load(sys.stdin)['runtimes'] if x.get('platform','iOS')=='iOS' and x.get('isAvailable') and x['version'].startswith(want)]
print(r[0] if r else '')" "$want")
  [ -n "$runtime" ] || { echo "GATE FAILED: no iOS $want simulator runtime installed (Xcode > Settings > Components)" >&2; exit 1; }
  # A name no other script matches: testflight.sh greps "iPhone 17 Pro (" and
  # the gates above want exactly "iPhone 17 Pro".
  local name="Crease Intents iOS $want"
  sim27=$(xcrun simctl list devices available -j | python3 -c "import json,sys
rt,name=sys.argv[1],sys.argv[2]
print(next(iter([v['udid'] for v in json.load(sys.stdin)['devices'].get(rt,[]) if v['name']==name]),''))" "$runtime" "$name")
  if [ -z "$sim27" ]; then
    # The iPhone 17 Pro if this runtime takes it, else its first iPhone: the
    # iOS 27.1 runtime supports only the iPhone Duo (2026-11-30).
    local devtype
    devtype=$(xcrun simctl list runtimes -j | python3 -c "import json,sys
rt=sys.argv[1]
types=[d['identifier'] for r in json.load(sys.stdin)['runtimes'] if r['identifier']==rt for d in r.get('supportedDeviceTypes',[]) if d.get('productFamily','iPhone')=='iPhone']
pro=[t for t in types if t.endswith('iPhone-17-Pro')]
print((pro or types or [''])[0])" "$runtime")
    [ -n "$devtype" ] || { echo "GATE FAILED: the iOS $want runtime offers no iPhone simulator" >&2; exit 1; }
    sim27=$(xcrun simctl create "$name" "$devtype" "$runtime") \
      || { echo "GATE FAILED: could not create the iOS $want simulator ($devtype)" >&2; exit 1; }
  fi
  xcrun simctl shutdown "$SIM_ID" 2>/dev/null || true
  xcrun simctl boot "$sim27" 2>/dev/null || true
  xcrun simctl bootstatus "$sim27" -b >/dev/null 2>&1 || true
  xcrun simctl uninstall "$sim27" com.divinedavis.crease 2>/dev/null || true
  # The demo customer's three orders, as the intent tests expect them.
  CREASE_ALLOW_PROD=1 node "$ROOT/scripts/seed-marketing.mjs" >/dev/null
  set +e
  xcodebuild test -project Crease.xcodeproj -scheme CreaseIntents \
    -destination "platform=iOS Simulator,id=$sim27" -derivedDataPath "$DD" -jobs 4 \
    -retry-tests-on-failure -test-iterations 2 2>&1 \
    | grep -E "Test Case '.*(passed|failed)|error:|Test run with|✘|TEST (SUCCEEDED|FAILED)" > "$log"
  status=${PIPESTATUS[0]}
  set -e
  xcrun simctl shutdown "$sim27" 2>/dev/null || true
  tail -15 "$log"
  [ "$status" -eq 0 ] || { echo "GATE FAILED: intent / VoiceOver tests failed (log $log)" >&2; exit 1; }
  # xcodebuild passes with zero tests run; make the gate prove it ran.
  passed=$(grep -c "' passed (" "$log" || true)
  [ "$passed" -gt 0 ] || { echo "GATE FAILED: zero intent tests ran" >&2; exit 1; }
  grep -q "VoiceOverUITests" "$log" || { echo "GATE FAILED: the VoiceOver test did not run" >&2; exit 1; }
  echo "==> gate 5: $passed intent / VoiceOver test(s) passed"
}

if [ "$STAGE" = "intents" ]; then
  echo "==> minting a session for the test customer"
  CREASE_TEST_PASSWORD="${CREASE_TEST_PASSWORD:-$(security find-generic-password -s crease-test-password -w 2>/dev/null || true)}"
  export CREASE_TEST_PASSWORD
  : "${CREASE_TEST_PASSWORD:?keychain item crease-test-password missing}"
  SESSION_ENV="$(node "$ROOT/scripts/ios-session.mjs" --with-refresh)" || { echo "could not mint a session" >&2; exit 1; }
  eval "$SESSION_ENV"
  export TEST_RUNNER_UITEST_ACCESS_TOKEN="$UITEST_ACCESS_TOKEN" TEST_RUNNER_UITEST_REFRESH_TOKEN="$UITEST_REFRESH_TOKEN"
  (cd "$IOS" && xcodegen generate >/dev/null)
  xattr -cr "$IOS" 2>/dev/null || true
  cd "$IOS"
  intents_gate
  exit 0
fi

echo "==> gate 4a: MetricKit still wired"
grep -q "MXMetricManager.shared.add" "$IOS/Crease/Core/Metrics.swift" \
  && grep -q "\[MXDiagnosticPayload\]" "$IOS/Crease/Core/Metrics.swift" \
  && grep -rq "Metrics.shared.start()" "$IOS/Crease" \
  || { echo "GATE FAILED: Core/Metrics.swift or its start() call is gone" >&2; exit 1; }

echo "==> minting a session for the test customer"
CREASE_TEST_PASSWORD="${CREASE_TEST_PASSWORD:-$(security find-generic-password -s crease-test-password -w 2>/dev/null || true)}"
export CREASE_TEST_PASSWORD
: "${CREASE_TEST_PASSWORD:?keychain item crease-test-password missing}"
SESSION_ENV="$(node "$ROOT/scripts/ios-session.mjs" --with-refresh)" || { echo "could not mint a session" >&2; exit 1; }
eval "$SESSION_ENV"
export TEST_RUNNER_UITEST_ACCESS_TOKEN="$UITEST_ACCESS_TOKEN" TEST_RUNNER_UITEST_REFRESH_TOKEN="$UITEST_REFRESH_TOKEN"

# The UI tests read the demo customer's orders (and the cancel test uses one
# up); seed-marketing rewrites the same fixed rows, so it is safe every run.
echo "==> seeding the demo customer's orders"
CREASE_ALLOW_PROD=1 node "$ROOT/scripts/seed-marketing.mjs" >/dev/null

(cd "$IOS" && xcodegen generate >/dev/null)
xattr -cr "$IOS" 2>/dev/null || true
cd "$IOS"
# a fresh install: permissions and keychain state from an earlier run must not
# decide a test
xcrun simctl uninstall "$SIM_ID" com.divinedavis.crease 2>/dev/null || true

run() {   # run <result bundle> <log> <xcodebuild test args...>
  local bundle="$1" log="$2"; shift 2
  rm -rf "$bundle"
  set +e
  xcodebuild test -project Crease.xcodeproj -scheme Crease \
    -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$DD" \
    -resultBundlePath "$bundle" "$@" 2>&1 \
    | grep -E "Test Case '.*(passed|failed)|error:|Test run with|✘|TEST (SUCCEEDED|FAILED)" > "$log"
  local status=${PIPESTATUS[0]}
  set -e
  tail -15 "$log"
  if [ "$status" -ne 0 ]; then
    echo "---- failures ($log) ----"; grep -E "error:|' failed \(|✘" "$log" | head -40 || true
    echo "GATE FAILED: tests failed (full results: $bundle)" >&2
    exit 1
  fi
}

echo "==> gates 1+2: unit tests (XCTest + Swift Testing) and every XCUITest incl. the accessibility audit"
# A test that fails is run once more (Xcode's own retry): these tests talk to
# production over the network, and one slow response or dropped tap should not
# block a ship. A real regression fails both times and still stops it.
run "$DD/Gates.xcresult" "$DD/gates.log" -enableCodeCoverage YES -retry-tests-on-failure -test-iterations 2 \
  -skip-testing:CreaseUITests/MarketingScreenshots -skip-testing:CreaseUITests/PerformanceTests
# xcodebuild passes with zero tests run; make each gate prove it ran
grep -qE "Test run with [1-9][0-9]* tests?.* passed" "$DD/gates.log" \
  || { echo "GATE FAILED: no Swift Testing tests ran" >&2; exit 1; }
grep -q "AccessibilityAuditTests" "$DD/gates.log" \
  || { echo "GATE FAILED: the accessibility audit did not run" >&2; exit 1; }
[ "$(grep -c "' passed (" "$DD/gates.log")" -gt 20 ] \
  || { echo "GATE FAILED: suspiciously few XCTest cases passed" >&2; exit 1; }

echo "==> coverage: every Features/ screen is exercised"
python3 "$ROOT/scripts/ios-coverage-gate.py" "$DD/Gates.xcresult"

echo "==> gate 3: performance"
xcrun simctl uninstall "$SIM_ID" com.divinedavis.crease 2>/dev/null || true
CREASE_ALLOW_PROD=1 node "$ROOT/scripts/seed-marketing.mjs" >/dev/null
run "$DD/Perf.xcresult" "$DD/perf.log" -only-testing:CreaseUITests/PerformanceTests
python3 "$ROOT/scripts/ios-perf-gate.py" "$DD/Perf.xcresult" --record

intents_gate

echo "==> gate 4b: Xcode Organizer (report only)"
"$PY" "$ROOT/scripts/organizer-report.py" || echo "warning: Organizer report unavailable"
echo "==> all quality gates passed"
