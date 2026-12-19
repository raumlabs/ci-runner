#!/bin/bash
# Builds the local VM image every job starts from: Cirrus Labs' macOS 27 + Xcode image with the
# GitHub Actions runner unpacked in ~/actions-runner. Run it again to move to a new runner or Xcode.
# The image in use is replaced only once the new one has been started again and checked.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=settings.sh
source "$here/settings.sh"

building="$IMAGE-building"
runpid=""

start_vm() {
  "$TART" run "$building" --no-graphics >/dev/null 2>&1 &
  runpid=$!
  for _ in $(seq 1 60); do
    "$TART" exec "$building" true >/dev/null 2>&1 && return 0
    sleep 5
  done
  echo "$building did not start" >&2
  return 1
}

# macOS in the VM does not always act on `tart stop`'s request to shut down, and after its timeout
# tart turns the VM off with what the guest had not yet written lost. So the guest writes its disk
# and shuts itself down, and this waits until the VM is off.
stop_vm() {
  "$TART" exec "$building" /bin/bash -c 'sync && sudo -n /sbin/shutdown -h now' >/dev/null 2>&1 || true
  for _ in $(seq 1 90); do
    kill -0 "$runpid" 2>/dev/null || break
    sleep 2
  done
  if kill -0 "$runpid" 2>/dev/null; then
    echo "$building did not shut down by itself" >&2
    "$TART" stop "$building" >/dev/null 2>&1 || true
  fi
  wait "$runpid" 2>/dev/null || true
  runpid=""
}

trap '[ -n "$runpid" ] && { "$TART" stop "$building" >/dev/null 2>&1 || kill "$runpid" 2>/dev/null; }' EXIT

"$TART" delete "$building" >/dev/null 2>&1 || true
echo "cloning $BASE_IMAGE (pulled first if it isn't here)"
"$TART" clone "$BASE_IMAGE" "$building"
"$TART" set "$building" --cpu "$CPU" --memory "$MEMORY_MB"

start_vm
"$TART" exec "$building" /bin/bash -c "set -euo pipefail
  rm -rf ~/actions-runner && mkdir ~/actions-runner && cd ~/actions-runner
  curl -fsSL -o runner.tar.gz https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/actions-runner-osx-arm64-$RUNNER_VERSION.tar.gz
  echo '$RUNNER_SHA256  runner.tar.gz' | shasum -a 256 -c -
  tar xzf runner.tar.gz && rm runner.tar.gz
  # A fetch whose connection goes quiet is dropped after 60 s, so actions/checkout tries again
  # instead of waiting on it for good (it gives git a copy of this ~/.gitconfig).
  git config --global http.lowSpeedLimit 1000
  git config --global http.lowSpeedTime 60"
stop_vm

# Started again from its disk, the image must have the runner and the git settings.
start_vm
"$TART" exec "$building" /bin/bash -c "set -euo pipefail
  test -x ~/actions-runner/run.sh
  test ! -e ~/actions-runner/runner.tar.gz
  test \"\$(git config --global http.lowSpeedTime)\" = 60
  echo \"runner \$(~/actions-runner/config.sh --version), \$(xcodebuild -version | head -1), macOS \$(sw_vers -productVersion)\""
stop_vm
trap - EXIT

"$TART" delete "$IMAGE" >/dev/null 2>&1 || true
"$TART" rename "$building" "$IMAGE"
echo "image $IMAGE is ready"
