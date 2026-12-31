---
name: handle-a-found-credential
description: This skill should be used when a live credential turns up where it should not be — a token in launch-template user_data or a config file, an API key in a build log, a password in a repository or a Jenkins job, an unknown key on an account — to find out how far the exposure goes before acting on it. Lists every credential on that identity and not just the one found, reads its scopes to learn what it can reach, captures the evidence before a revoke destroys it, revokes the credential and the access behind it separately, and redacts the report so that it is not a second leak. Triggers: "there's a token in this config", "found a hardcoded secret", "this key is in plaintext", "how bad is this exposure", "what can this token actually reach", "what's the blast radius of this key", "how do I report this without leaking it again". Distinct from `scope-a-grant-from-observed-use` (designs what a principal SHOULD hold), `diagnose-denial` (a refusal; here the credential works), `security-review` (reads a diff, never touches a live secret), and `audit-the-instrument` (a suspect result). NOT for choosing a secrets manager, NOT for a credential already rotated and confirmed dead, and NOT for scanning when nothing has been found.
version: 2.0.0
summary: Handle a live credential found where it should not be — list everything on the identity, read what it can reach, capture evidence before revoking, revoke the key and the access separately, and redact so the report is not a second leak.
---

# Handle a found credential

Two urges make this worse. Revoking at once destroys the only evidence of what the credential could reach. Writing it up quickly leaks it again. The find is one sighting of an identity whose reach is still unknown, so measure that reach first.

**If someone is abusing the credential right now, revoke it first.** The automation it belongs to is not abuse. Then say in the report which evidence was given up for speed.

**Never print, paste, or quote the value,** in a command, a message, or a report. To refer to it, use its length, its type, or the first four characters of a key id.

## 1. List everything on the identity

Ask the identity's own authority for its full list, not the place where the credential was found:

- the account's token page or the app's key list
- `aws iam list-access-keys --user-name <user>`
- `authorized_keys` on every host it can reach

**Treat a number from a document as a minimum.** "One token on this account" means one was found once. Read it again live.

**Name what was covered and what was not.** "No other keys" is a finding only with the places searched, and with a reason why a missed key would have shown up there.

## 2. Read what it can reach

**Do this before stating any severity.** Where a credential sat says nothing about what it can do. One filed for two years as a build token can hold organization admin.

| Credential | Read |
|---|---|
| Token | the identity endpoint, and the scope header it returns |
| AWS key | its principal's attached **and** inline policies, since an inline policy can undo an exclusion in a managed one |
| App or service account | its permissions, and the resources it is installed on, often wider than what was requested |

Two more facts can change the ranking:

- **What runs where it sits.** On a host that builds untrusted pull requests, anyone who can open one can use the credential.
- **Who already has the same access another way.** That changes the fix and not the exposure.

## 3. Capture the evidence before revoking

Revoking cannot be undone, and takes the evidence with it. Save the name, scopes, created date, last-used date, and where it is installed. It takes seconds, and without it "what could it reach" can never be answered.

**Check what the platform will stop showing.** Some providers list no tokens, sessions, or security events for an account, and smaller plans may have no audit log. If it matters whether the credential was used, answer that now, while someone still holds the account.

## 4. Revoke the key and the access separately

Revoking the key can leave the identity with its access: still in the group, still a collaborator, still holding the role. The reverse also happens. Removing the grants that a record names can change nothing, because the same access arrives through a team nobody listed.

So list both, revoke both, and **measure the result after the change** instead of assuming it. Two checks make that reading trustworthy:

- Does an organization-wide default give the same access?
- Is the identity a direct collaborator, or an indirect one?

**Warn people first where you can.** An unknown credential may be holding up automation nobody has identified, and the breakage will look unrelated.

## 5. Ask who can edit the code that reads it

A secret store prevents accidents: the value no longer appears in a config file, a diff, or a log. It does not stop a person. Anyone who can edit the job that reads the secret can print it in a form that masking misses, such as base64, reversed, or split across lines.

If the people who must not have the secret can edit what reads it, moving it is not a fix. Recommend one of these, and say which:

- **Take the edit right away** from the people who should not have the secret.
- **Remove the static credential,** in favour of an instance role, workload identity, or short-lived credential. This also makes later use traceable to a person.

Label a fix that only moves the secret as reducing accidents, not exposure.

## 6. Redact by region, never by name

A filter on names such as `PASS`, `SECRET`, `TOKEN`, and `KEY` prints every value whose name is not on its list, `SLACK_HOOK_URL` for one. A longer list has the same fault, and the output still looks handled.

- **Remove the whole block** that holds credentials, or print only shapes: the length, the kind of characters, the first four characters of a key id. Show the structure of a config, never its values.
- **Never build a list of trusted keys by searching** a channel, thread, ticket, or mailbox. An incident thread holds the attacker's key beside everyone else's. Build it from named keys, one line for each person you can name, and in the same step print a check that the known-bad fingerprint is **absent**.

## 7. Report

State each line, and mark any that could not be answered:

- **What it reaches:** the scopes and the resources, measured and not inferred.
- **Who could have read it:** everyone with read or edit access to the place, and whether that access is logged.
- **How long:** the created date against the earliest exposure, often the file's modification time.
- **What was revoked, and what access remains:** two lines, each measured after the change.
- **What can no longer be answered,** because something was revoked or deleted first. An unstated gap reads as a clean result.
- **Whether the fix removes the exposure, or only the accident** (section 5).
- **What may break,** and who was told.
