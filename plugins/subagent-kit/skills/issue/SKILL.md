---
name: issue
description: Do the next step a GitHub issue's state label calls for. A ready-for-agent issue is built in its own worktree and shipped as a ready-for-review PR; triage, research, decision, info and human issues get triaged, investigated, decided with me, chased or given a runbook. Takes one issue; /issue-swarm runs several, with --swarm.
disable-model-invocation: true
argument-hint: <issue-number> [--swarm <run-id>]
---

Arguments: `$ARGUMENTS`

Every open issue carries one state label, and this command does the next step that label calls for. Below, `<n>` is the issue number from the arguments. A `ready-for-agent` issue is built and shipped as a ready-for-review pull request through sections 1 to 4, and every other state follows `STATES.md` in this skill's base directory.

This command takes one issue. Given several numbers, do nothing and tell me to run `/subagent-kit:issue-swarm <numbers>`, which works out which can run in parallel and which must stack. With `--swarm <run-id>`, this session is one link of a chain `/subagent-kit:issue-swarm` planned: follow "Swarm" at the end of this file alongside the sections it changes.

Typing this command is my explicit request to do the step the issue's state calls for: to edit issue bodies and labels, post comments, link and close issues as `STATES.md` says, and, for an issue that ships a PR, to assign it to me, commit, push, open a ready-for-review PR (not a draft) and link it into a stack. Do not ask before doing those steps. Stop and ask only where `STATES.md` says to and for the cases listed under "When to stop".

## 0. Pick the path

1. Run `bash <this skill's base directory>/scripts/state.sh <n>` and `gh issue view <n> --json number,title,state,body,comments,labels,assignees`. Plain `--comments` can print nothing. `state.sh` prints the facts `gh issue view` lacks: open native blockers, sub-issues, the state label and the `Waiting on:`, `Decision:`, `Question:` and `Not before:` lines. Its `route` is the first case below that applies.
2. Follow the route:
   - `not-an-issue` or `closed`: stop and say so.
   - `blocked`: list each open blocker with its title and state label, and stop. Name `/subagent-kit:issue <blocker>` for any blocker that has a step to run.
   - `epic`: an epic has no state label and is never worked itself. Run `bash <this skill's base directory>/../survey-issues/scripts/survey.sh --json`, report each sub-issue's bucket (the closed ones as done), and name the next one to run as a command, picked by `/subagent-kit:survey-issues`'s rules: never an in-flight one, and the one that unblocks the most first. If every sub-issue is closed, say the epic can be closed. Stop.
   - `waiting`: check the condition. A `Not before:` date has passed when `date_passed` is true. A `Waiting on:` event has happened when the comments, linked issues or PRs show it; if only I would know, ask me. If it has not happened, print a one-line status, such as `#12 still waiting on the vendor sandbox (not before 2026-12-01)`, and stop. If it has, remove the label with `gh issue edit <n> --remove-label waiting`, delete the `Not before:` line it waited on, and follow the route for `state`. Delete a `Waiting on:` line too, unless the state is `needs-info` or `ready-for-human`, whose step reads it.
   - `ready-for-agent`: sections 1 to 4.
   - Any other state: its section in `STATES.md`. `needs-triage` also covers an issue with no state label or more than one; `state_problem` says which, so mention it.

## 1. Set up

