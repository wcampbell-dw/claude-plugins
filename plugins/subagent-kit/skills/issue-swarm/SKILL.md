---
name: issue-swarm
description: Work several GitHub issues at once, the ones I name or the ones /survey-issues would pick. Plans them into chains by blockers and overlapping files, runs independent chains in parallel as background /issue sessions, and within a chain starts each next issue in a fresh session and worktree as soon as the previous issue's implementer returns, shipping the chain as a stack of PRs. Then watches the run and notifies me when every PR is up with its checks finished, or when a session has a problem.
disable-model-invocation: true
argument-hint: "[--max <n>] [<issue>...] | status [<run-id>] | watch [<run-id>]"
---

Arguments: `$ARGUMENTS`

Plan the issues into chains and start them. Issues in different chains change different files, so they run at the same time, each in its own background session. Issues in one chain block each other or change the same files, so they run in order and ship as a stack of PRs. Each still gets a fresh `/subagent-kit:issue` session and its own worktree: the previous issue's session starts it as soon as its implementer returns, on a branch from that work, and it waits for the PR below it only before it ships.

This skill plans, writes `Files:` lines, assigns the issues, starts the first session of each chain and watches the run. It never builds anything itself: the sessions do that, as `SWARM.md` in the `/subagent-kit:issue` skill describes.

Typing this command is my explicit request to add `Files:` lines to issue bodies, assign the issues to me and start the sessions. Confirm the plan with me once (step 3), then start it without asking again.

Below, `swarm.sh` means `bash <this skill's base directory>/scripts/swarm.sh`. It keeps each run's state in the repository's git folder, where every session of the run can read it.

## Status

If the first argument is `status`, report a run and stop. Run `swarm.sh show <run-id>`, or with no id `swarm.sh list` and show the newest run. Print each chain on one line in order, such as `#12 shipped (PR #40) → #14 started → #17 planned`, with the reason for any stopped issue and, for a started or handed-off one, its session id with `claude attach <id>`.

If it is `watch`, go straight to step 6 for that run, or with no id for the newest one. This picks the watch up again when the session that started the run has ended.

## 1. Gather

1. Run `bash <this skill's base directory>/../survey-issues/scripts/survey.sh --json`. If it fails, say why and stop. Mention its `truncated` and `refs_truncated` warnings as `/subagent-kit:survey-issues` does.
   Its buckets tell what is being worked on now from what was only started. `half_done` has a worktree or branch but no PR and no live Claude session on this machine, so this run resumes it. `in_flight` is spoken for, and `flight` says why: `pr`, `active` (a session is running), `needs_you` (a session waits for me), `queued` (its turn in a live chain is coming), `others` (assigned to someone else) or `unknown`. Being assigned to me alone doesn't count. If `sessions_known` is false, say half-done work can't be told apart from running work, so none is resumed.
2. **Arguments.** `--max <n>` (or `-n <n>`) is the most chains to run at once, three by default. Any other argument is an issue number; `#12`, `12` and `12,14` all work.
3. **Candidates.**
   - With issue numbers: those issues. Drop any that is closed, unknown, in the report's `in_flight` bucket (for `needs_you`, give `claude attach <id>` from its `sessions`) or an epic (name its open sub-issues to run instead), and say why. Keep a blocked issue only when it and every open blocker are `ready-for-agent` issues in this run, since it can then sit above them in a chain; otherwise drop it and name the blocker.
   - With none: every Half-done, Ready now and Research issue, plus each Blocked `ready-for-agent` issue whose every open blocker is a `ready-for-agent` candidate, Ready or itself added by this rule (so a chain of blockers comes along whole). Read `<this skill's base directory>/../survey-issues/SKILL.md` section 3, item 1, for how to rank them.
   - Drop a Blocked issue that is already `started`, unless its chain is resumed (next point): `handoff` can't start an issue that has a branch.
   - **Chains to resume.** A candidate with a `resume_run` is an unfinished link of an earlier run's chain, its `swarm.chain`. Take that whole chain out of the planning in step 2, keep its order, and resume it in that run instead (step 4.7). It counts toward `--max`.
   - If nothing is left, say what `/subagent-kit:survey-issues` would say unblocks the most, and stop.

