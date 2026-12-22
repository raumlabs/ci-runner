#!/bin/bash
# Tests for the scripts in this repo. They start no VM and call no GitHub: civm, the GitHub API,
# security, curl and launchctl are stand-ins that write down what they were asked, so each test can
# check what the scripts did. Runs on macOS's /bin/bash (3.2) and on Linux.
#
#   tests/run.sh            every test, then shellcheck if it is installed
#   tests/run.sh job_waiting   only the tests whose name contains "job_waiting"
# The tests read and set the variables runner-loop.sh and settings.sh define.
# shellcheck disable=SC2034,SC2154,SC2030,SC2031
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ci-runner-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT
only=${1:-}
passed=0
failed=0
failures=""

# --- stand-ins ------------------------------------------------------------------------------------

# civm: writes each call to $T_DIR/civm.log. CIVM_VMS is what `civm list` shows; CIVM_CLONE_EXIT,
# CIVM_BOOT_EXIT (the `exec <vm> true` that waits for the VM) and CIVM_RUNNER_EXIT (the runner's
# `exec -i`) set exit codes; CIVM_RUNNER_SECONDS keeps the runner going that long, and CIVM_RUNNER_JOB
# is the job it says it took.
cat >"$work/civm" <<'EOF'
#!/bin/bash
echo "$*" >>"$T_DIR/civm.log"
case "$1" in
  list) for v in ${CIVM_VMS:-}; do echo "$v"; done ;;
  clone) exit "${CIVM_CLONE_EXIT:-0}" ;;
  exec)
    if [ "$2" = -i ]; then
      cat >"$T_DIR/jit.txt"
      [ -n "${CIVM_RUNNER_JOB:-}" ] && echo "2026-12-19 10:00:00Z: Running job: $CIVM_RUNNER_JOB"
      [ -n "${CIVM_RUNNER_RESULT:-}" ] && echo "2026-12-19 10:05:00Z: Job $CIVM_RUNNER_JOB completed with result: $CIVM_RUNNER_RESULT"
      i=0
      while [ "$i" -lt "$((${CIVM_RUNNER_SECONDS:-0} * 10))" ]; do sleep 0.1; i=$((i + 1)); done
      exit "${CIVM_RUNNER_EXIT:-0}"
    fi
    exit "${CIVM_BOOT_EXIT:-0}" ;;
esac
exit 0
EOF

cat >"$work/launchctl" <<'EOF'
#!/bin/bash
echo "$*" >>"$T_DIR/launchctl.log"
EOF

# security prints SECURITY_TOKEN, or fails when it is empty. curl writes its arguments and its
# standard input to files and prints {}.
cat >"$work/security" <<'EOF'
#!/bin/bash
[ -n "${SECURITY_TOKEN:-}" ] || exit 44
echo "$SECURITY_TOKEN"
EOF
cat >"$work/curl" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >"$T_DIR/curl.args"
cat >"$T_DIR/curl.stdin"
echo '{}'
EOF
chmod +x "$work/civm" "$work/launchctl" "$work/security" "$work/curl"

# The GitHub API, for tests of runner-loop.sh: `reply METHOD PATH <<<JSON` sets the answer to one
# call; a call without one fails, except DELETE. Every call is written to $T_DIR/api.log.
api_key() { printf '%s_%s' "$1" "$2" | tr '/?&=,' '_____'; }
reply() { cat >"$T_DIR/api/$(api_key "$1" "$2")"; }
stub_api() {
  api() {
    echo "$1 $2" >>"$T_DIR/api.log"
    local f
    f="$T_DIR/api/$(api_key "$1" "$2")"
    if [ -f "$f" ]; then cat "$f"; return 0; fi
    [ "$1" = DELETE ]
  }
}

