#!/usr/bin/env bash
# Work-queue report for the /subagent-kit:survey-issues skill. Read-only: it queries GitHub, local git
# and this machine's Claude Code sessions.
#   survey.sh          print the report as text
#   survey.sh --json   print the same data as JSON
# Run it anywhere inside the repository. Set GH_REPO=owner/name to look at another one.
set -u

fail() { echo "survey.sh:$*" >&2; exit 1; }

format=text
case ${1:-} in
  "") ;;
  --json) format=json ;;
  *) echo "usage: ${0##*/} [--json]" >&2; exit 2 ;;
esac

command -v gh >/dev/null 2>&1 || fail "gh is not installed"
command -v jq >/dev/null 2>&1 || fail "jq is not installed"

slug=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null) || fail "no GitHub repository here (is there an origin remote, and is gh signed in?)"
owner=${slug%%/*}
name=${slug#*/}
today=$(date +%F)

QUERY='
query($o: String!, $n: String!) {
  viewer { login }
  repository(owner: $o, name: $n) {
    defaultBranchRef { name }
    issues(first: 100, states: OPEN, orderBy: {field: CREATED_AT, direction: ASC}) {
      totalCount
      nodes {
        number title url body
        labels(first: 20) { nodes { name } }
        assignees(first: 5) { nodes { login } }
        blockedBy(first: 20) { nodes { number state } }
        parent { number }
        subIssues(first: 100) { nodes { number state } }
        closedByPullRequestsReferences(first: 5, includeClosedPrs: false) { nodes { number } }
        timelineItems(itemTypes: [ASSIGNED_EVENT], last: 1) { nodes { ... on AssignedEvent { createdAt } } }
      }
    }
    refs(refPrefix: "refs/heads/", query: "issue-", first: 100) {
      nodes { name target { ... on Commit { committedDate } } }
    }
    pullRequests(states: OPEN, first: 100) {
      nodes {
        number title url isDraft baseRefName headRefName reviewDecision
        commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
      }
    }
  }
}'

data=$(gh api graphql -f query="$QUERY" -f o="$owner" -f n="$name") || fail "GitHub query failed"

