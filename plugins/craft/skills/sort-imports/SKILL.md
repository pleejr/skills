---
name: sort-imports
description: This skill should be used when sorting, grouping, or tidying import statements in source files — Python, JavaScript, TypeScript, Go, Rust, Java, Kotlin, Swift, or similar — or when a lint or CI check fails on import order. Finds and runs the project's own sorter (isort, ruff, eslint, a prettier plugin, biome, goimports, rustfmt) so the result matches CI, sorts by hand only when there is none, and leaves side-effect imports and behavior alone. Triggers: "sort the imports", "organize imports", "fix import order", "group my imports", "imports are a mess", "isort this", "import/order lint error", "alphabetize imports". Distinct from `safe-tfsort` (Terraform variable and output blocks) — this covers language imports. NOT for removing unused imports as a goal in itself, renaming modules, or general code formatting.
version: 2.0.0
summary: Sort and group imports with the project's own tool, or by hand when there is none, without reordering side-effect imports or touching anything else.
---

# Sort imports the way the project does

The project's own tool decides what "sorted" means. A hand sort that disagrees with it is undone by the formatter or fails CI, so look for the tool first.

## 1. Find and run the sorter

A tool named in a pre-commit config or a CI lint step wins. Otherwise check the repository root in the order given here, and use the first match only, since two sorters undo each other:

| Language | Look for | Run |
|---|---|---|
| Python | `[tool.ruff]` with `I` selected, `[tool.isort]`, `.isort.cfg` | `ruff check --select I --fix <paths>` or `isort <paths>` |
| JavaScript, TypeScript | eslint `import/order` or `simple-import-sort`; Biome `organizeImports`; `prettier-plugin-organize-imports` | `eslint --fix <paths>`, `biome check --write <paths>`, or `prettier --write <paths>` |
| Go | nothing needed; `gci` if configured | `goimports -w <paths>`, or `gofmt` |
| Rust | `rustfmt.toml` | `rustfmt <files>`, or `cargo fmt` for the whole crate; import order is on by default |
| Java, Kotlin | spotless, ktlint, IDE config | the project's gradle or maven task |
| Swift | `.swiftformat`, `.swiftlint.yml` | `swiftformat <paths>` |

- **Use the version the project pins,** through `npx`, `uv run`, or similar, and confirm it is installed before running it.
- **Run it only on the files in scope:** those the user named, otherwise those changed in git (`git diff --name-only`). Do the whole repository only when asked.

## 2. If there is no tool, sort by hand

Say that no sorter was found. Then use three groups with one blank line between them:

1. Standard library and built-ins.
2. Third-party packages.
3. The project's own modules, absolute before relative.

Sort each group by module path, ignoring case, and sort the names inside `from x import (a, b, c)`. Where the file already follows another pattern, follow the file.

## 3. Keep behavior the same

Reordering is safe only when order does not matter. Do not add, remove, or rewrite an import; unused ones stay unless the user asked otherwise. Leave these in place, and do not sort across them:

- **Side-effect imports:** `import "./polyfills"`, `import 'reflect-metadata'`, or Python's `import matplotlib; matplotlib.use(...)`.
- **Guarded imports:** `if TYPE_CHECKING:`, `try`/`except ImportError`, and other conditions. Sort inside the block only.
- **Imports after running code,** such as a `sys.path` change. Sort each unbroken run separately.
- **Fixed positions:** Go `import "C"`, Python `from __future__`, the Java `package` line, a JavaScript shebang or `"use strict"`.

A comment on an import moves with its line: `# noqa`, `# type: ignore`, `// eslint-disable-line`.

## 4. Verify

1. Run the tool's check mode: `ruff check --select I`, `isort --check`, `eslint`, or `cargo fmt --check`.
2. Read `git diff`. Only import blocks should have changed. If the tool also fixed other lines, revert those hunks, taking care to keep edits that were there before.
3. Report the tool, the files touched, and the check result in a line or two.
