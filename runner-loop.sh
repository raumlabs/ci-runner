#!/bin/bash
# One runner slot. It waits until a job in the org's repos is waiting for a raum-mac runner, then asks
# GitHub for a single-use (JIT) runner, clones a fresh VM from the runner image, runs that runner in
# it until it has done one job, and deletes the VM. A job sees nothing an earlier job left, and
# nothing on this Mac outside its VM. No VM runs while no job needs one.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/settings.sh"

slot=${1:?usage: runner-loop.sh <slot number>}
prefix="raum-mac-$slot-"
label=$(printf '%s' "$LABELS" | tr ',' '\n' | grep -v -E '^(self-hosted|macOS|ARM64)$' | head -1)
vm=""
runpid=""
runner_id=""

log() { printf '%s slot %s: %s\n' "$(date '+%F %T')" "$slot" "$*"; }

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
repos=""
repos_at=0
interval=$POLL_SECONDS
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
  count=$(printf '%s\n' $found | grep -c .)
  interval=$(((count * 2 * 3600 + API_CALLS_PER_HOUR - 1) / API_CALLS_PER_HOUR))
  [ "$interval" -lt "$POLL_SECONDS" ] && interval=$POLL_SECONDS
  [ "$found" != "$repos" ] && log "looking in $count repos every $interval s: $found"
  repos=$found
  repos_at=$now
}

# True when a job in one of the repos is queued for this runner's label. A run whose first jobs
# already ran on other runners is in_progress while its macOS job waits, so both states are asked
# for: two calls per repo, and one more for each unfinished run.
job_waiting() {
  local repo status run
  for repo in $repos; do
    for status in queued in_progress; do
      for run in $(api GET "repos/$ORG/$repo/actions/runs?status=$status&per_page=20&exclude_pull_requests=true" |
        jq -r '.workflow_runs[].id'); do
        api GET "repos/$ORG/$repo/actions/runs/$run/jobs?filter=latest&per_page=100" |
          jq -e --arg label "$label" '[.jobs[] | select(.status == "queued" and (.labels | index($label)))] | length > 0' \
            >/dev/null && return 0
      done
    done
  done
  return 1
}

remove_vm() {
  [ -n "$vm" ] || return 0
  "$TART" stop "$vm" >/dev/null 2>&1 || true
  [ -n "$runpid" ] && wait "$runpid" 2>/dev/null
  "$TART" delete "$vm" >/dev/null 2>&1 || log "could not delete $vm"
  # A runner that never took its job stays registered; one that did has removed itself.
  [ -n "$runner_id" ] && api DELETE "orgs/$ORG/actions/runners/$runner_id" >/dev/null 2>&1
  vm=""
  runpid=""
  runner_id=""
}

on_stop() {
  log "stopping"
  remove_vm
  exit 0
}
trap on_stop TERM INT

mkdir -p "$LOG_DIR"
find "$LOG_DIR" -name 'raum-mac-*.log' -mtime +14 -delete

# Keep this Mac from sleeping while it is on power and the slot runs, so waiting jobs are seen.
# On battery it sleeps as usual. The assertion ends with this script.
caffeinate -s -w $$ &

# VMs this slot left behind when it was stopped hard (power loss, kill -9).
for old in $("$TART" list --source local --quiet | grep "^$prefix" || true); do
  log "removing $old, left from before"
  "$TART" stop "$old" >/dev/null 2>&1 || true
  "$TART" delete "$old" >/dev/null 2>&1 || true
done

log "watching $ORG for jobs that want $label"
while true; do
  if ! refresh_repos && [ -z "$repos" ]; then
    log "could not list the repos of $ORG; trying again in 60 s"
    sleep 60
    continue
  fi
  if ! job_waiting; then
    sleep "$interval"
    continue
  fi

  vm="$prefix$(date +%Y%m%d-%H%M%S)"
  body=$(jq -nc --arg name "$vm" --argjson group "$RUNNER_GROUP_ID" --arg labels "$LABELS" \
    '{name: $name, runner_group_id: $group, labels: ($labels | split(",")), work_folder: "_work"}')
  if ! reply=$(api POST "orgs/$ORG/actions/runners/generate-jitconfig" "$body"); then
    log "GitHub gave no runner registration; trying again in 60 s"
    vm=""
    sleep 60
    continue
  fi
  runner_id=$(printf '%s' "$reply" | jq -r .runner.id)

  if ! "$TART" clone "$IMAGE" "$vm" >/dev/null; then
    log "could not clone $IMAGE; trying again in 60 s"
    api DELETE "orgs/$ORG/actions/runners/$runner_id" >/dev/null 2>&1
    vm=""
    runner_id=""
    sleep 60
    continue
  fi
  "$TART" run "$vm" --no-graphics >/dev/null 2>&1 &
  runpid=$!
  ready=""
  for _ in $(seq 1 60); do
    "$TART" exec "$vm" true >/dev/null 2>&1 && { ready=1; break; }
    sleep 5
  done
  if [ -z "$ready" ]; then
    log "$vm did not start"
    remove_vm
    continue
  fi

  log "$vm started for a waiting job (runner $runner_id)"
  printf '%s' "$reply" | jq -r .encoded_jit_config |
    "$TART" exec -i "$vm" /bin/bash -c 'read -r j; cd ~/actions-runner && exec ./run.sh --jitconfig "$j"' \
      >>"$LOG_DIR/$vm.log" 2>&1 &
  execpid=$!

  # Wait for the runner to finish its job. If it is still idle after IDLE_LIMIT_SECONDS, the job
  # it was started for went elsewhere or was cancelled, so give its memory back.
  waited=0
  while kill -0 "$execpid" 2>/dev/null; do
    sleep 15
    waited=$((waited + 15))
    if [ "$waited" -ge "$IDLE_LIMIT_SECONDS" ] &&
      [ "$(api GET "orgs/$ORG/actions/runners/$runner_id" 2>/dev/null | jq -r .busy)" = "false" ]; then
      log "$vm got no job in $IDLE_LIMIT_SECONDS s; removing it"
      kill "$execpid" 2>/dev/null
      break
    fi
  done
  wait "$execpid" 2>/dev/null
  log "$vm is done (runner exit $?)"
  remove_vm
done
