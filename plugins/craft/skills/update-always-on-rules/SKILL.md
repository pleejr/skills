---
name: update-always-on-rules
description: This skill should be used before any change to a wiki vault's always-on layer — the vault CLAUDE.md that loads on every turn of every session — whether adding a rule, rewording one, removing one, or answering the word-budget check when it fails. Reviews new text until it is short, useful, clear, and free of inlined evidence; allows a removal only for a named reason, checked by comparing every instruction before and after; and decides between raising the budget and trimming from written pros and cons, never a fixed rule. Triggers: "update our always-on rules", "make this an always-on rule", "from now on always … in CLAUDE.md", "make this a standing always-on rule", "promote this note to CLAUDE.md", "remove this always-on rule", "the always-on budget is full", "lint-always-on failed", "should we raise the budget or trim". Distinct from wiki-engine `distill` (records a session's notes and lands the commit; this decides what may enter or leave the always-on layer) and from `scrutinize` (critiques any artifact). NOT for a code repository's CLAUDE.md, Claude's own MEMORY.md, a memory/ note, a skill body, the index.md map, or settings.json and hooks.
version: 2.0.0
summary: Gate every change to a vault's always-on CLAUDE.md — new text reviewed for length, use, and clarity; removals only for a named reason after a before-and-after comparison; and the budget raised or trimmed from written pros and cons.
---

# Change an always-on rule

Every turn of every session pays for the vault's `CLAUDE.md`, while a memory note costs only when it is opened. A word that enters has to earn its place each time, and a word that leaves takes an instruction out of every session. So review what enters, justify what leaves, and weigh the budget each time it is reached.

**The user must agree to every change before it is committed.** This layer and its budget file change how every session behaves, so no standing permission to commit vault content covers them.

**In scope:** every line of the vault's own `CLAUDE.md`, including the short sections around the rules. **Out of scope:** an `@import`ed file such as the engine's `CLAUDE.md`. Its owner changes it, through wiki-engine `propose`.

**Use one checkout,** fresh from `origin/main`, for the edit and every measurement. It is called `$WORK` below; `vault-worktree.sh ensure` prints one where the vault has it. Measuring the main checkout while editing a worktree checks the wrong text.

## 1. Measure

```bash
lint-always-on.sh --wiki "$WORK"     # words in each ## section, against the budget
```

The budget is `always_on_budget_words` in `.wiki-gates.conf`. It applies to each `##` section, and to the text above the first one. Record four numbers: the rules section's own row (**never the `always-on: N words` total**, which adds up every section), the budget, the room left, and the words the change needs.

List the rules by length, counted as the lint counts them. Change the heading if the vault uses another:

```bash
awk '/^## Working preferences/{f=1;next} /^## /{f=0} !f{next} /^@/{next} /^- /{if(b)print n"\t"substr(b,1,60); t+=n; b=$0; n=NF; next} /^[[:space:]]*$/{next} {b=b" "$0; n+=NF} END{if(b)print n"\t"substr(b,1,60); print "total\t"t+n}' "$WORK/CLAUDE.md" | sort -rn
```

## 2. Review new text

Do this for every addition and every rewording, in any section. **Write down a verdict for each check;** one that was not written down was not done.

| Check | Passes when |
|---|---|
| **Short** | No clause can go without losing an instruction. Each phrase says what to do, when, or where |
| **Useful** | It changes what happens in a situation that recurs. Name a real case where it would have changed the outcome, or the user's explicit standing instruction. A one-off belongs in a note |
| **Clear** | Two readers would act the same way. When it applies and what to do are both concrete, and the edges are stated where a reader could guess wrong |
| **No evidence inside** | Dates, counts, stories, and costs live in the linked `[[note]]` |
| **No duplicate, no conflict** | Search this file, the imported engine `CLAUDE.md`, and the vault for its key nouns. Extend a rule that already covers it. Settle a conflict in the same change |
| **Must always load** | The failure happens in the middle of a task, where no skill would trigger. If a skill's trigger would catch it, put the rule in that skill |
| **In the right place** | It goes in the rules section, inside the rule on the same topic, or in a new one only if none fits. Never open a new `##` section for it: each section gets its own budget, so that would dodge the limit |

**Write the linked note first,** with the evidence the rule leaves out. A rule whose link leads nowhere has no reason behind it.

## 3. Justify everything that leaves

Deleting, shortening, and rewording can all remove an instruction, even at the same length. Dropping "even after a denial" changes behaviour and not the count.

**Compare before and after.** List each instruction in the old text. For each, point to where it survives, or record the removed clause, one reason from this table, its evidence, and where the content now lives. **Without a recorded reason, do not remove it.**

| Reason | Evidence needed |
|---|---|
| **Redundant** | The same instruction stands elsewhere in this layer, or it can only matter inside one skill's trigger and that skill states it. Quote the other place. A skill that *usually* fires is not enough |
| **Deprecated** | What it names is gone or replaced. Show the live read that proves it |
| **Inefficient** | It is evidence or mechanism, the linked note says the same, **and** a session that never opens the note still acts correctly. A path, flag, or URL that says *which* tool to use is an instruction, and fails this |
| **Conflicting** | It contradicts a newer rule or decision. Name that, with its date |
| **Another reason** | Stated as specifically as these, with evidence. "Saves words" is not a reason |

## 4. When the budget is reached

If the change does not fit, favour neither answer. Write the comparison for this case:

| | For | Against |
|---|---|---|
| **Raise** | no instruction is touched; right when every rule is already pure instruction and the new one must always load | every turn costs more; a limit that always moves stops forcing good editing. Check how often it moved, in the dated comments and `git log -- .wiki-gates.conf` |
| **Trim** | the cost stays level; it finds rules that have collected evidence | each cut needs a reason from section 3, and a careless one removes an instruction |

Let the measurement decide which is stronger. A few rules far above the median, holding text that section 3 allows out, make a trim cheap. Rules all near the median, and all instruction, make a raise the honest answer. Doing both is fine: trim what is justified, and raise by the rest.

**Recommend one with its reason, and let the user decide.**

- **When raising,** set the budget to the rules section's row after the change, with no spare room, because spare room lets the next addition skip this step. Add a dated comment saying who raised it and why.
- **After a net removal,** write the same comparison for lowering the budget to the new row, for the same reason.

## 5. Land it

1. **After the user agrees,** edit in `$WORK`: `CLAUDE.md`, `.wiki-gates.conf` if the budget moves, the linked notes, an `index.md` line for a new note, and one `log.md` entry (`- **YYYY-MM-DD (tag)** — …`) naming what entered or left and why. If `distill` lands the change, it writes that entry; do not log twice.
2. Commit, and rebase onto the current `origin/main`. Two changes that each fit can exceed the budget together.
3. Run `lint-always-on.sh --wiki "$WORK"` again, which must exit 0, and `lint.sh --wiki "$WORK"`, which checks every link.
4. Land it by the vault's usual route, `distill-finish.sh` where it has one.

## 6. Report

- What was added, reworded, or removed, and the final text.
- The word count before and after, against the budget.
- The section 2 verdicts for new text, and the section 3 comparison and reasons for changed text.
- If the budget was reached, the comparison and the decision.
