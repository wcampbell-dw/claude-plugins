#!/usr/bin/env bash
# Open-PR report for the /subagent-kit:merge-doctor skill. Reads GitHub, fetches each open PR's
# head into refs/merge-doctor/<n>, and test-merges with git merge-tree, which writes no working
# tree, index or branch. It never pushes, rebases or merges.
#   doctor.sh   print the report
# Run it anywhere inside the repository.
set -u

fail() { echo "doctor.sh: $*" >&2; exit 1; }

[ $# -eq 0 ] || { echo "usage: ${0##*/}" >&2; exit 2; }
command -v gh >/dev/null 2>&1 || fail "gh is not installed"
command -v jq >/dev/null 2>&1 || fail "jq is not installed"
git rev-parse --git-dir >/dev/null 2>&1 || fail "not inside a git repository"
cd "$(git rev-parse --show-toplevel)" || fail "cannot find the repository root"
[ -z "${GH_REPO:-}" ] || fail "GH_REPO is set: run this inside the repository it names instead"

slug=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null) || fail "no GitHub repository here (is there an origin remote, and is gh signed in?)"
owner=${slug%%/*}
name=${slug#*/}

QUERY='
query($o: String!, $n: String!) {
  repository(owner: $o, name: $n) {
    defaultBranchRef { name }
    rebaseMergeAllowed squashMergeAllowed mergeCommitAllowed deleteBranchOnMerge viewerDefaultMergeMethod
    pullRequests(states: OPEN, first: 100, orderBy: {field: CREATED_AT, direction: ASC}) {
      totalCount
      nodes {
        number title isDraft baseRefName headRefName headRefOid isCrossRepository maintainerCanModify
        mergeable mergeStateStatus reviewDecision createdAt additions deletions
        author { login }
        commitCount: commits { totalCount }
        last: commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
        closingIssuesReferences(first: 10) { nodes { number } }
      }
    }
  }
}'

data=$(gh api graphql -f query="$QUERY" -f o="$owner" -f n="$name") || fail "GitHub query failed"
repo=$(jq '.data.repository' <<<"$data")
default=$(jq -r '.defaultBranchRef.name' <<<"$repo")
total=$(jq '.pullRequests.totalCount' <<<"$repo")

# The method this skill uses: rebase, which I prefer, else squash, else a merge commit.
method=$(jq -r 'if .rebaseMergeAllowed then "rebase" elif .squashMergeAllowed then "squash" else "merge" end' <<<"$repo")
jq -r --arg m "$method" --arg slug "$slug" '"repo \($slug)  default=\(.defaultBranchRef.name)  allowed: rebase=\(.rebaseMergeAllowed) squash=\(.squashMergeAllowed) merge=\(.mergeCommitAllowed)  use=\($m)  github_viewer_default=\(.viewerDefaultMergeMethod)  delete_branch_on_merge=\(.deleteBranchOnMerge)"' <<<"$repo"

[ "$total" -gt 0 ] || { echo "no open pull requests"; exit 0; }
[ "$total" -le 100 ] || echo "warning: $total open PRs; this report covers the oldest 100"

# One line per PR: number, base, head, cross-repo.
prs=$(jq -r '.pullRequests.nodes[] | [.number, .baseRefName, .headRefName, .isCrossRepository] | @tsv' <<<"$repo")

# Fetch every base branch and every PR head in one go. Old merge-doctor refs go first, so a closed
# PR's ref doesn't linger.
git for-each-ref --format='delete %(refname)' refs/merge-doctor/ | git update-ref --stdin
specs=()
while IFS=$'\t' read -r n base head cross; do
  specs+=("+refs/pull/$n/head:refs/merge-doctor/$n")
done <<<"$prs"
for b in $(cut -f2 <<<"$prs" | sort -u) "$default"; do
  specs+=("+refs/heads/$b:refs/merge-doctor/base/$b")
done
# A base whose branch is gone (merged and deleted) fails the whole fetch, so fall back to one
# refspec at a time.
if ! git fetch -q --no-tags origin "${specs[@]}" 2>/dev/null; then
  for s in "${specs[@]}"; do git fetch -q --no-tags origin "$s" 2>/dev/null; done
fi

base_ref() { git rev-parse -q --verify "refs/merge-doctor/base/$1^{commit}" 2>/dev/null; }
pr_ref() { git rev-parse -q --verify "refs/merge-doctor/$1^{commit}" 2>/dev/null; }

# Files each PR changes, against its merge base with its base branch.
declare -A files
# PRs that conflict with their own base: a test merge against them fails for that reason alone.
declare -A dirty

# Conflicting paths of a test merge of $1 and $2 (commits); empty and exit 0 when clean.
conflicts() {
  local out rc
  out=$(git merge-tree --write-tree --name-only --no-messages "$1" "$2" 2>/dev/null); rc=$?
  [ $rc -le 1 ] || { echo "?"; return 2; }
  tail -n +2 <<<"$out" | sed '/^$/d' | sort -u | paste -sd' '
  return $rc
}

worktrees=$(git worktree list --porcelain 2>/dev/null | sed -n 's#^branch refs/heads/##p')
wt_path() { git worktree list --porcelain 2>/dev/null | awk -v b="branch refs/heads/$1" '/^worktree /{p=substr($0,10)} $0==b{print p}'; }

