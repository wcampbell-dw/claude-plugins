---
name: merge-doctor
description: Work out the order to merge this repository's open PRs, which need a rebase or a conflict fix first and which need something else (checks, review, a draft finished), then on my yes rebase and fix the PR branches. With stack, chains the ready PRs into one gh-stack stack, conflicts settled up front, that lands with a single gh stack merge. Prefers rebase & merge. Never merges.
argument-hint: "[stack]"
disable-model-invocation: true
---

Arguments: `$ARGUMENTS`

Diagnose the open pull requests, plan the order they merge in, and, once I say yes, rebase their branches and settle conflicts so the plan can run. Never merge a PR, approve one, or post review comments: I run the merges myself from the commands you give.

**Next steps and questions.** Two different things:
- **Suggesting what to do next** after a report (fix the branches, build a stack, run a merge): don't ask and don't use `AskUserQuestion`. End the message with one line, `Next: <exact text I would type>`, and nothing after it, so Claude Code offers it as the grayed prompt suggestion I accept with →. Make it the single most useful step, typed as I would type it: `rebase #57`, `/subagent-kit:merge-doctor stack`, or a merge as a shell command, `! gh pr merge 57 --rebase`. My typing it is my yes.
- **Clarifying something I've told you to do**, such as building a stack or rebasing a branch, when you can't go on without my choice: use the `AskUserQuestion` tool, never a question in text. Make each question stand on its own (name the PRs), put the option you recommend first, and put every open choice into one call.

With no argument, do sections 1 to 4: each PR is fixed against its base as it is now, so PRs that conflict with each other need a run after each merge. With `stack`, do sections 1 and 2, then "Stack" at the end instead of 3 and 4: the ready PRs are chained into one stack with every conflict settled against the PR below it, so the whole set lands with one `gh stack merge`.

## Merge method

I prefer **rebase & merge**. Merge commits are fine when there is a reason; squash too. GitHub doesn't record this preference anywhere useful: `viewerDefaultMergeMethod` is just the method I last picked in the web UI for that repository, so ignore it.

Use `--rebase` for every PR unless:
- the repository doesn't allow it (the report's `use=` says what it does allow). Say once that rebase merges are off for this repository and `/subagent-kit:repo-init` can turn them on, then use `use=`.
- `rebaseable=false` after any rebase you do. Suggest `--merge` for that PR and say why.
- the PR's commits (listed when there is more than one) contain merge commits, or `fixup!`/`wip`/"address review" style commits that shouldn't land on the default branch one by one. Suggest `--squash` for that PR, or offer to fold them in with `git rebase --autosquash <base>` in step 4 when they are `fixup!` commits.

## 1. Get the facts

Run `bash <this skill's base directory>/scripts/doctor.sh` from anywhere inside the repository. It reads the repository's merge settings and every open PR from GitHub, fetches each PR head into `refs/merge-doctor/<n>` and each base branch into `refs/merge-doctor/base/<branch>`, and test-merges with `git merge-tree`, which touches no working tree, index or branch. For each PR it prints:

