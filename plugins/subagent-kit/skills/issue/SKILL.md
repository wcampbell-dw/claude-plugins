---
name: issue
description: Do the next step a GitHub issue's state label calls for. A ready-for-agent issue is built in its own worktree and shipped as a ready-for-review PR; triage, research, decision, info and human issues get triaged, investigated, decided with me, chased or given a runbook. Takes one issue; /issue-swarm runs several, with --swarm. With --stack, its PR goes on top of another PR, or of another issue's PR once that opens.
disable-model-invocation: true
argument-hint: <issue-number> [--stack <pr-or-issue-number>] [--swarm <run-id>]
---

Arguments: `$ARGUMENTS`

Every open issue carries one state label, and this command does the next step that label calls for. Below, `<n>` is the issue number from the arguments. A `ready-for-agent` issue is built and shipped as a ready-for-review pull request through sections 1 to 4, and every other state follows `STATES.md` in this skill's base directory.

This command takes one issue. Given several numbers, do nothing and tell me to run `/subagent-kit:issue-swarm <numbers>`, which works out which can run in parallel and which must stack. With `--swarm <run-id>`, this session is one link of a chain `/subagent-kit:issue-swarm` planned: read `SWARM.md` in this skill's base directory before section 0, and follow it alongside the sections it changes. Without `--swarm`, don't read it.

With `--stack <pr-or-issue>`, the PR goes on top of that PR, or of that issue's PR: read `STACK.md` in this skill's base directory before section 0, and follow it alongside the sections it changes. Do the same when section 1 finds an existing branch for the issue with a recorded target (`git config branch.<branch>.stack-on`) and no PR yet, even without the flag. Otherwise don't read it. `--stack` and `--swarm` don't go together, since a swarm sets its own order: given both, stop and say so.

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

- Start from the issue's latest `## Code findings` comment when it has one: an earlier session read the code for you. Check the lines you rely on, and don't repeat its reading.
- Read little before the first edit. What you read stays in context for the rest of the session.
  - Grep first, then read about 80 lines around the hits, not whole files or long ranges.
  - Keep one call's output under about 8,000 characters, and one batch of parallel calls under about 25,000.
  - When output was too large to return and was saved to a file, grep that file or read a range of it, never the whole file.
  - Start editing, or brief the `implementer`, once you know the place to change. Look up anything else when an edit needs it.
- When the spec is code in another repository, don't read that code yourself. Have a `general-purpose` agent with `model: "sonnet"` read it and return a short spec with `file:line` references, then open only the lines you need to check.
- Use `implementer` when the build changes several files, even if you already understand the change. The exception is a small change, which you make yourself: one file plus its test, or under about 50 changed lines in all.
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
- in a swarm, the issue below this one stopped, or rebasing onto it hits a conflict you can't settle mechanically (see `SWARM.md`)
- with `--stack`, one of the cases `STACK.md` stops for

Whenever you move a build to `needs-decision`, first post a comment headed `## Code findings` with what you learned about the code, so the next session doesn't read it all again: the relevant files and lines, data facts, and the approach so far. Post it before you ask, since the session may end there. It goes in a comment because file paths stay out of the issue body.

## Final message

Give the PR link, one line on what was verified, and anything left behind (a kept worktree or branch and why). For a path in `STATES.md`, give the issue link, what was done (the comment posted, the body or labels changed), its state now, and the command to run next. In a swarm, add the run id and the next issue's session, if this one started it.
