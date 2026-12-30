#!/usr/bin/env bash
# Run state and launcher for the /subagent-kit:issue-swarm skill. Run it anywhere in the repository.
#   swarm.sh new <plan-file>             validate a plan, create the run, print its id
#   swarm.sh start <run>                 launch the first planned issue of every chain
#   swarm.sh set <run> <n> key=value...  update issue n's status file (status branch pr reason session base)
#                                        status: planned started handed-off asking shipped done stopped launch-failed
#                                        (asking: waiting for my answer; wait-prev keeps waiting through it)
#   swarm.sh show <run> [<n>]            print the run, or where issue n sits in its chain, as JSON
#   swarm.sh list                        one line per run, newest first
#   swarm.sh dump                        the newest 20 runs as a JSON array, newest first
#   swarm.sh resume <run> <n>            restart the dead sessions of the chain that holds issue n
#   swarm.sh handoff <run> <n>           from issue n's worktree: make the next issue's worktree, launch it
#   swarm.sh wait-prev <run> <n> [--timeout <seconds>]   wait until the previous issue ships (or is done) or stops
#   swarm.sh watch <run> [--timeout <seconds>]           wait for news: new problems, or the run finishing
#
# A plan file is {"chains": [[12,14],[15]], "plugin_dir": "<abs path>" | null}: issues in a chain run
# in order, chains run in parallel. State lives in <git common dir>/subagent-kit/swarm/<run>/:
# plan.json and one <n>.json per issue, so sessions running at once never write the same file.
# Env: SWARM_CLAUDE (the claude command, for tests; SESSIONS_CLAUDE sets the one that lists sessions), SWARM_POLL (poll seconds, default 30 in wait-prev and 60 in watch),
# SWARM_START_DELAY (seconds between launches in start, default 5).
set -u

usage() {
  echo "usage: ${0##*/} new <plan-file> | start <run> | set <run> <n> key=value... | show <run> [<n>] | list | dump | resume <run> <n> | handoff <run> <n> | wait-prev <run> <n> [--timeout <seconds>] | watch <run> [--timeout <seconds>]" >&2
  exit 2
}

fail() { echo "swarm.sh: $*" >&2; exit 1; }

command -v git >/dev/null 2>&1 || fail "git is not installed"
command -v jq >/dev/null 2>&1 || fail "jq is not installed"

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || fail "not inside a git repository"
main=$(dirname "$common")
state="$common/subagent-kit/swarm"

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# jq -r with Windows line endings removed.
jr() { jq -r "$@" | tr -d '\r'; }

valid_run() { case $1 in ''|*[!A-Za-z0-9._-]*) fail "bad run id: $1" ;; esac; }
valid_num() { case $1 in ''|*[!0-9]*) fail "issue number must be a plain number: $1" ;; esac; }

# Sets $dir to the run's folder after checking it exists.
need_run() {
  valid_run "$1"
  dir="$state/$1"
  [ -f "$dir/plan.json" ] || fail "no such run: $1 (swarm.sh list shows them)"
}

