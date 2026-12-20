#!/bin/bash
# Builds ci-runner.app (with civm and the runner scripts inside it).
#   ./build.sh            test, build and install in ~/Applications, then open it
#   ./build.sh --no-open  test, build and install only
#   ./build.sh --release  test, build, sign with a Developer ID, notarize, and zip it as
#                         build/ci-runner-<version>.zip for a GitHub release (installs nothing)
# The version is in VERSION. A release signs with SIGN_IDENTITY (needed when the keychain holds more
# than one "Developer ID Application" identity; raumlabs releases use
# "Developer ID Application: Raum Labs Inc (29G58K327S)") and notarizes with the notarytool keychain
# profile NOTARY_PROFILE (default ci-runner-notary; make it once with `xcrun notarytool store-credentials`).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here"
mode=${1:-}
version=$(tr -d '[:space:]' < VERSION)
build=$(git rev-list --count HEAD 2>/dev/null || echo 1)

if [ "$mode" = --release ]; then
  identities=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p')
  identity=${SIGN_IDENTITY:-}
  if [ -z "$identity" ]; then
    case "$(printf '%s' "$identities" | grep -c .)" in
      0) echo "no Developer ID Application identity in the keychain" >&2; exit 1 ;;
      1) identity=$identities ;;
      *) printf 'several Developer ID identities; set SIGN_IDENTITY to one of:\n%s\n' "$identities" >&2; exit 1 ;;
    esac
  fi
  profile=${NOTARY_PROFILE:-ci-runner-notary}
  xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 ||
    { echo "no notarytool keychain profile \"$profile\": make it with xcrun notarytool store-credentials $profile" >&2; exit 1; }
else
  identity=-
fi

swift test
swift build -c release --product CIRunner
swift build -c release --product civm
bins="$(swift build -c release --show-bin-path)"

app="$here/build/ci-runner.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/runner"
cp "$bins/CIRunner" "$app/Contents/MacOS/ci-runner"
cp "$bins/civm" "$app/Contents/MacOS/civm"
cp Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $build" "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp ../runner-loop.sh ../settings.sh ../prepare-image.sh "$app/Contents/Resources/runner/"

# civm runs the VMs, which takes the virtualization entitlement; it is signed first, then the app around it.
timestamp=$([ "$identity" = - ] && echo --timestamp=none || echo --timestamp)
codesign --force --sign "$identity" --options runtime "$timestamp" --entitlements Resources/civm.entitlements "$app/Contents/MacOS/civm"
codesign --force --sign "$identity" --options runtime "$timestamp" "$app"
codesign --verify --deep --strict "$app"

if [ "$mode" = --release ]; then
  zip="$here/build/ci-runner-$version.zip"
  rm -f "$zip"
  ditto -c -k --keepParent "$app" "$zip"
  xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait
  xcrun stapler staple "$app"
  spctl --assess --type execute --verbose "$app"
  rm -f "$zip"
  ditto -c -k --keepParent "$app" "$zip"
  shasum -a 256 "$zip"
  echo "built $zip ($version, build $build)"
  exit 0
fi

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
echo "installed $target ($version, build $build)"
[ "$mode" = "--no-open" ] || open "$target"
