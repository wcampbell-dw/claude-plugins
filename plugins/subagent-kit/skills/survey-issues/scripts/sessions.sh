#!/usr/bin/env bash
# Claude Code sessions on this machine that are working on an issue of this repository, as JSON:
#   [{"issue": 12, "state": "active" | "needs_you", "id": "<id>" | null, "name": "...", "kind": "..."}]
#   active     a turn is running, or it waits on its own background task, or I have it open
#   needs_you  a background session waiting for me (claude attach <id>)
# Finished, stopped and dead sessions are left out. Exits 1 when the sessions can't be read, which
# must not be taken for "none". A session belongs to issue n when it runs in this repository and is
# named issue-<n>, or runs in a worktree folder named issue-<n>.
# Env: SESSIONS_CLAUDE (the claude command, for tests).
set -u

fail() { echo "sessions.sh: $*" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || fail "jq is not installed"
common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || fail "not inside a git repository"
roots=$({ dirname "$common"; git worktree list --porcelain | sed -n 's/^worktree //p'; } | tr -d '\r' | jq -Rn '[inputs | ascii_downcase]')

claude=${SESSIONS_CLAUDE:-claude}
all=$("$claude" agents --json 2>/dev/null) || fail "claude agents --json failed"
jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || fail "claude agents --json did not print a list"

# roots goes on stdin, not as --argjson: it grows with the worktrees, and Windows caps a command line.
printf '%s\n' "$roots" "$all" | jq -n '
  [inputs] as [$roots, $all]
  | $all
  | [ .[]
    | ((.cwd // "") | gsub("\\\\"; "/") | ascii_downcase) as $cwd
    | select(any($roots[]; . as $r | $cwd == $r or ($cwd | startswith($r + "/"))))
    | (if .kind == "interactive" then "active"
       elif .state == "blocked" or .status == "waiting" then "needs_you"
       elif .pid != null and (.state == "working" or .status == "busy") then "active"
       else null end) as $state
    | select($state != null)
    | . as $s
    | ([ ((.name // "") | capture("^issue-(?<n>[0-9]+)(-|$)") | .n),
         ($cwd | capture("/issue-(?<n>[0-9]+)(/|$)") | .n) ] | map(tonumber) | unique)[]
    | {issue: ., state: $state, id: ($s.id // null), name: $s.name, kind: $s.kind}
  ]' || fail "could not read the session list"
