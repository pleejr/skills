---
name: name
description: Name the current Herdr space after the work in progress, so that the sidebar says what each session is doing — a label of one or two words on the space itself (`OPS-642: Polling`, the ticket key and the service it touches, when the work is a Jira ticket), and a topic line of three or four words beneath it. Runs on request only, in one command, from the conversation already in hand. Also shows the current name, and puts back the space's original label. Triggers: "/name", "name this space", "rename the space", "update the space name", "set the space topic", "what is this space called", "clear the space name", "restore the space name". Distinct from the bundled `herdr` skill (which controls panes, tabs, and agents to do work) — this only labels the current space. NOT for renaming tabs or panes, and NOT for creating or closing workspaces.
version: 2.0.0
summary: Name the current Herdr space on request — a one or two word label and a short topic line, written from the conversation, with the original label kept for restoring.
---

# Name this Herdr space

A space called `General` says nothing about the session inside it. This gives it two strings:

- **Label:** one or two words for the area of work. It replaces the space's name. At most 32 characters.
- **Topic:** three or four words for the specific work, on a second line. At most 28 characters. It expires after 24 hours; the label stays.

```
SPACES
  ● Herdr Naming
      Design on-demand rename
```

Name a space only when asked, by the user or by a skill that calls this one. Write both strings from the conversation already in context. Do not read the transcript or start a subagent for it.

## Steps

1. **Check for Herdr:** `test "${HERDR_ENV:-}" = 1`. If that fails, say that this session is not inside Herdr, and stop. The command itself does nothing there and prints nothing.
2. **Check who shares the space:** `herdr pane list --workspace "$HERDR_WORKSPACE_ID"`. For every *other* pane whose `agent` is `claude`, read `terminal_title_stripped`, and choose a label that covers that work too.
3. **Write both strings,** by the rules below, and count the characters. Shorten one that is too long. The script would cut it, dropping whole words.
4. **Show both to the user** in one line, then apply them:

```bash
herdr-name set "<LABEL>" "<TOPIC>"
```

A `rename failed` line means that the space kept its old name, and `topic failed` that it kept its old topic.

## Writing the label

- **For ticket work, use `<KEY>: <Service>`:** the key exactly as Jira writes it, then the service or object the ticket is about, such as `OPS-642: Polling`. One word if possible, two at most, taken from the ticket's summary or its repository. If nothing stands out, use the key alone. **The key always comes first,** because other tools find a ticket's space by it.
- **For other work, name the area and not the current action:** `Herdr Naming`, not `Editing Script`. It should still fit several turns later. Prefer the subject to the activity: `Billing Auth`, not `Terraform Work`.
- Title case, with no punctuation at the end and no dash at the start.

## Writing the topic

- **Add something the label does not say.** Under `Herdr Naming`, write `Design on-demand rename`, not `Herdr naming work`.
- Sentence case, no full stop. With long words, use three.

## Showing and restoring

```bash
herdr-name show      # the label, the topic, and the saved original
herdr-name reset     # put the original label back and clear the topic
```

Nothing resets a name by itself. `reset` leaves the label alone in two cases, and says so:

- **More than one `claude` pane is in the space.** Another session is using that name.
- **No original was saved,** because this command never named the space from this config directory.

## If the topic does not show

The sidebar needs a row for it. Without one, `set` succeeds and `show` prints the topic, but the sidebar stays at one line. Offer this change to `~/.config/herdr/config.toml`, then run `herdr server reload-config`:

```toml
[ui.sidebar.spaces]
rows = [["state_icon", "workspace"], ["$topic"], ["branch", "git_status"]]
```
