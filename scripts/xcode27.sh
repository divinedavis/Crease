#!/usr/bin/env bash
# Sourced by every script that builds, tests or archives the Crease iOS app:
# picks Xcode 27.1 or newer. The app compiles against the iOS 27 SDK (the
# Dynamic Island width check, MetricKit state reporting, AppIntentsTesting,
# XCUIVoiceOverService), so an older Xcode cannot build it — and the Mac's
# default Xcode (xcode-select) is still 26.x. Nothing here changes
# xcode-select; it only exports DEVELOPER_DIR for the calling script.
#
#   CREASE_XCODE=/Applications/Xcode-27.2.app ./scripts/testflight.sh   # pick one by hand
#
# Exits the calling script with a clear message when no suitable Xcode is
# installed. Copied from Velo Maps' scripts/xcode27.sh (2026-11-30).

crease_xcode_version() {   # prints "27.1" for an Xcode.app, or nothing
  "$1/Contents/Developer/usr/bin/xcodebuild" -version 2>/dev/null | awk '/^Xcode /{print $2; exit}'
}

crease_xcode_ok() {        # Xcode 27.1 or newer
  local v; v=$(crease_xcode_version "$1")
  [ -n "$v" ] && awk -v v="$v" 'BEGIN { split(v, p, "."); exit !((p[1] > 27) || (p[1] == 27 && p[2] + 0 >= 1)) }'
}

if [ -z "${CREASE_XCODE_READY:-}" ]; then
  _crease_xcode=""
  if [ -n "${CREASE_XCODE:-}" ]; then
    crease_xcode_ok "$CREASE_XCODE" || {
      echo "ERROR: CREASE_XCODE=$CREASE_XCODE is not Xcode 27.1 or newer (found: $(crease_xcode_version "$CREASE_XCODE" || true))." >&2
      exit 1
    }
    _crease_xcode="$CREASE_XCODE"
  fi
  # CREASE_XCODE_SEARCH: where to look (tests of this script point it elsewhere).
  for _x in ${CREASE_XCODE_SEARCH:-/Applications/Xcode-27.1*.app /Applications/Xcode-27*.app /Applications/Xcode.app /Applications/Xcode-beta.app}; do
    [ -z "$_crease_xcode" ] || break
    [ -d "$_x" ] && crease_xcode_ok "$_x" && _crease_xcode="$_x"
  done
  if [ -z "$_crease_xcode" ]; then
    echo "ERROR: Xcode 27.1 (or newer) is not installed. Crease uses the iOS 27 SDK and will not build" >&2
    echo "       with Xcode $(xcodebuild -version 2>/dev/null | awk '/^Xcode /{print $2; exit}'). Install Xcode 27.1 in /Applications," >&2
    echo "       or point CREASE_XCODE at it: CREASE_XCODE=/path/to/Xcode.app $0 ..." >&2
    exit 1
  fi
  export DEVELOPER_DIR="$_crease_xcode/Contents/Developer"
  export CREASE_XCODE_READY=1
  echo "xcode: $(crease_xcode_version "$_crease_xcode") ($_crease_xcode)" >&2
  unset _x _crease_xcode
fi
