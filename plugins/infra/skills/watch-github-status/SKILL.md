---
name: watch-github-status
description: This skill should be used as soon as a `git push`, a `git fetch`, or a `gh` call to GitHub fails server-side — HTTP 500, 502, or 503, or "remote: Internal Server Error" — whether or not anyone has said GitHub is down, and whenever GitHub looks broken while work depends on it: Actions runs stuck queued or never starting, webhooks not reaching Atlantis or release-please alongside another GitHub failure, pull requests that will not load or merge. Confirms the outage against githubstatus.com, names the blocked work, keeps one Slack thread current for the org, polls every 20 minutes in the background, and reports when the GitHub services the work needs are clear. Triggers: "is GitHub down", "remote: Internal Server Error on every push", "git push keeps failing with 502", "Actions jobs are stuck in queued", "GitHub is down and the Atlantis plan never started on my pull request", "watch githubstatus until it's fixed", "let me know when GitHub is back". Distinct from `diagnose-denial` (a refusal: 401, 403, permission denied) — this covers GitHub failing to serve at all. NOT for a non-GitHub or GitHub Enterprise Server remote, one workflow failing on its own code, an offline self-hosted runner, a merge held by branch protection, a 404 on a repo, rate limiting, or an AWS outage.
version: 2.0.0
summary: Confirm a GitHub outage against githubstatus.com, announce it in one Slack thread kept current until recovery, name the work it blocks, poll in the background, and report as soon as that work can go on.
---

# Watch GitHub's status while work is blocked

An outage looks like a local fault: a push fails, a workflow stays `queued`, a plan never starts. Retrying either fails again or half succeeds and leaves something to untangle. So confirm that GitHub is the cause, then **leave the blocked work alone** until it can really go on.

**Watch only while something in hand is blocked.** This is never a standing monitor of GitHub.

## 1. Confirm that GitHub is the cause

**For a missing or stuck check, rule out the pull request first,** with `gh pr view <n> --json mergeable`:

- `CONFLICTING`: GitHub runs no `pull_request` workflow on a conflict. Resolve it and stop here. A `pull_request_target` workflow still runs, so for one of those, continue.
- `UNKNOWN`: read it again after 30 seconds, then continue unless it became `CONFLICTING`.

**Then check that the host is github.com:**

| What failed | How to find the host |
|---|---|
| A push | `watch-github-status --remote-host [<remote>]` in the repository |
| A fetch or pull | the same, with `--fetch` |
| A `gh` call whose error shows an address | `github.com` or `*.github.com` is GitHub; anything else is not covered |
| A `gh` call with no address in the error | the `--hostname` or `-R HOST/OWNER/REPO` value; else `GH_HOST`; else, inside a checkout, `watch-github-status --remote-host origin --fetch`; else github.com if `gh auth status` lists nothing else |
| Actions, webhooks, pull requests, or "is GitHub down" | nothing to check |

`--remote-host` exits 0 for github.com, 4 for another host, and 2 for no such repository or remote: then name the remote and run it again. It resolves SSH aliases, which the address alone hides. For another host, say that githubstatus.com does not cover it, and stop. If the host cannot be settled, say so and do not read the page.

**Then read the status page** for the components the failing work uses. A push needs only `Git Operations`:

```bash
watch-github-status --once --components 'Git Operations'
```

| Exit | Meaning | Next step |
|---|---|---|
| 10 | an outage touches this work | section 2 |
| 11 | only incidents that name no component are open | judge each by name, as below |
| 0 | the page reports nothing on these components | not a known outage; see below |
| 2 | a wrong component name or setting | fix it from the list printed, and run again. Never treat it as a reading |
| 3 | the page could not be read | check the local connection first; this is not evidence of an outage |

**On exit 11,** the incidents are unrelated only if **every** name points at a product the blocked work does not use, such as Copilot, Codespaces, Pages, Dependabot, or notifications. Then treat it as exit 0. Anything else counts as this outage: a name that mentions git, the API, Actions, pull requests, or webhooks, one that fits the symptom, or a vague title such as "Disruption with some GitHub services".

**On exit 0,** say so with the time of the reading, and start no watch. One retry is reasonable. After that, treat the failure as local: authentication, network or VPN, the runner, or the workflow. If several repositories or people are affected, the page may be late. Say that, and read it once more after ten minutes.

## 2. Announce it, then name what is blocked

**Announce first,** on exit 10 or an exit 11 that counts as this outage:

```bash
github-outage-announcer --start [--incident <id>]...
```

