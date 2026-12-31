# Output styles: the rules behind `apply.sh`

`settings.json` holds only the **name** of the active style. Sharing that without the file it names would point other machines at nothing, so `apply.sh` installs the files from both stores into `output-styles/` in the config directory.

The config repo belongs to one boundary, and cannot carry a style between a work and a personal machine. The skills repo is used on both, so it can. That is also its limit: nothing in it may be specific to one boundary. The config repo is optional for styles, and required for settings.

## What it does with each style

| Case | Result |
|---|---|
| **In both stores** | refused, naming both paths. The stores reach different machines, so choosing one silently would follow the wrong copy from then on. Delete one |
| **Names a home path, or looks like a credential** | refused |
| **Local file this machine did not install, or edited since** | not overwritten. `--force` backs it up and takes the shared copy; `--promote` publishes the local one |
| **Identical to the shared copy** | adopted, and not counted as drift. This is how a machine looks after a restore |
| **Gone from every store** | reported, never deleted |

`.machine-config-shared-styles` in the config directory records what this machine installed. It is not committed. Without it, a shared update could not be told from a local edit.

## Promoting

A style is edited where it is used. Autosave then saves it under `machines/<host>/`, which no other machine reads, and the next `apply.sh` here refuses the file as a local edit. So the machine that improved a style stops getting updates for it, until it is promoted.

`--promote` runs the same guards on the way in, and refuses a name that is in both stores. It also records the local copy as installed by this machine. From then on the script may update it, or remove it when the `craft` plugin ships that style. So a promote that is undone in the store has to be undone in the record too.

## At session start

- **Styles are installed:** `session-apply.sh` runs `apply.sh --styles-only`. It backs up before overwriting, and uses no network and no git.
- **Settings are only checked:** `session-check.sh` runs `apply.sh --check --settings-only`. Rewriting `settings.json` is too much for a hook to do alone.
- **`RESTART` in the banner** means that the active style changed after this session read it. Restart before working under the old rules.

With the plugin, `session-hook.sh` runs both. Without it, they are links in `session-checks.d/`, which run in name order. **Keep the `zz-` at the start of `zz-machine-config-apply.sh`:** it has to run after the link that updates the store, or it reads the old copy.

## With the `craft` plugin on

Claude Code loads the skills store's styles itself, as `craft:<name>`, so `Briefing` becomes `craft:Briefing`. A second copy would list each style twice. `apply.sh` therefore stops copying that store. It removes a copy, with no backup, only if this machine installed or promoted it and nobody edited it since.

It prints the new name but **does not change `outputStyle`**, which may sit in a project's settings. An old name falls back to the default style with no error, and the session-start hook says so first.

## Exit status

0 clean, 1 drift with `--check`, 2 wrong usage, 3 something was refused. `--check` returns what the real run would, refusals first.
