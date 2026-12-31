# The two tools in detail

## `watch-github-status`

Reads `https://www.githubstatus.com/api/v2/summary.json`. The source is `scripts/watch-github-status.sh`.

| Mode | What it does |
|---|---|
| `--once` | one reading, one line; exit codes as in the skill |
| `--watch` | one line per poll, every `--interval` seconds (default 1200, minimum 60), then `RESOLVED` and exit 0 on the first clear poll. Exits 2 on a configuration error |
| `--remote-host [REMOTE] [--fetch]` | finds the remote's real host: 0 github.com, 4 another host, 2 no repository or remote. Never prints the address, which can hold a credential |

Lines begin with the local time: `CLEAR`, `BLOCKING`, `POSSIBLY-BLOCKING`, `CONFIG-ERROR`, `FETCH-FAILED`, `RE-ARMED next poll in N min`, or `RESOLVED`. In `--watch`, incidents that name no component count as blocking, so the watch never ends early on an outage that has not been tagged yet.

**Which components it watches:** `--components 'A,B'`, else `GITHUB_STATUS_COMPONENTS` in the environment, else the same key in `${CLAUDE_CONFIG_DIR:-~/.claude}/skill-config.env`, else `Git Operations,API Requests,Pull Requests,Actions,Webhooks,Packages`. Names must match the page exactly. An unknown name is an error and never a clear reading, since a misspelled one would otherwise hide an outage.

The time of the last reading is kept under `$TMPDIR`, one file for each component list. That is how a restarted watch waits out the rest of its interval. `--fresh` discards it.

## `github-outage-announcer`

It posts as the bot whose token it is given, and never as the user.

A separate process that keeps one Slack thread current until GitHub recovers. It never starts `claude`. The source is `scripts/github-outage-announcer.sh`.

| Mode | What it does |
|---|---|
| `--start [--thread TS [--channel C]] [--incident ID]...` | starts it, and returns one line within about ten seconds |
| `--status` | whether it is running, its thread, and its last log lines |
| `--stop` | finishes any post in progress, then stops. The thread stays open. Prints `STOPPED`, or `STOPPING` or `STOP-FAILED` with exit 3 |

**A thread's `ts`** is the `p<digits>` part of its permalink, with a dot before the last six digits. A thread given with `--thread` is taken over at the first reading that is not clear.

**A later `--start` continues the same thread** if its last reading is less than three intervals old, or if an incident it tracked is still open. Otherwise the new outage gets a new thread.

### What it posts

1. A first message, `GitHub Outage`, with a link to githubstatus.com.
2. A reply with the affected services, and a timeline of the open incidents.
3. One reply for each poll where something changed: a component's status, an incident that opened, moved, or resolved, or maintenance that started or ended. A new comment from GitHub without a status change posts nothing.
4. A closing `Resolved` line, with the outage time for each service. It then exits. An end time is the poll that saw it, so a total can be one interval too long.

### Settings

In `skill-config.env` or the environment:

| Key | Use |
|---|---|
| `GITHUB_OUTAGE_SLACK_CHANNEL` | the channel ID. Without it, nothing is posted |
| `GITHUB_OUTAGE_COMPONENTS` | the components to follow; the default is the list above, not the session's narrower one |
| `GITHUB_OUTAGE_INTERVAL` | seconds between polls (default 300, minimum 60) |
| `GITHUB_OUTAGE_MAX_HOURS` | when to give up (default 48) |
| `GITHUB_OUTAGE_TZ` | the time zone, else `USER_TIMEZONE`, else local |
| `GITHUB_OUTAGE_NOTIFY_CMD` | a command that tells the user, and never the channel, about problems. Without it, they are only logged |
| `SLACK_BOT_TOKEN_OP_REF` | the 1Password reference for the bot token |

The token comes from `SLACK_BOT_TOKEN`, else the keychain item `claude-slack-bot-token`, else 1Password.

**Set the channel in one config directory on one machine.** Only one announcer runs for each state directory, `${CLAUDE_CONFIG_DIR:-~/.claude}/state/github-outage/`, so a second machine with the channel set would post a second thread.

### When it stops

On recovery, after the maximum hours, or on a Slack error that a retry cannot fix, such as `not_in_channel` or `invalid_auth`. It tells the user about the last two, and about three failures in a row to read, post, or process. Its log is `log` in the state directory.

`scripts/test-github-outage-announcer.sh` runs it through an outage with `GITHUB_OUTAGE_DRY_RUN=1`, which posts nothing.