1. Section 0 has read the issue. A non-build path that ships a PR (`STATES.md`) starts here too.
2. Assign the issue to me with `gh issue edit <n> --add-assignee @me`. This leaves any existing assignees in place. If it fails, report the error and carry on.
3. From the main checkout, find the default branch with `gh repo view --json defaultBranchRef -q .defaultBranchRef.name` and run `git fetch origin`.
4. Make sure `.claude/worktrees/` is ignored. If `git check-ignore -q .claude/worktrees` fails, append `.claude/worktrees/` to `.git/info/exclude` (local only, never commit it).
5. Get into the issue's worktree with the `EnterWorktree` tool. It moves this session, its shells and its subagents into the worktree, and blocks commands aimed at the main checkout, so do everything the main checkout needs (steps 3 and 4) before this step. Take the first case that applies:
   - The worktree `.claude/worktrees/issue-<n>` exists (`git worktree list`): call `EnterWorktree` with its `path`, and continue from its state ("Half-done work" below).
   - A branch for the issue exists, locally (`git branch --list 'issue-<n>-*'`) or only on the remote (`git branch -r --list 'origin/issue-<n>-*'`): create the worktree on it with `git worktree add .claude/worktrees/issue-<n> <branch>` (for a remote-only branch, `git worktree add --track -b <branch> .claude/worktrees/issue-<n> origin/<branch>`). Then run `bash <this skill's base directory>/scripts/worktree.sh include .claude/worktrees/issue-<n>` to copy the gitignored files the repository lists in `.worktreeinclude`, and call `EnterWorktree` with the `path`. Continue from the branch's state ("Half-done work" below).
   - Otherwise pick the base branch as "Base branch" below says, then call `EnterWorktree` with `name: "issue-<n>"`. Claude Code creates the worktree and copies the `.worktreeinclude` files itself. Rename its branch with `git branch -m issue-<n>-<short-slug>`. If `git rev-parse HEAD` does not match `origin/<base>` (Claude Code starts from `origin/<default-branch>`, and the user's `worktree.baseRef` setting can change that), run `git reset --hard origin/<base>`. The worktree is new, so this loses nothing.

   **Half-done work.** An existing worktree or branch is usually a session that died partway. Before building, read `git status`, the uncommitted diff and the commits since the base, and compare them with the issue. Keep what is sound and build only what is missing: brief the `implementer` with what is already done. Never discard or reset uncommitted changes; if some look wrong or unrelated, say so and ask. In a swarm, the commits up to `self.base` belong to the issue below.

   **Base branch.** The base is `<default-branch>` unless the issue needs code that exists only on an unmerged branch: the issue names a branch to build on, or the code it changes is only in an open PR. Then the base is the **top of that branch's stack**, never the branch itself when other open PRs are built on it: a new PR from the bottom or middle forks the stack and has to be rebased later. Find the stack from `gh pr list --state open --json number,headRefName,baseRefName --limit 200`:
   - Walk up: start at the open PR whose `headRefName` is that branch, and move to the open PR whose `baseRefName` is the current PR's `headRefName`, until there is none. The last PR's head branch is the base. If at any step two or more open PRs share that base, the stack has forked: stop and ask which branch to build on.
   - Walk down: from the same PR, follow `baseRefName` to the open PR with that head, until the base is `<default-branch>`.
   - Keep the PR numbers you walked through, bottom first. Section 3 links the new PR on top of them.

   Say in a progress line which base you picked and why.
6. Gitignored files the build needs that `.worktreeinclude` does not cover, such as local settings or secrets, are not in the worktree. Copy the ones you need from the main checkout. If you had to copy any, mention in the final message that `/subagent-kit:worktree-include` can add them to `.worktreeinclude` so the next worktree gets them.
7. Do all work inside the worktree. Still give every `scoper`, `implementer` and `shipper` run the worktree's absolute path and tell it to work only there. The `shipper` can't change directory, so it checks that its git runs in that worktree and stops if not. Run each command plainly from the worktree root: the isolation checks refuse `cd ... &&` chains.
8. Other `/issue` sessions may be running in sibling worktrees. Never touch another issue's worktree.

## 2. Build it

Follow DELEGATION.md for scoping, implementation, your own review and verification. In addition:

- Run `reviewer` once on the finished diff, since nobody reads it before the PR, and address its confirmed findings before shipping.
- Before shipping, make sure the project's full relevant test suite and linters have passed in the worktree on the final code. Run them only if the implementer did not, or if the code changed after its run.

## 3. Ship

Hand off to `shipper` with: the worktree path, the exact files, the PR title, and the steps commit, push, and open a ready-for-review PR. The shipper can't write files, so write two files in your scratchpad and give it their paths: the commit message, matching the style of `git log --oneline -20`, and the PR body, with a summary, what was verified, and `Closes #<n>` (or `Refs #<n>` when `STATES.md` says the PR doesn't finish the issue). If the branch already has an open PR (`gh pr view --json url,baseRefName`), have the shipper commit and push only, and fix a wrong base with `gh pr edit --base`.

If the base (section 1, step 5) is not the default branch, have the shipper open the PR with `--base <base>`, then link it on top of the existing stack with `gh stack link --open <stack PRs, bottom first> <new PR>`. Check `gh stack --version` yourself first. If gh-stack is missing or the link fails, report it: the PR still chains through its base, so it can be linked later.