# Local worktrees, as [{path, branch}], so an /issue session running on this machine counts as
# work in flight before it has pushed anything. Skipped when GH_REPO points at another repository.
# Local branches, live sessions (sessions.sh) and swarm runs (swarm.sh) are skipped there too. When the
# sessions can't be read, sessions_known is false and anything started or assigned stays in flight.
worktrees='[]' locals='[]' sessions='[]' runs='[]' known=false
if [ -z "${GH_REPO:-}" ]; then
  worktrees=$( { git worktree list --porcelain 2>/dev/null; echo; } | jq -Rn '
    [ foreach inputs as $l ({cur: null, out: null};
        if $l == "" then {cur: null, out: .cur}
        elif ($l | startswith("worktree ")) then {cur: {path: $l[9:], branch: null}, out: null}
        elif ($l | startswith("branch ")) then (.cur.branch = ($l[7:] | sub("^refs/heads/"; ""))) | .out = null
        elif ($l | startswith("prunable")) then .cur.prunable = true | .out = null
        else .out = null end;
        .out // empty) | select(.prunable | not) ]') || worktrees='[]'
  locals=$(git for-each-ref --format='%(refname:short)' 'refs/heads/issue-*' 2>/dev/null | tr -d '\r' | jq -Rn '[inputs]') || locals='[]'
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  if sessions=$(bash "$here/sessions.sh"); then known=true; else sessions='[]'; fi
  runs=$(bash "$here/../../issue-swarm/scripts/swarm.sh" dump 2>/dev/null) || runs='[]'
fi

# Each open issue lands in the first bucket that fits:
#   epic       has sub-issues: a container, shown as progress, never as work
#   in_flight  being worked on; "flight" says how:
#              pr         has an open PR (a closing keyword, or a branch called issue-<n>-...)
#              active     a Claude session on this machine is working on it
#              needs_you  such a session is waiting for me
#              queued     waiting its turn in a swarm chain, with a live session below it
#              others     would be ready or half done, but is assigned only to other people
#              unknown    started or assigned, and the sessions could not be read
#   blocked    has an open "blocked by" issue (for half-done work in a swarm chain, the issues
#              below it in the chain don't count)
#   waiting    labeled waiting or blocked, or carries a "Not before:" date still ahead
#   triage     labeled needs-triage or needs-info
#   human      labeled ready-for-human or needs-decision
#   research   labeled needs-research: agent work that ends in findings, not a PR
#   half_done  has a worktree or branch, but no PR and no live session: to be resumed.
#              maybe_elsewhere: only on GitHub with a commit under 2 days old, so a session on
#              another machine may have it
#   ready      everything else, even if assigned to me; "labeled" says whether it carries ready-for-agent
# swarm is the newest swarm run holding the issue; resume_run is its id when it is an unfinished link
# of a chain of two or more, which swarm.sh resume picks up.
# next_steps lists every "Waiting on:", "Decision:" and "Question:" line in the body, in body order.
# The inputs go on stdin, not as --argjson: they grow with worktrees, sessions and swarm runs, and
# Windows caps a command line at 32,767 characters.
report=$(printf '%s\n' "$data" "$worktrees" "$locals" "$sessions" "$runs" | jq -n --arg today "$today" \
  --arg slug "$slug" --argjson known "$known" '
  [inputs] | if length != 5 then error("expected 5 inputs, got \(length)") else . end
  | . as [$data, $wts, $locals, $sessions, $runs]
  | $data
  | (.data.viewer.login) as $me
  | .data.repository as $r
  | ($r.pullRequests.nodes) as $prs
  | ($r.refs.nodes // []) as $refs
  | def labels: [.labels.nodes[].name];
    def pr_state: (.commits.nodes[0].commit.statusCheckRollup.state // "NONE");
    # ISO 8601 date to epoch seconds, with a Z or +hh:mm/-hh:mm offset; null if unparseable.
    def epoch: (try (
        capture("^(?<t>[0-9-]{10}T[0-9:]{8})(\\.[0-9]+)?(?<z>Z|(?<s>[+-])(?<h>[0-9]{2}):(?<m>[0-9]{2}))$")
        | ((.t + "Z") | fromdateiso8601)
          - (if .z == "Z" then 0 else ((if .s == "-" then -1 else 1 end) * ((.h | tonumber) * 3600 + (.m | tonumber) * 60)) end)
      ) catch null);
    # Work started on issue $n with no PR yet: local worktrees, branches on GitHub, last assignment.
    def work_for($n; $assigned):
      ("^issue-" + ($n | tostring) + "(-|$)") as $re
      | {
          worktrees: [$wts[] | select(((.branch // "") | test($re)) or (.path | test("[/\\\\]issue-" + ($n | tostring) + "$"))) | .path],
          local_branches: [$locals[] | select(test($re))],
          branches: [$refs[] | select(.name | test($re)) | {name, committed: .target.committedDate}],
          assigned: $assigned
        }
      | .last_activity = ([.branches[].committed, .assigned] | map(select(. != null) | epoch) | map(select(. != null)) | max)
      | .idle_days = (if .last_activity then ((now - .last_activity) / 86400 | floor) else null end);
    def swarm_for($n):
      first($runs[] | .id as $id | .chains[] | map(select(. != null)) | (map(.issue) | index($n)) as $p | select($p != null)
        | {run: $id, status: .[$p].status, reason: .[$p].reason, chain: map(.issue), earlier: (map(.issue)[:$p])}) // null;
    def prs_for($n; $linked):
      [ $prs[] | select(
          (.number as $p | $linked | index($p)) != null
          or (.headRefName | test("^issue-" + ($n | tostring) + "(-|$)")))
        | {number, title, url, base: .baseRefName, draft: .isDraft, checks: pr_state, review: .reviewDecision} ];
    ($r.issues.nodes | map(
      . as $i
      | ($i.body // "") as $body
      | {
          number, title, url,
          labels: ($i | labels),
          assignees: [.assignees.nodes[].login],
          parent: (.parent.number),
          blockers: [.blockedBy.nodes[] | select(.state == "OPEN") | .number],
          subs: {total: (.subIssues.nodes | length), open: ([.subIssues.nodes[] | select(.state == "OPEN")] | length)},
          not_before: (($body | capture("(?im)^[ \\t]*not before:[ \\t]*(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})") | .d) // null),
          files: (($body | capture("(?im)^[ \\t]*files:[ \\t]*(?<f>[^\\r\\n]+)") | .f) // null),
          next_steps: [$body | capture("(?im)^[ \\t]*(?<k>waiting on|decision|question):[ \\t]*(?<v>[^\\r\\n]+)"; "g") | ({"waiting on": "Waiting on", "decision": "Decision", "question": "Question"}[.k | ascii_downcase]) + ": " + .v],
          prs: prs_for($i.number; [.closedByPullRequestsReferences.nodes[].number]),
          work: work_for($i.number; (if (.assignees.nodes | length) > 0 then (.timelineItems.nodes[0].createdAt // null) else null end)),
          sessions: [$sessions[] | select(.issue == $i.number)],
          swarm: swarm_for($i.number)
        }
      | .started = ((.work.worktrees | length) > 0 or (.work.branches | length) > 0 or (.work.local_branches | length) > 0)
      | .others = ((.assignees | length) > 0 and (.assignees | index($me)) == null)
      | .resume_run = (if .swarm != null and (.swarm.chain | length) > 1
                          and (.swarm.status | IN("shipped", "done") | not) then .swarm.run else null end)
      | .flight = (
          if (.prs | length) > 0 then "pr"
          elif any(.sessions[]; .state == "active") then "active"
          elif (.sessions | length) > 0 then "needs_you"
          elif .swarm != null and .swarm.status == "planned"
               and (.swarm.earlier as $e | any($sessions[]; .issue as $s | ($e | index($s)) != null)) then "queued"
          elif .started and ($known | not) then "unknown"
          else null end)
      | .real_blockers = (if .started and .resume_run != null then .blockers - .swarm.earlier else .blockers end)
      | .gate_reached = (.not_before != null and .not_before <= $today)
      | .bucket = (
          if .subs.total > 0 then "epic"
          elif .flight != null then "in_flight"
          elif (.real_blockers | length) > 0 then "blocked"
          elif ((.labels | index("waiting")) != null or (.labels | index("blocked")) != null
                or (.not_before != null and .not_before > $today)) then "waiting"
          elif ((.labels | index("needs-triage")) != null or (.labels | index("needs-info")) != null) then "triage"
          elif (.labels | index("ready-for-human")) != null or (.labels | index("needs-decision")) != null then "human"
          elif (.labels | index("needs-research")) != null then "research"
          elif .others or ((.assignees | length) > 0 and ($known | not)) then "in_flight"
          elif .started then "half_done"
          else "ready" end)
      | (if .bucket == "in_flight" and .flight == null then .flight = (if .others then "others" else "unknown" end) else . end)
      | .maybe_elsewhere = (.bucket == "half_done" and (.work.worktrees | length) == 0 and (.work.local_branches | length) == 0
                  and any(.work.branches[].committed | select(. != null) | epoch | select(. != null); (now - .) < 172800))
      # Started but no PR, no local worktree, and nothing new for over 2 days: probably abandoned.
      | .stale = (.bucket == "in_flight" and (.flight | IN("others", "unknown")) and (.work.worktrees | length) == 0
                  and .work.idle_days != null and .work.idle_days > 2)
      | .labeled = ((.labels | index("ready-for-agent")) != null)
    )) as $issues
  | {
      repo: $slug,
      default_branch: $r.defaultBranchRef.name,
      today: $today,
      open_issues: $r.issues.totalCount,
      truncated: ($r.issues.totalCount > ($r.issues.nodes | length)),
      sessions_known: $known,
      refs_truncated: (($refs | length) >= 100),
      ready: [$issues[] | select(.bucket == "ready")],
      half_done: [$issues[] | select(.bucket == "half_done")],
      in_flight: [$issues[] | select(.bucket == "in_flight")],
      blocked: [$issues[] | select(.bucket == "blocked")],
      waiting: [$issues[] | select(.bucket == "waiting")],
      human: [$issues[] | select(.bucket == "human")],
      research: [$issues[] | select(.bucket == "research")],
      triage: [$issues[] | select(.bucket == "triage")],
      epics: [$issues[] | select(.bucket == "epic")],
      prs: [$prs[] | {number, title, url, base: .baseRefName, head: .headRefName, draft: .isDraft, checks: pr_state, review: .reviewDecision}]
    }') || fail "could not process the GitHub response"

if [ "$format" = json ]; then
  printf '%s\n' "$report"
  exit 0
fi

jq -r '
  def who: if (.assignees | length) > 0 then "  (" + (.assignees | join(", ")) + ")" else "" end;
  def step: [.next_steps[] | "\n      " + .] | join("");
  def extra: [ (if .files then "files: " + .files else empty end) ] | if length > 0 then "  [" + join("; ") + "]" else "" end;
  def where: [
      (.work.worktrees[] | "worktree " + .),
      (.work.branches[] | "branch " + .name + (if .committed then " (last commit " + .committed[0:10] + ")" else "" end)),
      ((.work.branches | map(.name)) as $remote | .work.local_branches[] | select(. as $b | ($remote | index($b)) == null) | "local branch " + .)
    ];
  def section($title; $items; line):
    "\n== \($title) (\($items | length))",
    (if ($items | length) == 0 then "  none" else ($items[] | "  " + line) end);

  "\(.repo)  default branch: \(.default_branch)  today: \(.today)",
  (if .truncated then "WARNING: \(.open_issues) open issues, only the oldest 100 were read" else empty end),
  (if .refs_truncated then "WARNING: only 100 branches matching \"issue-\" were read; an issue whose branch was missed shows as Ready" else empty end),
  (if .sessions_known then empty else "WARNING: Claude sessions were not read, so half-done work shows as In flight" end),

  section("Ready now"; .ready;
    "#\(.number) \(.title)" + (if .labeled then "" else "  [not labeled ready-for-agent]" end)
    + (if .gate_reached then "  [Not before \(.not_before) has passed]" else "" end) + who + extra),

  section("Half-done (resume)"; .half_done;
    "#\(.number) \(.title)" + (if .labeled then "" else "  [not labeled ready-for-agent]" end) + who + extra
    + (if .maybe_elsewhere then "  [recent commit, may be running on another machine]" else "" end)
    + (if .resume_run then "  [swarm \(.resume_run), chain " + ([.swarm.chain[] | "#\(.)"] | join(" -> ")) + "]" else "" end)
    + "\n      " + (where | join(", "))),

  section("In flight"; .in_flight;
    "#\(.number) \(.title)" + who + "\n" +
    (if (.prs | length) > 0 then
      [.prs[] | "      PR #\(.number) -> \(.base)  checks: \(.checks | ascii_downcase)  review: \(.review // "none" | ascii_downcase)" + (if .draft then "  draft" else "" end)] | join("\n")
    else
      "      " + ({active: "session running", needs_you: "session waiting for you", queued: "queued in a swarm",
                  others: "assigned to someone else", unknown: "no PR yet"}[.flight])
      + ([.sessions[] | select(.id) | if .state == "needs_you" then " (claude attach \(.id))" else " (\(.id))" end] | join(""))
      + ": " + ([
          where[],
          (if .work.assigned then "assigned " + .work.assigned[0:10] else empty end)
        ] | if length > 0 then join(", ") else "no branch yet" end)
      + (if .stale then "  [idle \(.work.idle_days) days, may be abandoned]" else "" end)
    end)),

  section("Blocked"; .blocked;
    "#\(.number) \(.title)  blocked by " + ([.blockers[] | "#\(.)"] | join(", "))),

  section("Waiting"; .waiting;
    "#\(.number) \(.title)  " + (if .not_before then "not before \(.not_before)" else "no date given" end)
    + (if (.labels | index("blocked")) then "  [labeled blocked]" else "" end) + step),

  section("Research (agent, no PR)"; .research; "#\(.number) \(.title)" + who + extra + step),

  section("For a human"; .human;
    "#\(.number) \(.title)" + (if (.labels | index("needs-decision")) then "  [needs-decision]" else "" end) + who + step),

  section("Needs triage"; .triage;
    "#\(.number) \(.title)  [" + ([.labels[] | select(. == "needs-triage" or . == "needs-info")] | join(", ")) + "]" + step),

  section("Epics"; .epics;
    "#\(.number) \(.title)  \(.subs.total - .subs.open)/\(.subs.total) sub-issues done"
    + (if .subs.open == 0 then "  <- all done, close it" else "" end)),

  section("Open PRs"; .prs;
    "#\(.number) \(.title)  \(.head) -> \(.base)"
    + (if .base != $default then "  [not the default branch]" else "" end)
    + "  checks: \(.checks | ascii_downcase)  review: \(.review // "none" | ascii_downcase)"
    + (if .draft then "  draft" else "" end))
' --arg default "$(jq -r .default_branch <<<"$report")" <<<"$report"
