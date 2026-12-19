# Subagents (subagent-kit)

Subagents on cheaper models save cost when a piece of work is large, well-defined and separable from
what you are holding: a multi-file feature, refactor or test suite once the approach is settled, or
independent slices you can run in parallel. Do small or already-understood changes yourself, because
writing the handoff and reading the diff back costs about as much as the change.

- `subagent-kit:implementer` (Sonnet) builds a settled plan. It starts with no context, so give it the
  issue, acceptance criteria, files, decisions already made and the validation commands. Read its diff
  against the request before calling the work done, and don't re-run commands it reports passing on
  code that hasn't changed since. An isolated worktree branches from the current commit, so commit
  what it needs first, or paste the plan into the prompt.
- `subagent-kit:scoper` (Haiku) can locate files, tests and conventions in code you don't know yet.
  Skip it when you can name the files yourself and need the code in them. Treat its report as pointers
  to read, not as a plan. When you need an answer and not the code itself ("how does X work?", "what
  does linked issue Y need from this?"), give it the question even if you know the files, and ask for
  300 words or less with `file:line` pointers.
- `subagent-kit:reviewer` gives a read that isn't anchored on yours. It's worth running on a change
  you didn't write line by line or can't see in full. Give it the request, the plan and how to see
  the diff, and check each finding against the code before acting on it.
- `subagent-kit:shipper` (Haiku, its git limited by a hook) can commit, push and open the PR when the
  user asks for those steps. It can't write files, so give it the commit message and PR body as files
  in your scratchpad, without attribution lines. Run a one-off git step yourself.
- For non-judgment work with `general-purpose`, pass `model: "sonnet"` (or `"haiku"` for mechanical
  lookups). Otherwise it inherits the main session's model.

Keep architecture, scope and root-cause decisions in the main session. If a second round of fixes
finds new defects in the same module, say it looks like a design problem rather than fixing piecemeal.
