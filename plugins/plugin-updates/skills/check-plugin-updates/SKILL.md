---
name: check-plugin-updates
description: This skill should be used to report which installed Claude Code plugins are behind their marketplace's latest release, and to update them once the user agrees — after the session-start "plugins: N outdated" banner, or on request. Lists each outdated plugin with its installed and latest version, runs the exact update commands the check printed only after a yes, then tells the user to run /reload-plugins or start a new session. Covers every marketplace: GitHub, git, and local clones, including a clone that is behind its own remote. Triggers: "are my plugins up to date", "check for plugin updates", "which plugins are outdated", "update my plugins", "update them", "the banner says plugins are outdated", "refresh the plugin check", "/plugin-updates". Distinct from `/plugin` (Claude Code's own install and marketplace screen) and from wiki-engine's `update` skill, which records the engine release in a vault and still follows an engine update. NOT for installing a new plugin, adding a marketplace, or writing one.
version: 2.0.0
summary: Show which installed plugins are behind their marketplace's latest release, update them once the user agrees, and say how to load the new versions.
---

# Check for plugin updates

Claude Code does not update plugins from third-party marketplaces unless told to, and nothing pulls a marketplace that is a local clone. A hook therefore compares every installed plugin with its latest release at session start, and reports even when all is well.

## 1. Read the report

Use the session-start banner, or run the check:

```bash
S="${CLAUDE_SKILL_DIR}/scripts"
python3 "$S/check.py"              # uses the last lookup when it is recent
python3 "$S/check.py" --refresh    # looks every marketplace up now
```

| Line | Meaning |
|---|---|
| `N current (looked up 2h ago)` | nothing to do |
| `K outdated, N current`, then a line for each | those plugins are behind; the line shows installed → latest |
| `the <name> marketplace clone is behind origin/main` | a local clone needs a pull before its updates can be seen |
| `not checked: <name> (lookup failed)` | **unknown, and never to be reported as current** |

A plugin without a version number counts as outdated only when its own directory changed in the marketplace.

## 2. Update after a yes

1. **List the outdated plugins,** installed → latest, and ask whether to update them. **Run nothing before the user agrees.** "Update my plugins" is that agreement.
2. **Run the commands the check printed, in order.** Do not write them from memory. For a local clone, the `git pull --ff-only` has to come before the update.
3. **Run the check again,** and report what it says.
4. **Tell the user to run `/reload-plugins` or start a new session.** Until then, this session keeps the old versions. Afterwards, the `restore` skill's section on reading the machine back lists what to check.
5. **If `wiki-engine` was updated,** offer its own `update` skill, which records the new release in the vault.

## 3. When a marketplace is not checked

The lookup never asks for a password or opens a keychain prompt. A private GitHub repository is tried over HTTPS and then over SSH, which works only if a key is already loaded. Otherwise, check the network and the marketplace's address.

## Settings

- `PLUGIN_UPDATES_INTERVAL`: seconds between lookups of one marketplace, 86400 by default. The comparison itself runs in every session, and an update made since the last lookup forces a new one.
- `PLUGIN_UPDATES_CHECK=0` turns the check off, with no banner.

**The hook must never run `claude`.** It uses only git and local files. After changing `check.py`, run `scripts/test-check.sh`, which needs no network.
