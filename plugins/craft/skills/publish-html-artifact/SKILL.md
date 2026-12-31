---
name: publish-html-artifact
description: This skill should be used whenever a document, plan, runbook, report, write-up, tracker, or any other readable page is to be published as a claude.ai Artifact. Builds it as a plain HTML page from the house template, never as a Claude Docs (Docs viewer) document: one column, with prose, tables, and figures at the same width. A runbook also gets phased step tables whose Status column lives in the page's shared database, so its text never goes out of date. Triggers: "make an artifact", "publish this as a page", "write up the plan", "make a runbook", "turn this into a doc", "put this in an artifact", "share this as a page", "rewrite the plan doc", "make a tracker for this", "fix the layout of the artifact", "make the tables the same width". Distinct from the built-in `docs` skill and the Docs Artifact type (Claude Docs viewer, fixed column, tables sized to their content) — this replaces them for every document, by the user's standing instruction. Distinct from `artifact-design` (general page design) and from `confluence-page` (a page on Confluence). NOT for slides, a canvas design, or a dashboard of live metrics — use those Artifact types; NOT for a .docx or .pdf file requested by format.
version: 2.0.0
summary: Publish documents, plans, runbooks, and reports as plain HTML Artifacts from one house template — never the Claude Docs viewer — with runbook status kept in a database so the text never goes out of date.
---

# Publish a document as an HTML page

Build every document from `assets/template.html`. Never use the Docs type, the `docs` skill, or the Claude Docs connector: that viewer fixes the text column and sizes each table to its content, so widths cannot match and the layout cannot be changed. This is the user's standing instruction. It outranks a tool's preference for Docs, and its general advice on page design.

## 1. Prepare

**Read the page rules once per session,** with whichever artifact tools the session has:

| Step | Built-in `Artifact` tool | `claude-artifacts` connector |
|---|---|---|
| Page rules | `Artifact` `quickstart`, `intent: "other"`, `design_systems: false` | `guide`, topic `pages` |
| Database rules, runbook only | the `artifact-capabilities` skill | `describe_capabilities`, `db` |
| Publish | `Artifact` `publish` | `publish_files`; the file must begin with `<!DOCTYPE html>` |
| Declare the database | `capabilities` on publish | `declare_capabilities`, after the first publish |
| Read and write status | `ArtifactData` | `db_list`, `db_write` |

**Choose the shape:**
- **Runbook:** work followed to completion, such as a migration or a cutover. Section 3 applies.
- **Static page:** a plan, report, decision record, or explainer. Delete the template's `RUNBOOK ONLY` blocks and both scripts.

## 2. Fill in the template

Copy it to the scratchpad as `index.html`, one folder per page, and keep its structure and tokens.

- **One width.** Paragraphs, lists, tables, and figures all span `--w`.
- **Fit short columns.** Put class `fit` on the `th` and every `td` of a column of numbers, ids, dates, owners, statuses, or codes. It shrinks to the longest value and never wraps. Values over about 30 characters belong in a text column. Keep the header as short as the values.
- **Change layout through tokens** (`--w`, `--gap-section`, `--gap-block`, `--radius`, fonts, palette), never on one element. Change `assets/template.html` as well when the user wants it for future pages.
- **Replace every `{{…}}`.** `grep -c '{{' index.html` must print 0.
- **Lead:** the goal in one or two plain sentences, with no links and no current state. Tickets go in the `.refs` list below it, one row each: the linked key, then what it covers.
- **Tables:** plain headers, plain actions, and checks that name a value. If a step is unclear, simplify the table.
- **Figures:** inline SVG in `.figure`, drawn with the tokens (`var(--fg)`, `var(--muted)`, `var(--accent)`). Words in a drawing repeat facts stated on the page.
- **Voice:** each section opens with its point, and uses specifics over adjectives.
- **Title:** two to four words in `<title>`. The explanation goes in the publish description.

