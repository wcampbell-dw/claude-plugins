#!/usr/bin/env bash
# Finds what `/subagent-kit:issue <n> --stack <target>` builds on. Read-only. Run it anywhere in
# the repository, after `git fetch origin`.
#   stack.sh resolve <target> <n>                       print one JSON object, described below
#   stack.sh wait <target> <n> [--timeout <seconds>]    poll until "result" is no longer "branch", then
#                                                       print it; after the timeout (default 14400), exit 4
#
# <target> is a PR or issue number; <n> is the issue being built, whose own PR is left out of the stack.
# "result" is the first that applies:
#   pr            an open PR: "base" is the head of the top PR of its stack, "stack" the PRs, bottom first
#   ambiguous     several open PRs or several branches belong to the target: see "candidates"
#   forked        two or more open PRs share a base above the target: see "candidates"
#   cross-repo    a PR to build on comes from a fork, so its branch is not on origin
#   merged        its PR is merged and its code is no longer in an open PR: build on the default branch
#   closed        the PR or issue is closed without a merged PR
#   branch        an issue with a branch and no PR yet: "base" is that branch
#   none          an issue with neither, or no such number
# "base" is a ref to build on and "commit" what it points at (null when it isn't fetched).
# Env: STACK_POLL (seconds between polls in wait, default 30).
set -u

usage() {
  echo "usage: ${0##*/} resolve <target> <n> | wait <target> <n> [--timeout <seconds>]" >&2
  exit 2
}

fail() { echo "stack.sh: $*" >&2; exit 1; }

QUERY='
query($o: String!, $n: String!, $num: Int!) {
  repository(owner: $o, name: $n) {
    defaultBranchRef { name }
    issueOrPullRequest(number: $num) {
      __typename
      ... on PullRequest { number state }
      ... on Issue {
        number state
        closedByPullRequestsReferences(first: 20, includeClosedPrs: true) { nodes { number } }
      }
    }
  }
}'

