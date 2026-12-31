---
name: write-hook
description: This skill should be used when writing, wiring, widening, or debugging a Claude Code lifecycle hook — a PreToolUse gate, a PostToolUse check, a Stop or SessionStart hook, a UserPromptSubmit injector, or a settings.json matcher. Tests it with a real captured payload on stdin, picks the event by what it can see, reads the matched command as TEXT before the shell expands anything, proves that it catches the case it must AND lets the near miss through, measures what a wider matcher NEWLY matches, and sends its output to whoever can act on it. Most broken hooks fail OPEN: they run, exit 0, and guard nothing. Triggers: "write a hook", "add a PreToolUse hook", "run this every time Claude", "why isn't my hook firing", "the hook exits 0 but should block", "my gate denies the wrong thing", "widen this matcher", "does this hook actually work", "hook payload on stdin", "should this block or just warn". Distinct from `prove-the-test-can-fail` (shows that an existing gate can go red), the bundled `update-config` (edits settings.json, never proves the hook fires), and `snapshot` / `restore` (back up and rebuild hooks). NOT for choosing between a hook and a skill, and NOT for a script that never runs as a hook.
version: 2.0.0
summary: Write a Claude Code hook that really guards something — test with a captured payload, choose the event by what it sees, match text and not intent, prove the catch and the near miss, and send output to whoever can act.
---

# Write a hook that really fires

A broken hook usually fails open. It runs, exits 0, and guards nothing, because its error path and its all-clear look the same. So ask what the hook does when it is wrong, and accept only a run against a real payload as the answer.

Hook behaviour changes between Claude Code versions. Facts here were checked against the documentation on 2026-12-30 (version 2.1.358). Confirm any you rely on at `https://code.claude.com/docs/en/hooks.md`.

## 1. Capture a real payload first

Claude Code sends the event as JSON on the hook's stdin. Wire this in place of the hook, work for one session, then build every test from the lines it saved.

```bash
#!/usr/bin/env bash
cat >> "${TMPDIR:-/tmp}/hook-payload.jsonl"
exit 0
```

```bash
./my-hook.sh < <(sed -n '3p' "${TMPDIR:-/tmp}/hook-payload.jsonl")
```

Payloads hold prompts and command text, so delete the file afterwards.

**Never let an interpreter read its program from stdin.** With `python3 - <<'PY'`, the program takes the place of the payload, `json.load(sys.stdin)` fails, and the error handler exits 0. The same goes for `sh -s`, `node -`, `ruby -`, and `jq -f -`. Put anything longer than a few lines in its own script file, or pass it with `python3 -c "$PYSRC"`.

## 2. Choose the event by what it can see

| Event | Sees | Exit 2 does |
|---|---|---|
| `SessionStart` | the source: `startup`, `resume`, and others | nothing; stderr goes to the user |
| `UserPromptSubmit` | the prompt | blocks the prompt |
| `PreToolUse` | the tool name and input, before it runs | blocks the call |
| `PostToolUse` | the call and its result | shows stderr to Claude; the tool already ran |
| `Stop` | the end of a turn, with the reply in `last_assistant_message` | makes Claude continue |
| `SessionEnd` | why the session ended | nothing; stderr goes to the user |

- **Read the final reply from `last_assistant_message`,** never from `transcript_path`. The transcript is written late, so a hook that reads it grades the previous reply and still passes its own tests.
- **Check `stop_hook_active` in a `Stop` hook,** so it does not keep a turn going on something that can never pass.
- **`PostToolUse` cannot undo anything.** Something that must be prevented belongs in `PreToolUse`.

## 3. Match text, not intent

A `PreToolUse` hook receives the command as Claude wrote it, before the shell expands it.

- **Variables stay unexpanded.** `git -C "$W" commit` contains the literal `$W`. A gate that resolves it against `cwd` looks in the wrong repository, and can deny a command for being where it is not.
- **`cwd` is the directory before the call.** A `cd` inside the same command is not in it. An earlier standalone `cd` is.
- **Flags move the target.** `git -C <path> checkout` gets past a hook that expects the path in a fixed place. List the forms and normalize before matching.
- **When writing a command that a hook will read,** use a literal absolute path from the start.

**Know how the `matcher` is read.** Letters, digits, `_`, `-`, spaces, commas, and `|` make a list of exact names. Any other character makes it an unanchored regular expression, so `Edit.*` also matches `NotebookEdit`. The handler's `if` field takes a permission rule such as `Bash(git *)`, but it is best-effort. Use permission rules for a hard deny.

