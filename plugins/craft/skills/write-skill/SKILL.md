---
name: write-skill
description: This skill should be used when writing, editing, reviewing, renaming, or debugging a Claude Code skill — a new SKILL.md, a procedure to turn into a skill, or a skill that fires too rarely or too often. Applies the house conventions (verb-led name, frontmatter, `Triggers:` line, `Distinct from` clause, lean body, plugin layout) and treats the description as the text that decides whether a skill runs, so it is scored with a trigger test instead of judged by eye. Hands the draft, benchmark, and description-search loop to Anthropic's `skill-creator`. Triggers: "write a skill", "create a skill", "add a new skill", "turn this into a skill", "improve this skill's description", "why isn't my skill triggering", "this skill fires when it shouldn't", "make this skill trigger reliably", "review this SKILL.md", "rename this skill", "will renaming this skill break triggering". Distinct from `scrutinize` (critiques any artifact) — this covers skill files and their routing. Distinct from `write-hook` (lifecycle hooks). NOT for finding procedures worth turning into skills, and NOT for installing or listing skills.
version: 2.0.0
summary: House rules for writing, reviewing, renaming, and debugging skills — the description formula, frontmatter and body conventions, the overlap check, and the trigger test that scores a description before it ships.
---

# Write a skill

Apply the house conventions for skills in this marketplace, and in any marketplace that copies its layout. For the wider loop — drafting, test cases, benchmarks, a search over descriptions — use Anthropic's `skill-creator` and do not rebuild it here.

## 1. Know what the description does

Before a skill runs, Claude sees only its `name` and `description`. The body loads after the skill is chosen. The description therefore decides whether the skill runs at all, and a good body behind a vague description never gets read. Three things follow:

- **Skills are missed more often than they misfire.** Claude tends to do a task unaided when it thinks it can. Name the situations plainly, be a little insistent, and quote phrases people really type.
- **Overlap costs both skills.** A description that covers a neighbour's ground takes its prompts. State the boundary and the cases that do not belong.
- **Trivial requests never trigger a skill,** whatever the description says. Write the description, and its test prompts, around work of more than one step.

Give a skill one job. A second job added to a description competes with the first instead of adding a second route. If an always-on rule already produces the behaviour, a skill for it has no prompts left to catch.

## 2. Write the description

Use the third person and include five parts, in this order:

1. **When** — the situations and intents that should start it. Lead with these.
2. **What** — what it does and what it produces, in one or two sentences.
3. **`Triggers:`** — phrases a user would type, formal and casual, quoted. This part carries the most signal.
4. **`Distinct from`** — each neighbour it could be confused with, and the difference.
5. **`NOT for`** — near misses, with the skill that owns them where there is one.

```yaml
description: This skill should be used when <situations>. <What it does and produces>. Triggers: "<phrase>", "<phrase>", "<phrase>". Distinct from `<neighbour>` (<its job>) — <the difference>. NOT for <near miss> — use `<other>`.
```

**Length:** 1,400 characters at most, counted on the description with folded lines joined. `wc -c` counts bytes, so it reads slightly high, which is the safe direction. Text past about 1,536 characters is cut, and what gets cut is the boundary clauses at the end.

**First words:** when many skills are installed, Claude Code cuts some descriptions to roughly their first 120 characters (seen on 2.1.358). Name the action and its object within that space.

Read `scrutinize` and `read-the-plan-before-the-apply` as models before writing a new one.

## 3. Write the frontmatter

```yaml
---
name: <verb>-<object>    # kebab-case, identical to the skill's directory
description: <section 2>
version: 1.0.0           # semver; raise it on any meaningful change
summary: <one sentence>  # becomes the skill's row in the README table
---
```

- **Start the name with a verb,** as `<verb>` or `<verb>-<object>`. The object keeps the words people type, and those words route prompts, so do not shorten them away.
- **Approved verbs** are in `plugins/skill-name-guard/data/verbs.txt`, and the `skill-name-guard` plugin warns on any other. If none fits, add one as its own change, and add it to the copy in wiki-engine too. `data/exempt.txt` lists old names kept after a measured loss; it is closed to new skills.
- **Do not add `tags:`.** The plugin is the grouping. An older skill may carry `status:` and `updated:` in place of `version:`; new skills use `version:`.

## 4. Write the body

- **Use the imperative:** "Read the plan first", not "You should read the plan first".
- **Aim for 2,000 words or fewer,** and never exceed 500 lines. Move detail that only some runs need into `references/`.
- **Give the reason with the rule.** A reason covers cases the rule did not foresee. Keep capitals and bold warnings for real hazards.
- **Keep every safety stop when editing.** List the rules, commands, and stops in the old text first, then compare the new text against that list and justify anything missing.
- **Name every bundled file in the body,** or Claude will not know it exists: `scripts/` for deterministic work, `references/` for reading on demand, `assets/` for templates.
- **Check that everything named exists** — each script, flag, path, and skill.
- **Write no secrets and no private data,** in the skill or in anything it produces. This repository is used from more than one boundary, so employer names, ticket keys, and internal hosts stay out as well.

## 5. Check for overlap before adding a skill

1. List what exists: `grep -rh "^description:" plugins/*/skills/*/SKILL.md`. Include the other marketplaces installed on the machine.
2. If a skill already claims these phrases, extend that skill, or put a `Distinct from` clause in both.
3. Check that the new skill's `NOT for` clause names each near miss and who owns it.

## 6. Place it in the repository

