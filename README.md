# claude-plugins

A small collection of [Claude Code](https://claude.com/claude-code) plugins:

| Plugin | What it does |
| --- | --- |
| [agent-spinners](#agent-spinners) | Live list of running subagents and background tasks above the prompt, with braille spinners and toasts when agents finish |
| [shell-guard](#shell-guard) | On Windows, refuses Bash commands too long to arrive whole and `az` calls that cmd.exe would re-parse, installs `az` shims, and adds shell rules to the prompt |
| [statusline](#statusline) | Three-line status line: directory and git, model and context, account and usage limits |
| [subagent-kit](#subagent-kit) | Subagents on cheaper models for scoping, implementing, reviewing and shipping, with rules for when to use them |
| [swap](#swap) | `/swap` slash command to switch Claude accounts with `cswap` |
| [ui-standards](#ui-standards) | Holds every project's UI to one set of shared design tokens, with per-stack setup and a light-and-dark screenshot check |

## Getting started

Add this marketplace once, at a Claude Code prompt:

```
/plugin marketplace add wcampbell-dw/claude-plugins
```

Then install the plugins you want with the commands below, or browse them with `/plugin`. To pick up new versions later, run `/plugin update <name>`.

## Plugins

### agent-spinners

A band above the prompt with one row per subagent and per background task: a spinner showing its state, its agent type (or `shell` or `monitor`), its task, then its latest tool call or event.

```
⠹ general-purpose  Fix the flaky login test         › Bash: Run the login tests
⠼ acme-to…reviewer Review the retry logic           › Read: retry.ts
  └ ⠴ shell        Run the login tests in a loop
⠸ Explore          Survey plugin manifests          › finished
⠸ monitor          errors in deploy.log             › ERROR: timeout after 30s
```

- **Spinners:** running agents spin in magenta and running tasks in cyan, and queued or blocked ones spin slower in yellow. An idle teammate freezes on its last frame in gray. The colors come from your Claude Code theme; pick an "ANSI colors only" theme in `/theme` to have them follow your terminal's palette, as the statusline does. The type name on each row takes its spinner's color, and while the spinner turns a bright glint sweeps across it, like the shimmer on Claude's own working message.
- **Activity:** after the `›`, each row shows the agent's latest tool call: Bash by its description, file tools by the file's name, searches by their pattern. A live row dims after 5 seconds without a status change or tool call, and brightens again on the next one.
- **Finishing:** an agent that ends freezes its spinner in gray and shows **finished** in green, or **failed** or **stopped** in red, at full brightness for 8 seconds, then drops off. The band disappears when no agents or tasks are left.
- **Background tasks:** Bash and PowerShell commands running in the background and Monitor watches get a row of their own, with `shell` or `monitor` in place of an agent type. One started by a subagent sits directly under that agent's row, marked with `└`; the rest come after the agents. A task row spins and dims like an agent's, and shows **finished**, **failed** or **stopped** when it ends, then drops off after 8 seconds, including one a subagent started while that subagent keeps working. A monitor row shows its latest event in place of a tool call. Tasks raise no toasts.
- **Toasts:** a toast tells you when an agent finishes, fails or is stopped, and stays up longer when one is waiting on you, for example at a permission prompt.
- **Notify when idle** (off by default): sends a notification each time Claude stops with no background tasks left running, so you can tell "waiting on you" from "waiting on a shell or monitor". A stop that leaves tasks running sends nothing; the notification comes when the last one has finished and Claude stops again. Turn it on with the agent-spinners **Notify when idle** row in `/config`.
  - **Setup:** the notification goes through Claude Code's own notification channel. On Windows Terminal, `auto` finds no channel and nothing appears, so open `/config` and set **Notifications** to `terminal_bell`: the tab then shows a bell icon when Claude is idle. Claude Code's own notifications, such as permission prompts, ring the same bell. Terminals with native notifications (iTerm2, Kitty, Ghostty) show the text instead.
- **Long names:** rows are packed with no fixed columns and cut once at the terminal's edge with `…`: the status goes first, then the title, then the type. Widths are measured in terminal cells, so wide characters (CJK, emoji) don't push the spinners around. A `plugin:agent` type always shows its agent name alone (`implementer`, not `subagent-kit:implementer`).

```
/plugin install agent-spinners --marketplace wcampbell-dw/claude-plugins
```

The spinners animate in the terminal and the desktop app; other surfaces show a static `●` (`○` once an agent has ended). Claude Code's own subagent list still shows below the band.

### statusline

A three-line status line drawn with Nerd Font icons in your terminal's own colors.

```
  ~/projects/my-app                                           main 
󰚩 Opus 5.5  󰓅 medium │ 󰍛 ━━━━━───── 46% 182k/400k
 you │  5h ━━━━────── 35% 󰑓 3:10pm 3h07m │  7d 2% 󰑓 Sun 6pm 6d5h
```

1. Directory and git branch with its status. Both are links: Ctrl+click opens the folder or the repository on GitHub.
2. Model, effort level, and how close the context is to auto-compaction: tokens against the compaction threshold, colored by tokens used (yellow from 150k, red from 250k). The threshold appears once the context is 25% of the way there, and from the start in later sessions with the same model.
3. Signed-in account, then your 5-hour and 7-day usage limits with when each resets.

```
/plugin install statusline --marketplace wcampbell-dw/claude-plugins
```

Then run `/statusline-install` once on each machine. It sets the `statusLine` setting in `~/.claude/settings.json` to run `~/.claude/statusline.sh`, keeping your other settings. The plugin copies its current script to that path at every session start, so updates reach your status line without running the command again.

To undo it, run `/statusline-uninstall`. It puts back the `statusLine` setting and the `~/.claude/statusline.sh` you had before the plugin replaced them, and stops copying the script until you run `/statusline-install` again. If you had no script at that path, the copy stays there for you to delete.

> [!NOTE]
> The plugin overwrites `~/.claude/statusline.sh` at every session start. It keeps the first file it replaces, which `/statusline-uninstall` restores. A file replaced before this version of the plugin is not kept.

**Needs:** a [Nerd Font](https://www.nerdfonts.com/) in your terminal, and `bash`, `jq` and `git` on your PATH (on Windows, Git Bash provides `bash`). It's built and tested on Windows under Git Bash. It sticks to plain bash, `jq` and `git`, so macOS and Linux should work, but they haven't been tested.

### shell-guard

On Windows, refuses Bash and PowerShell commands that would fail in ways the error doesn't explain, and tells Claude what to do instead:

- **Long Bash commands.** Bash commands over about 7 KB arrive cut short and fail with `unexpected EOF while looking for matching`. Usually it's a big heredoc. shell-guard refuses Bash commands over 6,000 characters and points Claude to the Write tool.
- **`az` and cmd.exe.** `az` is `az.cmd`, so cmd.exe re-parses its arguments and splits them at `&` and `|`. A URL loses its later parameters and a JMESPath or KQL query is cut, often with no error. Without the shims below, shell-guard refuses `az` calls that have `&` or `|` inside a quoted argument. With them, it only refuses an explicit `az.cmd`.

```
/plugin install shell-guard --marketplace wcampbell-dw/claude-plugins
```

Then run `/shell-guard-install` once on each machine. It copies two `az` shims, `az` for Git Bash and `az.ps1` for PowerShell, to `%USERPROFILE%\.local\bin`. The shims run the Azure CLI's own Python directly, so nothing goes through cmd.exe, and they make `az` work in Git Bash, where only `az.cmd` is found otherwise. The command also checks that `.local\bin` comes before the Azure CLI's `bin` folder on PATH, and says what to change if it doesn't. After an install, each session start copies the shims again whenever the plugin's versions differ, so updates reach them. `/shell-guard-uninstall` deletes the shims and stops the copying.

shell-guard also adds a short set of Windows shell rules to the system prompt of any session or subagent that has Bash or PowerShell: write files with the Write tool and change them with Edit, how the PowerShell tool reports exit codes, function names that don't collide with built-in aliases, keeping `Remove-Item` in its own call, each shell's own quoting, waiting with Monitor, and plain commands in worktree sessions. The rules are in `plugins/shell-guard/RULES.md`.

The plugin does nothing outside Windows.

### subagent-kit

Four subagents that take work off the main session's model, and the rules for when the main session hands work to them. Based on Andrea Grandi's [Using Claude Code subagents to save usage](https://www.andreagrandi.it/posts/claude-code-subagents-to-save-usage/).

| Agent | Model | Job |
| --- | --- | --- |
| `subagent-kit:scoper` | Haiku | Read-only. Gathers the goal, acceptance criteria, relevant files and tests before planning |
| `subagent-kit:implementer` | Sonnet | Writes code and tests for a task already planned. Does not commit |
| `subagent-kit:reviewer` | Sonnet (Opus for risky changes) | Read-only. Independent review of a change the main session didn't write line by line, before it ships |
| `subagent-kit:shipper` | Haiku | Commits, pushes and opens pull requests, only the steps you asked for. A hook limits its Bash to a fixed set of `git`, `gh pr` and `gh stack link` commands |

The rules (`plugins/subagent-kit/DELEGATION.md`) are added to the main session's system prompt, the way an `@` import in `~/.claude/CLAUDE.md` would add them. Subagents don't get them. They say when a handoff pays for itself rather than mandating one: the main session hands large, well-defined work to the cheaper models, does small changes itself, and reviews every diff the implementer returns. A question whose answer is all it needs goes to the scoper, which replies in 300 words or less.

A hook also keeps saved tool output out of context: a `Read` with no `limit` of a text file over 20 KB in a session's `tool-results` folder is refused, with a message to grep it or read a range.

`/subagent-kit:issue <number>` does the next step an issue's state label calls for. Every open issue has one state label, except an epic:

| Label | `/subagent-kit:issue` |
| --- | --- |
| `needs-triage` (or no state label, or several) | Reads it against the code, writes acceptance criteria, splits it into sub-issues if it won't fit one session, and moves it to another state |
| `needs-research` | Investigates (spike, probe, data check), posts the findings as a comment and moves it on or closes it |
| `needs-decision` | Lays out the options with a recommendation, grills you on them in `/grill`'s format, records the decision and moves it to `ready-for-agent` |
| `needs-info` | Checks whether the outside person has answered and folds it in, or writes up the open questions |
| `ready-for-agent` | Builds it end to end with these agents and opens a PR (below) |
| `ready-for-human` | Does the parts an agent can, then writes you a runbook on the issue; run again, it checks your work and closes the issue |

It first checks what would stop that step: open native blockers (it reports them and stops), sub-issues (it reports the epic's children and names the next one to run), and a `waiting` label (it checks the `Not before:` date or `Waiting on:` event, and stops with a one-line status if it hasn't come). Issues that aren't `ready-for-agent` name their next step in a body line, `Question:`, `Decision:` or `Waiting on:`. The paths other than building live in `skills/issue/STATES.md`, and `skills/issue/scripts/state.sh` gathers the facts the dispatch needs in one query.

For a `ready-for-agent` issue it assigns the issue to you, builds the change in its own worktree under `.claude/worktrees/`, opens a ready-for-review PR that closes the issue, then removes the worktree. It reads little before the first edit, hands builds that change several files to the implementer (small changes excepted), and has a subagent read any spec that is code in another repository. If the issue turns out to be ambiguous, it posts what it learned about the code as a `## Code findings` comment for the next session, moves the issue to `needs-decision` and asks you. Typing the command counts as permission to edit the issue's body and labels, comment, commit, push and open the PR. Running it again for the same issue picks up the existing branch, for example to address review comments. It needs the `gh` CLI, signed in, and `jq`.

`/subagent-kit:issue <n> --stack <pr or issue>` stacks the PR on another one: the PR you name, or the open PR of the issue you name (on top of any PRs already stacked above it). If that issue has a branch but no PR yet, it builds on the branch, commits locally, holds before shipping and watches for the PR (up to 4 hours), then rebases onto it, opens its own PR on top and links the two with [gh-stack](https://github.com/github/gh-stack). If the PR doesn't come, it keeps the work, and running the command again resumes the wait. `skills/issue/scripts/stack.sh` does the lookup and the wait.

It takes one issue; for several, use `/subagent-kit:issue-swarm`. To address review comments on a PR that has others stacked above it, run `/subagent-kit:issue` for that issue; it tells you which PRs above it then need `gh stack rebase`.

`/subagent-kit:issue-swarm [--max <n>] [issues]` works several issues at once. With no numbers it picks what `/subagent-kit:survey-issues` would recommend. It skips issues a Claude session on this machine is working on (from `claude agents`) and resumes half-done ones, which have a worktree or branch but no PR and no live session; `swarm.sh resume` restarts the dead sessions of an earlier run's chain in order. It plans the issues into chains: two `ready-for-agent` issues share a chain when one blocks the other or their files overlap (from each issue's `Files:` line, or a `scoper`'s estimate, which it saves back to the issue as a `Files:` line). Every other issue is a chain of one. It shows the plan, asks you to confirm, assigns the issues to you, and starts the first issue of each chain (at most three chains, or `--max`) as a background session running `/subagent-kit:issue <n> --swarm <run-id>` with `claude --bg`. Chains run in parallel. Within a chain, each session commits its work as soon as its implementer returns and starts the next issue in a fresh session, in its own worktree on a branch from that commit, then carries on with its own review and shipping. The next session builds and reviews alongside it, waits for the PR below before it ships, rebases onto it, and opens its PR on top, so a chain ships as a stack of PRs linked with [gh-stack](https://github.com/github/gh-stack) (`gh extension install github/gh-stack`). If an issue stops, the sessions above it stop before shipping and keep their work. The run's state lives in the repository's git folder, kept by `skills/issue-swarm/scripts/swarm.sh`; `/subagent-kit:issue-swarm status` shows where each chain is. After starting the sessions, the command's own session watches the run in the background (`swarm.sh watch`) and sends a notification when every PR is up with its checks finished, or when there is a problem: a session waiting for you or dead, an issue that stopped, or a PR with failed checks or a conflict. It reports problems and leaves fixing them to you. If you close that session, `/subagent-kit:issue-swarm watch` picks the watch up again. `claude agents` lists the sessions, `claude attach <id>` opens one (a session waiting at a permission prompt or a question shows as `blocked`), and `claude logs <id>` shows its output. Started from a `--plugin-dir` copy of the plugin, it passes the same copy to the sessions.

`/subagent-kit:survey-issues` reports what to work on. It reads the repository's open issues and PRs in one GitHub query and sorts every issue into one bucket: ready now, half-done (a worktree or `issue-<n>-...` branch but no PR and no live Claude session: to be resumed), in flight (with its PR's base, checks and review, or the Claude session working on it or waiting for you, or the person it is assigned to), blocked (by GitHub's native "blocked by" links), waiting (a `waiting` label, or a `Not before: YYYY-MM-DD` line in the body that is still ahead), needs triage (`needs-triage`, `needs-info`), for a human (`ready-for-human`, `needs-decision`), research (`needs-research`: agent work that ends in findings, not a PR), or an epic (shown as sub-issue progress). Under waiting, research, for-a-human and triage issues it shows the body's `Waiting on:`, `Decision:` or `Question:` line. It then recommends one issue, or up to three that are safe to run in parallel, as `/subagent-kit:issue` commands, never one already in flight; research issues are recommended like ready ones. Issues are parallel-safe when none blocks another and their `Files:` lines (an optional line in the issue body) don't overlap. For several, it gives the `/subagent-kit:issue-swarm` line that starts them. It only reads; it needs `gh` and `jq`.

`/subagent-kit:repo-init` sets a repository up for this workflow, and is safe to run again. It offers to create the GitHub repository (private by default) and add `origin` when there is none, creates the missing standard labels (the state labels `needs-triage`, `needs-research`, `needs-decision`, `needs-info`, `ready-for-agent` and `ready-for-human`, and the `waiting` modifier; never `blocked` or `wontfix`, which it leaves alone where they exist), offers to allow rebase, squash and merge-commit merges and delete merged branches, copies a workflow to `.github/workflows/close-linked-issues.yml`, and adds a pull request template at `.github/pull_request_template.md` when the repository has none. GitHub closes the issues a PR names (`Closes #12`) only when it merges into the default branch; the workflow closes them, with a comment naming the PR, when it merges into any other branch, such as a stack or feature branch. The template asks for a summary that starts with why, a verification section that says what was and wasn't checked, and the closing line, with its guidance in comments to delete, since a squash merge uses the PR body as the commit message. On Windows it adds a `.gitattributes` with `* text=auto eol=lf` when there is none, so bash scripts keep LF endings; it reports files already committed with CRLF and leaves renormalizing them to you. When the repository has no `CLAUDE.md` (or `AGENTS.md`) and has code to describe, it runs the built-in `/init`. It then offers to commit the new files: on a repository whose GitHub default branch exists, as one commit on a new `repo-init` branch with a PR opened, built without a checkout so your current branch and working tree are left alone; on a new repository, as the first commit, pushed. The work is done by `skills/repo-init/scripts/repo-init.sh`, which only adds what is missing, never edits an existing label or file, and commits only its own files.

`/subagent-kit:merge-doctor` plans how the open PRs land. Its script, `skills/merge-doctor/scripts/doctor.sh`, reads each PR's merge state, checks, review, stack position and GitHub's `rebaseable`, fetches the heads and test-merges them with `git merge-tree` (no checkout): each PR against its base, and every pair on the same base that changes the same files against each other. From that it gives a merge order with a `gh pr merge <n> --rebase` command per step (rebase & merge is the default; it suggests `--squash` for PRs carrying merge or `fixup!` commits and falls back to what the repository allows), stacks bottom first, PRs that touch nothing in common before overlapping ones, and says which need a rebase or conflict fix and which wait on checks or review. On your yes it rebases those branches in throwaway worktrees, settles mechanical conflicts such as version bumps itself, aborts on real ones it can't settle from the PRs' intent, and pushes with `--force-with-lease`. Each PR is fixed against its base as it is, so PRs that conflict with each other need a run after each merge. `/subagent-kit:merge-doctor stack` avoids that: it chains the ready PRs, in merge order, into one [gh-stack](https://github.com/github/gh-stack) stack, each rebased onto the one below with conflicts settled up front, pushes them in one atomic push, chains their bases, links them with `gh stack link`, and hands you `gh stack merge <top> --rebase`, which GitHub merges bottom-up in one all-or-nothing operation. PRs waiting on checks or review stay out, since they would hold up everything above them. It skips forks it can't push to, branches checked out in a worktree here, and other people's PRs unless told. It never merges.

`/subagent-kit:grill [topic or issue number]` is Matt Pocock's `grilling` interview (rounds of numbered questions, each with a recommended answer, until nothing is left assumed) joined to his `to-tickets` breakdown, with the steps this workflow needs. It first reads the open queue with `/subagent-kit:survey-issues` so new issues fit around existing ones. Besides the plan's own questions it always covers slicing to one session, how each slice lands on the default branch without an integration branch, real blockers, file overlap, verification, who does what (agent or you) and any dates. After you approve the breakdown it publishes the issues with `gh`: a state label on each (`ready-for-agent`, `needs-research`, `needs-decision`, `needs-info` or `ready-for-human`, plus `waiting` when dated), GitHub's native sub-issue and "blocked by" links (through `skills/grill/scripts/link.sh`), and `Files:`, `Not before:` and next-step (`Question:`, `Decision:`, `Waiting on:`) lines that `/survey-issues`, `/issue` and `/issue-swarm` read. It then runs `/survey-issues` to check each new issue landed in the right bucket. It never starts the work.

The session moves into the worktree with Claude Code's `EnterWorktree` tool, so its shells and subagents run there too. To have gitignored files such as `.env` copied into each new worktree, list them in a [`.worktreeinclude`](https://code.claude.com/docs/en/worktrees#copy-gitignored-files-into-worktrees) file at the repository root. `/subagent-kit:worktree-include` writes or updates one for you: it sorts the repository's gitignored files into local config and secrets to copy and regenerable output to leave out, checks what the project's setup actually reads, and dry-runs the result. Cleanup goes through `skills/issue/scripts/worktree.sh remove`, which removes the worktree and local branch only when nothing would be lost, and retries through Windows file locks.

```
/plugin install subagent-kit --marketplace wcampbell-dw/claude-plugins
```

> [!NOTE]
> If you already have agents named `scoper`, `implementer`, `reviewer` or `shipper` in `~/.claude/agents`, or delegation rules in your `CLAUDE.md`, remove them. Otherwise the main session sees both sets. The same goes for an `issue` skill in `~/.claude/skills`.

> [!TIP]
> Every enabled skill adds its description to every session's context; 49 skills came to about 8k tokens. Disable the skills and plugins you don't use, for example with `/plugin`.

### swap

`/swap [num|email|alias]` runs `cswap switch` to change which Claude account you're signed in with. With no argument, it rotates to the next account.

```
/plugin install swap --marketplace wcampbell-dw/claude-plugins
```

**Needs:** [claude-swap](https://github.com/realiti4/claude-swap) (`uv tool install claude-swap` or `pipx install claude-swap`), with your accounts added via `cswap add`.

### ui-standards

A `ui-standards` skill Claude loads for any UI work: building, restyling or reviewing components, templates, pages, CSS or charts. It holds the work to the **ui-kit** design tokens (one CSS file of colors, radius and typefaces, with shadcn/ui names and light and dark values), so every project looks like one product.

- **Stacks:** setup and building rules for React (Tailwind v4 + shadcn/ui, with the shadcn MCP server), Jinja (htmx + Alpine + Tailwind v4, components as macros), and plain CSS (Blazor, generated HTML reports, one-off pages).
- **Rules:** colors, radius and type come from tokens only; hardcoded colors, Tailwind palette classes and Bootstrap color classes get replaced; a missing token is added to ui-kit, not to the project; Tailwind is configured the v4 way, in CSS.
- **Done means seen:** work counts as finished once Claude has looked at screenshots of each changed page in light and dark mode, taken with Playwright through the installed Edge.

```
/plugin install ui-standards --marketplace wcampbell-dw/claude-plugins
```

**Needs:** a ui-kit repository with `tokens.css`, `theme.css` and `base.css`, installed as an npm dependency or vendored into each project; Node for `npx playwright` and the Tailwind CLI. Pairs well with Anthropic's `frontend-design` skill for new screens.

## Requirements

agent-spinners, shell-guard, statusline and subagent-kit are built on Claude Code's plugin hooks API, which is in early access, so they need a recent Claude Code. They were developed against version 2.1.296. swap is a plain slash command and ui-standards a plain skill; both work on any version with plugin support.

## Issues

Found a bug or have an idea? [Open an issue](https://github.com/wcampbell-dw/claude-plugins/issues).

## License

[MIT No Attribution](LICENSE) (MIT-0): use, copy, modify and share the code however you like, with no need to credit anyone.
