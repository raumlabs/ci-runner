#!/bin/bash
# Builds the local VM image every job starts from, with the GitHub Actions runner unpacked in
# ~/actions-runner: Cirrus Labs' macOS 27 + Xcode image, or with GUEST=linux their Ubuntu 24.04. Run it
# again to move to a new runner, Xcode or Ubuntu. The image in use is replaced only once the new one has
# been started again and checked.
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
# Cirrus Labs' Ubuntu disk is 20 GB, 13 GB of it free: too little for a monorepo's checkout and
# node_modules. The file is sparse, so the larger disk costs nothing until a job writes to it.
if [ "$GUEST" = linux ]; then "$CIVM" set "$building" --disk-size "$DISK_GB"; fi

provision_macos() {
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
}

provision_linux() {
# The partition and file system take the room civm set gave the disk. Ubuntu's own background apt runs
# are turned off, so a job that installs packages doesn't find dpkg locked. The packages are what
# GitHub's Ubuntu runners have and jobs commonly expect; the runner's own dependencies come from its
# installdependencies.sh. What GitHub's Ubuntu runners have and workflows use without installing it
# is here too: Node.js (the current LTS; pnpm/action-setup runs before actions/setup-node and needs a
# node), with `npm install -g` open to the admin user as there, GitHub CLI (gh), Rust (rustup), and
# Docker with Compose and Buildx, for `services:` containers and testcontainers (admin is in the docker
# group, as GitHub's runner user is). And
# /home/runner, GitHub's runner's home that workflows write into by name, is there for admin to write in.
# A 4 GB swap file, as GitHub's Ubuntu runners have: without it a workspace's parallel typechecks ran the
# 8 GB VM out of memory and the kernel killed them (typerail's CI, 2026-12-22).
"$CIVM" exec -i "$building" /bin/bash -s <<'VM'
set -euo pipefail
sudo -n growpart /dev/vda 1 || true
sudo -n resize2fs /dev/vda1
sudo -n systemctl disable --now unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1 || true
export DEBIAN_FRONTEND=noninteractive
sudo -n -E apt-get update -q
sudo -n -E apt-get install -yq --no-install-recommends \
  build-essential ca-certificates curl git git-lfs gnupg jq lsb-release openssh-client \
  python3 python3-pip python3-venv rsync unzip wget xz-utils zip zstd
cd ~/actions-runner && sudo -n DEBIAN_FRONTEND=noninteractive ./bin/installdependencies.sh >/dev/null 2>&1
sudo -n apt-get clean
node=$(curl -fsSL https://nodejs.org/dist/index.json | jq -r '[.[] | select(.lts != false)][0].version')
cd /tmp
curl -fsSLO "https://nodejs.org/dist/$node/node-$node-linux-arm64.tar.xz"
curl -fsSL "https://nodejs.org/dist/$node/SHASUMS256.txt" | grep " node-$node-linux-arm64.tar.xz\$" | sha256sum -c -
sudo -n tar xJf "node-$node-linux-arm64.tar.xz" -C /usr/local --strip-components=1 --no-same-owner \
  --exclude CHANGELOG.md --exclude LICENSE --exclude README.md
rm "node-$node-linux-arm64.tar.xz"
sudo -n chown -R "$(id -un)" /usr/local/bin /usr/local/lib/node_modules /usr/local/include /usr/local/share
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg |
  sudo -n tee /usr/share/keyrings/githubcli-archive-keyring.gpg >/dev/null
echo "deb [arch=arm64 signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" |
  sudo -n tee /etc/apt/sources.list.d/github-cli.list >/dev/null
sudo -n -E apt-get update -q
sudo -n -E apt-get install -yq gh docker.io docker-buildx docker-compose-v2
sudo -n usermod -aG docker "$(id -un)"
sudo -n systemctl enable docker.service containerd.service >/dev/null 2>&1
sudo -n apt-get clean
curl -fsSL https://sh.rustup.rs | sh -s -- -y -q --profile minimal --default-toolchain stable
sudo -n install -d -o "$(id -un)" -g "$(id -gn)" /home/runner
sudo -n fallocate -l 4G /swapfile
sudo -n chmod 600 /swapfile
sudo -n mkswap /swapfile >/dev/null
echo '/swapfile none swap sw 0 0' | sudo -n tee -a /etc/fstab >/dev/null
printf 'LANG=C.UTF-8\n' > ~/actions-runner/.env
bash -lc 'printf "%s\n" "$PATH"' > ~/actions-runner/.path
VM
}

check_macos() {
"$CIVM" exec -i "$building" /bin/bash -s <<'VM'
set -euo pipefail
echo "runner $(~/actions-runner/bin/Runner.Listener --version), $(xcodebuild -version | head -1), macOS $(sw_vers -productVersion)"
grep -q /opt/homebrew/bin ~/actions-runner/.path
PATH="$(cat ~/actions-runner/.path)" python3 -c 'import sys; assert sys.version_info >= (3, 10)'
grep -q '^CLOUDSDK_PYTHON=' ~/actions-runner/.env
# Finder answers at once: no permission prompt is waiting (it would hold the event for 2 minutes).
perl -e 'alarm 20; exec @ARGV' osascript -e 'tell application "Finder" to get name of startup disk' >/dev/null
VM
}

check_linux() {
"$CIVM" exec -i "$building" /bin/bash -s <<'VM'
set -euo pipefail
. /etc/os-release
echo "runner $(~/actions-runner/bin/Runner.Listener --version), $PRETTY_NAME, $(df -h --output=avail / | tail -1 | tr -d ' ') free"
[ "$(df --output=size -BG / | tail -1 | tr -dc 0-9)" -ge 50 ]
PATH="$(cat ~/actions-runner/.path)"
for tool in git jq curl unzip python3 make gcc node npm gh rustup cargo; do command -v "$tool" >/dev/null; done
[ -w "$(npm prefix -g)/lib/node_modules" ] && [ -w /home/runner ]
swapon --show=NAME --noheadings | grep -qx /swapfile
docker info --format '{{.ServerVersion}}' >/dev/null
echo "docker $(docker version --format '{{.Server.Version}}'), $(docker compose version --short) compose"
echo "node $(node --version), $(gh --version | head -1), $(cargo --version)"
! systemctl is-enabled --quiet apt-daily.timer 2>/dev/null
grep -q '^LANG=' ~/actions-runner/.env
VM
}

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
  curl -fsSL -o runner.tar.gz https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/$RUNNER_ARCHIVE
  echo '$RUNNER_SHA256  runner.tar.gz' | { command -v sha256sum >/dev/null && sha256sum -c - || shasum -a 256 -c -; }
  tar xzf runner.tar.gz && rm runner.tar.gz
  # A fetch whose connection goes quiet is dropped after 60 s, so actions/checkout tries again
  # instead of waiting on it for good (it gives git a copy of this ~/.gitconfig).
  git config --global http.lowSpeedLimit 1000
  git config --global http.lowSpeedTime 60"
"provision_$GUEST"
stop_vm

# Started again from its disk, the image must take this Mac's key and have the runner and the git
# settings. (Not config.sh: it rewrites .path from the PATH it is run with.)
start_vm
CIVM_KEY_ONLY=1 "$CIVM" exec "$building" true
"$CIVM" exec "$building" /bin/bash -c "set -euo pipefail
  test -x ~/actions-runner/run.sh
  test ! -e ~/actions-runner/runner.tar.gz
  test \"\$(git config --global http.lowSpeedTime)\" = 60"
"check_$GUEST"
stop_vm
trap - EXIT

"$CIVM" delete "$IMAGE" >/dev/null 2>&1 || true
"$CIVM" rename "$building" "$IMAGE"
echo "image $IMAGE is ready"