# A fresh directory with the stand-ins on PATH, and runner-loop.sh's functions loaded with short
# waits. `sleep` is written down rather than waited, unless REAL_SLEEP is set.
load_loop() {
  export CIVM="$T_DIR/bin/civm"
  export OWNER=raumlabs OWNER_KIND=${TEST_KIND:-org} LABEL=raum-mac NAME_PREFIX=raum-mac IMAGE=raum-runner
  export LOG_DIR="$T_DIR/logs"
  export RETRY_SECONDS=0 BACKOFF_SECONDS=${TEST_BACKOFF:-300} FAILED_FAST_SECONDS=60 CHECK_SECONDS=0 BOOT_TRIES=3 BOOT_WAIT=0
  export RESOURCE_CHECK=1 ONLY_ON_POWER=0 ONLY_WHEN_IDLE=0
  # shellcheck source=runner-loop.sh
  source "$root/runner-loop.sh"
  sleep() {
    [ "$1" = 0 ] || echo "sleep $1" >>"$T_DIR/sleep.log"
    if [ -n "${REAL_SLEEP:-}" ]; then command sleep "$1"; fi
    return 0
  }
  stub_api
  # This Mac, as the tests set it: plenty of room unless a test says otherwise.
  free_memory_mb() { echo "${TEST_FREE_MB:-40000}"; }
  load_percent() { echo "${TEST_LOAD:-10}"; }
  on_battery() { [ "${TEST_BATTERY:-0}" = 1 ]; }
  idle_seconds() { echo "${TEST_IDLE:-3600}"; }
  init_slot 1
}

# --- checks ---------------------------------------------------------------------------------------

fail() { echo "    $*" >&2; return 1; }
contains() { grep -qF -- "$2" "$1" 2>/dev/null || fail "$1 lacks: $2"; }
lacks() { ! grep -qF -- "$2" "$1" 2>/dev/null || fail "$1 has: $2"; }
equals() { [ "$1" = "$2" ] || fail "expected [$2], got [$1]"; }

run_test() {
  local name=$1
  case "$name" in *"$only"*) ;; *) return 0 ;; esac
  export T_DIR="$work/$name"
  mkdir -p "$T_DIR/bin" "$T_DIR/api" "$T_DIR/logs" "$T_DIR/home"
  cp "$work/civm" "$work/launchctl" "$work/security" "$work/curl" "$T_DIR/bin/"
  touch "$T_DIR/civm.log" "$T_DIR/api.log" "$T_DIR/sleep.log" "$T_DIR/launchctl.log"
  if (PATH="$T_DIR/bin:$PATH" "$name") >"$T_DIR/out.log" 2>&1; then
    passed=$((passed + 1))
    echo "ok   $name"
  else
    failed=$((failed + 1))
    failures="$failures $name"
    echo "FAIL $name"
    sed 's/^/     /' "$T_DIR/out.log"
    for f in loop.out civm.log api.log sleep.log; do
      [ -s "$T_DIR/$f" ] && { echo "     -- $f"; tail -n 15 "$T_DIR/$f" | sed 's/^/     /'; }
    done
  fi
}

# --- runner-loop.sh -------------------------------------------------------------------------------

test_label_is_the_first_label_that_is_not_githubs() {
  load_loop
  equals "$label" raum-mac
  equals "$prefix" raum-mac-1-
}

test_api_keeps_the_token_out_of_the_process_list() {
  load_loop
  unset -f api
  # shellcheck source=runner-loop.sh
  source "$root/runner-loop.sh"
  SECURITY_TOKEN=tok-secret-123 api GET "orgs/raumlabs/actions/runners" >/dev/null
  lacks "$T_DIR/curl.args" tok-secret-123
  contains "$T_DIR/curl.stdin" 'header = "Authorization: Bearer tok-secret-123"'
  contains "$T_DIR/curl.args" https://api.github.com/orgs/raumlabs/actions/runners
}

test_api_without_a_token_fails_and_says_so() {
  load_loop
  unset -f api
  # shellcheck source=runner-loop.sh
  source "$root/runner-loop.sh"
  if SECURITY_TOKEN="" api GET x >"$T_DIR/api.out" 2>&1; then fail "api succeeded"; fi
  contains "$T_DIR/api.out" "no token in the keychain"
  [ ! -e "$T_DIR/curl.args" ] || fail "curl was called"
}

test_refresh_repos_takes_private_repos_that_have_a_workflow() {
  load_loop
  reply GET "orgs/raumlabs/repos?type=private&per_page=100&page=1" <<<'[
    {"name": "app", "archived": false}, {"name": "notes", "archived": false},
    {"name": "old", "archived": true}]'
  reply GET "repos/raumlabs/app/actions/workflows?per_page=1" <<<'{"total_count": 3}'
  reply GET "repos/raumlabs/notes/actions/workflows?per_page=1" <<<'{"total_count": 0}'
  refresh_repos || fail "refresh_repos failed"
  equals "$repos" app
  equals "$interval" 20
  lacks "$T_DIR/api.log" "repos/raumlabs/old/"
}

