# Adapters

The inbox has three parts, and only the first two know a product by name.

| Part | File | Replace it when |
|---|---|---|
| Host | `scripts/inbox/hosts/herdr.py` | sessions run somewhere other than Herdr |
| Reader | `scripts/inbox/agents/claude_code.py` | the agent is not Claude Code |
| Board, server, and page | `board.py`, `server.py`, `page.html` | never, for a new product |

`scripts/inbox/model.py` defines both interfaces.

## A reader, for another agent product

Implement `exists(native_id)` and `last_message(native_id)`, then add the class to `READERS` in
`agents/__init__.py` under the name the host reports for that agent.

- Return `None` when the person spoke last. The card disappears, which is how an answer is confirmed.
- Change `Message.id` whenever the session says something new. The board refuses an answer whose
  id is out of date.
- Leave out subagent messages, tool results, and text the harness adds.

## A host, for another place sessions run

Implement `sessions()`, `send(session_id, text)`, and `focus(session_id)`, then add the class to
`HOSTS` in `hosts/__init__.py`. Start with `decision-inbox start --host <name>`.

- Map every state to `WORKING`, `WAITING`, `BLOCKED`, or `UNKNOWN`. Only `WAITING` takes an answer.
- Raise `HostError` when the host refuses. Its text is shown to the person.
- `send` must arrive as the person's own prompt. A channel that marks it as coming from another
  agent will be refused by the session.

## Another writing style

`cards.py` turns the closing message into a question and options. An agent that asks in another
shape needs a new pattern there; without one its message still shows as "Finished or idle", with a
reply box.
