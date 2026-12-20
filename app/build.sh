#!/bin/bash
# Builds ci-runner.app (with civm and the runner scripts inside it) and installs it in ~/Applications.
#   ./build.sh            test, build and install, then open it
#   ./build.sh --no-open  test, build and install only
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here"

swift test
swift build -c release --product CIRunner
swift build -c release --product civm
bins="$(swift build -c release --show-bin-path)"

app="$here/build/ci-runner.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/runner"
cp "$bins/CIRunner" "$app/Contents/MacOS/ci-runner"
# civm runs the VMs, which takes the virtualization entitlement.
cp "$bins/civm" "$app/Contents/MacOS/civm"
codesign --force --sign - --options runtime --entitlements Resources/civm.entitlements "$app/Contents/MacOS/civm"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp ../runner-loop.sh ../settings.sh ../prepare-image.sh "$app/Contents/Resources/runner/"
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict "$app"

# Quit the running app first: its runner loops remove their VMs as it quits.
quit() {
  pgrep -f "$1" >/dev/null || return 0
  osascript -e "tell application id \"$2\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 60); do pgrep -f "$1" >/dev/null || return 0; sleep 1; done
}
quit "ci-runner.app/Contents/MacOS/ci-runner" com.raumlabs.ci-runner

target="$HOME/Applications/ci-runner.app"
mkdir -p "$HOME/Applications"
rm -rf "$target"
ditto "$app" "$target"
echo "installed $target"
[ "${1:-}" = "--no-open" ] || open "$target"
