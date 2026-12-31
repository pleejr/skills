---
name: audit-the-instrument
description: This skill should be used when a check has already RUN and its answer is about to be believed or acted on — an empty query, a grep with no matches, a list missing the target, a clean pass, a watcher reporting success, a guard that aborted midway, or a count that moved between two readings. Audits the check before its answer: did it run at all, was the query read as intended, did it cover the right population, could the target exist at that time and in that checkout, and would a broken check have looked the same — then reports what was measured and what was not. Triggers: "the query came back empty", "grep found nothing", "it says it passed", "the check is green but", "audit this diagnostic", "is that a real negative", "did that check actually run", "the number went up after the fix", "which checkout did that run against". Distinct from `prove-the-test-can-fail` (breaks a subject to see a gate go red), `verify-the-change-is-in-effect` (an ACCEPTED change, nothing measured yet), `diagnose-denial` (a real refusal), and `scrutinize` (reads an artifact, runs nothing). NOT for debugging a system known to be broken, NOT for a check not yet run (`design-the-probe-before-you-run-it`), and NOT for a clean Terraform plan that disagrees with live (`settle-what-governs-an-attribute`).
version: 2.0.0
summary: Audit a check that already gave an answer — did it run, was the input read as intended, what population, time, and checkout did it cover, and could it tell a real result from a broken one — before anyone acts on it.
---

# Audit the check before believing its answer

A broken check returns the same shape as a working one: an empty list, a clean pass, a named verdict. Find out which it was before the answer is repeated as fact. `references/incidents.md` tells the story behind each rule; read a section when its rule seems not to apply.

Do this whenever the answer decides something, and above all when it is:

- **negative or green.** "Nothing found" licenses creating, deleting, and concluding, and a pass ends the investigation. Neither invites a second look.
- **from a guard that aborted a script.** The machine has already been changed (section 8).
- **about state something else was writing** at about the same time (section 4).
- **a number that moved** and is about to be reported as a result (section 6).
- **from a check written minutes ago** (section 10).

## 1. Did it run at all?

- **Confirm its tools exist.** The same exit code after the same time across different tests describes the harness and not the system. Six tests once ended with exit 137 at 20 seconds because `timeout` was not installed.
- **Look for proof of execution:** output, an artifact, a counter. A step that never ran is as silent as one that passed.
- **Test the wiring, not only the script.** A script run by hand can exit 0 while the real hook dies at the host's timeout.
- **Check which identity and parameters the run used,** not the job's defaults.

## 2. Was the input read as intended?

This is the most common failure. The pattern is valid but cannot match what it appears to match.

| Input | Reported | What happened |
|---|---|---|
| JMESPath `Topics[?TopicArn==x]` | `[]`, exit 0 | unquoted `x` is a field name, so it compared with null; write `'x'` |
| JMESPath `topics[]` on a `Topics` key | `null`, exit 0 | keys are case-sensitive, and a wrong one is not an error |
| `grep "[j]enkins.war"` | no match, "the service is gone" | the file was `jenkins-2.568.1.war`, and `.` matches one character |
| `sed 's/.*sec = \([0-9]*\).*/\1/'` | `361877` | the greedy `.*` ran to the last `sec = `, which was `usec` |
| a grep for one line of a group record | "the group is empty" | direct and nested members are on separate lines |
| `--terms "a b c"` on a comma-separated flag | `FRESH — no prior work matched` | it became one term; an open ticket existed |
| `set --` on a string that did not split | every path blocked | the port scan received empty arguments |

- **Print what was parsed, and try the pattern on a case known to match.** Comma lists, JMESPath, JQL, globs, regular expressions, and label selectors all fail silently.
- **Anchor a pattern or split on delimiters** when a key repeats, as in `awk -F'[=,]'`.
- **Use the tool's own resolver instead of a grep of its config.** `ssh -G` and `ssh -v` handle hashed, bracketed, and negated entries.
- **Doubt a named verdict most.** `[]` makes people ask whether the query was right. `FRESH` sounds like a judgement.

## 3. What population did it cover?

A correct query over the wrong set looks like a passing check. State the intended population, then confirm the query covered it.

- **Refs:** `origin/main` everywhere misses the open pull request that still carries the old value.
- **Copies:** a checkout behind origin describes a state that is gone.
- **Denominator:** "0 of 13" and "0 of the 5 that ran" are different findings. Always give it.
- **Index:** a long list without the target may be the wrong list. Ask the direct question, such as a principal's own memberships.
- **API traps:** a metric published under two dimensions returns `0 datapoints` when queried on one, and a datapoint cap can empty a period that is too small.

## 4. When did it run, and against which tree?

