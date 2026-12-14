# React: Tailwind v4 + shadcn/ui

Components come from [shadcn/ui](https://ui.shadcn.com): Radix primitives styled with Tailwind, copied into the project as code the project owns. ui-kit's token names are shadcn's, so registry components render in the house look unchanged.

## Setup

Done once per project; check each step against what is already there.

1. Tailwind v4 with the Vite plugin: `npm install tailwindcss @tailwindcss/vite`, and add `tailwindcss()` to `plugins` in `vite.config.ts`.
2. ui-kit: `npm install git+https://github.com/wcampbell-dw/ui-kit.git` (or `npm install ../ui-kit` when the user is changing the kit alongside). The entry stylesheet (usually `src/index.css`) starts:
   ```css
   @import "tailwindcss";
   @import "ui-kit/theme.css";
   ```
3. shadcn: `npx shadcn@latest init`. It writes its own `:root` / `.dark` color block and `@theme inline` block into the stylesheet: delete both, since ui-kit's `theme.css` supplies them.
4. shadcn MCP server, so agents can search and add registry components: `npx shadcn@latest mcp init --client claude`.
5. Remove the previous kit (Bootstrap and the like) once its last use is gone; until then it is a migration target page by page.

## Building

- Reach for an existing component first: `src/components/ui/` in the project, then the shadcn registry (through the shadcn MCP, or `npx shadcn@latest add <name>`).
- Compose registry components into feature components under `src/components/`. Variants go through the component's `cva` variants, by adding one when the design needs it.
- Icons: `lucide-react`, shadcn's default.
- Charts: shadcn's chart components (Recharts), each series colored `var(--chart-N)`.
- Forms: shadcn's form components, with a label and an error message on every field.
