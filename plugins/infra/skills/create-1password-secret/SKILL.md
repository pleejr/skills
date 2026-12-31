---
name: create-1password-secret
description: This skill should be used when a new secret value — a password, API key or token, login, client ID and secret, or basic-auth credential — has to be recorded in 1Password, or when the user holds a secret that the session must not see. Opens a terminal pane to the right of the current Herdr pane and types the `op-new-secret` command there without running it. The user presses Enter, the script asks for the secret at a hidden prompt, checks it twice, creates the item, and prints its id and `op://` reference, never the value. Triggers: "save this secret to 1Password", "record the new credential in 1Password", "store this API key in 1Password", "put the client ID in 1Password", "I have the secret ready for 1Password", "add a 1Password item for this token", "keep a copy of this password in 1Password". Distinct from `handle-a-found-credential` (a leaked credential to bound and revoke) — this records a value someone was given on purpose. NOT for reading a secret (`op-secret.sh`), changing a value in an existing item, or writing a secret into AWS Secrets Manager or a service config, though its `op://` reference can feed that step.
version: 2.0.0
summary: Record a new secret in 1Password without the session seeing it — stage a prompting command in a new Herdr pane, typed but not run, and get back only the item's id and op:// reference.
---

# Record a secret the session must not see

The value must reach 1Password without entering this session. Two routes look right and are not. A `!` command or a Bash call has no terminal, so a hidden prompt returns empty. A value pasted into the chat stays in the transcript. So this skill opens a real terminal pane, types a command that holds no secret, and leaves the user to run it.

**Never ask for the value, and never put one in a command.** Everything the session types is already in the transcript, the shell history, and `ps`.

## 1. Settle the details

Take the vault, title, type, and notes from the work in hand. Ask only for what is missing, usually the vault.

- **Type:**
  - `password`: one opaque value, including a complete header or token.
  - `api-credential`: a key or token with a username or hostname.
  - `login`: a username and password with a URL.
  - `basic-auth`: a username and password for a service that wants the base64 `username:password` header. The script stores both forms.
- **Title:** what the value is and where it is used, such as `Payments prod API_CLIENT_ID_V2`.
- **Notes:** what uses it (the secret name or service), who supplied it, and the date. Never the value.

## 2. Stage the command

```bash
op-new-secret-stage --vault <vault> --title "<title>" --type <type> --notes "<notes>" [--username <user>] [--hostname <host>] [--url <url>] [--tag <tag>]
```

Pass every flag the type uses, with an empty value (`--hostname ''`) where there is none. Then the user sees only the secret prompt and the final `Create it? [y/N]`.

| Type | Flags needed besides vault, title, and notes |
|---|---|
| `password` | none; it takes no username, hostname, or URL |
| `api-credential` | `--username`, `--hostname` |
| `login` | `--username` (not empty), `--url` |
| `basic-auth` | `--username` (not empty, no `:`), `--hostname` |

The stager checks the arguments first, so a mistake shows here and no pane opens. Outside Herdr it prints the command for the user to run in their own terminal.

## 3. Hand over, then stop

Say this in one line, then end the turn:

- **Press Enter in the new pane first, and paste only at the hidden prompt.** A value pasted before Enter lands on the command line and in shell history.
- If the stager printed `focused: false`, click into the pane first.
- Clear the clipboard afterwards. This skill never touches it.

## 4. Confirm without the value

**Never read the staged pane** (`herdr pane read`, `wait-output`) once the command is typed. A paste in the wrong place would come into the transcript. **Never use `op read`, `--reveal`, or `op item get`,** which bring the value into the session. Use the item list, which holds no field values:

```bash
op item list --vault <vault> --format json | jq '.[] | select(.id == "<id>" or .title == "<title>") | {id, title, category, created_at}'
```

Once the user is done with the pane, close it with `herdr pane close <pane id>`, using the id the stager printed. Close no other pane.

## 5. What the user will see

1Password may ask the user to approve access. Then `op-new-secret` asks for the secret, hidden, and twice unless `--once` is passed. It then shows the item with only the secret's length, and waits for `y`.

- **It refuses** a value of more than one line, a control character such as Backspace, and invalid UTF-8. It warns about spaces at either end. To correct an entry, paste again.
- **It takes up to 65,536 characters** on one line. Store a PEM key or a JSON key file in the 1Password app by hand.
- **On success** it prints the item id and an `op://` reference for each hidden field. A `basic-auth` item has two: `credential`, the password, and `basic_auth_token`, without the `Basic ` prefix.

| Exit | Meaning | Next step |
|---|---|---|
| 0 | created | confirm as in section 4 |
| 1 | declined, or creation failed | after a failure, check the vault before retrying, since the item may exist |
| 2 | wrong arguments, or a value pasted before Enter | stage again; for a paste, see below |
| 3 | no terminal, or cancelled with Ctrl-D | run it in a real pane |
| 4 | the vault could not be opened | the 1Password desktop-app integration must be on, and the user signed in |
| 5 | the title already exists | choose another, or pass `--allow-duplicate`, which adds a second item and never edits the first |

## 6. Limits

- **The session cannot vouch for the value.** A wrong one shows up later, when the service fails.
- **One item per run.** Stage another pane for a second secret.
- **A value pasted before Enter is exposed.** It is on screen and in shell history, and characters such as `>`, `;`, or `&&` in it act at once. The script normally refuses the joined text. Tell the user to remove the history line and treat the value as exposed, which means replacing it.
