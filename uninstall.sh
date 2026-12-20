#!/bin/bash
# Stops every runner slot, removes their LaunchAgents and deletes any job VM still around.
# The runner image and the Cirrus image stay; `civm delete raum-runner` removes the first, and the second is in
# ~/Library/Application Support/ci-runner/Images.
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

for vm in $("$CIVM" list --quiet | grep "^$NAME_PREFIX-" || true); do
  "$CIVM" stop "$vm" --timeout 0 >/dev/null 2>&1 || true
  "$CIVM" delete "$vm"
  echo "deleted $vm"
done
