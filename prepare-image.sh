#!/bin/bash
# Builds the local VM image every job starts from: Cirrus Labs' macOS 27 + Xcode image with the
# GitHub Actions runner unpacked in ~/actions-runner. Run it again to move to a new runner or Xcode.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/settings.sh"

building="$IMAGE-building"
"$TART" delete "$building" >/dev/null 2>&1 || true
echo "cloning $BASE_IMAGE (pulled first if it isn't here)"
"$TART" clone "$BASE_IMAGE" "$building"
"$TART" set "$building" --cpu "$CPU" --memory "$MEMORY_MB"

"$TART" run "$building" --no-graphics >/dev/null 2>&1 &
runpid=$!
trap '"$TART" stop "$building" >/dev/null 2>&1 || kill "$runpid" 2>/dev/null' EXIT

for _ in $(seq 1 60); do
  "$TART" exec "$building" true >/dev/null 2>&1 && break
  sleep 5
done

"$TART" exec "$building" /bin/bash -c "set -euo pipefail
  rm -rf ~/actions-runner && mkdir ~/actions-runner && cd ~/actions-runner
  curl -fsSL -o runner.tar.gz https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/actions-runner-osx-arm64-$RUNNER_VERSION.tar.gz
  echo '$RUNNER_SHA256  runner.tar.gz' | shasum -a 256 -c -
  tar xzf runner.tar.gz && rm runner.tar.gz
  # A fetch whose connection goes quiet is dropped after 60 s, so actions/checkout tries again
  # instead of waiting on it for good (it gives git a copy of this ~/.gitconfig).
  git config --global http.lowSpeedLimit 1000
  git config --global http.lowSpeedTime 60
  echo \"runner \$(./config.sh --version), \$(xcodebuild -version | head -1), macOS \$(sw_vers -productVersion)\""

"$TART" stop "$building"
wait "$runpid" 2>/dev/null || true
trap - EXIT

"$TART" delete "$IMAGE" >/dev/null 2>&1 || true
"$TART" rename "$building" "$IMAGE"
echo "image $IMAGE is ready"
