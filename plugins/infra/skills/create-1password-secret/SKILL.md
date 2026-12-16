---
name: create-1password-secret
description: This skill should be used when a new secret value — a password, API key or token, a login, a client ID and secret, a basic-auth credential — has to be recorded in 1Password, and when the operator has a secret in hand that a session must not see. Splits a terminal pane to the right of the current Herdr pane and types the `op-new-secret` command there, by absolute path, without running it; the operator presses Enter, and the script prompts for exactly the fields that item type needs, hiding and double-checking each secret, then creates the item and prints its id and `op://` reference, never the value. Triggers: "save this secret to 1Password", "record the new credential in 1Password", "store this API key in 1Password", "put the client ID in 1Password", "I have the secret ready for 1Password", "add a 1Password item for this token", "keep a copy of this password in 1Password". Distinct from `handle-a-found-credential` (a leaked credential to bound and revoke) — this records a value someone was given on purpose. NOT for reading a secret (`op-secret.sh`), rotating a value inside an existing item, or writing a secret into AWS Secrets Manager or a service config, though its `op://` reference can feed that step.
version: 1.0.0
summary: Stage a prompting 1Password command in a new Herdr pane, typed but not run, so the operator enters a secret's values hidden and double-checked and the session only ever sees the new item's id and op:// reference.
---

# create-1password-secret

A secret the operator holds must reach 1Password without passing through the session. Two routes look like they work and do not:

- **A Claude Code `!` command or a Bash tool call** has no terminal, so a hidden `read` returns empty at once.
- **Pasting the value into the chat** puts it in the transcript, the one place it must never be.

So the value is typed into a real terminal pane, which the session opens and pre-fills but never runs.

## Procedure

1. **Settle the metadata from context, not by asking.** Read the vault, title, type, and notes from the work in hand: the ticket, the thread, the system the value is for. Ask the operator only for what context leaves open; the vault is the usual gap.
   - **type** — `password` for one opaque value, including a value that is already a complete header or token; `api-credential` for a key or token with a username or hostname; `login` for a username and password with a URL; `basic-auth` when the operator holds a username and password and the service wants the base64 `username:password` header (the script stores both).
   - **title** — what the value is and where it is used, such as `FanDuel prod FANDUEL_CLIENT_ID_V2 (SER-1214)`.
   - **notes** — the consumer (secret name, service), who supplied it, and the date. Never the value.
2. **Stage it:**

   ```bash
   op-new-secret-stage --vault <vault> --title "<title>" --type <type> --notes "<notes>" [--username <user>] [--hostname <host>] [--url <url>] [--tag <tag>]
   ```

   Pass every metadata flag the type uses, an empty one (`--hostname ''`) included (a login or basic-auth username cannot be empty); the stager's check refuses a staged run without them, so the only visible prompt is the closing `Create it? [y/N]`; the script asks for the secret first in any case. It splits right, waits for the new shell's prompt, types the command, and focuses the pane. The session never passes a value: the call carries metadata only, because anything in it is already in the transcript, shell history, and `ps`. Outside Herdr it prints the command for the operator to run in their own terminal.
   The stager runs `op-new-secret --check` with the same arguments first, so an argument error shows in the session and the pane is never opened.
3. **Hand over in one line:** the pane is staged; press Enter there first, then paste only at the hidden prompt (pasted before Enter, the value lands on the command line and in shell history). When the stager printed `focused: false`, say to click into the new pane first. Remind the operator to clear the clipboard afterwards; this skill never reads or touches it. Then end the turn. The session has nothing to do until the operator reports back.
4. **Read back without the value, and never from the pane.** Never `herdr pane read` or `wait-output` the staged pane once the command is typed: a mispaste on its screen would come into the transcript. Confirm the item from the item list, which carries no field values, by the id the operator reports or else by the title:

   ```bash
   op item list --vault <vault> --format json | jq '.[] | select(.id == "<id>" or .title == "<title>") | {id, title, category, created_at}'
   ```

   Never `op read`, `--reveal`, or `op item get`: each brings the value into the session.
5. **Close the pane** once the operator is done with it: `herdr pane close <pane id>`, using the id the stager printed. Close only the pane this skill opened.

## What the script does at the prompt

`op-new-secret` (`scripts/op-new-secret.sh`) refuses to start without a terminal (exit 3), needs the 1Password desktop-app integration (it runs `op` with no terminal input, so `op` never prompts there; without the integration the script exits 4), and stops if the vault already holds an item with that title (exit 5, `--allow-duplicate` to override). It prompts for the type's missing metadata visibly and for each secret hidden, twice unless `--once` is passed. It refuses a multi-line paste, control characters such as a typed Backspace, and invalid UTF-8, and warns on leading or trailing whitespace, the usual signs of a bad paste. A hidden entry takes up to 65,536 characters, past macOS's usual 1023-byte line limit; Backspace does not edit it, so paste again instead. Before writing it shows the item, with each secret given only as a character count, and waits for `y`. Values travel to `jq` and then to `op item create` on stdin, so no value is ever on a command line or in an environment. Before reading anything it opens the vault, which also triggers 1Password's authorization. A basic-auth item stores the password as `credential` and the base64 `username:password` token, without the `Basic ` prefix, as `basic_auth_token`. On success it prints the item id and 1Password's own `op://` reference for each concealed field.

## Boundaries

- The session never sees the value, so it cannot vouch for it. A wrong value shows up later, when the service that uses it fails, not here.
- One item per run. A second secret means a second staged pane.
- Accepted risk of "typed, not run": a value pasted at the shell prompt before Enter is shell input. It is on screen and in shell history, and shell syntax in it acts before the script runs: `>` writes a file (the pane opens in a private temporary directory, so not into a repo), `;` or `&&` runs a fragment as a command. A plain value joins the final `--staged` word and the script refuses it, telling the operator to remove the history line and treat the value as exposed. The hand-over says to press Enter first.
- After Enter, anything pasted before the hidden prompt is discarded. Every exit before the secret prompt that the operator did not choose (argument error, vault refused, duplicate title, unreadable item list) holds the terminal until Enter, so a late paste never reaches the shell. Exits the operator chooses (Ctrl-C, Ctrl-D, answering no) close at once.
- One line per secret. A multi-line value (a PEM key, a JSON service-account key) is refused; store it in the 1Password app by hand.
- Changing a value in an existing item is out of scope: `--allow-duplicate` adds a second item and never edits the first.
