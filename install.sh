#!/bin/bash
# Runs each runner slot as a LaunchAgent of this user: it starts at login and is restarted if it
# stops. Run it again after changing settings.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=settings.sh
source "$here/settings.sh"

if [ -z "$OWNER" ]; then
  echo "set OWNER (and OWNER_KIND, LABEL) in settings.sh first" >&2
  exit 1
fi
mkdir -p "$LOG_DIR" "$HOME/Library/LaunchAgents"
domain="gui/$(id -u)"

for slot in $(seq 1 "$SLOTS"); do
  label="com.raumlabs.ci-runner.$slot"
  plist="$HOME/Library/LaunchAgents/$label.plist"
  cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$here/runner-loop.sh</string>
    <string>$slot</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>CIVM</key><string>$CIVM</string>
    <key>OWNER</key><string>$OWNER</string>
    <key>OWNER_KIND</key><string>$OWNER_KIND</string>
    <key>LABEL</key><string>$LABEL</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Standard</string>
  <key>StandardOutPath</key><string>$LOG_DIR/slot-$slot.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/slot-$slot.log</string>
</dict>
</plist>
EOF
  launchctl bootout "$domain/$label" 2>/dev/null || true
  launchctl bootstrap "$domain" "$plist"
  echo "started $label (log: $LOG_DIR/slot-$slot.log)"
done