## 2. Plan the chains

1. **Which issues can share a chain.** Only `ready-for-agent` issues. Every other issue (research, triage, a decision, a runbook, or an issue missing its `ready-for-agent` label, which gets triaged rather than built) runs alone, as a chain of one.
2. **Files.** Each `ready-for-agent` issue needs the files it will change. Use its `Files:` line. For those without one, run one `scoper` per issue, all in a single message. Give each the issue's title and body, and ask only: "Which files and directories would the change for this issue modify? Answer with repo-relative paths on one line, comma-separated, directories ending in `/`." Spot-check the answers against the issue; when a scoper can't tell, read the issue and the code it names and decide yourself.
3. **Order between issues.** Two `ready-for-agent` issues must run in one chain when:
   - one blocks the other (a native "blocked by" link). The blocker goes first.
   - their files overlap: a path is the same, or one is a directory that holds the other. Leave out files every change touches only for bookkeeping, such as a changelog entry or a version bump: those conflicts are trivial to settle when the PRs merge. Either order works.
4. **Chains.** Issues joined by any of those links, directly or through others, form one chain. Order each chain so blockers come before what they block. A half-done issue goes first in its chain, since its branch already exists; if two half-done issues land in one chain, or a blocker would have to come before one, keep the first in order and leave the half-done ones that can't be first, with anything that must sit above them, for a later run. Among the rest, put first the issue that unblocks the most (count Blocked issues listing it, directly or through a chain), then the smaller change, then the lower number. A chain is a stack of PRs I review from the bottom: keep at most four issues in one, and leave the rest for a later run.
5. **Pick.** Rank chains to resume and chains that start with a half-done issue ahead of the others, then by their first issue, by the same rules. Run at most `--max` of them. Each chain ends in a PR per issue, so more chains means more PRs for me to review at once: mention that when `--max` is over three. Chains you leave out go in the report as the next run.
6. If any chain has two or more issues, check `gh stack --version`. If it fails, stop and tell me to run `gh extension install github/gh-stack`.

## 3. Confirm

Print the plan first: one block per chain, its issues in order with titles, `#12 Add the parser → #14 Use it in the CLI`, and on the next line why they share a chain (`#12 blocks #14`, or the files they share). Then the chains that run in parallel, and anything you dropped or left for later, with the reason. Mark each half-done issue `(resume)` with its worktree or branch, and each chain to resume with its run id. A chain with a `maybe_elsewhere` issue may be running on another machine: say so, and start it only if I pick it by name (leave it out of "start them all").

Then ask with `AskUserQuestion`:

- With four or fewer chains, `multiSelect: true`, one option per chain (with only one chain, add a "Don't start" option), labeled with its issues (`#12 → #14`) and its titles in the description. Start only the chains I select.
- With more, one question: start them all, or name the ones to start.

If I describe a change in "Other", such as a different order or splitting a chain, plan again with it and confirm once more.

## 4. Record and start

For the chains to resume, do only steps 2, 3 and 7.