- GitHub's `mergeStateStatus` and `mergeable`, the checks rollup, the review decision, and whether it is a draft or from a fork
- size, opening date and the issues it closes
- its place in a stack: `on top of #n`, `under #n`, or an **orphaned base** (a non-default base with no open PR behind it, usually because the PR below already merged; it gives that PR's old head commit)
- how far it is behind and ahead of its base, GitHub's `rebaseable`, and whether it merges cleanly with its base right now, naming the conflicting files
- whether its branch is checked out in a worktree on this machine

Then it lists every pair of PRs that change the same files and aren't in one stack, on any base, and whether they test-merge cleanly with each other. A pair where one PR already conflicts with its own base shows as unknown until that PR is rebased: rebase it, then run the script again to see the pair.

If the script fails, say why (usually `gh` is not signed in or there is no GitHub remote) and stop. `mergeable` of `UNKNOWN` just means GitHub hasn't computed it yet: trust the local test merge.

## 2. Plan the order

Sort the PRs into:

1. **Ready to merge now:** not a draft, checks passing or none, not `CHANGES_REQUESTED`, `mergeStateStatus` `CLEAN` (or `UNSTABLE`/`HAS_HOOKS` with nothing failing that matters), merges cleanly with its base.
2. **Needs a rebase or conflict fix** (something you can do in step 4): conflicts with its base; behind its base when branch protection requires up to date (`BEHIND`); an orphaned base; a stacked PR whose lower PR will merge first.
3. **Needs something else:** draft, failing or pending checks, changes requested or review required (`BLOCKED`), a fork that needs a rebase. Say what each needs and from whom.

Then order everything that can merge:

- **Stacks merge bottom first**, one at a time. After each, the PR above still carries the lower PR's original commits, because a rebase or squash merge rewrote them. GitHub retargets the PR above to the default branch only when the lower branch is deleted, so tell me to delete it (or add `--delete-branch` to that merge) and to run `/subagent-kit:merge-doctor` again to rebase the next PR onto the default branch.
- **PRs that touch nothing in common** go first, oldest first: they don't disturb each other.
- **Overlapping PRs:** of each pair, the earlier is the one that is ready now, then the one that closes an issue other issues are blocked by, then the smaller, then the older. If the pair conflicts, the later one needs a rebase and conflict fix once the earlier one is merged. If it merges clean, the later one usually still lands, but its checks ran against the old base: suggest a rebase to re-run them only when the repository has checks.
- A conflict only in bookkeeping files (a version bump, a changelog line, a generated lockfile) is mechanical: say so, so I don't read it as a real clash.

## 3. Show the report

Keep it tight. In order:

1. **Merge order**, numbered, each line with the PR, one phrase on why it goes there, and the command: `gh pr merge 12 --rebase`. Mark the step after which `/subagent-kit:merge-doctor` should run again (after a stack bottom merges, or before a PR that conflicts with one merged earlier).
2. **Fix now:** the PRs step 4 would rebase or fix, and what each needs: `rebase onto main, conflict in src/x.ts (both sides edit parse())`, `retarget to main and rebase --onto past #9's old commits`.
3. **Waiting on someone:** the PRs in group 3 and what each needs.
4. **Land it in one go**, only when two or more PRs can merge and at least one pair conflicts: say `/subagent-kit:merge-doctor stack` would chain them so one merge command lands them all.
5. **Hygiene**, one line each and only when true: a PR whose base branch is gone; delete_branch_on_merge off while stacks exist (merged bottoms then keep their PRs above pointed at a dead branch); PRs older than 30 days with no activity.

End with the `Next:` line. Pick, in order: `/subagent-kit:merge-doctor stack` when item 4 applies; else the **Fix now** list as `rebase #<n> #<m>`; else the first merge command, `! gh pr merge <n> --rebase`. If my reply asks for the fixes, do section 4 for the PRs it names. A PR whose branch is checked out in a worktree here is skipped unless my reply names it.

## 4. Fix the branches (on my yes)

Do the PRs in merge order. For each:

**Skip and say why** when the PR is from a fork (its branch isn't on `origin`: tell me what it needs so I can ask the author); when its branch is checked out in a worktree here (a session may own it: unless my reply named it, name the worktree and skip it); or when its author isn't me (`gh api user -q .login`) and I haven't said to touch it.

1. Make a throwaway worktree on the PR head, outside the repository: `git worktree add --detach "$TMPDIR/merge-doctor-<repo>-<n>" refs/merge-doctor/<n>` (`$TEMP` on Windows if `$TMPDIR` is empty). Work there, never in my checkout.
2. Rebase:
   - onto its base: `git rebase refs/merge-doctor/base/<base>`
   - for an orphaned base whose PR merged: `git rebase --onto refs/merge-doctor/base/<default> <old head from the report>`, and later retarget with `gh pr edit <n> --base <default>`. If the base branch is gone and no merged PR was found, stop on this PR and ask.
3. Settle conflicts:
   - **Mechanical** ones yourself: both sides bumped the same version (take the next version above both, and keep both sides' wording in any description it sits in), both added lines to the same list or changelog (keep both, in a sensible order), lockfiles (regenerate with the project's tool rather than hand-merge).
   - **Silent version collapse.** When both sides set a version file to the same new value, git applies the change cleanly and drops it from this PR, so two bumps land as one. After every rebase, check each version file this PR changed (`package.json`, `plugin.json`, `pyproject.toml`, `VERSION` and the like): if this PR no longer changes it but did before the rebase, bump it again past the new base's value, in a new commit.
   - **Real** ones, where both sides change the same logic: read both PRs' intent (their bodies and the issues they close) and resolve if the right answer is clear from that; otherwise `git rebase --abort`, leave the branch as it was, and report the files and the two intents so I can decide.
   - After the rebase, run the project's tests and linters for the files the conflicts touched when the project has them and they are quick. A failure means the resolution is wrong: fix it or abort as above.
4. Push only what you rebased, guarded so a push someone made meanwhile isn't lost: `git push --force-with-lease=refs/heads/<head>:<headRefOid from the fetch> origin HEAD:refs/heads/<head>`, with the old head from `git rev-parse refs/merge-doctor/<n>`. If the lease fails, someone pushed: stop on this PR and tell me.
5. Retarget when step 2 said to.
6. Remove the worktree: `git worktree remove --force <path>`.

If a stack is linked with gh-stack and its PRs above the one you rebased are mine, rebase them the same way, bottom up, each onto the one below.

Finish by running `doctor.sh` again and showing the updated merge order with its commands, ending with the `Next:` line for the first merge. Never run `gh pr merge` yourself.

## Stack

Chain the PRs that can merge into one [gh-stack](https://github.com/github/gh-stack) stack, in merge order, each rebased onto the one below it, so a single `gh stack merge` lands them all. Merging stays mine: GitHub merges the stack bottom-up in one all-or-nothing operation, so nothing needs rebasing between merges.

1. Check `gh stack --version`. If it fails, stop and tell me to run `gh extension install github/gh-stack`.
2. **Pick the members.** From section 2, take the PRs in groups 1 and 2 whose base is the default branch, in the merge order section 2 gives. Leave out, and say why:
   - group 3 (draft, failing or pending checks, changes requested, review required): a stack ties each PR to everything below it, so one waiting PR would hold up the rest
   - any PR section 4's "Skip and say why" rule skips
   - PRs already in a stack (`on top of` or `under` in the report): they land with their own `gh stack merge <top PR>`; list that command too
   - a PR with an orphaned base: fix it as section 4 says first, then it can join

   With no members, say so and stop. With one, there's nothing to chain: offer section 4 for it if it needs a fix, and give its `gh pr merge` command.
3. **Show the plan, then ask once with `AskUserQuestion`:** the plan gives the members bottom to top, the PRs left out and why, the conflicts the doctor already sees between members (marking the bookkeeping-only ones as mechanical), and that each PR's diff on GitHub will show only its own change on top of the one below. When a member's branch is checked out in a worktree here, ask in the same call whether to include it.
4. **Rebase, bottom up**, in one throwaway worktree: `git worktree add --detach "$TMPDIR/merge-doctor-<repo>-stack" refs/merge-doctor/<bottom>` (`$TEMP` on Windows if `$TMPDIR` is empty). For each member, check out its head detached (`git checkout --detach refs/merge-doctor/<n>`) and move its own commits onto the new tip of the member below (the default branch for the bottom one): `git rebase --onto <new tip below> refs/merge-doctor/base/<default>`. When the member has `fixup!` commits, add `--autosquash` so they fold into the commits they fix (it needs no `-i`); say so in the plan. Record the new tip with `git rev-parse HEAD`. Settle conflicts, and check for a silent version collapse, as section 4, step 3 says. A member whose rebase you abort drops out: carry on with the next one on the last tip that succeeded, and report it. Push nothing until every member is done.
5. **Push all at once**, so the stack is never half updated: one `git push --atomic origin` with a `--force-with-lease=refs/heads/<head>:<old head>` and a `<new tip>:refs/heads/<head>` per member, the old head from `git rev-parse refs/merge-doctor/<n>`. If the push is refused, someone pushed meanwhile: nothing was pushed, so leave the PRs as they are and tell me which branch moved.
6. **Link the stack:** `gh stack link <member PRs, bottom first>`. It also sets each member's base to the branch of the member below. If it fails, set the bases yourself (`gh pr edit <n> --base <head branch of the member below>` for each member above the bottom) and report it: the PRs still chain through their bases, and the link can be run again later.
7. Remove the worktree with `git worktree remove --force <path>`, run `doctor.sh` again, and check every member now shows its place in the stack and merges cleanly with its base.

Finish with the command that lands it all, `gh stack merge <top PR> --rebase` (or the `use=` method), plus `gh stack merge <pr> --rebase` to land only the stack up to that PR, and `gh stack unstack` to undo the linking. If `delete_branch_on_merge` is off, add that the merged branches stay on GitHub until deleted. End with `Next: ! gh stack merge <top PR> --rebase`. Never run `gh stack merge` or `gh pr merge` yourself.