test_refresh_repos_of_a_personal_account_takes_its_own_private_repos() {
  TEST_KIND=user load_loop
  reply GET "user/repos?affiliation=owner&visibility=private&per_page=100&page=1" <<<'[
    {"name": "app", "archived": false, "private": true, "owner": {"login": "RaumLabs"}},
    {"name": "site", "archived": false, "private": false, "owner": {"login": "raumlabs"}},
    {"name": "fork", "archived": false, "private": true, "owner": {"login": "someone"}}]'
  reply GET "repos/raumlabs/app/actions/workflows?per_page=1" <<<'{"total_count": 1}'
  refresh_repos || fail "refresh_repos failed"
  equals "$repos" app
  lacks "$T_DIR/api.log" "repos/raumlabs/site/"
  lacks "$T_DIR/api.log" "repos/raumlabs/fork/"
}

test_a_personal_account_registers_the_runner_on_the_jobs_repo() {
  TEST_KIND=user load_loop
  reply POST "repos/raumlabs/app/actions/runners/generate-jitconfig" <<<'{"runner": {"id": 9}, "encoded_jit_config": "JIT-CONFIG"}'
  job_repo=app job_workflow=iOS
  run_one_job >/dev/null || fail "run_one_job returned $?"
  contains "$T_DIR/api.log" "POST repos/raumlabs/app/actions/runners/generate-jitconfig"
  contains "$T_DIR/api.log" "DELETE repos/raumlabs/app/actions/runners/9"
  lacks "$T_DIR/api.log" "orgs/"
}

test_a_personal_accounts_leftover_runners_are_found_on_its_repos() {
  TEST_KIND=user load_loop
  repos="app web"
  reply GET "repos/raumlabs/app/actions/runners?per_page=100" <<<'{"runners": [{"id": 5, "name": "raum-mac-1-a", "status": "offline"}]}'
  reply GET "repos/raumlabs/web/actions/runners?per_page=100" <<<'{"runners": [{"id": 6, "name": "raum-mac-2-b", "status": "offline"}]}'
  clean_leftovers
  contains "$T_DIR/api.log" "DELETE repos/raumlabs/app/actions/runners/5"
  lacks "$T_DIR/api.log" "runners/6"
}

test_without_github_the_slot_says_so_and_waits_a_minute() {
  load_loop
  RETRY_SECONDS=60
  if github_reachable >"$T_DIR/loop.out"; then fail "GitHub counted as reachable"; fi
  jq -e '.state == "error" and .message == "no-network"' "$LOG_DIR/slot-1.state.json" >/dev/null || fail "state: $(cat "$LOG_DIR/slot-1.state.json")"
  contains "$T_DIR/sleep.log" "sleep 60"
  github_reachable >>"$T_DIR/loop.out" || true
  equals "$(grep -c "can't be reached" "$T_DIR/loop.out")" 1
  reply GET rate_limit <<<'{}'
  github_reachable >>"$T_DIR/loop.out" || fail "GitHub not reachable with an answer"
  contains "$T_DIR/loop.out" "reached again"
}

test_a_mac_without_room_takes_no_job() {
  load_loop
  mac_has_room || fail "a free Mac has no room: $room_reason"
  TEST_FREE_MB=12000; if mac_has_room; then fail "took a job with 12 GB free"; fi; equals "$room_reason" busy-memory
  TEST_FREE_MB=40000 TEST_LOAD=85; if mac_has_room; then fail "took a job at 85% load"; fi; equals "$room_reason" busy-cpu
  TEST_LOAD=10 TEST_BATTERY=1; mac_has_room || fail "on battery counted without ONLY_ON_POWER"
  ONLY_ON_POWER=1; if mac_has_room; then fail "took a job on battery"; fi; equals "$room_reason" on-battery
  ONLY_ON_POWER=0 ONLY_WHEN_IDLE=1 TEST_IDLE=30; if mac_has_room; then fail "took a job while in use"; fi; equals "$room_reason" in-use
  TEST_IDLE=600; mac_has_room || fail "an idle Mac has no room"
  RESOURCE_CHECK=0 TEST_FREE_MB=100 TEST_LOAD=99; mac_has_room || fail "RESOURCE_CHECK=0 still checked"
}

