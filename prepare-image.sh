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
  "$CIVM" run "$building" --no-graphics >/dev/null 2>&1 &
  runpid=$!
  for _ in $(seq 1 60); do
    "$CIVM" exec "$building" true >/dev/null 2>&1 && return 0
    sleep 5
  done
  echo "$building did not start" >&2
  return 1
}

# macOS in the VM does not always act on a request from outside to shut down, and `civm stop` then turns
# the VM off with what the guest had not yet written lost. So the guest writes its disk and shuts itself
# down, and this waits until the VM is off.
stop_vm() {
  "$CIVM" exec "$building" /bin/bash -c 'sync && sudo -n /sbin/shutdown -h now' >/dev/null 2>&1 || true
  for _ in $(seq 1 90); do
    kill -0 "$runpid" 2>/dev/null || break
    sleep 2
  done
  if kill -0 "$runpid" 2>/dev/null; then
    echo "$building did not shut down by itself" >&2
    "$CIVM" stop "$building" >/dev/null 2>&1 || true
  fi
  wait "$runpid" 2>/dev/null || true
  runpid=""
}

trap '[ -n "$runpid" ] && { "$CIVM" stop "$building" >/dev/null 2>&1 || kill "$runpid" 2>/dev/null; }' EXIT

"$CIVM" delete "$building" >/dev/null 2>&1 || true
echo "cloning $BASE_IMAGE (pulled first if it isn't here)"
"$CIVM" clone "$BASE_IMAGE" "$building"
"$CIVM" set "$building" --cpu "$CPU" --memory "$MEMORY_MB"

start_vm
# This Mac's ci-runner key, so later VMs are reached with it rather than the image's default password.
# shellcheck disable=SC2016 # $key is expanded in the VM
"$CIVM" key | "$CIVM" exec -i "$building" /bin/bash -c 'set -euo pipefail
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  key=$(cat)
  grep -qxF "$key" ~/.ssh/authorized_keys 2>/dev/null || printf "%s\n" "$key" >> ~/.ssh/authorized_keys
  chmod 600 ~/.ssh/authorized_keys'
"$CIVM" exec "$building" /bin/bash -c "set -euo pipefail
  rm -rf ~/actions-runner && mkdir ~/actions-runner && cd ~/actions-runner
  curl -fsSL -o runner.tar.gz https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/actions-runner-osx-arm64-$RUNNER_VERSION.tar.gz
  echo '$RUNNER_SHA256  runner.tar.gz' | shasum -a 256 -c -
  tar xzf runner.tar.gz && rm runner.tar.gz
  # A fetch whose connection goes quiet is dropped after 60 s, so actions/checkout tries again
  # instead of waiting on it for good (it gives git a copy of this ~/.gitconfig).
  git config --global http.lowSpeedLimit 1000
  git config --global http.lowSpeedTime 60"
# Jobs get the image's login PATH, Homebrew first as on GitHub's runners (the runner would otherwise
# put /usr/bin, and macOS's Python 3.9, ahead), and gcloud a Python it supports.
"$CIVM" exec -i "$building" /bin/bash -s <<'VM'
set -euo pipefail
bash -lc 'printf "%s\n" "$PATH"' > ~/actions-runner/.path
printf 'CLOUDSDK_PYTHON=/opt/homebrew/bin/python3\nLANG=en_US.UTF-8\n' > ~/actions-runner/.env
VM
# Jobs that lay out a DMG window drive Finder with AppleScript. The first time this Mac's SSH session
# (which runs the runner) sends Finder an Apple event, macOS asks on screen whether to allow it, and in a
# job nobody can answer. So it is asked and answered here, through System Events, which the image already
# lets the session control; macOS keeps the answer in the image.
"$CIVM" exec -i "$building" /bin/bash -s <<'VM'
set -uo pipefail
osascript -e 'tell application "Finder" to get name of startup disk' >/tmp/finder.out 2>&1 &
asked=$!
for _ in $(seq 1 30); do
  kill -0 "$asked" 2>/dev/null || break
  osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' \
    >/dev/null 2>&1 && break
  sleep 2
done
wait "$asked"
if grep -q 'error' /tmp/finder.out; then echo "Finder did not answer: $(cat /tmp/finder.out)" >&2; exit 1; fi
VM
stop_vm

# Started again from its disk, the image must take this Mac's key and have the runner and the git
# settings. (Not config.sh: it rewrites .path from the PATH it is run with.)
start_vm
CIVM_KEY_ONLY=1 "$CIVM" exec "$building" true
"$CIVM" exec "$building" /bin/bash -c "set -euo pipefail
  test -x ~/actions-runner/run.sh
  test ! -e ~/actions-runner/runner.tar.gz
  test \"\$(git config --global http.lowSpeedTime)\" = 60
  echo \"runner \$(~/actions-runner/bin/Runner.Listener --version), \$(xcodebuild -version | head -1), macOS \$(sw_vers -productVersion)\""
"$CIVM" exec -i "$building" /bin/bash -s <<'VM'
set -euo pipefail
grep -q /opt/homebrew/bin ~/actions-runner/.path
PATH="$(cat ~/actions-runner/.path)" python3 -c 'import sys; assert sys.version_info >= (3, 10)'
grep -q '^CLOUDSDK_PYTHON=' ~/actions-runner/.env
# Finder answers at once: no permission prompt is waiting (it would hold the event for 2 minutes).
perl -e 'alarm 20; exec @ARGV' osascript -e 'tell application "Finder" to get name of startup disk' >/dev/null
VM
stop_vm
trap - EXIT

"$CIVM" delete "$IMAGE" >/dev/null 2>&1 || true
"$CIVM" rename "$building" "$IMAGE"
echo "image $IMAGE is ready"
