#!/bin/bash
# Stops every runner slot, removes their LaunchAgents and deletes any job VM still around.
# The runner image and the Cirrus image stay; `tart delete raum-runner` and `tart prune` remove them.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=settings.sh
source "$here/settings.sh"

domain="gui/$(id -u)"
for plist in "$HOME"/Library/LaunchAgents/com.raumlabs.ci-runner.*.plist; do
  [ -e "$plist" ] || continue
  label=$(basename "$plist" .plist)
  launchctl bootout "$domain/$label" 2>/dev/null || true
  rm "$plist"
  echo "stopped $label"
done

for vm in $("$TART" list --source local --quiet | grep '^raum-mac-' || true); do
  "$TART" stop "$vm" >/dev/null 2>&1 || true
  "$TART" delete "$vm"
  echo "deleted $vm"
done
