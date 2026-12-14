---
paths:
  - "**/*{Table,DataGrid,DataTable,data-table,data-grid}*.{tsx,jsx,ts,js,vue,svelte,css,scss,html}"
  - "**/{table,tables}.{tsx,jsx,ts,js,vue,svelte,css,scss,html}"
status: current
verified_by:
  - "templates/ui-kit/kit/test/table.test.mjs"
  - "templates/ui-kit/examples.html#el-table"
---
<!-- managed by __CommonShared/rules/elements/el-table.md; sha256:7a777e97c4d75247; edit it there, put project rules in project-*.md -->
# Table rules

Defaults from CommonShared, for what the project has not chosen: its own rule files, AGENTS.md,
DESIGN.md, PRODUCT.md and a choice marked in place with its reason (`design: <why>`) win.

## Look
- Horizontal rules in `--border` only; no outer border, no vertical lines. (docs/19 §6)
- Headers 11–12px `--muted` 600, sentence case, never wrap, sticky at `--z-sticky` when the table can be taller than the box that scrolls it. Cells 12px including monospace. (docs/19 §5, docs/17 §3)
- Rows 34px default (28 dense, the same on touch); first and last cell ≥ 12px from the edge. (docs/01 §4, docs/19 §6)
- Numbers right-aligned with `tabular-nums`, headers too; a number and its unit never break. (docs/17 §1, docs/19 §5)
- The sort arrow is SVG, after the header title. (docs/17 §1)
- Next to a left-aligned label column fitted to its text, value columns (dates too) are right-aligned, each its longest text plus an equal share of the free width; no fixed percentage shares. (docs/17 §1)
- A second table of the same kind in one view shares the first one's column widths and column order. (docs/17 §1)
- Hover `--hover`, selected `--accent-soft`; status as a soft badge with a word. (docs/22 Table, docs/01 §1)

## Behaviour
- Sort by raw value (`data-sort`) with a numeric `Intl.Collator`; `tfoot` totals never sort. (docs/22 Table)
- Above about 1000 rows page, virtualise or sort on the server; announce the pager politely. (docs/22 Table)
- Format numbers and dates with one `Intl` helper from `<html lang>`; show "Data as of" when stale. (docs/22 Table, docs/17 §3)
- A row or cell changed by a sync or another person highlights once (`--accent-soft`, ≤ 600ms); never for the person's own action. (docs/19 §7)
- Loading keeps row height and column widths (skeleton rows); paging keeps them too. (docs/17 §4)
- Empty = one spanning row with the cause and an action; errors are specific, with Retry. (docs/01 §6)
- Selection shows an "N selected" bulk bar in reserved space; the header checkbox goes mixed. (docs/22 Table)
- On phones the wrapper scrolls; name and action columns stay in view. (docs/19 §6)
- Native table, `th scope`, a caption, `aria-sort`; row controls named with row context. (docs/01 §6)

## Uses
- Checkbox, Button, Menu — selection and fixed-width row actions. (docs/22 Table)
- Pagination, Skeleton, Empty state — large data and its states. (docs/22 Table)
- Badge, Tooltip, Chart — status, truncated cells and inline sparklines. (docs/22 Table)
