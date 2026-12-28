---
name: watch-github-status
description: This skill should be used as soon as a `git push` or `git fetch` to GitHub, or a `gh` call, fails server-side — HTTP 500, 502 or 503, or "remote: Internal Server Error" — whether or not anyone has said GitHub is down, and whenever GitHub otherwise looks broken while work depends on it: Actions runs stuck queued or never starting, webhooks not reaching Atlantis or release-please alongside another GitHub failure, pull requests that will not load or merge. Confirms the outage against githubstatus.com, names the blocked work, starts a detached announcer that keeps one Slack thread current for the org, then polls every 20 minutes in the background and reports when no open incident or degraded component touches the GitHub services the work uses. Triggers: "is GitHub down", "remote: Internal Server Error on every push", "git push keeps failing with 502", "Actions jobs are stuck in queued", "GitHub is down and the Atlantis plan never started on my pull request", "watch githubstatus until it's fixed", "let me know when GitHub is back". Distinct from `diagnose-denial` (a refusal — 401, 403, permission denied — whose layer is unknown) — this covers GitHub failing to serve at all. NOT for a non-GitHub or GitHub Enterprise Server remote, a single workflow failing on its own code, an offline self-hosted runner, a merge held by branch protection, a 404 on a repo, rate limiting (403/429 with rate-limit headers), or an AWS outage.
version: 1.1.1
summary: Confirm a GitHub outage against githubstatus.com, announce it in one Slack thread kept current until recovery, name the work it blocks, poll every 20 minutes in the background, and report when the watched GitHub services are clear or as soon as the blocked work can proceed.
---

# watch-github-status

A GitHub outage looks like a local failure from inside a session: a push fails, a workflow sits in `queued`, a pull request never starts its Terraform plan. The instinct is to retry, re-run or "fix" something — and every retry during an outage either fails again or, worse, half-succeeds and leaves a state to untangle later (a release-please PR built against a webhook that never fired, an Atlantis plan that never started because its webhook was lost). So the first job is to establish whether GitHub is the cause; the second is to stop touching the blocked work and wait for a real all-clear, not the first green-looking poll.

The skill exists for blocked work only. It starts when work in hand is found blocked and stops as soon as that work can proceed; it is never a standing monitor of GitHub. An open incident that is not holding anything up needs no watch.

The all-clear is strict on purpose. GitHub moves an incident to **monitoring** while components already read `operational`; the incident is still open and a fix can still roll back. Short of the blocked work proceeding (step 3), the watch ends only when no unresolved incident or in-progress maintenance names a watched component **and** every watched component reads `operational`. An open incident that names no component at all also holds the watch, until it is judged unrelated (step 3).

## The tool

