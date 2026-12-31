# Peers that are not `claude`

A mixed fleet is worth it when the difference is the point: a second model reviewing the first one's work, or a tool that does one job better. For more throughput alone, use `claude` peers.

herdr starts many kinds of agent; `herdr agent help` lists them. **Messages between sessions are a `claude` feature.** Another agent has no socket, so `ListAgents`, `SendMessage`, and `peer-addr.py` never see it. That is not a fault. `spawn-fleet.py` starts `claude` only, so start the others by hand.

## Start one

```bash
herdr pane split --current --direction down --cwd /path/to/review --no-focus
# → {"result":{"pane":{"pane_id":"wE:p8", …}}}
herdr agent start reviewer --kind codex --pane wE:p8
```

The new pane has the herdr server's environment, not this session's. Add `--env KEY=VALUE` for what the agent needs, and never a credential.

Arguments after `--` go to that agent, so read its own help for them. On `agent_pane_busy`, try again for a few seconds.

## Drive it

```bash
herdr agent prompt reviewer "<brief>" --wait --timeout 120000
herdr agent wait   reviewer --until idle --until blocked --timeout 120000
herdr agent read   reviewer --source recent-unwrapped --lines 120
```

Tell the user about these differences, so that they do not look like silence:

1. **Nothing arrives by itself.** You wait or poll.
2. **You read the answer,** in your own context, and pay for its length. Ask for something short. If it must be long, have it written to a file.
3. **`--wait` does not mean finished.** It returns at the first `idle`, `done`, or `blocked`. If nothing changes within about five seconds, it returns `agent_prompt_stalled`.

The rules on authority are the same. Never send another agent an action that this session was denied.
