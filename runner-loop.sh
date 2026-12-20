#!/bin/bash
# One runner slot. It waits until a job in the org's repos is waiting for a raum-mac runner, then asks
# GitHub for a single-use (JIT) runner, clones a fresh VM from the runner image, runs that runner in
# it until it has done one job, and deletes the VM. A job sees nothing an earlier job left, and
# nothing on this Mac outside its VM. No VM runs while no job needs one.
#
# Run as `runner-loop.sh <slot>`. Sourced (by tests/run.sh), it only defines its functions.
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=settings.sh
source "$here/settings.sh"

# Waits, in seconds. Tests make them short.
: "${RETRY_SECONDS:=60}"       # after GitHub or civm refused something
: "${BACKOFF_SECONDS:=300}"    # after a runner that stopped within FAILED_FAST_SECONDS
: "${FAILED_FAST_SECONDS:=60}"
: "${CHECK_SECONDS:=15}"       # between looks at a running job
: "${BOOT_TRIES:=60}"          # looks, BOOT_WAIT apart, before a VM that doesn't answer is given up
: "${BOOT_WAIT:=5}"

slot=""
prefix=""
label=""
vm=""
runpid=""
runner_id=""
repos=""
repos_at=0
interval=$POLL_SECONDS
# The job a VM is started for, as job_waiting found it, and what the menu bar app is told.
job_repo=""
job_workflow=""
job_url=""
job_name=""
job_started=0
state_file=""
history_file=""
state_now=""
state_since=0
state_until=0
state_written=""

init_slot() {
  slot=$1
  prefix="raum-mac-$slot-"
  # The label that picks this runner: the first one that isn't one of GitHub's own.
  label=$(printf '%s' "$LABELS" | tr ',' '\n' | grep -v -E '^(self-hosted|macOS|ARM64|Linux|X64)$' | head -1)
  state_file="$LOG_DIR/slot-$slot.state.json"
  history_file="$LOG_DIR/jobs.jsonl"
}

log() { printf '%s slot %s: %s\n' "$(date '+%F %T')" "$slot" "$*"; }

# What the menu bar app (menubar/) shows: this slot's state, in one JSON file replaced whole. state is watching,
# starting, running, backoff, error or stopped; message, for error and backoff, is one of no-repos, no-registration,
# clone-failed, vm-did-not-start, runner-failed-fast. since is when the state began, until when a backoff ends.
write_state() {
  local state=$1 message=${2:-} now count json
  now=$(date +%s)
  if [ "$state" != "$state_now" ]; then
    state_now=$state
    state_since=$now
  fi
  # shellcheck disable=SC2086 # one repo per line
  count=$(printf '%s\n' $repos | grep -c .)
  json=$(jq -nc --arg slot "$slot" --arg state "$state" --arg message "$message" --argjson pid "$$" \
    --argjson since "$state_since" --argjson until "$state_until" --argjson repos "$count" --argjson interval "$interval" \
    --arg repo "$job_repo" --arg workflow "$job_workflow" --arg job "$job_name" --arg url "$job_url" --arg vm "$vm" \
    '{slot: $slot, state: $state, message: $message, pid: $pid, since: $since, until: $until, repos: $repos,
      interval: $interval, repo: $repo, workflow: $workflow, job: $job, url: $url, vm: $vm}') || return 0
  [ "$json" = "$state_written" ] && return 0
  printf '%s\n' "$json" >"$state_file.tmp" && mv "$state_file.tmp" "$state_file" && state_written=$json
  return 0
}

# One line per finished job in jobs.jsonl, the last 200 kept, for the menu bar app's recent jobs.
record_job() {
  [ -n "$job_name" ] || return 0   # the runner never took a job, so there is nothing to list
  # The runner exits 0 whether the job passed or not; its log says how the job ended
  # ("Job build completed with result: Failed"): succeeded, failed or canceled.
  local result
  result=$(sed -n 's/.*completed with result: //p' "$LOG_DIR/$vm.log" 2>/dev/null | tail -1 | tr '[:upper:]' '[:lower:]' | tr -d '\r')
  [ -n "$result" ] || { [ "$1" -eq 0 ] && result=succeeded || result=failed; }
  jq -nc --arg slot "$slot" --arg vm "$vm" --arg repo "$job_repo" --arg workflow "$job_workflow" --arg job "$job_name" \
    --arg url "$job_url" --argjson started "$job_started" --argjson ended "$(date +%s)" --argjson exit "$1" \
    --arg result "$result" \
    '{slot: $slot, vm: $vm, repo: $repo, workflow: $workflow, job: $job, url: $url, started: $started, ended: $ended,
      exit: $exit, result: $result}' >>"$history_file" || return 0
  if [ "$(wc -l <"$history_file")" -gt 200 ]; then
    tail -n 200 "$history_file" >"$history_file.tmp" && mv "$history_file.tmp" "$history_file"
  fi
  return 0
}

