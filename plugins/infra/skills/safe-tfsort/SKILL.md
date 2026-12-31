---
name: safe-tfsort
description: This skill should be used when sorting Terraform variables or outputs with tfsort, or when editing a Terraform module's variables.tf or outputs.tf. Sorts the variable and output blocks alphabetically through a wrapper that refuses to write a file if any line would be lost, because some tfsort versions silently drop comments and commented-out blocks. Use it instead of bare tfsort. Triggers: "sort variables", "run tfsort", "tfsort the variables file", "sort the module variables".
version: 2.0.0
summary: Sort Terraform variable and output blocks alphabetically without losing a comment — a wrapper around tfsort that writes a file only when every line survives.
---

# Sort Terraform blocks without losing comments

**Use the wrapper, never bare `tfsort`.** Some versions, 0.7.1 among them, silently deleted commented-out blocks and section comments. Version 0.7.5 kept them in every layout tried on 2026-12-30, but the installed version differs between machines. The wrapper writes a file only when every line that is not blank survives, and the same blocks are still in it.

## 1. Run it

Format first. The wrapper compares lines exactly, so a file that was never formatted is often reported as `REVERTED` for its spacing alone. `fmt` writes to the file, so to preview without any change, run both on a copy.

```bash
S="${CLAUDE_SKILL_DIR}/scripts/tfsort_safe.py"
terraform fmt path/to/variables.tf            # or: tofu fmt
python3 "$S" --dry-run path/to/variables.tf   # show what would happen
python3 "$S" path/to/variables.tf path/to/outputs.tf
```

For many modules, format them the same way, then:

```bash
find . -maxdepth 3 -type f \( -name 'variables*.tf' -o -name 'outputs*.tf' \) -print0 | xargs -0 python3 "$S"
```

## 2. Read the result

| Status | Meaning | Next step |
|---|---|---|
| `ok` | already sorted | none |
| `sorted` | sorted, nothing lost | none |
| `restored` | `tfsort` dropped comments, and the wrapper put them back with the block they preceded | check that each comment sits in the right place. `#` lines that touch the first block, with no blank line between, move with that block, even if they were meant as the file's header. A `/* */` comment there stays at the top |
| `REVERTED` | sorting would lose the listed lines, give invalid HCL, or put one block inside another; **the file was left as it was** | see below |
| `ERROR` | `tfsort` failed or the file could not be read, often because the HCL was already invalid | report it; the file was left as it was |

It exits 0 when every file was handled, 1 when any was reverted or failed, and 2 when `tfsort` is missing.

## 3. When a file is reverted

1. If the listed lines differ only in spacing, run `terraform fmt` on the file and try again.
2. Otherwise tell the user which lines are at risk. If none are listed, the cause is usually a brace in a heredoc or in a `/* */` comment, or several other blocks, such as `locals`, among the variables. Sort the file by hand, moving each block with its own comments, or leave it unsorted.

**Never run bare `tfsort` to get past a revert.** That loses exactly the lines it listed.

## If you change the wrapper

Keep its one rule: never write a file whose lines, blank ones aside, differ from the original's, or whose blocks do. `scripts/test-tfsort-safe.sh` checks it.