# Sets $ci, $pos, $prev, $next ("" when none) and $earlier (JSON array) for issue $2 of run $1.
locate() {
  local info
  info=$(jq -c --argjson n "$2" '
    .chains | to_entries | map(select(.value | index($n) != null)) | .[0] // empty
    | .key as $c | (.value | index($n)) as $p | .value as $v
    | {chain: $c, position: $p, earlier: $v[:$p], prev: (if $p > 0 then $v[$p - 1] else null end), next: $v[$p + 1]}
  ' "$dir/plan.json" | tr -d '\r')
  [ -n "$info" ] || fail "issue #$2 is not in run $1"
  ci=$(jr .chain <<<"$info")
  pos=$(jr .position <<<"$info")
  prev=$(jr '.prev // empty' <<<"$info")
  next=$(jr '.next // empty' <<<"$info")
  earlier=$(jq -c .earlier <<<"$info" | tr -d '\r')
}

# Writes stdin to $1 atomically: a temp file in the same folder, then a rename. On Windows the
# rename fails while another session's poll has the file open, so it retries a few times.
write_atomic() {
  local tmp="$1.tmp.$$" try
  cat >"$tmp" || { rm -f "$tmp"; fail "could not write $1"; }
  for try in 1 2 3 4 5 6 7 8 9 10; do
    mv -f "$tmp" "$1" 2>/dev/null && return 0
    sleep 1
  done
  rm -f "$tmp"
  fail "could not write $1"
}

cmd_new() {
  [ $# -eq 1 ] || usage
  local plan=$1 id n i=1
  [ -f "$plan" ] || fail "plan file not found: $plan"
  jq -e . <"$plan" >/dev/null 2>&1 || fail "plan file is not valid JSON: $plan"
  jq -e '(.chains | type) == "array" and (.chains | length) > 0' <"$plan" >/dev/null \
    || fail "plan needs a non-empty \"chains\" array"
  jq -e '.chains | all(.[]; type == "array" and length > 0)' <"$plan" >/dev/null \
    || fail "every chain must be a non-empty array"
  jq -e '.chains | all(.[][]; type == "number" and . > 0 and . == floor)' <"$plan" >/dev/null \
    || fail "chains may hold only positive whole issue numbers"
  jq -e '(.chains | flatten) as $f | ($f | length) == ($f | unique | length)' <"$plan" >/dev/null \
    || fail "an issue appears twice in the plan"
  jq -e '(.plugin_dir // null) | type | . == "string" or . == "null"' <"$plan" >/dev/null \
    || fail "plugin_dir must be a path string or null"

  mkdir -p "$state" || fail "cannot create $state"
  local base
  base=$(date +%Y%m%d-%H%M%S)
  id=$base
  until mkdir "$state/$id" 2>/dev/null; do
    i=$((i + 1))
    id=$base-$i
  done

  jq --arg id "$id" --arg created "$(now)" \
    '{chains: (.chains | map(map(floor))), plugin_dir: (.plugin_dir // null), id: $id, created: $created}' <"$plan" \
    | write_atomic "$state/$id/plan.json"
  for n in $(jr '.chains[][]' <"$plan"); do
    jq -n --argjson n "$n" '{issue: $n, status: "planned"}' | write_atomic "$state/$id/$n.json"
  done
  echo "$id"
}

# Launches issue $2 of run $1 as a background session. Prints one line; on failure marks it
# launch-failed, prints the output to stderr and returns 1.
launch() {
  local run=$1 n=$2 plugin_dir claude out rc sid reason args
  plugin_dir=$(jr '.plugin_dir // empty' "$state/$run/plan.json")
  claude=${SWARM_CLAUDE:-claude}
  args=(--bg -n "issue-$n")
  [ -z "$plugin_dir" ] || args+=(--plugin-dir "$plugin_dir")
  out=$(cd "$main" && "$claude" "${args[@]}" "/subagent-kit:issue $n --swarm $run" 2>&1)
  rc=$?
  out=$(printf '%s' "$out" | tr -d '\r')
  # "backgrounded · <id> · <name>": the token after "backgrounded" that is not a separator.
  sid=$(printf '%s\n' "$out" | grep -m1 'backgrounded' \
    | sed 's/^.*backgrounded[^A-Za-z0-9_-]*\([A-Za-z0-9_-][A-Za-z0-9_-]*\).*$/\1/')
  case $sid in *[!A-Za-z0-9_-]*|backgrounded) sid= ;; esac
  if [ $rc -eq 0 ]; then
    # claude exited cleanly, so the session is running even if its id couldn't be read:
    # marking it failed would invite a second session on the same worktree.
    if [ -n "$sid" ]; then
      cmd_set "$run" "$n" status=started "session=$sid" >/dev/null
      echo "#$n started as $sid"
    else
      cmd_set "$run" "$n" status=started >/dev/null
      echo "#$n started (session id not found in claude's output; claude agents lists it)"
    fi
    return 0
  fi
  reason=$(printf '%s\n' "$out" | head -n1)
  [ -n "$reason" ] || reason="claude exited $rc without a session id"
  cmd_set "$run" "$n" status=launch-failed "reason=$reason" >/dev/null
  echo "#$n launch failed:" >&2
  printf '%s\n' "$out" >&2
  return 1
}

cmd_start() {
  [ $# -eq 1 ] || usage
  need_run "$1"
  local run=$1 first status failed=0 launched=0
  for first in $(jr '.chains[][0]' "$dir/plan.json"); do
    status=$(jr '.status' "$dir/$first.json" 2>/dev/null)
    [ "$status" = planned ] || { echo "#$first is $status, not launching"; continue; }
    [ $launched -eq 0 ] || sleep "${SWARM_START_DELAY:-5}"
    launched=1
    launch "$run" "$first" || failed=1
  done
  exit $failed
}

cmd_set() {
  [ $# -ge 3 ] || usage
  need_run "$1"
  local run=$1 n=$2 kv k v upd='{}'
  shift 2
  valid_num "$n"
  [ -f "$dir/$n.json" ] || fail "issue #$n is not in run $run"
  for kv in "$@"; do
    case $kv in *=*) ;; *) fail "expected key=value, got: $kv" ;; esac
    k=${kv%%=*}
    v=${kv#*=}
    case $k in
      status)
        case $v in planned|started|handed-off|asking|shipped|done|stopped|launch-failed) ;; *) fail "bad status: $v" ;; esac ;;
      branch|pr|reason|session|base) ;;
      *) fail "key not allowed: $k (status branch pr reason session base)" ;;
    esac
    case $k:$v in
      pr:''|pr:*[!0-9]*) upd=$(jq -c --arg k "$k" --arg v "$v" '. + {($k): $v}' <<<"$upd") ;;
      pr:*) upd=$(jq -c --arg k "$k" --argjson v "$v" '. + {($k): $v}' <<<"$upd") ;;
      *) upd=$(jq -c --arg k "$k" --arg v "$v" '. + {($k): $v}' <<<"$upd") ;;
    esac
  done
  jq --argjson u "$upd" --arg t "$(now)" '. + $u + {updated: $t}' "$dir/$n.json" | write_atomic "$dir/$n.json"
}