**When widening a matcher or permission pattern,** run the old and new versions over the same corpus and read the difference. What it newly matches is the change, not the case that prompted it.

**Treat grep's exit 2 separately.** Exit 1 means no match. Exit 2 means the pattern was invalid, so nothing was checked, as happens when a built pattern gets an empty alternative such as `(~|)/`. Both print nothing. Keep one known match running through every built pattern.

## 4. Send output to whoever can act on it

| To reach | Use |
|---|---|
| Claude, at `SessionStart` or `UserPromptSubmit` | plain stdout, exit 0 |
| Claude, at other events that accept it | JSON `hookSpecificOutput.additionalContext`, exit 0. Plain stdout is not shown to Claude there |
| Claude, as a refusal | stderr with exit 2, or a JSON decision |
| The user, without an error heading | JSON `{"systemMessage": "…"}`, exit 0 |

- **Choose by who can act, not by importance.** A correction for Claude that interrupts the user spends attention on something they cannot fix.
- **For a verdict on a reply already sent,** save it to a file for that session at `Stop`, then add it to context at the next `UserPromptSubmit` and delete the file.
- **Do not repeat what the hook already adds every turn.**
- **If a gate is noisy,** find out whether it is wrong or only visible before loosening it.

## 5. Prove it before wiring it

Write the tests first, and run them on the final file from a throwaway directory:

1. **The case it must catch** is blocked, and the message names the right thing.
2. **A near miss** that only looks similar gets through.
3. **Whatever it already denied** is still denied after the edit.
4. **A known match** still matches every pattern.
5. **A broken payload** does what you decided it should do.

**Decide what happens when the hook itself fails.** By default a crash, a timeout, or a missing script lets the action through. That is right for a helper, which must not stop the session. For a gate, set `"onFailure": "block"` on the handler (version 2.1.295 or later), and test it by pointing the handler at a missing script.

Use `prove-the-test-can-fail` to show that an existing gate can go red.

## 6. Wire it, then check it live

- **A run by hand tests the command and not the hook.** Trigger the event in a real session, from the directory where the work happens, and read what the hook produced.
- **Mind the timeouts.** Command hooks get 600 seconds by default and `UserPromptSubmit` gets 30. All `SessionEnd` hooks share 1.5 seconds. A `timeout` in a settings file raises that, up to 60 seconds, but a `timeout` on a hook shipped by a plugin does not. For those, set `CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS`, or hand the work to a detached process.
- **In a plugin,** wire it in `hooks/hooks.json` with `${CLAUDE_PLUGIN_ROOT}`. A hook wired in both the plugin and `settings.json` runs twice.
- **Count the wiring.** Tools that add a group per event leave duplicates, mostly on events without a matcher. Check every event, not only the one just changed:

```bash
S="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
jq '[.hooks.<Event>[].hooks[].command | select(test("<fragment>"))] | length' "$S"    # expect 1
jq -r '.hooks | to_entries[] | .key as $e | [.value[].hooks[].command] | group_by(.) | map(select(length>1)) | .[] | "\($e): \(length)x \(.[0][0:80])"' "$S"
```

## 7. Never start `claude` from a hook without a guard

**A child session can fire the same hook again.** A `SessionEnd` hook that ran `claude -p` started about 13,700 sessions, because each child's exit started another.

A hook may start `claude` only if **all** of these hold:

1. It cannot run on an event that its child triggers.
2. It carries a re-entry marker: increment `CLAUDE_SPAWN_DEPTH`, and refuse above a small number.
3. It is limited in number, by a lock file or a count.
4. It ends, with no loop that queues itself again.

A `claude -p` started once by a person or by cron is fine under rules 2 to 4. Hooks that only run `git`, write files, or call `curl` need no guard.

## 8. Edit outside a repository that saves itself

If a scheduled job commits and pushes the repository that holds the hooks, saving a file publishes it, half-written or not. A clean `git status` there means the edit is already on `main`; `git log -1 --stat` shows the truth. Write and test the hook in a scratch directory, then copy the finished file in once. Correct a mistake with a new commit and never by amending, since the first one is already pushed.

## 9. Check

- [ ] The tests use a captured payload, and no interpreter reads its program from stdin.
- [ ] The event can see what is being checked.
- [ ] The tests cover literal `"$VAR"` text and flag forms.
- [ ] A wider matcher was compared old against new.
- [ ] The catch, the near miss, and the old denial are all proved.
- [ ] Failure behaviour was chosen, and tested.
- [ ] Output goes to whoever can act.
- [ ] It was checked in a real session, within its timeout, and wired exactly once.
- [ ] It cannot start `claude` without the four guards.
