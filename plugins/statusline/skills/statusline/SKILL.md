---
name: statusline
description: This skill should be used to install, change, diagnose, or remove the Claude Code status line this plugin ships — the bar under the prompt that shows the model, directory, context use in colored bands, the 5-hour and 7-day usage windows, a spinner while shell work runs, how long the session has waited for the user, and an optional AWS SSO clock. Covers the wiring that enabling the plugin cannot do, what each part means, why a part is missing rather than broken, and how to give the bar back to an earlier script. Triggers: "install the status line", "wire up the statusline plugin", "my status line is blank", "why is there no ctx percentage", "what does the spinner in the status line mean", "the idle timer is stuck", "why is the sso segment red", "the sso countdown is wrong", "show my AWS SSO session in the status line", "turn the status line off", "put my old status line back", "point the status line at the new version". Distinct from `snapshot` (saves whatever settings.json says, this included) and from Claude Code's own `/statusline` command, which writes a new script. NOT for writing an unrelated status line from scratch.
version: 2.0.0
summary: Install, explain, fix, or remove the plugin's status line — context and usage in colored bands, running shell work, the idle timer, and an optional AWS SSO clock.
---

# Install and explain the status line

**Enabling the plugin is not enough.** Claude Code allows one `statusLine`, and a plugin cannot set it. `wire.sh` does that. The plugin's hooks bring only the idle timer and the repair after an update.

```bash
S="${CLAUDE_SKILL_DIR}/scripts"
"$S/wire.sh" status       # what is wired now
"$S/wire.sh" wire         # use this status line, refreshed every second
"$S/wire.sh" unwire       # put back what was there before, or remove the key
```

- **Run `status` first.** If another status line is set, `wire` replaces it and saves it, and `unwire` restores it. **Tell the user which script will be replaced before running `wire`.**
- **To change the options** (`--padding 2`, or `--interval N`, where 0 turns the timed refresh off), run `unwire` and then `wire` with the option. On an entry that is already wired with the current path, `wire` ignores them.
- **An update moves the script's path.** A hook corrects it at the next session start, or `"$S/wire.sh" heal` from the new version's folder. In the session that did the update, `heal` is still the old copy, and changes nothing without saying so. `STATUSLINE_HEAL=0` turns off the hook and `heal` run by hand; `wire` still corrects the path, but it resets the options, so pass them again.
- The entry is recognized by the marker `CC_STATUSLINE=pleejr` in its command. An entry without it belongs to someone else, and only `wire` ever replaces it. Every write backs up `settings.json` first.

## What each part means

`Opus | repos | ctx 42% | 5h 12% | 7d 71% | sso 5h12m | ⠙ 2 running | ⏳ idle 3m07s`

| Part | Meaning |
|---|---|
| **ctx** | how full the context window is: green, amber from 70% (`distill soon`), red from 85% (`distill now`). Cut off and not rounded, so 84.9% stays amber |
| **5h**, **7d**, **spend** | subscription use, dim until the same amber and red bands. Sent only on a subscription, or through a gateway with a spend limit, and only after the session's first reply |
| **sso** | the AWS SSO clock, off by default; see below |
| **⠙ N running** | shell work this session started and that still runs. It clears itself |
| **⏳ idle** | how long the session has waited for the user |

## When a part is missing

**A missing part is a value that was not sent, not a fault.** Check in this order:

1. **The whole bar is blank:** `wire.sh status`. Another status line, none, or a stale path (start a new session) explains it.
2. **The model name is missing, and so are ctx and usage:** `command -v jq`. Nearly everything needs it, `wire.sh` too.
3. **No ctx, 5h, or 7d:** the host did not send the field. For the usage windows, wait for the first reply. If the input that Claude Code gives the script has no `.context_window`, that version of Claude Code does not send it.
4. **The idle timer is stuck:** the plugin's `UserPromptSubmit` hook is not running. Check that the plugin is enabled, then that `${TMPDIR:-/tmp}/.claude-idle-start-<session id>` disappears when a prompt is sent.

## The AWS SSO clock

It appears only when both variables reach the session, for example from an `export` in the script that starts Claude Code:

| Variable | Value |
|---|---|
| `STATUSLINE_AWS_SSO_SESSION` | a name from an `[sso-session]` in `~/.aws/config` |
| `STATUSLINE_AWS_SSO_PROFILE` | a profile that uses it |
| `STATUSLINE_AWS_SSO_HOURS` | how long a login lasts; optional, default 8 |

| Shows | Meaning |
|---|---|
| A countdown | time left since the last login it knows of |
| Amber `login soon` | the last hour. It starts nothing, since logging in now would reuse the session and not extend it |
| Red `sso expired` | a live check failed. A sign-in failure or incomplete SSO settings turn it red, never a network fault. `aws` commands may still work for a while on cached credentials, which the check leaves out on purpose |
| Dim `sso ok` | the check passes, but the login time is unknown or older than the assumed length |
| Nothing | no login in date is known, and the latest check has not passed: there is no result yet, the network failed, the profile name is wrong, or `aws` is missing |

- **It checks every 5 minutes, and opens the browser when a check finds the session ended,** for the user to approve. That can be at once, if the session has already ended when the clock is turned on. Say so before turning it on. A missed prompt is not repeated, unless a network fault falls between two failed checks; the user runs the command shown in red.
- **If the countdown is wrong,** find out which of these it is:
  - The assumed length is wrong. Set `STATUSLINE_AWS_SSO_HOURS` to the real one.
  - It missed a login made elsewhere, since it notices one only when a check passes after one that failed. That cannot be corrected while the session lives. The next sign-in it sees puts it right.
- **To sign in by hand after the session has ended,** such as after a missed prompt: `"$S/sso.sh" login <session>`, which also starts the clock. **Have the user agree first, and never run it during a live session:** it would start the clock without extending the session. It prints nothing and exits 0 even when the sign-in fails, so check that `~/.local/state/claude-statusline/sso-login-<session>` changed.
- **To remove it,** unset the variables. Its files are in `~/.local/state/claude-statusline`.

After changing a script, run `scripts/test-wire.sh`. It uses no network, and writes only to a temporary directory.
