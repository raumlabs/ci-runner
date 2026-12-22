# shellcheck shell=bash disable=SC2034 # the other scripts use these
# Settings shared by the scripts here. Sourced, not run.

# The GitHub account whose repos' jobs this Mac runs: an organization, whose runners its repos share
# (OWNER_KIND=org), or a personal account, where each runner is registered on the repo whose job it
# takes (OWNER_KIND=user). ci-runner.app sets these from its settings.
OWNER=${OWNER:-}
OWNER_KIND=${OWNER_KIND:-org}
# The runner group a runner joins; 1 is the "Default" group. For an organization, which repos may use
# the group is set in its Actions settings.
RUNNER_GROUP_ID=${RUNNER_GROUP_ID:-1}
# What a slot's jobs run on: macOS (GUEST=macos) or arm64 Ubuntu (GUEST=linux). Each has its own VM
# image, label and slots; ci-runner.app runs the macOS slots and the Linux slots side by side.
GUEST=${GUEST:-macos}
case "$GUEST" in
  macos | linux) ;;
  *) echo "GUEST is macos or linux, not $GUEST" >&2; exit 1 ;;
esac
# The label a workflow asks for: `runs-on: [self-hosted, <LABEL>]`.
if [ "$GUEST" = linux ]; then
  LABEL=${LABEL:-ci-runner-linux}
  LABELS="self-hosted,Linux,ARM64,$LABEL"
else
  LABEL=${LABEL:-ci-runner}
  LABELS="self-hosted,macOS,ARM64,$LABEL,xcode-27.2"
fi
# Public repos are left out unless ALLOW_PUBLIC=1: anyone can open a pull request there, and its code
# would run on this Mac.
ALLOW_PUBLIC=${ALLOW_PUBLIC:-0}
# VM and runner names start with NAME_PREFIX-<slot>-, so a slot finds what it left behind, and only that,
# when several Macs register runners for the same account. A Linux slot is called linux-<n>.
mac_name() {
  { scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || echo mac; } |
    tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-' | cut -c1-16
}
NAME_PREFIX=${NAME_PREFIX:-ci-$(mac_name)}

# The local image every job's VM is cloned from (IMAGE), built by prepare-image.sh from a Cirrus Labs
# image (BASE_IMAGE): macOS 27 with Xcode 27.2, or Ubuntu 24.04 for arm64, whose 20 GB disk is grown to
# DISK_GB. Both pairs stay on lines of their own, where ci-runner.app reads them.
MACOS_BASE_IMAGE=ghcr.io/cirruslabs/macos-golden-gate-xcode:27.2
MACOS_IMAGE=ci-runner
LINUX_BASE_IMAGE=ghcr.io/cirruslabs/ubuntu:24.04
LINUX_IMAGE=ci-runner-linux
# The GitHub Actions runner put in the image, with the SHA-256s from its release notes.
RUNNER_VERSION=2.339.1
MACOS_RUNNER_SHA256=7858ee3f0b31047857e4d2a5ab1858ac57dc585152033cc3c806434376826962
LINUX_RUNNER_SHA256=e281e58381a03c67a5f4387b0323ac57c879e24872a46e14570b1ef0690f49d0
if [ "$GUEST" = linux ]; then
  BASE_IMAGE=$LINUX_BASE_IMAGE
  IMAGE=${IMAGE:-$LINUX_IMAGE}
  RUNNER_ARCHIVE=actions-runner-linux-arm64-$RUNNER_VERSION.tar.gz
  RUNNER_SHA256=$LINUX_RUNNER_SHA256
  DISK_GB=${DISK_GB:-64}
else
  BASE_IMAGE=$MACOS_BASE_IMAGE
  IMAGE=${IMAGE:-$MACOS_IMAGE}
  RUNNER_ARCHIVE=actions-runner-osx-arm64-$RUNNER_VERSION.tar.gz
  RUNNER_SHA256=$MACOS_RUNNER_SHA256
fi

# Each VM's share of this Mac, and how many run at once (macOS allows two macOS VMs at a time; Linux
# VMs have no such limit). A running VM holds all of MEMORY_MB on the host, busy or not, so a VM is
# started only when a job is waiting for one. ci-runner.app sets these from its settings; the
# defaults are for running by hand.
if [ "$GUEST" = linux ]; then
  CPU=${CPU:-4}
  MEMORY_MB=${MEMORY_MB:-8192}
else
  CPU=${CPU:-8}
  MEMORY_MB=${MEMORY_MB:-16384}
fi
SLOTS=${SLOTS:-1}
# Keep this Mac awake while a slot runs and it is on power (1), or leave sleep to macOS (0).
KEEP_AWAKE=${KEEP_AWAKE:-1}
# When this Mac takes jobs. A slot that can't leaves them to other Macs on the same account and label.
#   RESOURCE_CHECK=1  only with MEMORY_MB plus MEMORY_HEADROOM_MB free and the load under MAX_LOAD_PERCENT
#   ONLY_ON_POWER=1   only while it is plugged in
#   ONLY_WHEN_IDLE=1  only when nobody has used its keyboard or mouse for IDLE_MINUTES
RESOURCE_CHECK=${RESOURCE_CHECK:-1}
ONLY_ON_POWER=${ONLY_ON_POWER:-0}
ONLY_WHEN_IDLE=${ONLY_WHEN_IDLE:-0}
MEMORY_HEADROOM_MB=2048
MAX_LOAD_PERCENT=70
IDLE_MINUTES=5

# Repos whose waiting jobs are looked for. Empty: every private, unarchived repo of OWNER that has a
# workflow, found again every REPO_REFRESH_SECONDS, so a new repo needs nothing here.
REPOS=${REPOS-}
REPO_REFRESH_SECONDS=600
# How often each repo is asked about waiting jobs: every POLL_SECONDS, or less often when that would
# take more than API_CALLS_PER_HOUR of the token's 5,000 calls an hour (two calls per repo per look).
# Every slot on this Mac asks on its own, so half the limit is shared out among the LOOPS slots that run
# (ci-runner.app sets LOOPS to its macOS and Linux slots together).
POLL_SECONDS=${POLL_SECONDS:-20}
LOOPS=${LOOPS:-1}
[ "$LOOPS" -ge 1 ] 2>/dev/null || LOOPS=1
API_CALLS_PER_HOUR=$((2500 / LOOPS))
# How long a started runner may wait for its job before its VM is removed (the job was cancelled,
# or another runner took it).
IDLE_LIMIT_SECONDS=600

# The GitHub token that registers runners lives in the login keychain, never in a file.
KEYCHAIN_SERVICE=${KEYCHAIN_SERVICE:-ci-runner}
KEYCHAIN_ACCOUNT=${KEYCHAIN_ACCOUNT:-github}

LOG_DIR=${LOG_DIR:-"$HOME/Library/Logs/ci-runner"}
# civm pulls, clones and runs the VMs. It comes inside ci-runner.app, which sets CIVM.
CIVM=${CIVM:-$(command -v civm || echo "$HOME/Applications/ci-runner.app/Contents/MacOS/civm")}
if [ ! -x "$CIVM" ]; then
  echo "civm not found at $CIVM: install ci-runner.app (app/build.sh), or set CIVM to its path" >&2
  exit 1
fi