echo
while IFS=$'\t' read -r n base head cross; do
  jq -r --argjson n "$n" '.pullRequests.nodes[] | select(.number == $n) |
    "#\(.number) \(.title)  [\(.headRefName) -> \(.baseRefName)]  by \(.author.login // "?")\(if .isCrossRepository then " (fork" + (if .maintainerCanModify then ", maintainer can push" else ", no push access" end) + ")" else "" end)",
    "  github: \(.mergeStateStatus) \(.mergeable | ascii_downcase)  checks=\(.last.nodes[0].commit.statusCheckRollup.state // "NONE")  review=\(.reviewDecision // "NONE")\(if .isDraft then "  DRAFT" else "" end)",
    "  size: \(.commitCount.totalCount) commit(s) +\(.additions)/-\(.deletions)  opened \(.createdAt[0:10])\(if (.closingIssuesReferences.nodes | length) > 0 then "  closes " + ([.closingIssuesReferences.nodes[].number | "#" + tostring] | join(" ")) else "" end)"' <<<"$repo"

  # GitHub works out rebaseable only on the REST endpoint.
  rebaseable=$(gh api "repos/$slug/pulls/$n" -q '.rebaseable // "unknown"' </dev/null 2>/dev/null || echo unknown)

  # Stack: the PR below is the open PR whose head is this base; above, those whose base is this head.
  below=$(jq -r --arg b "$base" '[.pullRequests.nodes[] | select(.headRefName == $b) | "#\(.number)"] | join(" ")' <<<"$repo")
  above=$(jq -r --arg h "$head" '[.pullRequests.nodes[] | select(.baseRefName == $h) | "#\(.number)"] | join(" ")' <<<"$repo")
  stack=""
  [ -n "$below" ] && stack+="  on top of $below"
  [ -n "$above" ] && stack+="  under $above"

  # A base that is not the default branch and not an open PR's head was merged or abandoned.
  if [ "$base" != "$default" ] && [ -z "$below" ]; then
    merged=$(gh pr list --state merged --head "$base" --limit 1 --json number,headRefOid -q '.[0] | "#\(.number) old_head=\(.headRefOid)"' </dev/null 2>/dev/null)
    exists=yes; base_ref "$base" >/dev/null || exists=no
    stack+="  orphaned base: $base (branch exists=$exists${merged:+, merged as $merged})"
  fi
  [ -n "$stack" ] && echo "  stack:${stack}"

  h=$(pr_ref "$n"); b=$(base_ref "$base")
  if [ -z "$h" ] || [ -z "$b" ]; then
    echo "  local: could not fetch ${h:+base $base}${h:-the PR head}, so no test merge"
  else
    mb=$(git merge-base "$b" "$h")
    files[$n]=$(git diff --name-only "$mb" "$h" | sort -u)
    behind=$(git rev-list --count "$h..$b")
    ahead=$(git rev-list --count "$b..$h")
    c=$(conflicts "$b" "$h"); rc=$?
    case $rc in
      0) cs="clean" ;;
      1) cs="CONFLICTS: $c"; dirty[$n]=1 ;;
      *) cs="test merge failed" ;;
    esac
    echo "  local: $behind behind / $ahead ahead of $base  rebaseable=$rebaseable  merge with base: $cs"
    # Rebase & merge puts every commit on the base as it is, so show them when there is more than one.
    if [ "$ahead" -gt 1 ]; then
      merges=$(git rev-list --merges --count "$b..$h")
      if [ "$merges" -gt 0 ]; then echo "  commits ($merges merge commit(s)):"; else echo "  commits:"; fi
      git log --reverse --format='    %h %s' "$b..$h" | head -n 15
      [ "$ahead" -le 15 ] || echo "    ... $((ahead - 15)) more"
    fi
  fi

  if grep -Fxq -- "$head" <<<"$worktrees" && [ "$cross" = false ]; then
    echo "  checked out here: $(wt_path "$head")  (a session may be working on it)"
  fi
  echo
done <<<"$prs"

# Pairs of PRs that change the same files and aren't in one stack (neither head contains the
# other): merging one changes what the other merges onto. PRs on different bases count too, as a
# PR on the default branch and one higher up a stack land on the same branch in the end.
echo "overlaps between PRs:"
found=0
mapfile -t rows <<<"$prs"
for ((i = 0; i < ${#rows[@]}; i++)); do
  IFS=$'\t' read -r n1 b1 h1 _ <<<"${rows[i]}"
  for ((j = i + 1; j < ${#rows[@]}; j++)); do
    IFS=$'\t' read -r n2 b2 h2 _ <<<"${rows[j]}"
    [ -n "${files[$n1]:-}" ] && [ -n "${files[$n2]:-}" ] || continue
    if [ "$b1" != "$b2" ]; then
      git merge-base --is-ancestor "refs/merge-doctor/$n1" "refs/merge-doctor/$n2" 2>/dev/null && continue
      git merge-base --is-ancestor "refs/merge-doctor/$n2" "refs/merge-doctor/$n1" 2>/dev/null && continue
    fi
    shared=$(comm -12 <(printf '%s\n' "${files[$n1]}") <(printf '%s\n' "${files[$n2]}") | paste -sd' ')
    [ -n "$shared" ] || continue
    found=1
    if [ -n "${dirty[$n1]:-}${dirty[$n2]:-}" ]; then
      stale=$( { [ -n "${dirty[$n1]:-}" ] && echo "#$n1"; [ -n "${dirty[$n2]:-}" ] && echo "#$n2"; } | paste -sd' ')
      echo "  #$n1 x #$n2  shared: $shared  ->  unknown until $stale is rebased onto its base"
      continue
    fi
    c=$(conflicts "refs/merge-doctor/$n1" "refs/merge-doctor/$n2"); rc=$?
    case $rc in
      0) cs="merge clean" ;;
      1) cs="CONFLICT in: $c" ;;
      *) cs="test merge failed" ;;
    esac
    echo "  #$n1 x #$n2  shared: $shared  ->  $cs"
  done
done
[ $found -eq 1 ] || echo "  none"
