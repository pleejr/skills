---
name: snapshot
description: This skill should be used to keep a machine's Claude Code configuration recoverable and shared — save the config directory (settings, hooks, statusLine, enabled plugins, the list of repositories to clone) into a git repo the user controls, check it for drift, and share preferences and output styles between machines. Sets up an automatic save at the end of each session and installs shared styles at the start; its scripts never start `claude`, and refuse anything that looks like a credential. Triggers: "back up my Claude config", "snapshot my settings", "make my config recoverable", "my config has drifted from its snapshot", "my config repo is stale", "sync my preferences between machines", "share my output styles between my laptops", "promote this output style", "what happens if this machine dies", "is my setup backed up". Distinct from `restore` (rebuilds a machine FROM a snapshot, and reads a machine back after a change) and from the plugin marketplace (which installs and updates the skills). NOT a dotfiles manager (Claude Code config only) and NOT a secrets manager.
version: 3.0.2
summary: Keep a machine's Claude Code config recoverable — saved to a git repo at the end of each session, scanned for secrets, with preferences and output styles shared between machines.
---

# Keep Claude Code's config safe

This saves what cannot be rebuilt from memory: hooks, statusLine, permissions, memory settings, and the list of repositories to clone. The scripts are here, and the data lives in a git repo the user owns, one for each boundary (personal, work). Those repos are never remotes of each other.

Run the scripts **for** the user instead of handing them commands to learn. `S` is this skill's own folder of scripts:

```bash
S="${CLAUDE_SKILL_DIR}/scripts"
```

## 1. Is this machine safe?

**Check before saying so.** A config repo nobody has committed to in months protects nothing.

```bash
"$S/backup.sh" --check     # 0 current · 1 the snapshot is stale · 2 refused, or no config repo
git -C <config repo> status --short --ignored -- machines/    # must print nothing but old backups
git -C <config repo> log --oneline @{u}..           # must print nothing, without an error
```

- **A 0 is not enough.** It compares files on this disk and says nothing about commits. The machine is safe only when all three are clean.
- **An error from the last one leaves the push unproven:** the branch has no upstream, and perhaps no remote. With a remote, check that the branch checked out holds only what should be published. Then run `git -C <config repo> push -u origin HEAD:<its default branch>` and check again. Another branch would leave a new machine with an old snapshot.
- **A line that starts with `!!`** is a file that `.gitignore` keeps out, so it is not saved. One that ends in `.bak.<date>` is a backup these scripts made, and does not count against the machine. Keep it.
- **No config repo:** say plainly that nothing is saved, and offer section 2.
- **The session-start note reports drift:** check again before acting on it. It is written once at the start, and another session may have saved since.

The repo comes from `$MACHINE_CONFIG_REPO`, else from the path in `machine-config-repo` in the config directory. **Never guess it.** A wrong guess saves into the other boundary's repo.

## 2. Set it up, once for each boundary

```bash
"$S/init.sh" /path/to/config-repo                # makes the repo and points this machine at it
claude plugin install machine-config@pleejr      # brings the hooks
"$S/backup.sh"                                   # the first snapshot; then commit it
```

Then give the repo a **private** remote and run `git push -u origin HEAD:main`, where `main` is its default branch, or losing the machine loses the snapshot too. From then on it runs by itself:

- **When a session ends,** `autosave.sh` saves, commits, and pushes if something changed. It runs detached, so closing the window does not stop it.
- **When a session starts,** a hook installs shared output styles, and warns about drift, a refused save, an unfinished merge that blocks the save, or a style it could not replace. **It says nothing about a commit or push that failed,** which section 1 finds.

On a machine without the plugin, `"$S/install.sh"` wires the save, and `--remove` undoes it. It adds the drift warning and the shared styles only when `session-checks.d/` exists in the config directory. With the plugin on, it only removes its own older wiring.

## 3. Two stores, with opposite rules

| | `shared/` | `machines/<host>/` |
|---|---|---|
| Goes to | every machine | only that machine's replacement |
| Holds | preferences such as `model` and `theme`, and `output-styles/*.md` | the whole snapshot, with hooks, statusLine, permissions, and the repository list |
| Written by | a person | `backup.sh` |

**Anything that names a path or a repository, or grants a permission, must not be shared, and must be restored.** `apply.sh` merges `shared/` into `settings.json` and leaves every other key alone. It refuses `hooks`, `statusLine`, `permissions`, `autoMode`, and `env` even when `shared/` holds them.

```bash
"$S/apply.sh" --check      # what would change
"$S/apply.sh"              # apply it: settings and styles (--settings-only, --styles-only)
```