test_a_job_another_runner_took_before_the_vm_gets_no_vm() {
  load_loop
  jit_reply
  job_repo=app job_run=77
  reply GET "repos/raumlabs/app/actions/runs/77/jobs?filter=latest&per_page=100" <<<'{"jobs": [
    {"status": "in_progress", "labels": ["self-hosted", "raum-mac"], "runner_name": "ci-other-mac-1-x"}]}'
  run_one_job >"$T_DIR/loop.out" || fail "run_one_job returned $?"
  lacks "$T_DIR/civm.log" "clone"
  contains "$T_DIR/api.log" "DELETE orgs/raumlabs/actions/runners/9"
  contains "$T_DIR/loop.out" "another runner took the job"
}

test_a_vm_whose_job_went_to_another_runner_is_removed_at_once() {
  load_loop
  jit_reply
  job_repo=app job_run=77
  # Queued while the VM starts, then taken by another Mac's runner; this runner stays idle.
  reply GET "repos/raumlabs/app/actions/runs/77/jobs?filter=latest&per_page=100" <<<'{"jobs": [
    {"status": "queued", "labels": ["self-hosted", "raum-mac"], "runner_name": null}]}'
  reply GET "orgs/raumlabs/actions/runners/9" <<<'{"id": 9, "busy": false}'
  export CIVM_RUNNER_SECONDS=30 REAL_SLEEP=1
  CHECK_SECONDS=1
  ( sleep 2; reply GET "repos/raumlabs/app/actions/runs/77/jobs?filter=latest&per_page=100" <<<'{"jobs": [
    {"status": "in_progress", "labels": ["self-hosted", "raum-mac"], "runner_name": "ci-other-mac-1-x"}]}' ) &
  started=$(date +%s)
  run_one_job >"$T_DIR/loop.out"
  [ $(($(date +%s) - started)) -lt 15 ] || fail "kept the VM $(($(date +%s) - started)) s for a job another runner took"
  contains "$T_DIR/loop.out" "another runner took the job; removing"
  contains "$T_DIR/civm.log" "delete raum-mac-1-"
  lacks "$T_DIR/loop.out" "waiting 300 s"
}

test_a_vm_that_got_the_job_is_kept() {
  load_loop
  jit_reply
  job_repo=app job_run=77
  reply GET "orgs/raumlabs/actions/runners/9" <<<'{"id": 9, "busy": false}'
  export CIVM_RUNNER_SECONDS=4 REAL_SLEEP=1
  CHECK_SECONDS=1
  # Once the VM exists, GitHub shows the job as taken by this slot's runner.
  ( for _ in $(seq 1 50); do
      vm_name=$(sed -n 's/^clone raum-runner //p' "$T_DIR/civm.log")
      [ -n "$vm_name" ] && break
      command sleep 0.1
    done
    reply GET "repos/raumlabs/app/actions/runs/77/jobs?filter=latest&per_page=100" <<<"{\"jobs\": [
      {\"status\": \"in_progress\", \"labels\": [\"self-hosted\", \"raum-mac\"], \"runner_name\": \"$vm_name\"}]}" ) &
  run_one_job >"$T_DIR/loop.out"
  lacks "$T_DIR/loop.out" "another runner took the job"
  contains "$T_DIR/loop.out" "is done (runner exit 0)"
}

test_refresh_repos_looks_less_often_when_there_are_many_repos() {
  load_loop
  REPOS=$(for i in $(seq 1 40); do printf 'r%s ' "$i"; done)
  refresh_repos || fail "refresh_repos failed"
  # 40 repos x 2 calls x 3,600 s / 2,500 calls an hour = 115.2 s
  equals "$interval" 116
}

test_refresh_repos_keeps_the_last_list_when_github_fails() {
  load_loop
  repos="app web"
  repos_at=0
  if refresh_repos; then fail "refresh_repos succeeded"; fi
  equals "$repos" "app web"
}

test_refresh_repos_asks_again_only_after_the_refresh_time() {
  load_loop
  repos="app"
  repos_at=$(date +%s)
  refresh_repos || fail "refresh_repos failed"
  [ ! -s "$T_DIR/api.log" ] || fail "asked GitHub: $(cat "$T_DIR/api.log")"
}

no_runs() { reply GET "repos/raumlabs/app/actions/runs?status=$1&per_page=20&exclude_pull_requests=true" <<<'{"workflow_runs": []}'; }
one_run() { reply GET "repos/raumlabs/app/actions/runs?status=$1&per_page=20&exclude_pull_requests=true" <<<"{\"workflow_runs\": [{\"id\": $2}]}"; }
jobs_of() { reply GET "repos/raumlabs/app/actions/runs/$1/jobs?filter=latest&per_page=100"; }

test_job_waiting_sees_a_queued_job_for_raum_mac() {
  load_loop
  repos=app
  one_run queued 11
  no_runs in_progress
  jobs_of 11 <<<'{"jobs": [{"status": "queued", "labels": ["self-hosted", "raum-mac"]}]}'
  job_waiting || fail "no job seen"
}

test_job_waiting_sees_a_waiting_job_in_a_run_already_in_progress() {
  load_loop
  repos=app
  no_runs queued
  one_run in_progress 12
  jobs_of 12 <<<'{"jobs": [{"status": "completed", "labels": ["ubuntu-latest"]},
                            {"status": "queued", "labels": ["self-hosted", "raum-mac"]}]}'
  job_waiting || fail "no job seen"
}

