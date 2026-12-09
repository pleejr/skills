---
name: update-always-on-rules
description: This skill should be used before any change to a wiki vault's always-on layer — the vault CLAUDE.md loaded on every turn of every session — whether adding a rule, rewording one, removing one, or answering the word-budget gate when it binds. Reviews new text until it is concise, practically useful, unambiguous and free of inlined evidence; allows a removal only with a named justification (redundancy, deprecation, inefficiency, conflict, or similar) checked by a fact-diff; and settles raise-versus-trim case by case from a written pros-and-cons comparison, never a fixed rule. Triggers: "update our always-on rules", "make this an always-on rule", "from now on always … in CLAUDE.md", "make this a standing always-on rule", "promote this note to CLAUDE.md", "remove this always-on rule", "the always-on budget is full", "lint-always-on failed", "should we raise the budget or trim". Distinct from wiki-engine `distill` (records a session's notes and lands the commit — this decides what may enter or leave the must-load layer) and from `scrutinize` (a broad critique of any artifact). NOT for a code repository's CLAUDE.md, Claude's native MEMORY.md, a memory/ note, a skill body, the index.md map, or settings.json and hooks.
version: 1.0.0
summary: Gate every change to a vault's always-on CLAUDE.md layer — new text reviewed for concision, usefulness and clarity; removals only with a named, fact-diffed justification; raise-versus-trim settled per case from written pros and cons.
---

# update-always-on-rules

The always-on layer is the one piece of a vault that every turn of every session pays for, before the first tool call. A memory note costs only when it is opened. So a word that enters the layer has to earn its place on every turn, and a word that leaves it takes an instruction out of every session. This skill makes both directions deliberate: new text is reviewed before it lands, a removal is justified before it happens, and a binding budget is a question to weigh, not a verdict already written.

**Scope.** Every counted line of the vault's own `CLAUDE.md` — the bullet section and the short sections around it (boundary, how the layer is kept), all of which load every turn. The budget is `always_on_budget_words` in `.wiki-gates.conf`, which `lint-always-on.sh` applies to each `##` section and to the preamble above the first one. An `@import`ed file (the engine's `CLAUDE.md`) is out of scope: its owner changes it, through wiki-engine `propose`.

**Work in one checkout.** Make the change, and take every measurement, in a single checkout fresh off `origin/main` — call it `$WORK` (in a vault that has it, `vault-worktree.sh ensure` prints it). Measuring the canonical checkout while editing a worktree verifies text that is not the change.

**Every change needs the operator's agreement before it is committed.** The layer and the budget file sit outside any standing authority to commit vault content unasked, because they change every session's behaviour.

## 1. Measure

```bash
lint-always-on.sh --wiki "$WORK"     # word count of each ## section against the declared budget
```

The budget applies to every section; the bullet section is the one that comes near it. If the vault keeps meta-text about the budget in its own section, it is not counted with the bullets — name the population before acting on a number.

List the bullets by length, counted the way the lint counts (awk `NF`), including continuation lines, so the outliers are visible and the rows sum to the lint's figure:

```bash
awk '/^## Working preferences/{f=1;next} /^## /{f=0} !f{next} /^@/{next} /^- /{if(b)print n"\t"substr(b,1,60); t+=n; b=$0; n=NF; next} /^[[:space:]]*$/{next} {b=b" "$0; n+=NF} END{if(b)print n"\t"substr(b,1,60); print "total\t"t+n}' "$WORK/CLAUDE.md" | sort -rn
```

Adjust the section heading if the vault names it differently. Record the bullet section's row from `lint-always-on.sh` (the largest section) — never the `always-on: N words` total line, which sums every section — along with the budget, the headroom, and the words the change needs.

## 2. Review new text

Run this on every addition and on the new wording of every rewording, in any section. Write down the verdict for each check; a check that was not written down was not run.

| Check | Passes when |
|---|---|
| **Concise** | No clause can be cut without losing an instruction. Each phrase says what to do, when, or where — nothing else. |
| **Practically useful** | It changes behaviour in a situation that recurs. Name a real occurrence (ticket, thread, session) where following it would have changed the outcome, or the operator's explicit standing instruction. A one-off belongs in a note, not the layer. |
| **Unambiguous** | Two readers would act the same way. The trigger (when it applies) and the action (what to do) are both concrete — named tools, sources, scopes — and its edges are stated where a reasonable reader could guess wrong. |
| **No inlined evidence** | Dates, counts, incident stories, and what a miss cost live in the linked note. The bullet links `[[note]]`; the note carries the why. |
| **No duplication or conflict** | `grep` the layer, the imported engine `CLAUDE.md`, and the vault for the rule's key nouns. If an existing bullet covers the ground, extend it rather than adding one; if one contradicts it, resolve the conflict in the same change. |
| **Must-load** | The failure it prevents happens mid-task, with no prompt a skill could match. If a skill's trigger would catch the moment, the rule belongs in that skill, not the layer. |
| **Placed right** | Instruction goes only in the bullet section, where the lint measures it: in the bullet whose topic it shares, or a new bullet only when none fits — a new bold label costs words and fragments the map. The other sections carry no new instruction, and no new `##` section is opened for it, because each section gets its own budget and words placed there escape the one the bullets are held to. |