- **Location:** `plugins/<plugin>/skills/<name>/SKILL.md`, in a plugin listed in `.claude-plugin/marketplace.json`. Every skill ships in a plugin; never symlink one into place.
- **Hooks:** a skill that ships a hook gets its own plugin, so enabling a family never adds a hook unnoticed. Wire it in the plugin's `hooks/hooks.json` as `${CLAUDE_PLUGIN_ROOT}/skills/<name>/scripts/<file>`, never in `settings.json`. Use `write-hook` for the hook itself.
- **Commands a person runs:** symlink the script into the plugin's `bin/`, which puts it on the Bash tool's `PATH`. The script must then follow its own link before it works out any path; `cd -P "$(dirname "${BASH_SOURCE[0]}")"` resolves only the directory and lands in `bin/`. Copy the `readlink` loop in `plugins/machine-config/skills/snapshot/scripts/session-check.sh`.
- **Paths in the body:** write `scripts/<file>`, relative to the skill. Where an absolute path is needed, use the `bin/` command or `${CLAUDE_SKILL_DIR}/scripts/<file>`. Never write `~/.claude/skills/<name>`, which does not exist for a plugin install.
- **Local values:** read site names, organization ids, and similar from `${CLAUDE_CONFIG_DIR:-~/.claude}/skill-config.env`, after a flag and an environment variable. Secrets go in their own files with mode 600, never in that one.
- **README:** run `bin/gen-readme-skills.sh` after adding, renaming, or removing a skill, or changing a `summary`. `--check` reports drift.
- **Live editing:** `claude plugin marketplace add <clone>` runs the plugins from the clone, so an edit takes effect in the next session.

## 7. Score the description

Run these from this skill's directory. `--skill` takes `<plugin>:<name>`, or a bare name for a user-level skill.

```bash
python3 scripts/trigger_eval.py --skill <plugin>:<name> --eval-set references/trigger-eval-sets/<name>.json --model sonnet --runs 2 --workers 6
python3 scripts/trigger_eval.py --skill <plugin>:<name> --mid-task-set references/trigger-eval-sets/<name>-midtask.json --runs 1 --workers 4 --timeout 240
```

1. **State the cost first.** Each query starts a billed `claude -p`: 16 queries at 2 runs is about 34 of them for each description scored.
2. **Read the last score** in `references/trigger-eval-results/`. If there is no eval set, write one: about six prompts that should trigger and six near misses that should not.
3. **Score the installed text, then the new one** with `--description "$(sed -n '/^description: /{s///p;q;}' <new SKILL.md>)"`, which keeps its quotes and backticks intact. Ship the new description only if it scores at least as well.
4. **Trust no run without `instrument: OK`.** The script refuses to score when its control prompt does not trigger.
5. **Read the total, not single prompts.** At two runs, one prompt moves by chance.
6. **Save the raw output** in `references/trigger-eval-results/`.

**While a candidate is scored, it replaces the installed skill** for every session on the machine. Run one test at a time, do not edit the skill meanwhile, let the run finish, and check afterwards that the installed file is back.

**Prompt tests cannot act; mid-task tests can.** A prompt-test session gets only read tools and no connectors, because it inherits the machine's allow rules and would otherwise carry out "release this to production". Mid-task sessions keep `Bash`, `Edit`, and `Write`, though no connectors, so never write a mid-task item that points at a real system.

**Add the mid-task test when the skill should fire on Claude's own work,** such as an empty search result it is about to report. Prompt tests cannot reach that case, and a skill can pass all of them without ever firing in practice. `references/trigger-eval.md` covers writing the fixture, the required `detector_control` item, and reading the outcomes.

After changing `trigger_eval.py` or `rename_sweep.py`, run `scripts/test-scripts.sh`. It is free.

**From `skill-creator`, take suggestions but not scores.** `improve_description.py` diagnoses failures well. `run_eval.py`, which `run_loop.py` also uses, scores the skill under a changed name, and the name affects routing, so confirm any description it prefers with the script above.

## 8. Fix a skill that misfires

The cause is almost always the description.

- **It did not fire:** add the user's real wording to `Triggers:` and state the situation more directly.
- **It fired wrongly:** sharpen `Distinct from` and `NOT for`.
- **Two skills both fit:** write the boundary into both.

Add the prompt that went wrong to the eval set, then score again.

## 9. Rename a skill

The name routes prompts too, so measure a rename like a description change.

1. **Score the old name.** Write an eval set first if there is none.
2. **Score the new name before moving anything:** the same command with `--as-name <new>`. Go ahead only if it scores at least as well; otherwise improve the description or keep the old name.
3. **Move it:** `git mv` the directory and its `trigger-eval-sets/<old>*.json`, then set `name:`.
4. **Sweep references:** `scripts/rename_sweep.py --map map.json --root <each repository and vault>` lists every hit by class, and `--apply` rewrites the unambiguous ones. Read the `ambiguous` list by hand. A stale name in another skill's `Distinct from` clause, a `CLAUDE.md`, an output style, or hook output misroutes without any error.
5. **Add no alias.** A second description would compete for the same prompts. Leave old names in dated records.
6. **Score again once it is installed,** and save both runs.

## 10. Check before the pull request

- [ ] The name matches the directory and starts with an approved verb.
- [ ] The description has all five parts, in 1,400 characters or fewer.
- [ ] The overlap check is done, with boundary clauses in both skills where needed.
- [ ] The body is imperative, within length, and free of secrets and private data.
- [ ] No rule or safety stop was lost, and everything named exists.
- [ ] `version` is raised, `summary` is set, and the README table is regenerated.
- [ ] The trigger test scored at least as well as before, and its output is saved.
