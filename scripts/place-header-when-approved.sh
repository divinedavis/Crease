#!/bin/bash
# Put the crease-2026-12 header and search images on Crease's live product page
# as soon as Apple has approved both the app and the images.
#
# Apple refuses a placement while the version is in review ("Creating a
# placement is not permitted in AppStoreVersion's current state"), and on a
# live version it only takes APPROVED images, so this waits for both. Run by
# launchd every 30 minutes (~/Library/LaunchAgents/com.crease.place-header.plist);
# on success it removes its own job (the plist first: bootout ends this script).
# Gives up after 14 days.
set -u
LOG="$HOME/Library/Logs/crease-place-header.log"
LABEL=com.crease.place-header
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
STARTED=1798329600   # 2026-12-27 00:00 UTC (1.0 resubmitted with build 79), two weeks' budget
exec >>"$LOG" 2>&1
echo "--- $(date)"
cd "$HOME/projects/dhcr-map/ios/scripts" || exit 1
if "$HOME/.venvs/spendcap/bin/python" asc_creative_assets.py place 6797080792 --prefix crease-2026-12 --yes; then
  echo "placed; removing job"
  rm -f "$PLIST"; launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
elif [ "$(date +%s)" -gt $((STARTED + 14 * 86400)) ]; then
  echo "gave up after 14 days"; rm -f "$PLIST"; launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
fi