**Use title case** in the page title, every heading, every runbook phase title, and every `role="tab"` element.
- Capitalize every word, including short verbs, pronouns, and the particle in a phrasal verb (`Is`, `It`, `Set Up`).
- Leave articles, conjunctions, and prepositions in lowercase (`a`, `the`, `and`, `or`, `if`, `when`, `of`, `in`, `to`, `with`, `from`, `per`, `as`, `via`, `vs`), unless first, last, or after a colon.
- Capitalize the parts of a hyphenated compound the same way: `Break-Glass`, `Day-to-Day`, `Sign-In`.
- Identifiers keep their own case. Column headers, cells, badges, buttons, and body text use sentence case.

## 3. Runbooks

The text says what to do and how to know it is done. It never says how far the work has got, because "the stack is built" or "as of today" is wrong as soon as something moves.

**Steps** go in the `#runbook-data` JSON: phases with `id`, `title`, `note`, and steps as `[number, action, owner, check]`.
- **Action:** an instruction, "Raise the service to desired 1".
- **Owner:** a first name or a role.
- **Check:** a value read from the running system, "the service runs 1/1 and `/health/ready` returns 200". Never "merged" or "applied".
- **The last step of a phase that ends a ticket** is "Close <ticket>", checked by every row above it reading Done.

**Status** lives only in the database, in collection `steps`. Step `1.10` is document `s1-10`, with body `{status, updatedAt}`. The status is `not_started`, `in_progress`, `blocked`, or `done`. A missing document shows as "Not set", which means unknown. The page computes its own counts, so never write one in the text.

**Declare the access rules:** `{db: {rules: [{path: "steps", read: "view", write: "admin"}]}, user: {}}`. Viewers read status, and editors change it.

**Seed after the first publish,** in one batch. Set only statuses verified on the running system or given by the user, and leave the rest unset. Later changes are database writes pinned to the document's current version, never a republish.

**Test the rules once, at level `interact`:** a list of `steps` must succeed, and a `set` must be refused. Report both in one line.

**Below the phases,** keep only what does not change: the design figure, and a Decisions table (`Decision · By · Date`) that gains a row per decision.

## 4. Check commas before every publish

This applies to a republish too. Edit the local file, scan it, then send that same edit. Put the title and description in a second file and scan both:

```bash
python3 "${CLAUDE_SKILL_DIR}/scripts/serial-comma-scan.py" index.html <meta-file>
```

It lists series missing the Oxford comma, then commas before a conjunction that seem to close no list. Read each hit in its line:

- **A real list of three or more** gets the Oxford comma.
- **Any other comma directly before a conjunction** is deleted or reworded. After a long or quoted item it may be a correct Oxford comma; keep it only if it closes a real list.

**Then read by eye what the scan misses.** Nothing else checks an artifact's commas.
- Lists that wrap across source lines, quoted items, text in backticks, items with "e.g.", a plural possessive, or a literal `<` or `>`, and lists around a tag with a `title`, `alt`, `aria-label`, or `content` attribute.
- Script text after a comparison such as `a<b`.
- A comma before "as", "for", "where", "after", "before", "even though", "as long as", or any other such word the scan does not name.
- Every ", and", ", or", ", nor", ", and/or", and ", &" in a sentence that already holds a comma.

## 5. Publish and hand over

- **Send** a one-sentence description, and on the first publish one generic word as the icon.
- **To rewrite a page,** read it, then republish to the same link. A page that began as a Docs document cannot become HTML there: publish a new page, and replace the document's content with one line pointing to it.
- **Say who needs access.** A page is private until it is shared, and a page with a database stays inside the organization by default. Name who needs it, and that setting a status takes edit access.
- **Say what was not checked,** including that the page was not viewed in a browser, unless it was.

## 6. Final check

- [ ] Built from the template, with no `{{` left, and not a Docs document.
- [ ] The lead is only the goal; tickets are in `.refs`.
- [ ] Everything spans `--w`; short columns carry `fit` on the `th` and every `td`.
- [ ] No progress, counts, or "as of" in the text.
- [ ] The comma scan ran on the final file, title, and description, and the by-eye checks are done.
- [ ] Titles, headings, and tabs are in title case.
- [ ] Runbook: checks are observable values, seeded statuses were verified, and the rules were tested at `interact`.