test_job_waiting_ignores_jobs_for_other_runners() {
  load_loop
  repos=app
  one_run queued 13
  no_runs in_progress
  jobs_of 13 <<<'{"jobs": [{"status": "queued", "labels": ["ubuntu-latest"]},
                            {"status": "queued", "labels": ["xcode-27"]}]}'
  if job_waiting; then fail "saw a job"; fi
}

test_job_waiting_ignores_a_raum_mac_job_that_already_runs() {
  load_loop
  repos=app
  no_runs queued
  one_run in_progress 14
  jobs_of 14 <<<'{"jobs": [{"status": "in_progress", "labels": ["self-hosted", "raum-mac"]}]}'
  if job_waiting; then fail "saw a job"; fi
}

test_clean_leftovers_removes_only_this_slots_vms_and_offline_runners() {
  load_loop
  export CIVM_VMS="raum-mac-1-20261219-120000 raum-mac-2-20261219-120000 raum-runner"
  reply GET "orgs/raumlabs/actions/runners?per_page=100" <<<'{"runners": [
    {"id": 5, "name": "raum-mac-1-a", "status": "offline"},
    {"id": 6, "name": "raum-mac-1-b", "status": "online"},
    {"id": 7, "name": "raum-mac-2-c", "status": "offline"}]}'
  clean_leftovers
  contains "$T_DIR/civm.log" "delete raum-mac-1-20261219-120000"
  lacks "$T_DIR/civm.log" "delete raum-mac-2-"
  lacks "$T_DIR/civm.log" "delete raum-runner"
  contains "$T_DIR/api.log" "DELETE orgs/raumlabs/actions/runners/5"
  lacks "$T_DIR/api.log" "runners/6"
  lacks "$T_DIR/api.log" "runners/7"
}

jit_reply() {
  reply POST "orgs/raumlabs/actions/runners/generate-jitconfig" <<<'{"runner": {"id": 9}, "encoded_jit_config": "JIT-CONFIG"}'
}

test_run_one_job_runs_the_runner_in_a_new_vm_and_deletes_it() {
  load_loop
  jit_reply
  run_one_job || fail "run_one_job returned $?"
  contains "$T_DIR/civm.log" "clone raum-runner raum-mac-1-"
  contains "$T_DIR/civm.log" "--cpu 8 --memory 16384"
  contains "$T_DIR/civm.log" "run raum-mac-1-"
  contains "$T_DIR/civm.log" "exec -i raum-mac-1-"
  contains "$T_DIR/civm.log" "delete raum-mac-1-"
  equals "$(cat "$T_DIR/jit.txt")" JIT-CONFIG
  contains "$T_DIR/api.log" "POST orgs/raumlabs/actions/runners/generate-jitconfig"
  contains "$T_DIR/api.log" "DELETE orgs/raumlabs/actions/runners/9"
  lacks "$T_DIR/sleep.log" "sleep 300"
  equals "$vm" ""
}