# Data that grows with the run goes to jq as files or stdin, never as --arg/--argjson: Windows caps a
# command line at 32,767 characters. run_json streams the plan, then every issue file, on stdin with
# builtins only (mapfile, printf), so neither the files nor their paths reach a command line.
run_json() {
  local f lines
  for f in "$dir/plan.json" "$dir"/[0-9]*.json; do
    mapfile -t lines <"$f" && printf '%s\n' "${lines[@]}"
  done | jq -n 'input as $plan | ([inputs | {key: (.issue | tostring), value: .}] | from_entries) as $all
    | $plan | {id, created, plugin_dir, chains: (.chains | map(map($all[tostring])))}'
}

cmd_show() {
  [ $# -ge 1 ] && [ $# -le 2 ] || usage
  need_run "$1"
  local run=$1
  if [ $# -eq 1 ]; then run_json; return; fi
  valid_num "$2"
  local n=$2 self pstat=null
  locate "$run" "$n"
  self=$(tr -d '\r' <"$dir/$n.json")
  [ -z "$prev" ] || pstat=$(tr -d '\r' <"$dir/$prev.json")
  printf '%s\n' "$earlier" "$self" "$pstat" | jq -n --arg run "$run" --argjson n "$n" --argjson c "$ci" \
    --argjson p "$pos" --arg prev "$prev" --arg next "$next" '
    [inputs] as [$earlier, $self, $ps]
    | {run: $run, issue: $n, chain: $c, position: $p, earlier: $earlier,
     prev: (if $prev == "" then null else ($prev | tonumber) end),
     next: (if $next == "" then null else ($next | tonumber) end),
     self: $self, prev_status: $ps}'
}

cmd_list() {
  [ $# -eq 0 ] || usage
  local d any=0 i runs=()
  # The glob sorts oldest first (ids are timestamps); walk it backwards. Safe with spaces in paths.
  for d in "$state"/*/; do [ -f "${d}plan.json" ] && runs+=("${d%/}"); done
  for ((i = ${#runs[@]} - 1; i >= 0; i--)); do
    any=1
    dir=${runs[i]}
    run_json | jr '.id + "  " + .created + "  " + (.chains | map(map(if . then "#\(.issue) \(.status)" else "?" end) | join(" -> ")) | join(" | "))'
  done
  [ $any -eq 1 ] || echo "no swarm runs"
}

cmd_dump() {
  [ $# -eq 0 ] || usage
  local i count=0 runs=() d
  for d in "$state"/*/; do [ -f "${d}plan.json" ] && runs+=("${d%/}"); done
  for ((i = ${#runs[@]} - 1; i >= 0 && count < 20; i--)); do
    count=$((count + 1))
    dir=${runs[i]}
    run_json
  done | jq -s .
}

slugify() {
  printf '%s' "$1" | tr -d '\r' | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9][^a-z0-9]*/-/g; s/^-//; s/-$//' | cut -c1-40 | sed 's/-$//'
}

# Makes issue $1's branch and worktree at commit $2. Sets $branch and $wt.
make_worktree() {
  local n=$1 commit=$2 title slug
  title=$(gh issue view "$n" --json title -q .title) || fail "could not read the title of #$n with gh"
  slug=$(slugify "$title")
  [ -n "$slug" ] || slug=work
  branch="issue-$n-$slug"
  wt="$main/.claude/worktrees/issue-$n"
  if git for-each-ref --format='%(refname)' refs/heads refs/remotes | grep -Eq "^refs/(heads|remotes/[^/]+)/issue-$n-"; then
    fail "a branch issue-$n-* already exists; look at it first"
  fi
  [ ! -e "$wt" ] || fail "$wt already exists; look at it first"

  mkdir -p "$main/.claude/worktrees" || fail "cannot create $main/.claude/worktrees"
  git -C "$main" worktree add --no-track -b "$branch" "$wt" "$commit" >&2 || fail "git worktree add failed"
  (cd "$main" && bash "$here/../../issue/scripts/worktree.sh" include "$wt") >&2 || echo "swarm.sh: worktree.sh include failed; worktree left as is" >&2
}

# Issue $1's branch: the one its session recorded, else a local or origin issue-<n>-* branch.
find_branch() {
  local b
  b=$(jr '.branch // empty' "$dir/$1.json")
  [ -n "$b" ] || b=$(git for-each-ref --format='%(refname)' refs/heads refs/remotes/origin | tr -d '\r' \
    | sed -n "s#^refs/heads/\\(issue-$1-.*\\)#\\1#p; s#^refs/remotes/origin/\\(issue-$1-.*\\)#\\1#p" | head -n1)
  printf '%s' "$b"
}

cmd_resume() {
  [ $# -eq 2 ] || usage
  need_run "$1"
  valid_num "$2"
  local run=$1 live i below= status session info pr commit started=0 failed=0 branch wt
  locate "$run" "$2"
  live=$(bash "$here/../../survey-issues/scripts/sessions.sh") \
    || fail "can't tell which sessions are running, so not starting any"
  git -C "$main" fetch -q origin || fail "git fetch failed"

  for i in $(jr ".chains[$ci][]" "$dir/plan.json"); do
    status=$(jr .status "$dir/$i.json")
    case $status in shipped|done) below=$i; continue ;; esac
    session=$(jr --argjson n "$i" 'map(select(.issue == $n)) | .[0] // empty | .state + " " + (.id // .name)' <<<"$live")
    if [ -n "$session" ]; then
      echo "#$i already has a session: $session"
      below=$i
      continue
    fi

    # The session may have died between opening its PR and recording it.
    branch=$(find_branch "$i")
    if [ -n "$branch" ]; then
      pr=$(gh pr list --head "$branch" --state all --json number,state -q '[.[] | select(.state != "CLOSED")][0].number // empty' | tr -d '\r') \
        || fail "could not look up #$i's PR"
      if [ -n "$pr" ]; then
        cmd_set "$run" "$i" status=shipped "branch=$branch" "pr=$pr"
        echo "#$i already shipped as PR #$pr"
        below=$i
        continue
      fi
    fi
    info=$(gh issue view "$i" --json state,labels -q '.state + " " + ([.labels[].name | select(. == "ready-for-agent")] | join(""))' | tr -d '\r') \
      || fail "could not read #$i"
    if [ "$info" != "OPEN ready-for-agent" ]; then
      echo "#$i is closed or not ready-for-agent; the chain stops there"
      break
    fi

    wt="$main/.claude/worktrees/issue-$i"
    if [ -z "$branch" ] && [ ! -e "$wt" ] && [ -n "$below" ]; then
      if [ "$(jr .status "$dir/$below.json")" != shipped ]; then
        echo "#$i starts when #$below hands off"
        break
      fi
      # The issue below shipped without handing off: build on its branch, or on the default
      # branch once that one is merged and gone.
      commit=$(jr '.branch // empty' "$dir/$below.json")
      commit=$([ -n "$commit" ] && git -C "$main" rev-parse --verify -q "origin/$commit") \
        && git -C "$main" ls-remote --exit-code --heads origin "$(jr .branch "$dir/$below.json")" >/dev/null 2>&1 \
        || commit=$(git -C "$main" rev-parse --verify -q "origin/$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name | tr -d '\r')") \
        || fail "could not find a commit to build #$i on"
      make_worktree "$i" "$commit"
      cmd_set "$run" "$i" "base=$commit"
    fi
    [ $started -eq 0 ] || sleep "${SWARM_START_DELAY:-5}"
    started=1
    launch "$run" "$i" || failed=1
    below=$i
  done
  exit $failed
}

cmd_handoff() {
  [ $# -eq 2 ] || usage
  need_run "$1"
  local run=$1 n=$2
  valid_num "$n"
  [ -f "$dir/$n.json" ] || fail "issue #$n is not in run $run"
  locate "$run" "$n"
  if [ -z "$next" ]; then echo "no next issue"; return 0; fi

  # Untracked files don't count: Claude Code copies files such as .claude/settings.local.json into
  # the worktrees it creates. The session checks its own new files are committed.
  [ -z "$(git status --porcelain --untracked-files=no)" ] || fail "working tree has uncommitted changes: commit first"
  local nstatus
  nstatus=$(jr '.status' "$dir/$next.json")
  [ "$nstatus" = planned ] || fail "#$next is $nstatus, not planned"

  local commit cur branch wt
  commit=$(git rev-parse HEAD) || fail "cannot read HEAD"
  cur=$(git rev-parse --abbrev-ref HEAD)
  make_worktree "$next" "$commit"

  cmd_set "$run" "$n" status=handed-off "branch=$cur" >/dev/null
  # The commit the next branch starts from. This branch may still be rebased (onto the issue below
  # it), so the next session rebases with --onto from here rather than replaying this commit.
  cmd_set "$run" "$next" "base=$commit" >/dev/null
  local lrc=0
  launch "$run" "$next" >&2 || lrc=1
  jq -n --arg next "$next" --arg branch "$branch" --arg wt "$wt" \
    --arg session "$(jr '.session // empty' "$dir/$next.json")" \
    '{next: ($next | tonumber), branch: $branch, worktree: $wt, session: (if $session == "" then null else $session end)}'
  exit $lrc
}

cmd_wait_prev() {
  [ $# -ge 2 ] || usage
  need_run "$1"
  local run=$1 n=$2 timeout=14400 poll=${SWARM_POLL:-30} status branch pr reason
  shift 2
  valid_num "$n"
  if [ $# -gt 0 ]; then
    [ $# -eq 2 ] && [ "$1" = --timeout ] || usage
    case $2 in ''|*[!0-9]*) fail "timeout must be a number of seconds: $2" ;; esac
    timeout=$2
  fi
  locate "$run" "$n"
  if [ -z "$prev" ]; then echo "no previous issue"; return 0; fi

  status=unknown
  SECONDS=0
  while :; do
    # A file that is briefly missing or half written just means retry on the next poll.
    if status=$(jq -r '.status' "$dir/$prev.json" 2>/dev/null | tr -d '\r') && [ -n "$status" ]; then
      case $status in
        shipped)
          branch=$(jr '.branch // ""' "$dir/$prev.json"); pr=$(jr '.pr // ""' "$dir/$prev.json")
          echo "shipped $branch $pr"; return 0 ;;
        done) echo "done"; return 0 ;;
        stopped)
          reason=$(jr '.reason // ""' "$dir/$prev.json")
          echo "stopped $reason"; return 3 ;;
      esac
    else
      status=unknown
    fi
    if [ $SECONDS -ge "$timeout" ]; then
      echo "timeout after ${timeout}s, #$prev is $status"
      return 4
    fi
    sleep "$poll"
  done
}

# Polls the run's status files, sessions and PRs, and exits when there is something to tell:
#   problem #<n> <what>     one line per problem not reported before, by this or an earlier watch
#   finished ok | finished with problems, then a line per issue: nothing moves again without me
#   timeout after <s>s
# After a problem alone the run is still going: watch again. watch.jq decides what counts; what it has
# reported is kept in the run's watch.state (not .json, which run_json would read as an issue).
cmd_watch() {
  [ $# -ge 1 ] || usage
  need_run "$1"
  local timeout=14400 poll=${SWARM_POLL:-60} run old sessions prs out n pr info
  shift
  if [ $# -gt 0 ]; then
    [ $# -eq 2 ] && [ "$1" = --timeout ] || usage
    case $2 in ''|*[!0-9]*) fail "timeout must be a number of seconds: $2" ;; esac
    timeout=$2
  fi
  cd "$main" || fail "cannot enter $main"

  # Keep what was reported, but count missing sessions and checks afresh: a session may just have
  # been restarted.
  old=$(jq -c '{reported}' "$dir/watch.state" 2>/dev/null | tr -d '\r')
  [ -n "$old" ] || old='{}'
  SECONDS=0
  while :; do
    run=$(run_json 2>/dev/null)
    # An issue file that is briefly unreadable just means retry on the next poll.
    if jq -e '.chains | all(.[][]; .status != null)' <<<"$run" >/dev/null 2>&1; then
      sessions=$(bash "$here/../../survey-issues/scripts/sessions.sh" 2>/dev/null) || sessions=null
      prs=$(jr '.chains[][] | select(.pr | type == "number") | "\(.issue) \(.pr)"' <<<"$run" \
        | while read -r n pr; do
            info=$(gh pr view "$pr" --json state,url,mergeable,statusCheckRollup 2>/dev/null </dev/null) || info=null
            printf '%s\n' "$info" | jq -c --argjson n "$n" '{issue: $n, pr: .}'
          done | jq -s .)
      out=$(printf '%s\n' "$run" "$sessions" "$prs" "$old" | jq -n -f "$here/watch.jq") || fail "watch.jq failed"
      old=$(jq -c .state <<<"$out" | tr -d '\r')
      printf '%s\n' "$old" | write_atomic "$dir/watch.state"
      if jq -e '.settled or (.news | length > 0)' <<<"$out" >/dev/null; then
        jr '.news[], (if .settled then .summary[] else empty end)' <<<"$out"
        return 0
      fi
    fi
    if [ $SECONDS -ge "$timeout" ]; then
      echo "timeout after ${timeout}s"
      return 4
    fi
    sleep "$poll"
  done
}

[ $# -ge 1 ] || usage
cmd=$1
shift
case $cmd in
  new) cmd_new "$@" ;;
  start) cmd_start "$@" ;;
  set) cmd_set "$@" ;;
  show) cmd_show "$@" ;;
  list) cmd_list "$@" ;;
  dump) cmd_dump "$@" ;;
  resume) cmd_resume "$@" ;;
  handoff) cmd_handoff "$@" ;;
  wait-prev) cmd_wait_prev "$@" ;;
  watch) cmd_watch "$@" ;;
  *) usage ;;
esac
