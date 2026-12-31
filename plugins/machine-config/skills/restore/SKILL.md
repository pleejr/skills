---
name: restore
description: This skill should be used to rebuild a machine's Claude Code configuration from a snapshot — a lost or replaced laptop, a fresh machine — and to read a machine back after any change to its wiring (a plugin update, a marketplace add, a relink, an engine adoption), because those tools report success over whatever they cannot see. Restores the saved config, points local marketplaces at their remotes, prints the steps only a person can do (SSH keys, gh auth, /login, MCP sign-in) and the clone commands, and ends by asking each wired component whether it works. Triggers: "I lost my laptop", "set up my new machine", "restore my Claude Code setup", "rebuild this machine's config", "cold start on a replacement", "did the restore actually work", "verify my config after the plugin update", "every skill loads twice after the update". Distinct from `snapshot` (saves and shares config FROM this machine) and from the plugin marketplace (which installs the skills). NOT a dotfiles manager, and NOT for restoring another boundary's snapshot onto this machine.
version: 2.0.1
summary: Rebuild a machine's Claude Code config from its snapshot, list what only a person can do, then ask each wired component whether it works — and read a machine back after any other change to its wiring.
---

# Rebuild a machine, then ask it whether it works

The scripts belong to `snapshot`:

```bash
S="${CLAUDE_SKILL_DIR}/../snapshot/scripts"
```

**Never restore one boundary's snapshot onto another boundary's machine.** It would bring in that side's paths, repository names, and memory settings.

## 1. Rebuild on a replacement machine

1. **Clone the config repo first.** It holds the list of everything else to clone. If SSH is not set up yet, that comes first, or clone over HTTPS.
2. **Look, then restore.** A new machine has no pointer to the config repo yet, so name it:

   ```bash
   export MACHINE_CONFIG_REPO=/path/to/config-repo
   "$S/restore.sh" --dry-run --from <old-host>
   "$S/restore.sh" --from <old-host>
   ```

   Without `--from`, it uses this hostname's snapshot, or the only one there is. With several, it refuses and lists them. **Ask which one.**
3. **Give the user the printed list of manual steps:** the SSH key, `gh auth login`, the `claude` install and `/login`, MCP sign-in, secret files, and submodules. **The restore is not finished until these are done.**
4. **Clone the listed repositories.** The commands are printed.
5. **Turn saving on:** `"$S/init.sh" "$MACHINE_CONFIG_REPO"`, with that path written out, since an `export` does not last between calls. Then always run `claude plugin install machine-config@pleejr`. **The restored settings can call the plugin enabled when it is not installed,** and `install.sh` then wires nothing. On a machine that will not have the plugin, first set `machine-config@pleejr` to `false` under `enabledPlugins`, then run `"$S/install.sh"`, and check that it says `wired` or `already present`. `removing the legacy wiring instead` means that nothing is wired.
6. **Verify again,** now that the repositories exist. The run inside step 2 came too early to mean much:

   ```bash
   "$S/verify.sh"            # exit 1 if anything is degraded; --quiet prints only problems
   ```

What the restore does along the way:

- **It keeps a dated backup** of each file it overwrites, and never deletes one it does not know. **Exit 4 means that some files were not restored,** because the backup or the write failed. It lists them last. Fix the cause and run it again.
- **It warns about most paths in `settings.json` that name another home directory,** though not in `--dry-run`, and not for a path inside a longer command. `verify.sh` does not find them all either. Look for them yourself, and fix each line that names another home, or the hooks point at nothing: `cd "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" && grep -rnE '/(Users|home)/' settings.json skill-config.env skill-sources skill-state CLAUDE.md bin hooks 2>/dev/null`. A wrong `REPOS_DIR` in `skill-config.env` makes the next save record no repositories.
- **It points local marketplaces at their remotes,** with `autoUpdate` on. To do only that, run `"$S/remote-marketplaces.sh"`, with `--check` or `--dry-run` to look first. A `directory` marketplace runs whatever one checkout happens to hold. To keep one local, set `MC_KEEP_DIRECTORY_MARKETPLACES=1`. For development, use `claude --plugin-dir`.

## 2. Judge by behaviour, not by files

A hook can be present, executable, and wired, find that the state it needs is missing, and exit 0. Only asking it shows that. `verify.sh` finds what to ask from `settings.json` and the enabled plugins. **A degraded component is work to do, not a failed restore.** Report it as such.

## 3. Read the machine back after any other change

Plugin updates, marketplace adds, relinks, and engine adoptions report on what they touched and call it success. Afterwards, compare the machine with **every** source that feeds it. `C` is `${CLAUDE_CONFIG_DIR:-$HOME/.claude}`.

- **After a plugin update, restart before trusting it.** Until then, the loaded skill text, a hook, and a typed command can each come from a different release.
- **After `marketplace add`, read the entry again:** `jq '.extraKnownMarketplaces' "$C/settings.json"`. The add can drop `autoUpdate` without saying so, and `remote-marketplaces.sh --check` looks only at local ones.
- **After an install or relink, and whenever skills load twice,** compare `$C/skills/` with the skills of every enabled plugin, in all marketplaces. A linker knows only its own, and reports `already linked` over a clash.
- **A file that is installed once is never upgraded.** Compare it by checksum with the shipped copy, on each machine.
- **Recognize a wired entry by a marker inside it, not by its path.** A plugin's path changes with each release.
- **Enabling a plugin does not fill a slot that allows only one.** No plugin can provide `statusLine`, so it must be wired by hand.

## 4. Make a skill checkable

A skill with lasting state should be able to say whether it works. In the script that `settings.json` points at, add the exact comment `# machine-config: selfcheck`, and accept a `selfcheck` argument that:

- takes no other input and **changes nothing**
- prints one short line for each finding, starting with `ok:` or `degraded:`
- exits 0 when healthy, and with anything else when degraded

`verify.sh` calls only scripts with that marker, since running an unknown hook with a strange argument could do anything.