test_run_one_job_waits_before_the_next_vm_when_the_runner_fails_at_once() {
  load_loop
  jit_reply
  export CIVM_RUNNER_EXIT=126
  if run_one_job; then fail "run_one_job succeeded"; fi
  contains "$T_DIR/civm.log" "delete raum-mac-1-"
  contains "$T_DIR/sleep.log" "sleep 300"
}

test_run_one_job_gives_the_registration_back_when_clone_fails() {
  load_loop
  jit_reply
  export CIVM_CLONE_EXIT=1
  if run_one_job; then fail "run_one_job succeeded"; fi
  contains "$T_DIR/api.log" "DELETE orgs/raumlabs/actions/runners/9"
  lacks "$T_DIR/civm.log" "run raum-mac-1-"
}

test_run_one_job_deletes_a_vm_that_never_starts() {
  load_loop
  jit_reply
  export CIVM_BOOT_EXIT=1
  if run_one_job; then fail "run_one_job succeeded"; fi
  equals "$(grep -c 'exec raum-mac-1-.* true' "$T_DIR/civm.log")" 3
  lacks "$T_DIR/civm.log" "exec -i"
  contains "$T_DIR/civm.log" "delete raum-mac-1-"
  contains "$T_DIR/api.log" "DELETE orgs/raumlabs/actions/runners/9"
}

test_run_one_job_removes_a_runner_that_gets_no_job() {
  load_loop
  jit_reply
  reply GET "orgs/raumlabs/actions/runners/9" <<<'{"id": 9, "busy": false}'
  export CIVM_RUNNER_SECONDS=20 REAL_SLEEP=1
  IDLE_LIMIT_SECONDS=1 CHECK_SECONDS=1 FAILED_FAST_SECONDS=0
  started=$(date +%s)
  run_one_job >"$T_DIR/loop.out"
  [ $(($(date +%s) - started)) -lt 10 ] || fail "waited for the runner to end by itself"
  contains "$T_DIR/loop.out" "got no job in 1 s; removing it"
  contains "$T_DIR/civm.log" "delete raum-mac-1-"
}

test_run_one_job_keeps_a_busy_runner() {
  load_loop
  jit_reply
  reply GET "orgs/raumlabs/actions/runners/9" <<<'{"id": 9, "busy": true}'
  export CIVM_RUNNER_SECONDS=2 REAL_SLEEP=1
  IDLE_LIMIT_SECONDS=1 CHECK_SECONDS=1
  started=$(date +%s)
  run_one_job >"$T_DIR/loop.out" || fail "run_one_job returned $?"
  [ $(($(date +%s) - started)) -lt 10 ] || fail "took $(($(date +%s) - started)) s for a 2 s job"
  contains "$T_DIR/loop.out" "is done (runner exit 0)"
  [ "$(grep -c 'GET orgs/raumlabs/actions/runners/9' "$T_DIR/api.log")" -ge 1 ] || fail "never asked whether it was busy"
}

# --- settings.sh, install.sh, uninstall.sh --------------------------------------------------------

test_settings_take_the_apps_values_from_the_environment() {
  ( CPU=4 MEMORY_MB=8192 SLOTS=2 KEEP_AWAKE=0 REPOS="a b" CIVM="$T_DIR/bin/civm"
    # shellcheck source=settings.sh
    source "$root/settings.sh"
    echo "$CPU $MEMORY_MB $SLOTS $KEEP_AWAKE $REPOS" ) >"$T_DIR/settings.out"
  equals "$(cat "$T_DIR/settings.out")" "4 8192 2 0 a b"
  ( CIVM="$T_DIR/bin/civm"; unset CPU MEMORY_MB SLOTS KEEP_AWAKE REPOS
    # shellcheck source=settings.sh
    source "$root/settings.sh"
    echo "$CPU $MEMORY_MB $SLOTS $KEEP_AWAKE [$REPOS]" ) >"$T_DIR/settings.out"
  equals "$(cat "$T_DIR/settings.out")" "8 16384 1 1 []"
}

