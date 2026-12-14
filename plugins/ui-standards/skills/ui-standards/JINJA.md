# Jinja: server-rendered with htmx, Alpine and Tailwind

Pages are rendered on the server. htmx handles anything that talks to the server (load, submit, swap a fragment); Alpine holds state that lives only in the browser (open/closed, tabs, a filter box). Styling is Tailwind v4 built from ui-kit's `theme.css`, with no Node build in the app itself.

## Setup

Done once per project; check each step against what is already there.

1. Vendor ui-kit: copy `tokens.css`, `theme.css`, `base.css` and `package.json` from the ui-kit repo into `static/ui-kit/` (next to the app's other static files). The copied `package.json` records the version. Update by copying again; the copies are never edited in place.
2. Stylesheet source, `static/src/app.css`:
   ```css
   @import "tailwindcss";
   @import "../ui-kit/theme.css";
   @source "../../templates";
   ```
   Point `@source` at the templates folder, relative to this file.
3. Build to `static/app.css` with the Tailwind v4 CLI: `npx @tailwindcss/cli -i static/src/app.css -o static/app.css --minify` (or the standalone `tailwindcss` executable from the Tailwind releases page, where Node is unwanted). Add the command to the project's dev and build scripts, `--watch` for dev.
4. The base template links `app.css` and loads htmx and Alpine.

## Building

- **Components are macros.** One file per component in `templates/components/` (`button.html`, `card.html`, `badge.html`, `table.html`), one macro each, taking `variant` and `size` parameters. Use the shadcn names and class sets for variants (`default`, `secondary`, `outline`, `ghost`, `destructive`), so a Jinja button and a React button look the same.
- **Fragments.** Templates htmx swaps in start with `_` (`_call_list.html`) and render without the base layout.
- **htmx states.** Every `hx-*` request shows a loading state (`hx-indicator`) and renders server errors in the page, styled `destructive`.
- **Alpine scope.** `x-data` stays on the smallest element that needs it.