Exits: 0 clean, 1 drift with `--check`, 2 wrong usage, 3 applied what it could **and refused something**. Report a 3, never as success.

## 4. Share an output style

Styles are files, kept in two stores:

| Store | Reaches |
|---|---|
| `<config repo>/shared/output-styles/` | every machine in one boundary |
| `<skills repo>/plugins/craft/output-styles/` | every machine that uses the skills repo, in **both** boundaries |

```bash
MC_SKILLS_REPO=<skills clone> "$S/apply.sh" --promote <name>                       # publish this machine's style
MC_SKILLS_REPO=<skills clone> "$S/apply.sh" --promote <name> --to skills|config    # choose the store
```

- **Edit a style, then promote it.** Autosave alone keeps the edit on this machine, and shared updates to that style then stop arriving here.
- **Always name the skills clone, as above.** A plugin install does not find it by itself, and then every style, even one that is already in the skills store, goes to the config repo, which never crosses the boundary. Read the `written to` line. If it names the wrong store, do not commit, and undo the promote as below.
- **Before a promote, copy the style to a folder outside `output-styles/`.** Then `diff` it with the shared copy, if there is one, and look at `git status` in that store: `--promote` replaces the shared copy without a backup. If the shared copy has work that the local one lacks, merge the two first.
- **To undo a promote,** put the store's file back, or delete it if it was new, **and** remove the style's line from `.machine-config-shared-styles` in the config directory. **Do both at once, before `/clear` or any new session:** with the line left in, the edited style counts as installed by the script, and the next start replaces or removes it. It leaves a `.bak.<time>` copy beside it. If that has happened, put that copy back after removing the line.
- A name that already sits in one store stays there, and a new name goes to the **skills** store. **Use `--to` only for a new name:** with an old one it puts the name in both stores, and `apply.sh` then refuses it.
- **Read a style before it goes to the skills store.** The guards catch home paths and credentials. They cannot see an employer's name, a ticket key, or a colleague's name.
- `--promote` does not commit. It prints the commands that do.
- **A local style that was edited is never overwritten.** It is refused, and there are three ways on. **Let the user choose for each one,** since the local copy is often the newer work:
  - keep it private: do nothing
  - publish it: `--promote <name>`
  - take the shared copy: `--force`, which keeps a backup
- **`--force` has no name to act on.** It replaces every style that is refused because its copy here differs, and applies the shared settings too, unless `--styles-only` is given. List them with `"$S/apply.sh" --check --styles-only`. Only when the user gives up **every** one of them, run `"$S/apply.sh" --styles-only --force`. Otherwise leave the styles they keep alone. For each one they gave up, back up the local file, then copy the shared file over it.

`references/output-styles.md` covers the other refusals, name conflicts, and what changes when the `craft` plugin is on.

## 5. Rules for the scripts

- **A refusal is never bypassed.** `backup.sh` exits 2 on anything that looks like a credential, because autosave pushes with nobody watching. Move the value to a file with mode 600 and run it again. If the pattern misses a kind of secret, widen `MC_SECRET_RE` in `lib.sh`. Never remove the check.
- **Autosave commits only this machine's folder.** Anything else in the config repo, such as a `shared/` edit, stays as it is, staged or not. During an unfinished merge or cherry-pick there, it saves nothing until that is finished, and the next session start says so.
- **Config is saved, and history is not:** no conversations, `projects/`, `sessions/`, telemetry, or caches. A skill's lasting on-or-off mode belongs in `skill-state/`, which is saved whole, together with `bin/`, `hooks/`, and `output-styles/`. A loose file is saved only if `MC_FILES` in `lib.sh` names it.
- **No script here may start `claude`,** not even `claude --version`. They run from session hooks.
- **The repository list** comes from `$MC_REPOS_DIR`, else `REPOS_DIR` in `skill-config.env`, else `~/Documents/repos`.

After changing a script, run its test: `test-apply.sh`, `test-autosave.sh`, `test-marketplaces.sh`, or `test-restore.sh` (which also covers `install.sh`). This repo runs no CI.

## 6. Write instructions for another machine

**Never write this machine's paths into a handoff.** Have the other machine find its own, and run the line here first:

```bash
C="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
S="$(jq -r 'first(.plugins | to_entries[] | select(.key | startswith("machine-config@")) | .value[0].installPath) // empty' "$C/plugins/installed_plugins.json")/skills/snapshot/scripts"
"$S/apply.sh" --check
```

Do not search the plugin cache for it, since that keeps every old release. Do not predict what `apply.sh` will do on a machine that cannot be seen. Have it run `--check`, and read the answer.
