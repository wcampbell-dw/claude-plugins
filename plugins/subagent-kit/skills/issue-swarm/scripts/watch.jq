# One poll of `swarm.sh watch`. Reads four JSON documents on stdin:
#   run       what `swarm.sh show <run>` prints
#   sessions  what sessions.sh prints, or null when it failed
#   prs       [{"issue": 12, "pr": <gh pr view JSON> | null}], null when gh could not read that PR
#   old       this program's own `state` from the last poll, or {}
# Prints {state, news: [lines], settled, summary: [lines]}. `news` holds problems not reported yet;
# `settled` means nothing in the run will move again without me.

# A session can be missing for a moment, and a new PR has no checks at first, so these only count
# after this many polls in a row. The same for failed reads.
def grace: 3;
def read_grace: 5;

[inputs] as [$run, $sessions, $prs, $old]
| ($old.counts // {}) as $counts
| ($old.reported // []) as $reported

| def busy($text): {kind: "busy", text: $text};
  def unknown($text): {kind: "unknown", text: $text};
  def problem($code; $text): {kind: "problem", code: $code, text: $text};
  def needs_you($text): {kind: "needs_you", code: "needs-you", text: $text};
  # Believe `then_` only once it has held for `grace` polls.
  def after_grace($n; $code; then_; $meanwhile):
    (($counts["\($n):\($code)"] // 0) + 1) as $c
    | (if $c >= grace then then_ else unknown($meanwhile) end) + {count: {key: "\($n):\($code)", value: $c}};

  def failed_checks:
    [.statusCheckRollup[]? | select((.conclusion // .state // "")
      | IN("FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE", "STALE"))
      | .name // .context] | unique;
  def pending_checks:
    any(.statusCheckRollup[]?; if has("state") then (.state | IN("PENDING", "EXPECTED")) else .status != "COMPLETED" end);

  def pr_result($i):
    ([$prs[] | select(.issue == $i.issue) | .pr][0]) as $pr
    | "PR #\($i.pr)" as $name
    | if $pr == null then unknown("\($name), could not read it")
      else $pr | failed_checks as $failed
      | if .state == "MERGED" then {kind: "ok", text: "\($name) merged  \(.url)"}
        elif .state == "CLOSED" then problem("pr-closed"; "\($name) was closed without merging  \(.url)")
        elif ($failed | length) > 0 then problem("ci-failed"; "\($name) failed checks: \($failed | join(", "))  \(.url)")
        elif .mergeable == "CONFLICTING" then problem("conflict"; "\($name) conflicts with its base  \(.url)")
        elif pending_checks then busy("\($name), checks running  \(.url)")
        elif (.statusCheckRollup | length) == 0 then
          .url as $url | after_grace($i.issue; "no-checks"; {kind: "ok", text: "\($name) open, it has no checks  \($url)"};
            "\($name), no checks yet  \($url)")
        else {kind: "ok", text: "\($name) open, checks passed  \(.url)"} end
      end;

  def session_result($i):
    (if $i.session then "session \($i.session)" else "its session" end) as $name
    | if $i.status == "asking" then needs_you("\($name) is asking you: \($i.reason // "no reason recorded")")
      elif $sessions == null then unknown("\($i.status), could not read the sessions")
      else [$sessions[] | select(.issue == $i.issue)] as $mine
      | if any($mine[]; .state == "needs_you") then
          needs_you("session \([$mine[] | select(.state == "needs_you") | .id // .name][0]) is waiting for you")
        elif ($mine | length) > 0 then busy($i.status)
        else after_grace($i.issue; "dead"; problem("dead"; "\($name) ended before the issue shipped (status \($i.status))"); $i.status) end
      end;

  # $below is the result for the issue under this one in the chain, or null.
  def result($i; $below):
    if $i.status == "shipped" or ($i.status == "done" and ($i.pr | type) == "number") then
      (if ($i.pr | type) == "number" then pr_result($i) else problem("no-pr"; "shipped, but no PR number is recorded") end)
      + {finished: true}
    elif $i.status == "done" then {kind: "ok", text: "done, no PR", finished: true}
    elif $i.status == "stopped" then problem("stopped"; "stopped: \($i.reason // "no reason recorded")")
    elif $i.status == "launch-failed" then problem("launch-failed"; "did not launch: \($i.reason // "no reason recorded")")
    elif $i.status == "planned" then
      if $below == null or $below.finished then
        after_grace($i.issue; "not-started"; problem("not-started"; "was never started"); "planned")
      elif $below.kind == "problem" or $below.kind == "held" then {kind: "held", text: "not started, the chain stopped below it"}
      else busy("planned") end
    else session_result($i) end;

  [ $run.chains[]
    | reduce .[] as $i ([]; . + [result($i; .[-1]) + {issue: $i.issue}])
    | .[] ] as $all

| ((if $sessions == null then [{key: "sessions", text: "can't read the Claude sessions (claude agents --json fails)"}] else [] end)
   + (if any($prs[]; .pr == null) then [{key: "gh", text: "can't read the PRs (gh pr view fails)"}] else [] end)
   | map(. + {count: (($counts[.key] // 0) + 1)})) as $blind

| ([ $all[] | select(.code) | {key: "\(.issue):\(.code)", line: "problem #\(.issue) \(.text)"} ]
   + [ $blind[] | select(.count >= read_grace) | {key, line: "problem \(.text)"} ]) as $problems
# While an issue's state is unknown, remember what was reported about it, so it isn't reported twice.
| [ $all[] | select(.kind == "unknown") | "\(.issue):" ] as $unsure
| ($problems | map(.key)) as $now
| {
    state: {
      counts: ([$all[] | .count // empty] + [$blind[] | {key, value: .count}] | from_entries),
      reported: ($now + [$reported[] | . as $k | select(any($unsure[]; . as $p | $k | startswith($p)) or ($blind | any(.key == $k)))] | unique)
    },
    news: [$problems[] | select(.key | IN($reported[]) | not) | .line],
    settled: ($all | all(.kind | IN("ok", "problem", "held"))),
    summary: ([if $all | all(.kind == "ok") then "finished ok" else "finished with problems" end]
      + [$all[] | "#\(.issue) \(.text)"])
  }