# Prints the result for target $1 and issue $2, or returns 1 when GitHub could not be read.
resolve() {
  local target=$1 self=$2 data open merged branches out base commit
  # A missing number makes gh exit non-zero but still print data, so judge by the output.
  data=$(gh api graphql -f query="$QUERY" -f o="$owner" -f n="$name" -F num="$target" 2>/dev/null)
  jq -e '.data.repository' >/dev/null 2>&1 <<<"$data" || return 1
  open=$(gh pr list --state open --limit 200 --json number,headRefName,baseRefName,isCrossRepository 2>/dev/null) || return 1
  merged=$(gh pr list --state merged --limit 200 --json number,headRefName,baseRefName,headRefOid 2>/dev/null) || return 1
  branches=$(git for-each-ref --format='%(refname) %(objectname)' \
    "refs/heads/issue-$target-*" "refs/heads/issue-$target" \
    "refs/remotes/origin/issue-$target-*" "refs/remotes/origin/issue-$target" \
    | jq -Rn '[inputs | rtrimstr("\r") | split(" ") | {ref: .[0], commit: .[1]}
        | .name = (.ref | sub("^refs/(heads|remotes/origin)/"; ""))
        | .local = (.ref | startswith("refs/heads/"))]') || return 1

  # The lists go on stdin, not as --argjson: they can outgrow a command line.
  out=$(printf '%s\n' "$data" "$open" "$merged" "$branches" | jq -sc --argjson target "$target" --argjson self "$self" '
    .[0].data.repository as $repo | $repo.issueOrPullRequest as $t
    | $repo.defaultBranchRef.name as $default
    | def of_issue($k): .headRefName | test("^issue-\($k)(-|$)");
    ([.[1][] | select(of_issue($self) | not)]) as $open
    | .[2] as $merged | .[3] as $branches
    | def brief: {number, head: .headRefName, base: .baseRefName};
      # The PRs that belong to the target: by number, by branch name, else by GitHub'"'"'s closing link.
      def own($list):
        if $t.__typename == "PullRequest" then [$list[] | select(.number == $target)]
        else ([$list[] | select(of_issue($target))]) as $named
          | if ($named | length) > 0 then $named
            else [$t.closedByPullRequestsReferences.nodes[].number] as $refs
              | [$list[] | select(.number as $x | $refs | index($x))] end
        end;
      # Up from a PR to the top of its stack.
      def up($pr; $seen):
        [$open[] | select(.baseRefName == $pr.headRefName and (.number as $x | $seen | index($x) | not))] as $above
        | if ($above | length) == 0 then {path: [$pr]}
          elif ($above | length) > 1 then {forked: $above, at: $pr}
          else up($above[0]; $seen + [$above[0].number]) | if .path then .path = [$pr] + .path else . end end;
      def down($pr; $seen):
        ([$open[] | select($pr.baseRefName != $default and .headRefName == $pr.baseRefName
            and (.number as $x | $seen | index($x) | not))][0]) as $below
        | if $below then down($below; $seen + [$below.number]) + [$below] else [] end;
      def stacked($pr):
        up($pr; [$pr.number]) as $up
        | if $up.forked then {result: "forked", at: ($up.at | brief), candidates: [$up.forked[] | brief]}
          else (down($pr; [$pr.number]) + $up.path) as $path
            | $path[-1] as $top
            | if ([$path[] | select(.isCrossRepository)] | length) > 0
              then {result: "cross-repo", candidates: [$path[] | select(.isCrossRepository) | brief]}
              else {result: "pr", pr: ($pr | brief), base: "origin/\($top.headRefName)", stack: [$path[].number]} end
          end;
      # A PR merged into another PR'"'"'s branch still sits in that open PR.
      def landed($pr; $seen):
        ([$open[] | select($pr.baseRefName != $default and .headRefName == $pr.baseRefName)][0]) as $host
        | ([$merged[] | select($pr.baseRefName != $default and .headRefName == $pr.baseRefName
              and (.number as $x | $seen | index($x) | not))][0]) as $next
        | if $host then stacked($host) + {merged_pr: $pr.number}
          elif $next then landed($next; $seen + [$next.number])
          else {result: "merged", merged_pr: $pr.number, into: $pr.baseRefName, base: "origin/\($default)", stack: []} end;
      if $t == null then {result: "none"}
      else own($open) as $prs | own($merged) as $done
        # A branch still at the head of a merged PR is a leftover, not new work.
        | [$branches[] | select(.commit as $c | [$done[].headRefOid] | index($c) | not)] as $live
        | ([$live[].name] | unique) as $names
        | if ($prs | length) > 1 then {result: "ambiguous", candidates: [$prs[] | brief]}
          elif ($prs | length) == 1 then stacked($prs[0])
          elif ($done | length) > 0 and ($t.state != "OPEN" or ($names | length) == 0)
            then ($done | max_by(.number)) as $d | landed($d; [$d.number])
          elif $t.state != "OPEN" then {result: "closed"}
          elif ($names | length) > 1 then {result: "ambiguous", candidates: $names}
          elif ($names | length) == 1 then {result: "branch", branch: $names[0], refs: [$live[].ref]}
          else {result: "none"} end
      end
    | {target: $target, kind: (if $t == null then null elif $t.__typename == "Issue" then "issue" else "pr" end),
       default_branch: $default} + .' | tr -d '\r')
  [ -n "$out" ] || return 1

  # A branch can be local, on origin or both: take the local one unless origin's is ahead of it.
  base=$(jq -r 'if .result == "branch"
      then (.branch as $b | if (.refs | index("refs/heads/" + $b)) then $b else "origin/" + $b end)
      else .base // "" end' <<<"$out" | tr -d '\r')
  if jq -e '.result == "branch" and (.refs | length) == 2' >/dev/null <<<"$out" \
     && git merge-base --is-ancestor "refs/heads/$base" "refs/remotes/origin/$base"; then
    base=origin/$base
  fi
  commit=
  [ -z "$base" ] || commit=$(git rev-parse --verify -q "$base^{commit}")
  jq -c --arg base "$base" --arg commit "$commit" '
    del(.refs) | if $base == "" then . else .base = $base | .commit = (if $commit == "" then null else $commit end) end' <<<"$out"
}

[ $# -ge 3 ] || usage
cmd=$1 target=${2#\#} self=${3#\#}
shift 3
for v in "$target" "$self"; do
  case $v in ''|0*|*[!0-9]*) fail "not a PR or issue number: $v" ;; esac
done
[ "$target" != "$self" ] || fail "#$self can't stack on itself"
timeout=14400
case $cmd in
  resolve) [ $# -eq 0 ] || usage ;;
  wait)
    if [ $# -gt 0 ]; then
      [ $# -eq 2 ] && [ "$1" = --timeout ] || usage
      case $2 in ''|*[!0-9]*) fail "timeout must be a number of seconds: $2" ;; esac
      timeout=$2
    fi ;;
  *) usage ;;
esac

for tool in git gh jq; do command -v $tool >/dev/null 2>&1 || fail "$tool is not installed"; done
slug=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null | tr -d '\r')
[ -n "$slug" ] || fail "no GitHub repository here (is there an origin remote, and is gh signed in?)"
owner=${slug%%/*}
name=${slug#*/}

if [ "$cmd" = resolve ]; then
  resolve "$target" "$self" || fail "GitHub query failed"
  exit 0
fi

SECONDS=0
while :; do
  # A failed query (network, rate limit) just means retry on the next poll.
  if out=$(resolve "$target" "$self") && ! jq -e '.result == "branch"' >/dev/null <<<"$out"; then
    printf '%s\n' "$out"
    exit 0
  fi
  if [ $SECONDS -ge "$timeout" ]; then
    echo "timeout after ${timeout}s, #$target still has no PR"
    exit 4
  fi
  sleep "${STACK_POLL:-30}"
done