## 4. Clean up

After the PR is open:

1. Stop anything you started from the worktree that may hold files open: background shells, monitors, and any local host, emulator or watcher you launched there.
2. Call `ExitWorktree` with `action: "keep"` to return to the main checkout. Do not use `"remove"`: it would ask to discard the branch's commits, and it does not handle Windows file locks.
3. From the main checkout, run `bash <this skill's base directory>/scripts/worktree.sh remove .claude/worktrees/issue-<n>`. It removes the worktree only if it has no uncommitted or untracked files and its branch is pushed. An untracked file identical to the main checkout's copy, such as the `.claude/settings.local.json` Claude Code copies in, doesn't count and is deleted. It unlocks the worktree, shuts down .NET build servers, retries through Windows file locks, deletes leftover gitignored files once git has let go of the folder, and deletes the local branch.
4. If it exits non-zero, it has kept what it could not safely remove and says why. Report that and leave it. Never fall back to `--force`, `-D` or deleting the folder by hand.

The remote branch stays for the PR. To address review comments later, run `/issue <n>` again. Step 1.5 picks up the existing branch, from the remote if the local one is gone.

**A PR in a stack.** If the PR has PRs stacked above it, its new commits leave their branches behind: finish shipping, then tell me which PRs above it need rebasing (`gh stack checkout <pr>`, `gh stack rebase`, then `gh stack push`). Do not rebase or force-push them yourself.

## When to stop

Stop and ask me only when:

- a `ready-for-agent` issue is ambiguous enough that reasonable readers would build different things. Move it to `needs-decision` first: add a `Decision:` line naming the question and swap the label, as `STATES.md` describes. If I answer now, record the decision as its `needs-decision` section says, put the label back to `ready-for-agent`, and carry on building.
- the real scope is much larger than the issue describes, or needs an architectural decision I should make
- verification still fails after a reasonable fix attempt. A test run that was killed or interrupted, for example by low memory or a timeout, has not failed: rerun it once (alone, or in smaller pieces if memory was the cause) before stopping.
- shipper stops on a pre-flight problem you cannot fix yourself
- the stack an issue has to build on has forked (see "Base branch" in section 1, step 5)
- in a swarm, the issue below this one stopped, or rebasing onto it hits a conflict you can't settle mechanically (see "Swarm")

## Final message

Give the PR link, one line on what was verified, and anything left behind (a kept worktree or branch and why). For a path in `STATES.md`, give the issue link, what was done (the comment posted, the body or labels changed), its state now, and the command to run next. In a swarm, add the run id and the next issue's session, if this one started it.

## Swarm