Write or update the linked memory note **before** the bullet, carrying the evidence the bullet omits. A bullet whose `[[link]]` resolves to nothing is an instruction with no reason behind it.

## 3. Justify every removal — including inside a rewording

Any change to existing text — deleting it, shortening it, or rewording it — can take an instruction out of every session, so it needs a determination, not just a new count. Run a fact-diff over the before and after text: list each instruction in the old text, and for each one either point to where it survives in the new text or give it a ledger row. A rewording of equal length is not exempt; dropping "even after a denial" changes behaviour without changing the count.

Each ledger row records the removed clause, one reason below, the evidence, and where the content now lives (if anywhere):

| Reason | Evidence that establishes it |
|---|---|
| **Redundant** | The same instruction is stated elsewhere in the layer, or it can only ever be acted on inside one skill's trigger scope and that skill states it. Quote the other location. A skill that merely *usually* fires does not qualify — the layer exists for rules that must hold when no skill fires. |
| **Deprecated** | The tool, process, or system it names no longer exists or was replaced. Show the live read (the repo, the script path, the ticket) that proves it. |
| **Inefficient** | The clause is evidence or mechanism — a date, count, incident detail, or step sequence — its linked note states the same fact, **and** a session that never opens the note still acts correctly without it. A script path, flag, or URL that tells a session *which* tool to use is instruction and fails this test. |
| **Conflicting** | It contradicts a newer rule or a decision the operator made. Name the newer rule or decision and its date. |
| **Similar in nature** | Any other reason, stated as specifically as the four above, with its evidence. "Saves words" alone is not a reason. |

A removal with no ledger row is not made.

## 4. When the budget binds: weigh the options

When the change needs more words than the bullet section's headroom allows, do not default either way. Write the comparison for this case:

**Raising the budget**
- Pros to weigh: no existing instruction is touched; fast; right when every current bullet is already instruction and the new rule is genuinely must-load.
- Cons to weigh: every turn of every session carries the extra words; how recently and how often the budget was raised (read the dated comments in `.wiki-gates.conf` and `git log -- .wiki-gates.conf`); a ceiling that moves whenever it binds stops forcing distillation.

**Trimming to fit**
- Pros to weigh: the per-turn cost stays flat; it surfaces bullets that have absorbed evidence or mechanism.
- Cons to weigh: every cut needs a §3 ledger row, and a careless cut deletes instruction rather than padding; the time spent on the trim and its review.

Ground the comparison in the §1 measurement:
- Outlier bullets well above the median, holding text that passes a §3 reason, mean a trim has real material and is likely cheap.
- Bullets that are all near the median and all instruction mean a trim would have to remove instruction; a raise is likely the honest answer.
- A mixed answer is allowed: trim what §3 justifies and raise by the remainder.

State a recommendation with its reason and let the operator decide. When raising, set `always_on_budget_words` to the bullet section's row after the change (never the total line) — not a round number with spare room, which would let the next addition skip this step — with a dated comment naming who raised it and why, matching the comments already in the file.

**After a net removal**, write a keep-versus-lower comparison for the budget, with lowering it to the bullet section's measured row as one option: words freed by a trim otherwise become room that lets later additions skip this section.

## 5. Land and verify

1. With the operator's agreement, edit `CLAUDE.md` (and `.wiki-gates.conf` if the budget moves) in `$WORK`, together with the linked notes, an `index.md` pointer for any new note, and one `log.md` entry in the vault's format (`- **YYYY-MM-DD (tag)** — …`) naming what entered or left the layer and why. When `distill` lands the change it writes that entry instead; do not log twice.
2. Commit, then rebase `$WORK` onto the current `origin/main` — two changes that each fit alone can breach together — then re-run `lint-always-on.sh --wiki "$WORK"`; it must exit 0. Record the new count against the budget.
3. Run the vault's full lint, `lint.sh --wiki "$WORK"`, which resolves every `[[link]]`.
4. Land it through the vault's normal route (in a vault with `distill-finish.sh`, that script).

## Output

Report briefly:
- the change (added, reworded, removed) and the final text;
- the word count before and after, against the budget;
- the §2 verdicts for any new text, and the §3 fact-diff and ledger for any changed or removed text;
- if the budget bound, the pros-and-cons comparison and the decision taken.
