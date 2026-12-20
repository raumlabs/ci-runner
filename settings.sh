# shellcheck shell=bash disable=SC2034 # the other scripts use these
# Settings shared by the scripts here. Sourced, not run.

ORG=raumlabs
# The org's "Default" runner group. Which repos may use it is set in the org's Actions settings.
RUNNER_GROUP_ID=1
# Labels a workflow asks for with `runs-on: [self-hosted, raum-mac]`.
LABELS=self-hosted,macOS,ARM64,raum-mac,xcode-27.2

# Cirrus Labs' macOS 27 image with Xcode 27.2, and the local image every job is cloned from.
BASE_IMAGE=ghcr.io/cirruslabs/macos-golden-gate-xcode:27.2
IMAGE=raum-runner

# GitHub Actions runner put in the image, with the SHA-256 from its release notes.
RUNNER_VERSION=2.339.1
RUNNER_SHA256=7858ee3f0b31047857e4d2a5ab1858ac57dc585152033cc3c806434376826962

# Each VM's share of this Mac, and how many run at once (macOS allows two macOS VMs at a time).
# A running VM holds all of MEMORY_MB on the host, busy or not, so a VM is started only when a job
# is waiting for one. The Raum app sets these from its settings; the defaults are for running by hand.
CPU=${CPU:-8}
MEMORY_MB=${MEMORY_MB:-16384}
SLOTS=${SLOTS:-1}
# Keep this Mac awake while a slot runs and it is on power (1), or leave sleep to macOS (0).
KEEP_AWAKE=${KEEP_AWAKE:-1}

# Repos whose waiting jobs are looked for. Empty: every private, unarchived repo of ORG that has a
# workflow, found again every REPO_REFRESH_SECONDS, so a new repo needs nothing here. The token and
# the runner group cover all of the org's private repos; public repos may not use the group.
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
KEYCHAIN_SERVICE=raumlabs-ci-runner
KEYCHAIN_ACCOUNT=github

LOG_DIR=${LOG_DIR:-"$HOME/Library/Logs/raumlabs-ci-runner"}
# civm pulls, clones and runs the VMs. It comes inside ci-runner.app, which sets CIVM.
CIVM=${CIVM:-$(command -v civm || echo "$HOME/Applications/ci-runner.app/Contents/MacOS/civm")}
if [ ! -x "$CIVM" ]; then
  echo "civm not found at $CIVM: install ci-runner.app (app/build.sh), or set CIVM to its path" >&2
  exit 1
fi
