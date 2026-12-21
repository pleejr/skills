---
name: publish-html-artifact
description: This skill should be used whenever a document, plan, runbook, report, write-up, tracker, or any other readable page is to be published as a claude.ai Artifact — build it as a plain HTML page from the house template, never as a Claude Docs (Docs viewer) document. Produces one-column HTML where prose, tables, and figures share a single width. For a runbook it adds phased step tables whose Status column lives in the page's shared db so the text never goes stale. Triggers: "make an artifact", "publish this as a page", "write up the plan", "make a runbook", "turn this into a doc", "put this in an artifact", "share this as a page", "rewrite the plan doc", "make a tracker for this", "fix the layout of the artifact", "make the tables the same width". Distinct from the built-in `docs` skill and the Docs Artifact type (Claude Docs viewer, fixed text column, content-sized tables) — this replaces them for every document, by the user's standing instruction. Distinct from `artifact-design` (generic page design guidance, which this applies through its template) and from `confluence-page` (a page on Confluence, not claude.ai). NOT for slides, a canvas design, or a dashboard of live metrics — use those Artifact types; NOT for a .docx/.pdf file the user asks for by format.
version: 1.0.0
summary: Publishes documents, plans, runbooks, and reports as plain HTML Artifacts from one adjustable house template — never the Claude Docs viewer — with a db-backed Status column so runbooks never go stale.
---

# publish-html-artifact — documents as HTML pages, never the Docs viewer

Every document that becomes a claude.ai Artifact is a plain HTML page built from `assets/template.html`. The Claude Docs viewer is not used: it fixes the text column and sizes each table to its content. Widths cannot be made consistent and its layout cannot be adjusted. This is the user's standing instruction; it outranks the Artifact tool's preference for the Docs type and the `docs` skill's "default for any document".

## 1. Before writing

1. Run `Artifact(action: "quickstart", intent: "other", design_systems: false)` once per new page. It carries the page contract (skeleton, CSP, theme, size). Ignore the Docs type it lists; take the plain-page path.
2. A runbook keeps shared state: load `artifact-capabilities` before writing it (the tool requires this for any `capabilities`). A static page does not need it.
3. Decide the shape:
   - **Runbook** — work to be followed to completion (a migration, a rollout, a cutover). Phased steps, owners, checks, live status. §3.
   - **Static page** — a plan, report, decision record, or explainer that is read, not worked. Same template minus the runbook blocks.

## 2. Build from the template

Copy `assets/template.html` to the scratchpad (one folder per page, `index.html`), then fill it. Keep the template's structure and tokens: that is what makes every page share one layout and what lets the layout be changed in one place.

- **One width.** Everything — paragraphs, lists, tables, figures — spans `--w`. Tables use `width: 100%`.
- **Columns fit their content.** Give every short-value column (numbers, IDs, dates, owners, statuses, short codes) class `fit` on its `th` and every `td`: it shrinks to its longest value and never wraps. Long-text columns take the space left and wrap. A column whose values run past about 30 characters is a text column, not `fit`. Keep `fit` headers as short as the values.
- **Layout changes go to the tokens**, not per element: `--w`, `--gap-section`, `--gap-block`, `--radius`, the fonts, and the palette. When the user asks for a layout change (wider, tighter, different spacing), change the token in this page. Change it in `assets/template.html` too when it should hold for future pages.
- **Placeholders** are `{{…}}`. Replace every one; a page that ships with a `{{` is unfinished (`grep -c '{{' index.html` must be 0).
- **Figures** are inline SVG drawn with the tokens (`var(--fg)`, `var(--muted)`, `var(--accent)`), inside `.figure`. Words in the drawing are only facts stated elsewhere on the page.
- **Header:** the lead states the goal in one or two plain sentences, with no links and no current state. Tickets go in the `.refs` list beneath it, one row each: the key as a link, then what that ticket covers in a few words. Never thread ticket links through the lead's prose.
- **Self-explanatory tables.** Column headers, plain actions, and checks that name their value carry the page; when a step is unclear, simplify the table.
- **Voice:** briefing register — sections open with their point, specifics over adjectives. No status prose (below).
- **Title:** `<title>` is the page's name, two to four words; the explanation goes in the publish `description`.
- **Title case** for the page title, every `h1`–`h6` heading, and every tab: capitalize each word except articles, conjunctions, prepositions, and similar function words (for example `a`, `an`, `the`, `and`, `but`, `or`, `nor`, `for`, `yet`, `so`, `if`, `when`, `because`, `while`, `than`, `of`, `in`, `on`, `at`, `by`, `to`, `with`, `from`, `per`, `as`, `via`, `vs`), which stay lowercase unless they are the first or last word or follow a colon. Capitalize each part of a hyphenated compound except function words (`Break-Glass`, `Day-to-Day`); a particle that completes a compound noun is capitalized (`Sign-In`, `Opt-In`). Identifiers keep their own case (`ww-dev`). Every other word is capitalized, verbs (`Is`, `Be`), pronouns (`It`), and phrasal-verb particles (`Set Up`) included. A tab is any `role="tab"` element. Runbook phase titles render as headings and follow the rule. Column headers, table cells, badges, buttons, and body text stay in sentence case.

