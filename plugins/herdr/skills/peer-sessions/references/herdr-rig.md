# Fleet flags, layouts by hand, worktrees, and forks

## `spawn-fleet.py` flags

| Flag | Effect |
|---|---|
| `--placement split\|tab\|workspace` | where the fleet goes; default `workspace` |
| `--direction right\|down` | how panes split; default `right`, alternating from the third pane. Naming it turns the alternation off |
| `--focus`, `--no-focus` | move the interface to the fleet, or not. The default is no focus for `split`, and focus otherwise |
| `--per-group 1\|2` | sessions in each tab or workspace; default 2, ignored by `split` |
| `--prefix <name>` | label for new tabs or workspaces; default `fleet`, giving `fleet-1` |
| `--mkdir` | create a missing directory. Without it, a missing directory is an error |
| `--model <model>` | the model for every peer |
| `--claude-arg <flag>` | any other `claude` flag, repeatable. Join each part with `=`: `--claude-arg=--effort --claude-arg=high` |
| `--timeout <seconds>` | how long to wait for the peers; default 120 |
| `--permission-mode <mode>` | default `auto`. Never one that bypasses permissions |

**Use `--no-focus` while the user is typing,** or their next key goes into a peer's prompt. With `tab` or `workspace`, focus only ever moves to the first group. With `split` and `--focus`, it follows every new pane.

`split` needs `$HERDR_PANE_ID`, and gets too thin beyond three panes. `tab` needs `$HERDR_WORKSPACE_ID`.

## A pid the report does not show

**Find it before the teardown,** since closing a pane does not stop the `claude` inside. A peer stopped at the trust prompt has not registered yet. Read the pid from its pane, and check `argv` to be sure it is that peer before stopping it:

```bash
herdr pane process-info --pane <pane_id>      # foreground_processes[].pid and argv
```

## herdr's objects

A workspace holds tabs, a tab holds panes, and a pane holds one terminal, which may host an agent. Ids such as `wE`, `wE:t1`, and `wE:p4` are never reused. Only `herdr pane move` changes one: continue with `.result.move_result.pane.pane_id`.

Every pane has `$HERDR_ENV` (`1`), `$HERDR_WORKSPACE_ID`, `$HERDR_TAB_ID`, `$HERDR_PANE_ID`, and `$HERDR_SOCKET_PATH`. **Always pass `--current` or an id.** Without one, a command may act on whichever pane someone else has focused.

```bash
herdr pane current --current
herdr agent list
herdr api snapshot            # the whole layout in one call
```

## Build a layout by hand

`agent start` needs a pane that already exists and shows a prompt. One peer beside this pane:

```bash
herdr pane split --current --direction right --cwd /path/to/alpha --no-focus --env CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"
# → {"result":{"pane":{"pane_id":"wE:p4", …}}}
herdr agent start alpha --kind claude --pane wE:p4 -- --name alpha --permission-mode auto
```

**Give `--name` the same value as the herdr agent name.** It is the address that messages go to. On `agent_pane_busy`, try again for a few seconds.

Two peers in one tab:

```bash
herdr tab create --workspace "$HERDR_WORKSPACE_ID" --cwd /path/to/alpha --label fleet-1 --no-focus --env CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"
# → {"result":{"tab":{"tab_id":"wE:t3"},"root_pane":{"pane_id":"wE:p6"}}}
herdr agent start alpha --kind claude --pane wE:p6 -- --name alpha --permission-mode auto
herdr pane split --pane wE:p6 --direction down --cwd /path/to/beta --no-focus --env CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"
herdr agent start beta --kind claude --pane wE:p7 -- --name beta --permission-mode auto
```

`herdr workspace create` returns the same, with `.result.workspace` added. Split wide panes `right` and tall ones `down`; `--ratio` gives one more room.

**A new pane does not inherit this session's environment.** Its shell starts from the herdr server's. `spawn-fleet.py` passes on `CLAUDE_CONFIG_DIR`, `GH_CONFIG_DIR`, and a few more. By hand, pass each one that is set with `--env KEY=VALUE` on `pane split`, `tab create`, or `workspace create`, as above, or the peer may start with another account's settings. Leave out one that is not set. These values show in `ps`, so never pass a credential.

## Watch a peer, or hand it to the user

```bash
herdr agent get alpha
herdr agent read alpha --source detection --lines 40
herdr agent wait alpha --until idle --until blocked --timeout 120000    # pass both states
herdr agent focus alpha              # put the user in front of it
herdr agent attach alpha --takeover  # take the terminal over
```

If a reply was asked for by message, do not wait. End the turn.

## One worktree for each peer

```bash
herdr worktree create --cwd <repo> --branch <name> --no-focus    # a workspace with its own worktree
claude --worktree <name>                                         # claude makes its own
```

Read `herdr worktree help` first for the other flags.

## Fork one conversation into several peers

```bash
claude --resume <sessionId> --fork-session --name reviewer-a --permission-mode auto
```

The fork starts with the whole conversation and a new identity, and the original carries on. Without `--fork-session`, both share one id and collide. This is cheaper than writing one long brief several times.

A **session id** names a conversation on disk; the `uds:` address names a running process. `peer-addr.py --me` prints this session's id. A peer's is `agent_session.value` in `herdr agent get <name>`.

## Useful `claude` flags

`--add-dir` for a second directory, `--model` and `--effort` for cheaper workers beside one careful reviewer, and `--agent` or `--append-system-prompt` for a standing role.

## Anything else

Read `herdr --help`, `herdr <group> help`, or `herdr --skill`. **Never run bare `herdr`,** which opens the interface. **Never leave the arguments off a command that creates something:** `herdr workspace create` alone creates a workspace.