test_settings_share_the_api_budget_among_the_slots() {
  ( CIVM="$T_DIR/bin/civm"; unset LOOPS
    # shellcheck source=settings.sh
    source "$root/settings.sh"; echo "$API_CALLS_PER_HOUR" ) >"$T_DIR/settings.out"
  equals "$(cat "$T_DIR/settings.out")" 2500
  ( LOOPS=3 CIVM="$T_DIR/bin/civm"
    # shellcheck source=settings.sh
    source "$root/settings.sh"; echo "$API_CALLS_PER_HOUR" ) >"$T_DIR/settings.out"
  equals "$(cat "$T_DIR/settings.out")" 833
  ( LOOPS=nonsense CIVM="$T_DIR/bin/civm"
    # shellcheck source=settings.sh
    source "$root/settings.sh"; echo "$API_CALLS_PER_HOUR" ) >"$T_DIR/settings.out"
  equals "$(cat "$T_DIR/settings.out")" 2500
}

test_settings_for_linux_take_the_linux_image_runner_and_size() {
  ( GUEST=linux CIVM="$T_DIR/bin/civm"; unset CPU MEMORY_MB LABEL IMAGE
    # shellcheck source=settings.sh
    source "$root/settings.sh"
    echo "$CPU $MEMORY_MB $DISK_GB $IMAGE $BASE_IMAGE $RUNNER_ARCHIVE $LABELS" ) >"$T_DIR/settings.out"
  equals "$(cat "$T_DIR/settings.out")" \
    "4 8192 64 ci-runner-linux ghcr.io/cirruslabs/ubuntu:24.04 actions-runner-linux-arm64-2.339.1.tar.gz self-hosted,Linux,ARM64,ci-runner-linux"
  ( GUEST=windows CIVM="$T_DIR/bin/civm"
    # shellcheck source=settings.sh
    source "$root/settings.sh" ) 2>"$T_DIR/settings.err" && fail "settings.sh took GUEST=windows"
  contains "$T_DIR/settings.err" "GUEST is macos or linux"
}

test_a_linux_slot_runs_its_job_in_a_linux_vm_under_its_own_names() {
  export GUEST=linux
  load_loop
  api() { echo "$1 $2 ${3:-}" >>"$T_DIR/api.log"; local f; f="$T_DIR/api/$(api_key "$1" "$2")"; if [ -f "$f" ]; then cat "$f"; return 0; fi; [ "$1" = DELETE ]; }
  jit_reply
  equals "$slot" linux-1
  run_one_job || fail "run_one_job returned $?"
  contains "$T_DIR/civm.log" "clone raum-runner raum-mac-linux-1-"
  contains "$T_DIR/civm.log" "--cpu 4 --memory 8192"
  contains "$T_DIR/api.log" '"labels":["self-hosted","Linux","ARM64","raum-mac"]'
  [ -f "$LOG_DIR/slot-linux-1.state.json" ] || fail "no slot-linux-1.state.json"
  [ ! -f "$LOG_DIR/slot-1.state.json" ] || fail "a Linux slot wrote macOS slot 1's state"
  # init_slot keeps a name that already says linux.
  init_slot linux-2
  equals "$prefix" "raum-mac-linux-2-"
}

test_run_one_job_writes_the_state_and_the_job_record() {
  load_loop
  jit_reply
  job_repo=typerail job_workflow=iOS job_url=https://github.com/raumlabs/typerail/actions/runs/1
  export CIVM_RUNNER_JOB=build CIVM_RUNNER_RESULT=Succeeded
  run_one_job >/dev/null
  jq -e '.state == "running"' "$LOG_DIR/slot-1.state.json" >/dev/null 2>&1 || jq -e '.state' "$LOG_DIR/slot-1.state.json" >/dev/null || fail "no state file"
  jq -e 'select(.repo == "typerail" and .workflow == "iOS" and .job == "build" and .exit == 0 and .result == "succeeded")' "$LOG_DIR/jobs.jsonl" >/dev/null || fail "no job record: $(cat "$LOG_DIR/jobs.jsonl" 2>/dev/null)"
  equals "$job_repo" ""
}

test_a_finished_job_leaves_the_slot_watching_not_running() {
  load_loop
  jit_reply
  run_one_job >/dev/null
  jq -e '.state == "watching" and .vm == ""' "$LOG_DIR/slot-1.state.json" >/dev/null || fail "state after the job: $(cat "$LOG_DIR/slot-1.state.json")"
}