# GitHub API call. The token is read from the keychain and goes to curl on stdin, so it never
# shows in a process list.
api() {
  local method=$1 path=$2 body=${3:-} token
  token=$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a "$KEYCHAIN_ACCOUNT" -w 2>/dev/null) || {
    log "no token in the keychain (service $KEYCHAIN_SERVICE)"
    return 1
  }
  printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -fsS -K - -X "$method" \
      -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
      ${body:+-d "$body"} "https://api.github.com/$path"
}

# The repos to look in (REPOS, or the org's private repos that have a workflow) and how long to wait
# between looks. Found again every REPO_REFRESH_SECONDS; if GitHub can't be asked, the last list stays.
refresh_repos() {
  local now found="" names page=1 r n count
  now=$(date +%s)
  [ -n "$repos" ] && [ $((now - repos_at)) -lt "$REPO_REFRESH_SECONDS" ] && return 0
  if [ -n "$REPOS" ]; then
    found=$REPOS
  else
    while :; do
      names=$(api GET "orgs/$ORG/repos?type=private&per_page=100&page=$page" |
        jq -r '.[] | select(.archived | not) | .name') || return 1
      for r in $names; do
        n=$(api GET "repos/$ORG/$r/actions/workflows?per_page=1" | jq -r '.total_count') || return 1
        [ "${n:-0}" -gt 0 ] && found="$found $r"
      done
      [ "$(printf '%s\n' "$names" | grep -c .)" -lt 100 ] && break
      page=$((page + 1))
    done
    found=${found# }
  fi
  [ -n "$found" ] || return 1
  # shellcheck disable=SC2086 # one repo per line
  count=$(printf '%s\n' $found | grep -c .)
  interval=$(((count * 2 * 3600 + API_CALLS_PER_HOUR - 1) / API_CALLS_PER_HOUR))
  [ "$interval" -lt "$POLL_SECONDS" ] && interval=$POLL_SECONDS
  [ "$found" != "$repos" ] && log "looking in $count repos every $interval s: $found"
  repos=$found
  repos_at=$now
  return 0
}

# True when a job in one of the repos is queued for this runner's label, with job_repo, job_workflow and job_url set to
# its run. A run whose first jobs already ran on other runners is in_progress while its macOS job waits, so both
# states are asked for: two calls per repo, and one more for each unfinished run.
job_waiting() {
  local repo status id name url
  for repo in $repos; do
    for status in queued in_progress; do
      while IFS=$'\t' read -r id name url; do
        [ -n "$id" ] || continue
        if api GET "repos/$ORG/$repo/actions/runs/$id/jobs?filter=latest&per_page=100" |
          jq -e --arg label "$label" '[.jobs[] | select(.status == "queued" and (.labels | index($label)))] | length > 0' \
            >/dev/null; then
          job_repo=$repo
          job_workflow=$name
          job_url=$url
          return 0
        fi
      done < <(api GET "repos/$ORG/$repo/actions/runs?status=$status&per_page=20&exclude_pull_requests=true" |
        jq -r '.workflow_runs[] | [.id, .name // "", .html_url // ""] | @tsv')
    done
  done
  return 1
}

remove_vm() {
  [ -n "$vm" ] || return 0
  "$CIVM" stop "$vm" --timeout 0 >/dev/null 2>&1 || true
  [ -n "$runpid" ] && wait "$runpid" 2>/dev/null
  "$CIVM" delete "$vm" >/dev/null 2>&1 || log "could not delete $vm"
  # A runner that never took its job stays registered; one that did has removed itself.
  [ -n "$runner_id" ] && api DELETE "orgs/$ORG/actions/runners/$runner_id" >/dev/null 2>&1
  vm=""
  runpid=""
  runner_id=""
  return 0
}

# VMs and runner registrations this slot left behind when it was stopped hard (power loss, kill -9).
clean_leftovers() {
  local old
  for old in $("$CIVM" list --quiet | grep "^$prefix" || true); do
    log "removing $old, left from before"
    "$CIVM" stop "$old" --timeout 0 >/dev/null 2>&1 || true
    "$CIVM" delete "$old" >/dev/null 2>&1 || true
  done
  for old in $(api GET "orgs/$ORG/actions/runners?per_page=100" 2>/dev/null |
    jq -r --arg p "$prefix" '.runners[] | select((.name | startswith($p)) and .status == "offline") | .id'); do
    log "removing runner registration $old, left from before"
    api DELETE "orgs/$ORG/actions/runners/$old" >/dev/null 2>&1 || true
  done
}

# One waiting job: a runner registration, a VM cloned from the image, the runner in it until it has
# done its job (or got none), and the VM deleted again.
run_one_job() {
  local body reply ready execpid waited status
  vm="$prefix$(date +%Y%m%d-%H%M%S)"
  job_name=""
  job_started=$(date +%s)
  state_until=0
  write_state starting
  body=$(jq -nc --arg name "$vm" --argjson group "$RUNNER_GROUP_ID" --arg labels "$LABELS" \
    '{name: $name, runner_group_id: $group, labels: ($labels | split(",")), work_folder: "_work"}')
  if ! reply=$(api POST "orgs/$ORG/actions/runners/generate-jitconfig" "$body"); then
    log "GitHub gave no runner registration; trying again in $RETRY_SECONDS s"
    vm=""
    write_state error no-registration
    sleep "$RETRY_SECONDS"
    return 1
  fi
  runner_id=$(printf '%s' "$reply" | jq -r .runner.id)

  if ! "$CIVM" clone "$IMAGE" "$vm" >/dev/null; then
    log "could not clone $IMAGE; trying again in $RETRY_SECONDS s"
    api DELETE "orgs/$ORG/actions/runners/$runner_id" >/dev/null 2>&1
    vm=""
    runner_id=""
    write_state error clone-failed
    sleep "$RETRY_SECONDS"
    return 1
  fi
  # The VM's share of this Mac is set on each clone, so a change to CPU or MEMORY_MB needs no new image.
  "$CIVM" set "$vm" --cpu "$CPU" --memory "$MEMORY_MB" >/dev/null 2>&1 || log "could not size $vm; it keeps the image's size"
  "$CIVM" run "$vm" --no-graphics >/dev/null 2>&1 &
  runpid=$!
  ready=""
  for _ in $(seq 1 "$BOOT_TRIES"); do
    "$CIVM" exec "$vm" true >/dev/null 2>&1 && { ready=1; break; }
    sleep "$BOOT_WAIT"
  done
  if [ -z "$ready" ]; then
    log "$vm did not start"
    remove_vm
    write_state error vm-did-not-start
    return 1
  fi

  log "$vm started for a waiting job (runner $runner_id)"
  write_state running
  # shellcheck disable=SC2016 # $j is expanded in the VM
  printf '%s' "$reply" | jq -r .encoded_jit_config |
    "$CIVM" exec -i "$vm" /bin/bash -c 'read -r j; cd ~/actions-runner && exec ./run.sh --jitconfig "$j"' \
      >>"$LOG_DIR/$vm.log" 2>&1 &
  execpid=$!

  # Wait for the runner to finish its job. If it is still idle after IDLE_LIMIT_SECONDS, the job
  # it was started for went elsewhere or was cancelled, so give its memory back.
  waited=0
  while kill -0 "$execpid" 2>/dev/null; do
    sleep "$CHECK_SECONDS"
    waited=$((waited + CHECK_SECONDS))
    # The runner names the job it took ("Running job: iOS (...)") once GitHub gives it one.
    if [ -z "$job_name" ]; then
      job_name=$(sed -n 's/.*Running job: //p' "$LOG_DIR/$vm.log" 2>/dev/null | head -1)
      [ -n "$job_name" ] && write_state running
    fi
    if [ "$waited" -ge "$IDLE_LIMIT_SECONDS" ] &&
      [ "$(api GET "orgs/$ORG/actions/runners/$runner_id" 2>/dev/null | jq -r .busy)" = "false" ]; then
      log "$vm got no job in $IDLE_LIMIT_SECONDS s; removing it"
      kill "$execpid" 2>/dev/null
      break
    fi
  done
  wait "$execpid" 2>/dev/null
  status=$?
  log "$vm is done (runner exit $status)"
  [ -z "$job_name" ] && job_name=$(sed -n 's/.*Running job: //p' "$LOG_DIR/$vm.log" 2>/dev/null | head -1)
  record_job "$status"
  remove_vm
  job_repo=""
  job_workflow=""
  job_url=""
  job_name=""
  # A runner that could not run at all (a broken image, say) would otherwise be followed at once by
  # the next VM for the same waiting job, over and over.
  if [ "$status" -ne 0 ] && [ "$waited" -lt "$FAILED_FAST_SECONDS" ]; then
    log "the runner stopped within $FAILED_FAST_SECONDS s; waiting $BACKOFF_SECONDS s before the next VM"
    state_until=$(($(date +%s) + BACKOFF_SECONDS))
    write_state backoff runner-failed-fast
    sleep "$BACKOFF_SECONDS"
    state_until=0
  fi
  return "$status"
}

on_stop() {
  log "stopping"
  remove_vm
  write_state stopped
  exit 0
}

main() {
  init_slot "${1:?usage: runner-loop.sh <slot number>}"
  trap on_stop TERM INT
  mkdir -p "$LOG_DIR"
  find "$LOG_DIR" -name 'raum-mac-*.log' -mtime +14 -delete

  # Keep this Mac from sleeping while it is on power and the slot runs, so waiting jobs are seen.
  # On battery it sleeps as usual. The assertion ends with this script.
  if [ "$KEEP_AWAKE" = 1 ]; then
    caffeinate -s -w $$ &
  fi

  clean_leftovers
  log "watching $ORG for jobs that want $label"
  while true; do
    if ! refresh_repos && [ -z "$repos" ]; then
      log "could not list the repos of $ORG; trying again in $RETRY_SECONDS s"
      write_state error no-repos
      sleep "$RETRY_SECONDS"
      continue
    fi
    if job_waiting; then
      run_one_job
    else
      write_state watching
      sleep "$interval"
    fi
  done
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
