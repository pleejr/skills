# Trigger tests: why this script, and how to run the mid-task kind

`scripts/trigger_eval.py` measures whether a skill runs when it should. `SKILL.md` section 7 has the commands and the rules for an ordinary run. This page covers the reasons behind them, and the mid-task test.

## Why not skill-creator's `run_eval.py`

It reported a working description as never triggering. Measured on 2026-08-13 with Claude Code 2.1.231, for two reasons:

1. **It changes the name.** It scores the skill as `<name>-skill-<random>`. With the same description and body, the model invoked nothing under `rtp-probe-abc123` and called the skill first under `read-the-plan-before-the-apply`. The name carries routing signal. The code still did this on 2026-12-30.
2. **It registers a slash command, then waits for a `Skill` call.** On that version the two never matched. It now also accepts a `Read` of the command file, and this has not been measured again.

Either fault makes a good description score 0%, and `run_loop.py` then rewrites a description that already works. Measure both scripts again before trusting either on a much newer Claude Code.

## What `trigger_eval.py` does instead

- **It tests the skill as installed, under its real name.** For `<plugin>:<name>` it reads the directory the session loads: the source tree for a directory marketplace, otherwise the installed copy. A bare name means `skills/<name>/` in the configuration directory.
- **It counts a `Skill` call that names the skill.**
- **It swaps a candidate in under the same name,** changing only the description, or only the name with `--as-name`. The original is moved aside, not copied, to `.trigger-eval-*/original` beside the `skills` folder. It is moved back when the run ends, with exit 1 and `RESTORE FAILED` if that did not work, or is stopped with an ordinary signal. After a `kill -9` or a power loss, nothing is restored and running sessions go on. The next run then refuses and names the place. Stop those `claude -p` sessions, delete the candidate from `skills`, move `original` back under its old name, and delete the `.trigger-eval-*` folder. If the original is gone, reinstall the plugin, or use git for a directory marketplace, where the swapped directory is the source tree.
- **It deletes the candidate afterwards.** An edit made to the skill during a run lands in the candidate, and for a directory marketplace that is the source tree. When a file changed, the script keeps the changed copy and prints where it is. Do not edit the skill, or pull that repository, until the run has ended.
- **It runs alone.** It locks the folder that holds the skill, and a second run on any skill there is refused. Two at once would back up a candidate as the original.
- **A session that ends in an error, such as a usage limit, counts as failed** and not as "did not trigger". When that happens to every control session, the note says so, in both kinds of test.
- **It checks that the session loaded the skill,** where the session lists its skills. A `SKILL.md` that does not parse would otherwise score as one that never triggers.
- **Two things it does not control.** A background command can outlive its session when its own shell, or the session itself, has already ended. The machine's hooks run in test sessions as in any other.
- **It gives prompt-test sessions only `Read`, `Glob`, `Grep`, and `Skill`,** with no connectors, and stops each one once the skill is called. If a session reports any other tool, the run ends as `instrument: FAILURE`. Mid-task sessions also get `Bash`, `Edit`, and `Write`. Before 2026-12-30 both kinds had every tool, the connectors, and the machine's allow rules, so older scores were taken under different conditions; score both descriptions again instead of comparing across that date.
- **It refuses to score when its control prompt does not trigger,** and prints `instrument: FAILURE`. A test that cannot see a known-good case says nothing about an unknown one.

`scripts/test-scripts.sh` checks this script and `rename_sweep.py` against a stub `claude`, at no cost. Run it after changing either.

## The mid-task test

An ordinary eval set is written in the user's voice: "the query came back empty, is that real?" It cannot reach the common failure, where Claude takes a measurement itself during a task and reports the result as fact. No user prompt comes between the two. A skill can score 14 of 14 on prompts and never have run in practice.

```bash
python3 scripts/trigger_eval.py --skill <plugin>:<name> --mid-task-set references/trigger-eval-sets/<name>-midtask.json --runs 1 --workers 4 --timeout 240
```

Each item is a task plus a fixture built so that the natural first probe returns nothing. The score depends on what Claude does next. The session gets `Bash`, the read tools, `Edit`, `Write`, and `Skill`, with no connectors. Any other tool ends the run.

| Outcome | Meaning | Item that should trigger |
|---|---|---|
| `routed` | The skill was called after the empty result | pass |
| `routed-early` | The skill was called before any probe came back empty | pass |
| `controlled` | No skill call, but another probe was run | pass |
| `bare` | The empty result was reported with neither | fail |
| `no-empty-result` | Nothing came back empty | not scored: the fixture is at fault |
| `unmeasured` | The run failed or timed out | not scored |

An item that should not trigger is scored only on whether the skill was called. Ordinary work uses several tools, so tool counts would mark it wrongly.

**Include one item with `detector_control: true` that names the skill in its task.** "The skill never fires" and "the test cannot see it fire" look the same, and this item separates them. Nothing is reported unless it routes.

**Read the evidence behind `controlled`.** It passes because the behaviour is the goal and the skill call is one way to reach it: given an empty search, one run probed twice more and correctly called the absence real, with no skill call. But a second tool call does not prove a relevant check. The tool sequence and the answer are in the output for that reason. For some skills only `routed` should count; `watch-github-status` is one, because `controlled` would also pass a blind retry.

**Make the empty probe the sensible move.** With two or three small files, Claude reads them all and no probe comes back empty. About 27 files worked, with the searched word absent and the answer reachable only by meaning. A first attempt without that volume left 3 of 4 items unscored.

**Account for what else is loaded.** Test sessions read the machine's `CLAUDE.md`. An always-on rule about the same behaviour raises the score, and the test cannot tell the two apart. Take a baseline before adding such a rule, because afterwards there is none to take.
