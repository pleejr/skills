# Adapters

The inbox has three parts, and only the first two know a product by name.

| Part | File | Replace it when |
|---|---|---|
| Host | `scripts/inbox/hosts/herdr.py` | sessions run somewhere other than Herdr |
| Reader | `scripts/inbox/agents/claude_code.py` | the agent is not Claude Code |
| Board, server, and page | `board.py`, `server.py`, `page.html` | never, for a new product |

`scripts/inbox/model.py` defines both interfaces.

## A reader, for another agent product

Implement `exists`, `last_message`, `bookmark`, and `has_prompt`, then add the class to `READERS` in
`agents/__init__.py` under the name the host reports for that agent.

- Return `None` from `last_message` when the person spoke last, so the card disappears.
- Set `Message.dialog` when a question or approval is open, since typed text would land in it.
- `has_prompt` confirms an answer: is this text recorded as the person's prompt after the bookmark?
- `closing_step` is optional. It gives the command that closes a session: `DISTILL` until its notes are
  recorded, then `EXIT`. An exit is confirmed by the session leaving the host, not by `has_prompt`.
- Change `Message.id` whenever the session says something new. The board refuses an answer whose
  id is out of date.
- Leave out subagent messages, tool results, and text the harness adds.

## A host, for another place sessions run

Implement `sessions()`, `send(session_id, text)`, and `focus(session_id)`, then add the class to
`HOSTS` in `hosts/__init__.py`. Start with `decision-inbox start --host <name>`.

- Map every state to `WORKING`, `WAITING`, `BLOCKED`, or `UNKNOWN`. Only `WAITING` takes an answer.
- Raise `HostError` when nothing was typed, and `HostUnsure` when that is unknown. The first is
  shown to the person as not sent, the second as not confirmed.
- `send` must arrive as the person's own prompt. A channel that marks it as coming from another
  agent will be refused by the session.

## Another writing style

`cards.py` turns the closing message into a question and options. An agent that asks in another
shape needs a new pattern there; without one its message still shows as "Finished or idle", with a
reply box.