With `--swarm <run-id>`, this issue is one link of a chain that `/subagent-kit:issue-swarm` planned. The issues in a chain block each other or change the same files, so each one builds on the one below it and its PR stacks on that one's. Below, `swarm.sh` means `bash <this skill's base directory>/../issue-swarm/scripts/swarm.sh`. It keeps the run's state in the repository's git folder, where every session of the run reads and writes it.

1. **Place.** Before section 0, run `swarm.sh show <run-id> <n>`. `prev` is the issue just below this one in the chain, `next` the one just above, `earlier` every issue below, and `self.base` the commit the session below handed off from. If it fails, say why and stop. If `self.status` is `planned`, `stopped`, `asking` or `launch-failed` (a rerun), run `swarm.sh set <run-id> <n> status=started`, so a session above that is waiting on this one doesn't read an old status.
2. **Path (section 0).** An open blocker listed in `earlier` doesn't count: it sits below this issue in the stack. Take the route section 0 would give without those blockers. If the route is not `ready-for-agent`:
   - As a chain of one (no `prev` or `next`): if section 0 stopped (`not-an-issue`, `closed`, `blocked`, `epic`, or still `waiting`), run `swarm.sh set <run-id> <n> status=stopped reason="<route>"`. Otherwise do its step as usual, then run `swarm.sh set <run-id> <n> status=done`, adding `pr=<number>` if the step opened one.
   - In a longer chain, this issue can't carry the chain. Do its step if it has one, then run `swarm.sh set <run-id> <n> status=stopped reason="<route>, not ready-for-agent"`, and do not hand off.
3. **Worktree (section 1, step 5).** For an issue with a `prev`, the session below created `.claude/worktrees/issue-<n>` on this issue's branch, from its own work, so the first case applies: enter it, and don't reset it. Its base is `prev`'s branch, which section 3 below settles. The first issue of a chain picks its base as section 1 says.
4. **Hand off (section 2).** When `next` is set and its status is `planned`, hand it off as soon as the implementer first returns with a change that is a reasonable start on the issue: after your first look at the diff, before your own full review, the reviewer, any fixes and the test run. If the implementer failed or went the wrong way, set that right first and hand off once it is.
   1. Commit the work yourself, with the message section 3 would use. Stage the files the implementer changed by name, then check `git status` shows nothing of the change left uncommitted. Untracked files that aren't part of it, such as a `.claude/settings.local.json` Claude Code copied in, stay as they are.
   2. Run `swarm.sh handoff <run-id> <n>`. It creates the next issue's branch and worktree from this commit, records the commit as the next issue's `base`, copies the `.worktreeinclude` files, and starts the next session in the background. Say in a progress line which issue and session it started. If it fails, report its output and carry on with this issue. The final message then says how to start the next one by hand: if `.claude/worktrees/issue-<next>` doesn't exist, first, from the main checkout, `git worktree add -b issue-<next>-<slug> .claude/worktrees/issue-<next> <this commit>` and `swarm.sh set <run-id> <next> base=<this commit>`; then `/subagent-kit:issue <next> --swarm <run-id>`.
   3. From here on, never amend, squash or force-push this branch: add new commits. The one rewrite allowed is step 5's rebase onto the issue below, before this branch is pushed; the session above copes with it because it rebases with `--onto` from the handed-off commit. Tell the shipper a commit already exists, and to commit the rest as a new commit, never amending.
5. **Wait for the issue below (before section 3).** For an issue with a `prev`, once your own review and verification are done, run `swarm.sh wait-prev <run-id> <n>` with `run_in_background` and wait for it to finish. It prints one line:
   - `shipped <branch> <pr>`: run `git fetch origin <branch>`, then `git rebase --onto origin/<branch> <self.base>`, which moves only this issue's commits onto the shipped branch, even if the issue below rebased the commit it handed off. Without a `self.base`, run `git rebase origin/<branch>`. Once the rebase succeeds, run `swarm.sh set <run-id> <n> base=<git rev-parse origin/<branch>>`, so a rerun replays only this issue's commits. This branch is not pushed yet, so the rebase rewrites nothing anyone else has; if it is already pushed (`git rev-parse --verify -q @{u}`), stop and ask instead. Settle conflicts yourself when they are mechanical; otherwise run `git rebase --abort` and stop. If the rebase brought in new commits, rerun the tests and linters the change touches.
     If the fetch fails because that PR is merged and its branch is gone (`gh pr view <pr> --json state`), use the default branch in place of `origin/<branch>` here, and in step 6 open the PR against it and link no stack.
   - `stopped <reason>` or a timeout: the issue below won't ship, so this one can't ship on it. Run `swarm.sh set <run-id> <n> status=stopped reason="#<prev> stopped"` (or `"timed out waiting for #<prev>"`), keep the worktree and branch (skip section 4), and stop. Say the work is kept and that rerunning `/subagent-kit:issue <n> --swarm <run-id>` once the issue below has shipped picks it up.
6. **Ship (section 3).** For an issue with a `prev`, the base is `prev`'s branch: open the PR with `--base <prev's branch>` and link it with `gh stack link --open <PRs below, bottom first> <new PR>`, finding the PRs below by walking down from `prev`'s PR as section 1, step 5 says. As soon as the PR is open, before cleaning up, run `swarm.sh set <run-id> <n> status=shipped branch=<branch> pr=<number>`: the next session is waiting on it.
7. **Clean up (section 4)** as usual. `worktree.sh remove` deletes this issue's local branch once it is pushed; the session above rebases onto `origin/<branch>`, so it doesn't need the local one.
8. **Stopping.** In any "When to stop" case, run `swarm.sh set <run-id> <n> status=asking reason="<one line>"` before you ask: a session above keeps waiting through it. If I answer and you carry on, set `status=started` again. If the issue is given up, or I tell you to stop, set `status=stopped` with the reason, so a session above that is already building stops before it ships.
