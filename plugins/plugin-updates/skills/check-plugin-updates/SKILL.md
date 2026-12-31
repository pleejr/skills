---
name: check-plugin-updates
description: This skill should be used to report which installed Claude Code plugins are behind their marketplace's latest release, and to update them once the user agrees — after the session-start "plugins: N outdated" banner, or on request. Lists each outdated plugin with its installed and latest version, runs the exact update commands the check printed only after a yes, then tells the user to run /reload-plugins or start a new session. Covers every marketplace: GitHub, git, and local clones, including a clone that is behind its own remote. Triggers: "are my plugins up to date", "check for plugin updates", "which plugins are outdated", "update my plugins", "update them", "the banner says plugins are outdated", "refresh the plugin check", "/plugin-updates". Distinct from `/plugin` (Claude Code's own install and marketplace screen) and from wiki-engine's `update` skill, which records the engine release in a vault and still follows an engine update. NOT for installing a new plugin, adding a marketplace, or writing one.
version: 2.0.2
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
| `<plugin> is no longer in the <name> marketplace` | tell the user. The `uninstall` command beside it runs only if they ask for that |
| `not checked: <name> (<reason>)` | **unknown, and never to be reported as current** |

A plugin without a version number counts as outdated only when its own directory changed in the marketplace.

## 2. Update after a yes

1. **List the outdated plugins,** installed → latest, and any marketplace clone that is behind, whose commands update every plugin from it. Ask whether to update them. **Run nothing before the user says yes to that list.** "Update my plugins" starts this step, and is not that yes.
2. **Run only the commands under `ACTION`, in order.** Do not write them from memory. For a local clone, the `git pull --ff-only` has to come before the update.
3. **Run the check again,** and report what it says.
4. **Tell the user to run `/reload-plugins` or start a new session.** Until then, this session keeps the old versions. Afterwards, the `restore` skill's section on reading the machine back lists what to check.
5. **If `wiki-engine` was updated,** offer its own `update` skill, which records the new release in the vault.

## 3. When a marketplace is not checked

The lookup never asks for a password or opens a keychain prompt. A private GitHub repository is tried over HTTPS and then over SSH, which works only with a key that needs no prompt. If neither works, check the network and the address of the marketplace. **Then run the check with `--refresh`,** since a failed lookup is not tried again until the interval ends. The session-start banner keeps its own lookup, and may repeat the failure until then.

A source type that `is not checked` can only be looked up by hand, at its own address.

**`no readable catalog`, `no folder`, `is a symlink`, a `damaged` file, version, or entry, and `could not be read`** mean that something in the marketplace has an unexpected shape. If the report also says that the marketplace clone is behind, a pull may fix it. Otherwise its owner has to, unless the reason names `known_marketplaces.json`, which is on this machine. It does not mean that a plugin was dropped, so do not offer an uninstall. **`not in known_marketplaces.json`** means that the marketplace was removed and its plugin was not: add the marketplace again, or uninstall the plugin if the user wants that. **`local error`** is this machine's own disk, and names the path.

**`compared with an earlier copy`** means that the lookup failed, and an older copy of the marketplace was on disk. There may be updates that it does not name, and the rest of what was compared that way is not counted as current. If a line shows a latest version older than the installed one, the plugin was updated after that copy was made, so ignore the line.

**A local clone with no upstream is never looked up, and the check does not say so.** When a release is expected and not shown, look at its entry in `state.json`, in the `plugin-updates` folder of the config directory: no `upstream` there means that nothing was looked up. A plain `git ls-remote` proves nothing, since it can sign in where the check does not.

## Settings

- `PLUGIN_UPDATES_INTERVAL`: seconds between lookups of one marketplace, 86400 by default. The comparison itself runs in every session, and an update made since the last lookup forces a new one.
- `PLUGIN_UPDATES_CHECK=0` turns the check off, also when it is run by hand. It then prints nothing, which does not mean that all is current.

**The hook must never run `claude`.** It uses only git and local files. After changing `check.py`, run `scripts/test-check.sh`, which needs no network.
