# Plain CSS: Blazor, generated reports, one-off pages

No Tailwind build. Pages use ui-kit's CSS variables directly, with `base.css` for element defaults.

## Setup

Vendor ui-kit: copy `tokens.css`, `base.css` and `package.json` from the ui-kit repo into the project (Blazor: `wwwroot/ui-kit/`). The copied `package.json` records the version. Update by copying again; the copies are never edited in place.

- **Existing stylesheet:** link `tokens.css` and `base.css` before it, then delete its own color variables and point each rule at a token (`.muted { color: var(--muted-foreground); }`). Deleting beats aliasing: a local `--muted` or `--border` would override ui-kit's variable of the same name, which means something else there. Keep its layout rules; drop the rules `base.css` now covers.
- **Blazor:** link `ui-kit/tokens.css`, then `ui-kit/base.css`, then the app's own stylesheet, in `App.razor` (or `_Host.cshtml` / `index.html`).
- **Generated reports** that must stay one file: the generator reads `tokens.css` and `base.css` at build time and inlines them into a `<style>` block, so a token change reaches the next report run. Read them from the vendored copy, not a hardcoded path to the ui-kit repo. With Jinja, add the vendored folder to the `FileSystemLoader` search path and write `<style>{% include "tokens.css" %}{% include "base.css" %}</style>`. Tests that assert a word is absent from the whole report now also search the inlined CSS; scope them to the page after `</style>`.
- **One-off pages:** two `<link>` tags, `tokens.css` then `base.css`.

## Building

- Component styles use the variables: `background: var(--card); color: var(--card-foreground); border: 1px solid var(--border); border-radius: var(--radius);`. In Blazor, put them in the component's `.razor.css` file.
- Status colors: `var(--success)`, `var(--warning)`, `var(--info)`, `var(--destructive)`, each with its `-foreground` for text on it.
- Charts: series colors `var(--chart-1)` … in order. A chart library that takes literal colors gets them resolved at runtime. Reading the variable itself returns the unresolved `light-dark(...)` text, so resolve it through an element: set `el.style.color = "var(--chart-1)"` on an element in the page, then read `getComputedStyle(el).color`. Re-read when the mode changes.