`watch-github-status` (on the plugin's `bin/`; source `scripts/watch-github-status.sh`) reads `https://www.githubstatus.com/api/v2/summary.json`:

| Mode | Behaviour | Exit |
|------|-----------|------|
| `--once` | One reading, one line | `0` clear · `10` blocking · `11` possibly blocking · `2` config error · `3` fetch failed |
| `--remote-host [REMOTE] [--fetch]` | Resolve the remote's real host | `0` github.com · `4` other host · `2` no repo or remote |
| `--watch` | One line per poll every `--interval` seconds (default `1200`, minimum `60`); a `RESOLVED` line, then exit, on the first clear poll | `0` when clear · `2` config error |

Each reading line starts with the local time (argument and tool errors print without one), then one of:

- `CLEAR watched: … — overall: …`
- `BLOCKING degraded: <component>=<status> open: "<incident>" [<status>, <impact>] <link> maintenance: … untagged: …` — only the parts that apply.
- `POSSIBLY-BLOCKING untagged: "<incident>" …` — the only open incidents name no component.
- `CONFIG-ERROR …` — a watched name matches no githubstatus.com component (the line lists the valid names), the list is empty, or an argument, tool or state-file error.
- `FETCH-FAILED …`, `RE-ARMED next poll in N min`, or `RESOLVED — stopping the watch`.

**Untagged incidents.** Many GitHub incidents never get a component tag (Copilot, Dependabot, notifications), and a few get one only after the first update. Most are unrelated to git, PR or Actions work, but some are not ("Elevated 404s for GitHub App s2s tokens in git/API"). So `--once` reports them apart, as `11`, for a judgement by name, and `--watch` keeps treating them as blocking so it never ends early on an outage that has not been tagged yet.

**An unknown name is an error, never a clear.** Matching is exact, so a misspelled or renamed component would otherwise drop out of every check and read clear during an outage.

`github-outage-announcer` (same `bin/`; source `scripts/github-outage-announcer.sh`) keeps the organisation informed while the session gets on with its own work:

| Mode | Behaviour |
|------|-----------|
| `--start [--thread TS [--channel C]] [--incident ID]...` | Hands the work to a detached process in its own session and returns within 10 seconds with one line: `STARTED`, `DEFERRED` (an announcer already owns the thread; this call posts nothing), `NOTHING-TO-ANNOUNCE` (the first poll read clear), `CONFIG-ERROR` or `START-FAILED` |
| `--status` | Prints `RUNNING pid=…` or `NOT-RUNNING`, the thread, and the last log lines |
| `--stop` | Stops the running announcer, finishing any post already in flight, and waits for it to exit (`STOPPED`; `STOPPING` or `STOP-FAILED` exit 3); the thread stays open. The next `--start` resumes it while it is current — its last reading (before its first reply, its root post or last retryable first-reply attempt) is under three poll intervals old, or an incident it tracked is still open — and otherwise a new outage gets a new thread |

The detached process posts as the `devops_agent` bot (token from `SLACK_BOT_TOKEN`, else the keychain item `claude-slack-bot-token`, else `op read` of the 1Password reference `SLACK_BOT_TOKEN_OP_REF` in `skill-config.env`) to `GITHUB_OUTAGE_SLACK_CHANNEL` in `skill-config.env`; with no channel set it prints `CONFIG-ERROR` and posts nothing. It reads summary.json every 5 minutes (`GITHUB_OUTAGE_INTERVAL`, minimum 60 seconds) against the core component list, not the session's narrowed one, and posts:

- a root post: `*GitHub Outage* — <https://www.githubstatus.com|githubstatus.com>`;
- a first reply with `*Affected Services:*` (one bullet per affected service, its name in backticks, with its component status in brackets when the component itself is degraded; a service only an incident names has no brackets, one under maintenance reads `(maintenance)`; an incident that names no service is listed by its title) and `*Timeline:*` (one bullet per open incident: time, status, GitHub's latest update);
- one follow-up reply per poll that has a notable change — a watched component's status, an incident opening, changing status or resolving, maintenance starting or ending — each a timeline bullet with its time; a new GitHub update with no status change posts nothing;
- a closing `Resolved; all core GitHub services operational` bullet when every watched component reads `operational`, every tracked incident has resolved and no maintenance is in progress on a watched component, followed by `*Summary:*` — each affected service's total outage time with its first and last affected times, then the unaffected watched services at `0 min` — then it exits. A service counts as down while its component is not `operational` or an open incident names it, from the earlier of the component's last change and the incident's start; an incident that names no service is timed under its title. An end is the poll that saw it clear, so a total can run up to one interval long.

It never starts `claude`. One announcer runs per state directory, `${CLAUDE_CONFIG_DIR:-~/.claude}/state/github-outage/`: the running process holds an exclusive `flock` on `run.lock` for its whole life, which the kernel releases when it dies, so there is no stale lock to take over and sessions starting at once still yield one announcer. The once-only guarantee is per state directory, so set `GITHUB_OUTAGE_SLACK_CHANNEL` in one config directory on one machine; a config directory without it gets `CONFIG-ERROR` and posts nothing. A watched component name githubstatus.com does not list is a `CONFIG-ERROR` on the first reading; one that drops out mid-outage keeps its last status and the operator is told. `GITHUB_OUTAGE_COMPONENTS` overrides the watched list and `GITHUB_OUTAGE_TZ` (else `USER_TIMEZONE`) the time zone. It stops after `GITHUB_OUTAGE_MAX_HOURS` (default 48) or on a Slack error that cannot succeed on retry (`not_in_channel`, `invalid_auth` and the like), and tells the operator through `GITHUB_OUTAGE_NOTIFY_CMD` about those and about three failed reads, posts, or readings in a row, never the channel; with that unset it only logs. Its log is `state/github-outage/log`. `scripts/test-github-outage-announcer.sh` drives it through an outage in dry-run mode (`GITHUB_OUTAGE_DRY_RUN=1`), which posts nothing.

**Watched components** resolve flag → env → config → default: `--components 'A,B'`, then `GITHUB_STATUS_COMPONENTS`, then `GITHUB_STATUS_COMPONENTS=` in `${CLAUDE_CONFIG_DIR:-~/.claude}/skill-config.env`, then `Git Operations,API Requests,Pull Requests,Actions,Webhooks,Packages`. Names must match githubstatus.com's component names exactly; a `CONFIG-ERROR` line lists them. Narrow the list to what the blocked work actually uses — a push-only block needs `Git Operations`, not Actions.

## Steps

### 1. Confirm GitHub is the cause

**For a missing or stuck check, rule out the pull request itself first.** Read `gh pr view <n> --json mergeable`:

- `CONFLICTING` — GitHub runs no `pull_request` workflow on a pull request with a merge conflict. The cause is local: resolve the conflict and stop here. (A `pull_request_target` workflow still runs on a conflict, so if the missing check is one of those, go on below.)
- `UNKNOWN` — GitHub has not computed mergeability yet. Read it again after about 30 seconds; if it is now `CONFLICTING`, see above. Otherwise go on below: `--once` decides.

Then check the host, by what failed:

- **A `git` push or fetch** — run `watch-github-status --remote-host [<remote>]` in the repo, adding `--fetch` when a fetch or pull failed (no remote named: the remote a plain `git push`, or with `--fetch` a plain `git fetch`, would use). It reads that URL, never prints it, and resolves an SSH alias such as `github-work` through `ssh -G`, because the URL alone hides the real host. Exit `0` means github.com; exit `4` means another host — a self-hosted Git server or GitHub Enterprise Server, which githubstatus.com does not cover: say so and stop. Exit `2` means no repo or no such remote; name the remote.
- **A `gh` call** — if the error names a URL, its host decides: `github.com` or any `*.github.com` host (`api.`, `uploads.`) is GitHub; anything else is not covered. Many `gh` errors carry no URL (`gh: HTTP 502`, `non-200 OK status code: 502 …`); then the host is the `--hostname` or `-R HOST/OWNER/REPO` value, else `GH_HOST`, else — for a repo command inside a checkout — `watch-github-status --remote-host origin --fetch`, else github.com when `gh auth status` lists only github.com. If none of these settles it, say which host is unknown rather than reading githubstatus.com.
- **Actions, webhook, or pull-request symptoms, or a plain "is GitHub down"** — no remote to check; go straight on.

Then run `watch-github-status --once` with the components the failing work touches.

- **Exit 10 (blocking)** — the outage is real and touches this work. Go to step 2.
- **Exit 11 (possibly blocking)** — only untagged incidents are open. Read each name against the failing work. The reading is unrelated (treat as exit 0) only when every untagged name points only at products the blocked work does not use (Copilot, Codespaces, Pages, Dependabot, notifications). Anything else counts as this outage (go to step 2) — a name that mentions git, the API, Actions, pull requests or webhooks, one that matches the failure's symptom, and a generic title such as "Disruption with some GitHub services", which says nothing about scope.
- **Exit 2 (config error)** — fix the component names from the list the line prints and run it again; never treat it as a reading.
- **Exit 0 (clear)** — githubstatus.com reports nothing on those components. Say so with the reading's time. After a single failure one retry is reasonable; past that, treat the failure as local: authentication, network or VPN, the runner, the repo's own workflow. Do not start a watch: there is nothing to wait for, and a watch on a clear page ends on its first poll. The status page can trail an incident by minutes; if the failure is widespread (several repos, several people) and the page is still clear, say that and re-read once after ten minutes rather than concluding.
- **Exit 3 (fetch failed)** — the page itself is unreachable. That is not evidence of a GitHub outage; check local connectivity before anything else.

### 2. Name what is blocked, then stop touching it

**Announce first.** On an exit-10 reading, or an exit-11 reading counted as this outage, run `github-outage-announcer --start`, adding `--incident <id>` for each untagged incident counted as this outage (read it with `curl -s https://www.githubstatus.com/api/v2/summary.json | jq -r '.incidents[] | "\(.id) \(.name)"'`). If the operator has already started a thread by hand, pass its ts with `--thread <ts>` (the `p<digits>` segment of its permalink, a dot before the last six digits) so the announcer replies there, adding `--channel <id>` when that thread is not in the configured channel. The announcer adopts it on the first reading that is not clear; giving the thread it already holds resumes that thread (a fresh first reply if its last reading is stale, nothing if the page now reads clear), and replacing a different thread that is still current tells the operator. Report the first output line and move on; never wait on it, read its posts or post to Slack from the session. `DEFERRED` means another session owns the thread: this session posts nothing. `NOTHING-TO-ANNOUNCE` means the watched components read clear by the time it polled: nothing was posted. `CONFIG-ERROR` or `START-FAILED`: say so and carry on — the announcement is not this skill's gate. The announcer runs to GitHub's recovery on its own, whatever the session's watch does next.

If nothing in hand needs the affected components, report the reading and stop: start no watch. That includes a request to "watch until GitHub is back" with nothing blocked; say nothing is blocked and give the reading.

Otherwise list the work items the outage holds — the push, the PR merge, the queued workflow run, the Terraform plan (in Atlantis, for example) that a push should have started — each with the component it needs. Do not retry pushes, re-run workflows or re-merge in a loop while blocked; queue them for step 4.

Work that does not need the blocked components carries on (local edits, Terraform plans run from the CLI, Jira, AWS reads).

### 3. Start the background watch

Use the **Monitor** tool so each poll arrives as a notification while other work continues:

- `command`: `watch-github-status --watch --fresh --components '<the list from step 1>'` on the first arm, the same without `--fresh` on every re-arm
- `description`: `GitHub status: <components> — <the blocked item>`
- `timeout_ms`: `1800000` (the 30-minute maximum)

A monitor expires after at most 30 minutes, shorter than two polls. On each expiry notice, re-arm with the same command minus `--fresh`. The script records the time of each delivered reading in a state file keyed on the component list (under `$TMPDIR`) and waits out the rest of the 20-minute interval, so re-arming does not poll early; a poll killed mid-fetch is not recorded, so the next arm polls at once. `--fresh` on the first arm discards a stale file from an earlier watch on the same list. Re-arming is the only thing to do on expiry — the watch is not done until a `RESOLVED` line arrives or step 3 stops it.

On each `BLOCKING` line, report only a change (a new status, a component recovered, a new incident); an unchanged line needs no reply. On a `POSSIBLY-BLOCKING` line, only untagged incidents remain open: judge their names by the step-1 rule for exit 11. If every one points at a product the blocked work does not use, treat the line as the all-clear — stop the monitor with TaskStop and go to step 4 with that line's time. Without this judgement the watch runs on until an unrelated incident (notifications, Copilot, Dependabot) resolves, which can take hours.

**Stop as soon as the work is unblocked, whatever the page says.** At each `BLOCKING` or `POSSIBLY-BLOCKING` line, make one read-only check of each blocked item: `git push --dry-run --no-verify <remote> <branch>` for a push (it reads the remote's refs and sends nothing, so it cannot prove a pack upload will succeed), `git ls-remote <remote>` for a fetch, `gh pr view <n> --json mergeable,statusCheckRollup` for a missing check or an Atlantis plan, `gh run view <id> --json status` for a queued run. A merge has no safe read; it waits for `RESOLVED`. Never push, re-run, or merge to test. When an item's read shows it working (the dry run succeeds, the fetch answers, the check or run is `IN_PROGRESS` or `COMPLETED` — a check still `QUEUED` is not working; a commit status, which is what Atlantis posts, has `state` instead, and any entry on the current head whose `context` is Atlantis's means the webhook arrived), take it off the list and resume it as in step 4. If a resumed item fails again, put it back on the list and re-arm the watch without `--fresh`. When no blocked item remains, stop the monitor with TaskStop. If a step-1 local cause now shows for an item, take it off the list and handle it as in step 1.

On `FETCH-FAILED`, note it; a single failure is noise, three in a row means the watcher cannot see the page and should be said plainly.

**A monitor that exits without a `RESOLVED` line is a broken watcher, not an all-clear** (one stopped with TaskStop in step 3 excepted) — a `CONFIG-ERROR`, an exit code of `127` (the command is not on `PATH`; use `${CLAUDE_SKILL_DIR}/scripts/watch-github-status.sh`), or any other non-zero exit. Fix the command and re-arm.

### 4. On RESOLVED, or once the work is unblocked

- On `RESOLVED`, or a `POSSIBLY-BLOCKING` line judged unrelated, report the all-clear with its time and the incident link from the last blocking line. On an unblocked stop, report with the last reading that the work proceeds while that incident is still open and that the watch ended because the work no longer needs it.
- Resume the queued items from step 2 that have not already landed, in order, and check each one landed: the push is on the remote, the workflow ran, the plan ran on the pull request's head commit. GitHub does not redeliver a failed webhook on its own, so a push made during the outage may need its plan started by hand (`atlantis plan` as a comment) or the workflow re-run.
- If the session must end before `RESOLVED`, stop the monitor and say the watch is unfinished, with the last reading; never report an outage as over from a poll that was not clear.
- Leave the announcer running in every case: an unblocked stop or the session ending does not end GitHub's outage. Run `github-outage-announcer --stop` only when the operator asks.

## Boundaries

- The session itself is read-only: it reads a public status page and never posts to Slack, files tickets or retries work on its own — resuming in step 4 is ordinary work under the usual rules. The only post is the announcer's, to the configured channel (or the one given with `--channel`), and only after a confirmed outage.
- A clear githubstatus.com reading is evidence about GitHub's public services only; it says nothing about the organisation's own runners, tokens or network path.
