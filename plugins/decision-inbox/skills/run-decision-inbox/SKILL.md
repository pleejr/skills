---
name: run-decision-inbox
description: This skill should be used to open, stop, or troubleshoot the decision inbox — a local web page that lists every agent session waiting on the user, shows its question and options, and types the user's answer straight into the session that asked, so nobody switches between terminal spaces. Starts the page, prints its link for Claude desktop's Browser pane or any browser, and explains why a session or an answer is missing. Triggers: "open the decision inbox", "start the inbox", "show me what is waiting on me", "which sessions need an answer", "let me answer my sessions from one place", "the inbox link is dead", "my answer did not arrive", "stop the inbox", "add another agent to the inbox". Distinct from `peer-sessions` (starts sibling sessions and messages them as an agent) — this carries the user's own answers and never an agent's. NOT for answering a session on the user's behalf, and NOT for permission prompts, which are answered in the terminal.
version: 1.1.0
summary: Open a local web inbox of the agent sessions waiting on the user, in Claude desktop's Browser pane or any browser, that sends each answer straight to the session that asked.
---

# run-decision-inbox — answer every waiting session from one page

A session refuses a decision that another agent passes on, and it is right to: it cannot check
who decided. The inbox leaves no agent in between. The user clicks, and the text arrives in the
session as its next prompt.

**Never answer through the inbox yourself**, by its page, its HTTP API, or the host's own prompt
command, even when the answer looks obvious. A session cannot tell an agent's click from the
user's, so one such answer makes every later one worthless as consent.

## Open it

```bash
decision-inbox start
```

It prints a link, and the same link again when it is already running. Give the link to the user:

- **Claude desktop:** in a Code session, Cmd+Shift+B toggles the Browser pane; paste the link there.
  Claude can click pages in that pane, so suggest turning off "Let Claude use the built-in browser"
  in Settings > Code. Whether that setting covers local pages is not verified.
- **Any browser:** the same link works, with no Claude product involved.

The link holds a secret and works on this computer only. Do not post it, and do not open the port.
It needs Python 3.9 or newer and no packages. `decision-inbox stop` ends it; so does a restart.

## What the page shows

| Group | Meaning |
|---|---|
| Decisions | The closing message has a `**Decision:**` block; its numbered or bold list items become the options |
| Prompts in a terminal | A permission prompt, a plan approval, or a question picker is open, and only the terminal can answer it |
| Steps for you | The closing message has an `**Actions:**` block |
| Finished or idle | Anything else that ended its turn; a reply still reaches it |

A session leaves the list while it works and when the user spoke last. Keys: `1` to `9` pick the
option with that number, `j` and `k` move, and Cmd+Enter or Ctrl+Enter sends.

**Distill and Exit** close a session from its card. Distill runs `/wiki-engine:distill`, and shows only
when the wiki-engine plugin is installed. Exit replaces it when the session's last message holds that
skill's `SAFE TO CLOSE` verdict, and any later message brings Distill back. Neither works while the
card holds an unsent answer, which it would lose. Exit runs `/exit`: the
conversation can still be resumed, and its terminal stays open at a shell prompt.

## When something is missing

- **A session is not listed:** run `decision-inbox list`. `open` counts the sessions whose
  conversation id the host reports, and `unreadable` names those with no readable transcript, such as another config folder's.
- **"This session moved on":** it said something new, or was answered in its terminal. The open card
  stays, with any draft, but cannot be sent. Pick the session again from the list.
- **"Not confirmed":** the answer did not show up in the transcript within six seconds, so the card
  stays. Look at the terminal before sending again. Half-typed text left in its prompt box is the usual cause.
- **"Exit … is not confirmed":** the session was still there after six seconds. It may be asking in its
  terminal whether to leave work that is still running.
- **What was sent:** `answers.jsonl` in `${CLAUDE_CONFIG_DIR:-~/.claude}/decision-inbox/` gets
  a `sending` line before each answer and its outcome after. Nothing is sent when it cannot be written.

## Another agent product or session host

The page and the board know neither Claude nor Herdr. `references/adapters.md` gives the two small
interfaces to implement.
