---
name: ui-standards
description: House UI standards. Use when building, restyling or reviewing any UI: React components, Jinja or HTML templates, Blazor pages, generated HTML reports, CSS, colors, layout or charts.
---

Every project shares one look, defined by the **ui-kit** design tokens. A token is the only source of a color, radius or typeface; components and pages consume tokens and never define their own.

## 1. Find the stack and the kit

Pick the file for the project's stack and read it before writing UI code:

| Stack | Signs | Read |
| --- | --- | --- |
| React | `package.json` with `react`, `.tsx` files | [REACT.md](REACT.md) |
| Jinja + Tailwind | FastAPI/Flask with `templates/` styled by Tailwind utilities, or a new Jinja app | [JINJA.md](JINJA.md) |
| Plain CSS | An existing app with its own hand-written stylesheet (Jinja included), Blazor (`.razor`), generated HTML reports, one-off pages | [PLAIN-CSS.md](PLAIN-CSS.md) |

Then find the project's ui-kit: the `ui-kit` npm dependency, a vendored copy (a `ui-kit/` folder whose `tokens.css` starts `ui-kit design tokens`), or the source repo at `../ui-kit`. A project with none is not wired up yet: say so, and offer the stack file's **Setup** before restyling anything.

## 2. Rules

Apply every rule to every line of UI you write or review.

- **Tokens only.** Colors are token utilities or variables: `bg-primary`, `text-muted-foreground`, `border-border`, `var(--destructive)`. Radius is `rounded-sm|md|lg|xl` or `var(--radius)`; type is `font-sans`/`font-mono` or `var(--typeface-*)`. A literal (`#fff`, `rgb()`, `oklch()`), a Tailwind palette class (`bg-blue-500`) or a Bootstrap color class (`btn-primary`, `text-danger`) is a migration target: replace it with the matching token while you are in that file.
- **Tints.** A lighter shade for a tag or a banner is mixed from tokens: `color-mix(in oklab, var(--info) 20%, var(--background))`, or `bg-info/20` in Tailwind. Text on a tint is `foreground` only: status-colored text (`destructive`, `success`, `warning`, `info`, `muted-foreground`) is contrast-checked on `background` and `muted`/`accent`, and fails on a tint. So a hovered or selected row is `accent`, with selection marked by an `info` bar (`box-shadow: inset 4px 0 0 var(--info)` on its first cell).
- **Pairs.** A surface token sets its text with its own `-foreground`: `bg-card text-card-foreground`, `bg-primary text-primary-foreground`.
- **Meaning.** `destructive` for errors and delete, `success`, `warning` and `info` for status. Chart series take `chart-1`, `chart-2` … in order, so a series keeps its color across charts.
- **Both modes.** Every page works in light and dark. Tokens switch on their own; a hardcoded white or black breaks one mode.
- **Missing token.** When the design needs a value no token gives, add the token in the ui-kit repo (its `CLAUDE.md` says how) and tell the user, since every project picks it up. A project-local token forks the look.
- **Tailwind is v4.** Configure in CSS: `@import "tailwindcss"`, `@theme`, `@source`, `@custom-variant`. A `tailwind.config.js` or `@tailwind base` directive is v3 and is replaced.
- **Accessible.** Semantic elements (`button`, `a`, `label`, `table`), a label on every input, visible focus (`ring` token), and text contrast that holds in both modes.

## 3. Verify

UI work is done when you have looked at a screenshot of every changed page and state in both light and dark mode, and each one reads correctly. Take them with Playwright, using the installed Edge so no browser download is needed:

```sh
npx playwright screenshot --channel msedge --full-page --color-scheme light <url> light.png
npx playwright screenshot --channel msedge --full-page --color-scheme dark  <url> dark.png
```

Write the images to the session scratchpad, open each with Read, and fix what is wrong before reporting. A state that needs interaction (an open dialog, an htmx swap, a validation error) needs a short Playwright script, or the project's own Playwright tests, to reach it.
