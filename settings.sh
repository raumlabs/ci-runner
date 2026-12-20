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
# The label a workflow asks for: `runs-on: [self-hosted, <LABEL>]`.
LABEL=${LABEL:-ci-runner}
LABELS="self-hosted,macOS,ARM64,$LABEL,xcode-27.2"
# Public repos are left out unless ALLOW_PUBLIC=1: anyone can open a pull request there, and its code
# would run on this Mac.
ALLOW_PUBLIC=${ALLOW_PUBLIC:-0}
# VM and runner names start with NAME_PREFIX-<slot>-, so a slot finds what it left behind, and only that,
# when several Macs register runners for the same account.
mac_name() {
  { scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || echo mac; } |
    tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-' | cut -c1-16
}
NAME_PREFIX=${NAME_PREFIX:-ci-$(mac_name)}

# Cirrus Labs' macOS 27 image with Xcode 27.2, and the local image every job is cloned from.
BASE_IMAGE=ghcr.io/cirruslabs/macos-golden-gate-xcode:27.2
IMAGE=${IMAGE:-ci-runner}

# GitHub Actions runner put in the image, with the SHA-256 from its release notes.
RUNNER_VERSION=2.339.1
RUNNER_SHA256=7858ee3f0b31047857e4d2a5ab1858ac57dc585152033cc3c806434376826962

# Each VM's share of this Mac, and how many run at once (macOS allows two macOS VMs at a time).
# A running VM holds all of MEMORY_MB on the host, busy or not, so a VM is started only when a job
# is waiting for one. ci-runner.app sets these from its settings; the defaults are for running by hand.
CPU=${CPU:-8}
MEMORY_MB=${MEMORY_MB:-16384}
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
POLL_SECONDS=${POLL_SECONDS:-20}
API_CALLS_PER_HOUR=2500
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