Pass `--incident` for each incident without a component that counts as this outage. Their ids: `curl -s https://www.githubstatus.com/api/v2/summary.json | jq -r '.incidents[] | "\(.id) \(.name)"'`. If the user already started a thread by hand, add `--thread <ts>`, and `--channel <id>` when it is in another channel.

It returns within ten seconds and posts from its own process. Report its first line, then move on. **Never post to Slack from the session, wait for the announcer, or read its posts.**

| Line | Meaning |
|---|---|
| `STARTED` | the thread is being kept current |
| `DEFERRED` | another session's announcer owns the thread; this call posted nothing |
| `NOTHING-TO-ANNOUNCE` | the page read clear by then; nothing was posted |
| `CONFIG-ERROR`, `START-FAILED` | say so and carry on; the announcement does not gate the rest |

`references/announcer.md` covers its settings, what it posts, and when it stops.

**Then list each blocked item with the component it needs:** the push, the merge, the queued run, the plan that a push should have started. Do not push, re-run, or merge again in a loop. Work that does not need GitHub carries on.

**If nothing in hand is blocked, stop here** with the reading, even when asked to "watch until GitHub is back". Say that nothing is blocked.

## 3. Watch in the background

Use the **Monitor** tool:

- `command`: `watch-github-status --watch --fresh --components '<the same list>'`
- `description`: `GitHub status: <components> — <the blocked item>`
- `timeout_ms`: `1800000`, the maximum

It polls every 20 minutes. The monitor expires after 30, so on each expiry start it again with the same command **without `--fresh`**, which keeps the timing.

**At each `BLOCKING` or `POSSIBLY-BLOCKING` line, make one read-only check of each blocked item.** Never push, re-run, or merge as a test:

| Item | Check | Working when |
|---|---|---|
| Push | `git push --dry-run --no-verify <remote> <branch>` | it succeeds, though this does not prove an upload will |
| Fetch | `git ls-remote <remote>` | it answers |
| Missing check, or an Atlantis plan | `gh pr view <n> --json mergeable,statusCheckRollup` | the check is `IN_PROGRESS` or `COMPLETED`, not `QUEUED`; for Atlantis, any status on the current head whose `context` is its own |
| Queued run | `gh run view <id> --json status` | it is `in_progress` or `completed` |
| Merge | none is safe | wait for `RESOLVED` |

- **An item that works comes off the list** and is resumed as in section 4. If it fails again, put it back, and start the monitor again without `--fresh`.
- **An item with a local cause after all** also comes off, and is handled as in section 1.
- **When the list is empty, stop the monitor** with TaskStop, whatever the page says.

**Report only changes:** a new status, a component that recovered, a new incident.

- `POSSIBLY-BLOCKING`: apply the exit 11 rule. If every incident is unrelated, treat the line as the all-clear, stop the monitor, and go to section 4.
- `FETCH-FAILED`: one is noise. After three in a row, say that the watcher cannot see the page.
- **The monitor ended without `RESOLVED`, and was not stopped or expired:** the watcher is broken. This is not an all-clear. Fix the command and start it again. Exit 127 means it is not on `PATH`; use `${CLAUDE_SKILL_DIR}/scripts/watch-github-status.sh`.

**The all-clear is strict.** GitHub marks components `operational` while an incident is still in *monitoring*, when the fix can still be rolled back. `RESOLVED` comes only when no open incident or maintenance touches the watched components and all of them are operational.

## 4. When it clears

1. **Report it:** the time, and the incident link from the last blocking line. If the work was unblocked first, say that the incident is still open and that the watch ended because nothing needs it now.
2. **Resume the blocked items in order,** skipping any that already landed. Check that each one lands: the push is on the remote, the run ran, the plan ran on the head commit. **GitHub does not resend a lost webhook by itself,** so a plan may need starting by hand (`atlantis plan` as a comment), or a workflow a re-run.
3. **Leave the announcer running.** It follows GitHub's recovery and not this session's. Run `github-outage-announcer --stop` only when the user asks.

If the session must end first, stop the monitor, and say that the watch is unfinished, with the last reading. **Never call an outage over from a reading that was not clear.**

## Limits

- The session only reads. It posts nothing, files no tickets, and retries nothing while GitHub is failing. Resuming the blocked items in section 4 is ordinary work under the usual rules. Only the announcer posts, and only after a confirmed outage.
- A clear page covers GitHub's public services, and says nothing about the organization's own runners, tokens, or network.