**Time**
- **Ask what writes the state, and whether the check ran after it.** Among ordered hooks or drop-in files, name order may be the only thing deciding this, so a rename can bring the fault back.
- **Date the answer.** Run a cheap check again before acting on an old one.
- **Do not just repeat the check.** A check that ran too early is blind each time, and the second pass looks like confirmation. Move it after the writer, or timestamp both.

**Tree**
- **Name the path or ref that was read, next to the answer.**
- **Ask whether the target could exist there.** An untracked file never appears in a worktree, and a branch cut from a stale ref hides existing work. `git check-ignore`, or the store's equivalent, separates "not present" from "cannot be present". Only the first is a finding.

## 5. Could it tell the difference?

Use two controls. A **positive control** is a case known to be true, which must be found. A **negative control** is an input that cannot exist, which must give a different answer. The second is usually skipped: a `404` for "not licensed" means nothing if an invented name also returns `404`.

- **Suspect a negative that is also the default** for malformed, unknown, or unauthorized input: `404`, `[]`, `null`, `0`.
- **A working fallback makes a pass meaningless.** Record which path each attempt took.
- **A fixture you wrote holds your assumption, not the producer's contract.** Ask what could be true of the other system so that this passes and production fails.
- **If the check cannot answer the question, write that down** as the result.

## 6. Did the number really move?

Four things can change between two readings, and only the real system is a result.

- **There was less to count.** A scan counts what is present, never what is missing. An image with 195 findings instead of 5,499 was the worse one, because it had lost packages it needed. Compare the inventories first.
- **The measure changed.** Before changing what a metric counts, record the old value and its population in the pull request. Record a zero as well.
- **The population changed.** A count belongs to one tree at one moment. Run the check on the other branch and cite the run, or mark the number as inferred and say what would settle it.
- **The collector never ran again.** Patch scans, compliance summaries, and inventories return the last stored value, however old. Select the timestamp with the number (`CaptureTime`, `LastExecutionDate`, `StateUpdatedTimestamp`). If it predates the event, the number is a baseline and not a result. Trigger a fresh collection where one exists.

An index built from other data can lag it. Confirm on the source, and read the index again later.

## 7. Is it a false green?

A false green can turn the truth around, not only delay it. A watcher once reported a reboot on its first poll, and six passes, against a host still shutting down.

- **Does it measure the property, or something one step short?** Comparing a snapshot with its source says nothing about the backup's destination.
- **Can it fail twice?** If entering the bad state makes the check pass, it warns once and never again.
- **Did the event happen?** A changed value is not enough. Require the expected intermediate state, then two reads that agree.
- **Read the body of the report.** It may contradict its own headline.

## 8. Did a guard stop a script by mistake?

A wrong check in the middle of a script turns a misreading into a half-made change.

- **Inspect the machine before running the script again.** The message describes the check, not what was already done, and a single-use credential may be spent.
- **Make a wait loop wait, with a limit.** Something inside must block, such as `sleep 1`. State the limit in time and print it: `waited 30s for <path>`.
- **Do not read `$?` after a pipeline** unless the last command is the one that matters. `cmd | grep -v noise; echo $?` reports grep's status. Capture it directly, or set `pipefail`.
- **Have the guard print the state it saw,** not only its verdict.

## 9. Report what was measured

```
verdict     <what the check claimed>
harness     <ran / partly ran / could not run — evidence>
input       <the pattern or query as parsed>
population  <what was covered, with a denominator>
when/where  <time relative to what writes the state; tree or ref read>
controls    positive: <known case> — negative: <impossible case, different answer>
not checked <what this could not reach>
finding     <confirmed | refuted | this check cannot answer the question>
```

**Name every check that did not run,** and never give a partial result a full check's label. Write `FRESH (content layer only)`, `blocked: <command>`, or `claimed, not verified`. "Presumably" marks a guess. Take most care when closing something: a reader of the closed record alone must learn what was not checked.

## 10. When you wrote the check

- **Print the parsed input and a count** beside every answer. A blank count is what exposed an empty file reporting four values as `ABSENT`.
- **Test the parser on a known string,** and abort if it fails.
- **State a negative in words:** "this is a NEGATIVE result, not a pass".
- **Log the value that failed a comparison.**
- **Raise an error on input it cannot tell from a valid query,** instead of answering.

## When this is the wrong skill

- **Nothing was measured; something was acknowledged** (`Apply complete`, `Merged`): `verify-the-change-is-in-effect`. Ask whether a green came from a check or from an acceptance.
- **A gate that has never failed, with no answer in hand:** `prove-the-test-can-fail`.
- **Access was refused:** `diagnose-denial`. That is for "denied", and this is for "nothing found".
- **An old answer read from a record:** only its age is in doubt, so measure it again.
- **The measurement holds and the system is broken:** this skill is finished; debug the system.
