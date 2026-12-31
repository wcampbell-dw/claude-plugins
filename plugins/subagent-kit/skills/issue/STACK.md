# Stack

Read this only with `--stack <target>`, or when resuming a branch that recorded one. It changes `SKILL.md`: section numbers and "When to stop" below mean that file's, and a numbered step on its own means one in this list.

`<target>` is the number of a PR, or of an issue whose PR this one goes on top of. When that issue has no PR yet, build on its branch, hold before shipping until its PR opens, then ship on top of it. Below, `stack.sh` means `bash <this skill's base directory>/scripts/stack.sh`, whose header explains each `result`.

1. **Find the base (before section 0).** From the main checkout, run `git fetch origin`, then `stack.sh resolve <target> <n>`:
   - `pr`: build on `base`, the top of the target's stack. If other PRs already sit above the target, that is the last of them, since a PR in the middle would fork the stack; say so. There is nothing to hold for: do steps 2 and 3, skip 4 and 5, and ship by step 6.
   - `branch`: build on `base`, the issue's branch, and do every step below.
   - `merged`: the target's code is already on the default branch. Say so and carry on as if the flag weren't given.
   - **Resuming:** if the issue's branch has a recorded `stack-base` (step 3) and the result is `pr` or `merged`, the target may have shipped since. Finish any work left, commit it, and do step 5 before step 6, unless `git merge-base --is-ancestor <base> HEAD` succeeds.
   - `none`: the target has no PR and no branch, so there is nothing to build on. Stop, and name `/subagent-kit:issue <target>` to run first.
   - `ambiguous`, `forked`: stop and ask which of the `candidates` to build on.
   - `closed`, `cross-repo`: stop and say why.
2. **Path (section 0).** An open blocker doesn't count when it is the target, or its PR is in `stack`: it sits below this issue. Take the route section 0 would give without those blockers. If the route ships no PR, the flag has nothing to do: do the step as usual and say the flag was ignored.
3. **Worktree (section 1, step 5).** `base` and `commit` from step 1 replace the "Base branch" rules.
   - New worktree: after renaming its branch, run `git reset --hard <commit>`.
   - Existing worktree or branch with a recorded `stack-base` (below): keep it. Its own commits are the ones after `stack-base`.
   - Existing one with no record: if `git merge-base --is-ancestor <commit> HEAD` succeeds, it is already on the base. Otherwise, if it has commits of its own, is not pushed and has nothing uncommitted, run `git rebase --onto <commit> $(git merge-base HEAD origin/<default-branch>)`; if it is pushed or has uncommitted changes, stop and ask.

   Then record both, so a later session can resume: `git config branch.<this branch>.stack-on <target>` and `git config branch.<this branch>.stack-base <commit>`. Leave an existing `stack-base` as it is. Git drops them when the branch is deleted.

   For a `branch` base, the target's own session may still be working. If its branch has no commits of its own yet, its work may be uncommitted in `.claude/worktrees/issue-<target>`: read that diff to fit in with it, but never change, commit or copy anything there. Say in a progress line what you are building on.
4. **Hold (before section 3).** Once your review and verification are done, commit the work yourself with the message section 3 would use, staging your files by name, so nothing is lost while you wait. Don't push. Then run `stack.sh wait <target> <n>` with `run_in_background`, say you are holding for #`<target>`'s PR, and wait for it to finish. It returns at once if the PR has opened meanwhile. It prints a line of JSON like step 1's:
   - `pr` or `merged`: step 5.
   - Anything else, or a timeout: stop. Keep the worktree and branch (skip section 4), say what happened, and that `/subagent-kit:issue <n> --stack <target>` picks it up from here.
5. **Move onto the PR.** Run `git fetch origin`, then `git rebase --onto <base> <stack-base>` with the `base` step 4 printed (its `commit` can be out of date or null) and the recorded `stack-base`. That moves only this issue's commits, even if the target's branch was rebased or squashed since. This branch isn't pushed, so nothing anyone else has is rewritten; if it is (`git ls-remote --heads origin <this branch>` prints a line), stop and ask instead. Settle conflicts yourself when they are mechanical; otherwise run `git rebase --abort`, stop and ask. Then set `stack-base` to `git rev-parse <base>`, and rerun the tests and linters if the rebase brought in new commits.
6. **Ship (section 3).** Check `gh stack --version` first, as section 3 says. For `pr`, open the PR with `--base <base without origin/>` and link it with `gh stack link --open <stack> <new PR>`. For `merged`, open it against the default branch and link nothing. After step 4, tell the shipper the work is already committed: it only pushes and opens the PR, and never amends.

The final message names the PR this one is stacked on, and says if it held for it.