## 3. Runbooks: written to be followed, never to go stale

A runbook's text says what to do and how to know it is done; it never says how far along the work is. Every sentence that narrates progress ("the stack is built", "waiting on X", "as of today") is wrong the moment work moves, which is why such pages rot.

- **Steps live in `#runbook-data`** (JSON in the page): phases, each with `id`, `title`, `note`, and steps as `[number, action, owner, check]`.
  - **Action** — an imperative ("Raise the service to desired 1").
  - **Owner** — a person's first name or role, plain text.
  - **Check** — an observable value read from the running system ("the service runs 1/1 and `/health/ready` returns 200"), never "merged" or "applied".
  - The last step of a phase that ends a ticket is "Close <ticket>", checked by every row above it reading Done.
- **Status lives only in the db**, collection `steps`, document id `s<phase>-<n>` (`1.10` → `s1-10`), body `{status, updatedAt}`, status one of `not_started`, `in_progress`, `blocked`, `done`. No document means **not set** (dashed): blank is unknown, not "not started". The progress bar and per-phase counts are computed from it — never write a count into the text.
- **Publish with** `capabilities: {db: {rules: [{path: "steps", read: "view", write: "admin"}]}, user: {}}` so viewers read status and editors change it.
- **Seed after the first publish** with one `ArtifactData` `batch` of `set` writes: only statuses verified from the running system or the user's own; leave others unset. A later status change is an `ArtifactData` write (pinned with `if_version`), never a republish.
- **Verify once:** `ArtifactData list` of `steps` at `as_level: "interact"` (reads succeed) and one `set` at `as_level: "interact"` (must be refused). Report both in one line.
- **Below the phases** only stable material: the design figure and a Decisions table (`Decision · By · Date`). A new decision is a new row.

## 4. Publish and hand over

- **Scan for comma faults before every publish**, first or republish. Keep the page file locally: apply each edit to it, scan it, then send the same edit. Scan the whole file plus a scratch file holding the title and any description: `python3 "${CLAUDE_SKILL_DIR}/scripts/serial-comma-scan.py" index.html <meta-file>`. It prints each "A, B and C" shape, then each comma before a conjunction that looks like it closes no list, and a count of each. A conjunction hit after an item longer than six words or between quoted items is often a correct Oxford comma: keep it only when it closes a real list of three or more. Read every hit in its source line: add the Oxford comma to each real list of three or more and delete or reword around any other comma directly before a conjunction. The conjunction section checks *and*, *but*, *or*, *nor*, *so*, *yet*, and the common subordinators (*since*, *because*, *although*, *though*, *unless*, *whereas*, *while*, *when*, *whenever*, *wherever*, *whether*, *once*, *if*, *until*); read a comma before any other subordinator by eye, above all *as*, *for*, *where*, *after*, *before*, and multi-word ones (*even though*, *as long as*): the single words are also prepositions or adverbs. The scan cannot see an item wrapped across a source line, quoted items (`"a", "b" and "c"`, single quotes too), text in backticks, an item holding an abbreviation such as "e.g.", a list around an inline tag that carries a `title`, `alt`, `aria-label`, or `content` attribute, a plural possessive (*users'*) in a later item, a literal `<` or `>` in an item, or script text after a comparison such as `a<b`. The conjunction check also passes a clause comma in a sentence that already holds a comma (after an introductory phrase or an aside); reread every ", and", ", or", ", nor", ", and/or", and ", &" in such sentences. Check every case in this paragraph by eye. No hook checks commas in what the artifact tools send, which makes this scan the only automated check on a page.
- Publish with `icon` (one generic word, first publish only) and a one-sentence `description`.
- Rewriting a page published earlier: republish the same file path or pass its `url` after a `read`. A page that started life as a Docs doc cannot become HTML at the same link: publish a new page, then replace the doc's content with one line pointing to it.
- A page with `db` is organization-internal and private until shared: tell the user who needs it shared and with what access (edit, to set statuses).
- Say plainly what was not checked (the page was not viewed in a browser unless it was).

## 5. Checklist

- [ ] Built from `assets/template.html`; no `{{` left.
- [ ] Lead is the goal alone, no links; tickets sit in the `.refs` list.
- [ ] Every table full width; every short-value column carries `fit` on its `th` and every `td`, and no `fit` value runs past about 30 characters; no element narrower or wider than `--w`.
- [ ] No status prose, counts, or "as of" lines in the text.
- [ ] `serial-comma-scan.py` run on the final file, the title, and the description; every real list of three or more carries the Oxford comma and every other comma before a conjunction is deleted or reworded; the by-eye checks in §4 are done.
- [ ] Titles, headings, and tabs follow the §2 title-case rule.
- [ ] Runbook: checks are observable values; db rules declared; seeded statuses verified; rules verified at `interact`.
- [ ] Never the Docs type, the `docs` skill, or the Claude Docs connector.