test_a_failed_job_is_recorded_as_failed_though_the_runner_exits_0() {
  load_loop
  jit_reply
  job_repo=interviewmind job_workflow="Release desktop (dev)"
  export CIVM_RUNNER_JOB=build CIVM_RUNNER_RESULT=Failed
  run_one_job >/dev/null
  jq -e 'select(.exit == 0 and .result == "failed")' "$LOG_DIR/jobs.jsonl" >/dev/null || fail "not recorded as failed: $(cat "$LOG_DIR/jobs.jsonl")"
}

test_a_runner_that_took_no_job_leaves_no_record() {
  load_loop
  jit_reply
  job_repo=typerail job_workflow=iOS
  unset CIVM_RUNNER_JOB CIVM_RUNNER_RESULT
  run_one_job >/dev/null
  [ ! -s "$LOG_DIR/jobs.jsonl" ] || fail "recorded a job that never ran: $(cat "$LOG_DIR/jobs.jsonl")"
}

test_settings_refuses_a_missing_civm() {
  if (CIVM=/nonexistent/civm; export CIVM; source "$root/settings.sh") 2>"$T_DIR/err"; then
    fail "settings.sh accepted a missing civm"
  fi
  contains "$T_DIR/err" "civm not found"
}

test_install_writes_a_launch_agent_per_slot_and_starts_it() {
  HOME="$T_DIR/home" CIVM="$T_DIR/bin/civm" OWNER=raumlabs LABEL=raum-mac bash "$root/install.sh" >/dev/null
  plist="$T_DIR/home/Library/LaunchAgents/com.raumlabs.ci-runner.1.plist"
  [ -f "$plist" ] || fail "no $plist"
  contains "$plist" "<string>$root/runner-loop.sh</string>"
  contains "$plist" "<key>KeepAlive</key><true/>"
  contains "$plist" "<string>$T_DIR/home/Library/Logs/ci-runner/slot-1.log</string>"
  contains "$plist" "<key>OWNER</key><string>raumlabs</string>"
  contains "$plist" "<key>LABEL</key><string>raum-mac</string>"
  contains "$T_DIR/launchctl.log" "bootstrap gui/$(id -u) $plist"
  if command -v plutil >/dev/null; then plutil -lint "$plist" >/dev/null || fail "plist is not valid"; fi
}

test_install_wants_an_account() {
  if HOME="$T_DIR/home" CIVM="$T_DIR/bin/civm" OWNER="" bash "$root/install.sh" 2>"$T_DIR/err"; then
    fail "install.sh ran without OWNER"
  fi
  contains "$T_DIR/err" "set OWNER"
}

test_uninstall_stops_the_slots_and_deletes_job_vms_but_not_the_image() {
  HOME="$T_DIR/home" CIVM="$T_DIR/bin/civm" OWNER=raumlabs bash "$root/install.sh" >/dev/null
  export CIVM_VMS="raum-mac-1-20261219-120000 raum-runner"
  HOME="$T_DIR/home" CIVM="$T_DIR/bin/civm" NAME_PREFIX=raum-mac bash "$root/uninstall.sh" >/dev/null
  [ ! -e "$T_DIR/home/Library/LaunchAgents/com.raumlabs.ci-runner.1.plist" ] || fail "the plist is still there"
  contains "$T_DIR/launchctl.log" "bootout gui/$(id -u)/com.raumlabs.ci-runner.1"
  contains "$T_DIR/civm.log" "delete raum-mac-1-20261219-120000"
  lacks "$T_DIR/civm.log" "delete raum-runner"
}

# --- run ------------------------------------------------------------------------------------------

for t in $(compgen -A function | grep '^test_'); do run_test "$t"; done

if [ -z "$only" ]; then
  for f in "$root"/*.sh "$root"/tests/*.sh; do
    if bash -n "$f"; then passed=$((passed + 1)); else failed=$((failed + 1)); failures="$failures syntax:$f"; fi
  done
  if command -v shellcheck >/dev/null; then
    if (cd "$root" && shellcheck -x ./*.sh tests/*.sh); then
      passed=$((passed + 1)); echo "ok   shellcheck"
    else
      failed=$((failed + 1)); failures="$failures shellcheck"; echo "FAIL shellcheck"
    fi
  else
    echo "skip shellcheck (not installed)"
  fi
fi

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ] || { echo "failed:$failures"; exit 1; }