1. **Files lines.** For each `ready-for-agent` issue in the chains I picked that had no `Files:` line, add the one you worked out. Read the body with `gh issue view <n> --json body -q .body`, write it to a file in your scratchpad with `Files: <paths>` on its own line at the left margin after the last line, and save it with `gh issue edit <n> --body-file <file>`. If an edit fails, report it and carry on.
2. **Assign** every issue in those chains to me with `gh issue edit <n> --add-assignee @me`, so `/subagent-kit:survey-issues` and other runs see them In flight while they wait their turn. If it fails, report it and carry on.
3. **Main checkout.** The sessions create their worktrees from it. Its root is the parent of `git rev-parse --path-format=absolute --git-common-dir`. Make sure `.claude/worktrees/` is ignored there: if `git check-ignore -q .claude/worktrees` fails, append `.claude/worktrees/` to `.git/info/exclude` (local only, never commit it).
4. **Plugin dir.** If this skill's base directory is not under `~/.claude/plugins/`, this plugin was loaded with `--plugin-dir` (for example by a dev script), and a new session would not load it: the plugin dir is the absolute path of `<this skill's base directory>/../..`. Otherwise it is `null`.
5. **Plan file.** Write `{"chains": [[12, 14], [15]], "plugin_dir": <the plugin dir or null>}` to a file in your scratchpad, each chain's issues in order. Run `swarm.sh new <file>`; it prints the run id.
6. **Start.** Run `swarm.sh start <run-id>`. It starts the first issue of every chain from the main checkout, as `claude --bg -n issue-<n> "/subagent-kit:issue <n> --swarm <run-id>"`, a few seconds apart, and prints each session's id. It leaves the permission mode to my settings. If a start fails, report its output; the other chains still start. With only chains to resume, skip steps 5 and 6.
7. **Resume.** For each chain to resume, run `swarm.sh resume <its run-id> <any issue in it>`. It restarts the chain's dead sessions in order, leaves live ones alone, records a PR a session opened before it died, and prints a line per issue. Report what it prints.

## 5. Report

One block per chain: its issues in order with titles, and the session id of the one started. Then, once:

- The run id, and `/subagent-kit:issue-swarm status <run-id>` to see where each chain is.
- Each session starts the next issue in its chain when its implementer returns; that session builds on the work below it and waits for its PR before shipping its own.
- `claude agents` lists the sessions; one in state `blocked` is waiting for me, at a permission prompt or a question `/subagent-kit:issue` asks. `claude attach <id>` opens one, `claude logs <id>` shows its recent output.
- When an issue stops, its chain stops there: issues above it that have started stop before they ship and keep their work. Once the problem is fixed, `/subagent-kit:issue <n> --swarm <run-id>` picks the issue up with its place in the chain, and hands off or ships as the chain needs.
- Any chains left for a later run, as a ready-to-run `/subagent-kit:issue-swarm <issues>` line.
- This session now watches the run and notifies me when it finishes or has a problem. If I close it, `/subagent-kit:issue-swarm watch <run-id>` picks the watch up again.

## 6. Watch

Run `swarm.sh watch <run-id>` with `run_in_background`, once per run: the new one, and each run whose chain you resumed. Then end your turn. It polls the sessions, PRs and checks itself and exits only when there is news, so don't poll alongside it. When it exits, act on what it printed:

- **`problem #<n> <what>`**: a session is waiting for me or died, an issue stopped or never started, or a PR has failed checks, a conflict, or was closed. Find the cause first, read-only: `claude logs <id>` for a session, `gh pr checks <pr>` and the failed run's log for checks. Then notify me and give the cause in a line or two with the command that moves it on:
  - waiting for me: `claude attach <id>`
  - died: `/subagent-kit:issue-swarm <n>`, which resumes its chain
  - stopped, or never started: `/subagent-kit:issue <n> --swarm <run-id>`, once the cause is fixed
  - failed checks or a conflict: `/subagent-kit:issue <n>`

  Don't answer a session's question, restart it or fix a PR yourself unless I ask. Unless the output also says `finished`, start the watch again right away, since the other chains are still running. It doesn't repeat a problem it has reported unless that cleared and came back.
- **`finished ok`**: every PR is open (or merged) with its checks passed, or has none. Notify me and list the PRs per chain, bottom first, saying which have no checks. Suggest `/subagent-kit:merge-doctor` when there is more than one.
- **`finished with problems`**: nothing is left that moves without me. Notify me, and list what shipped and what didn't, with the commands above. Don't start the watch again until I have had something fixed or resumed.
- **`timeout`**: start it again, without notifying me.
- Anything else, such as an error: tell me the watch stopped and why.

To notify me, use the `PushNotification` tool (load it with `ToolSearch` if it is deferred) with one line that leads with what I would act on, such as `Swarm: #14 is waiting for you at a permission prompt` or `Swarm done: 4 PRs up, checks passed`. If the tool isn't available, your message is the notification.
