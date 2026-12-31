---
name: design-the-probe-before-you-run-it
description: This skill should be used when someone is deciding HOW to check something and the check has not run yet — picking the command that will confirm a state, writing a verify step into a runbook, proving an alarm fires, testing a failover, waiting for a transition, or taking a before-and-after measurement. Works out what the proposed check can and cannot tell apart: whether it CHANGES what it measures, answers at the LAYER the question is about, can see the transition in time, POLLUTES the statistic it writes to, passes because of a fallback, and still has a baseline to compare with. Use it even when the command is already named and the answer looks obvious. Triggers: "how should I verify it", "how do I confirm this took effect", "will running <cmd> tell me whether it worked", "is <cmd> a good check that this is routing", "my automation waits for it to go offline, will that work", "I am about to change what this metric counts", "how do I prove this alarm fires", "design a probe for", "I want to test the failover". Distinct from `audit-the-instrument` (a check that RAN), `prove-the-test-can-fail` (breaks a gate to see it go red), and `verify-the-change-is-in-effect` (a change already ACCEPTED). NOT for debugging a broken system, and NOT for interpreting a result in hand.
version: 2.0.0
summary: Decide what a check can and cannot tell apart before running it — whether it changes, pollutes, or misses what it measures — and name the control that gives its answer meaning.
---

# Design the check before running it

Use this between choosing a command and running it. The answer can never be better than what the command is able to tell apart, and care taken afterwards does not add what the check never had.

## 1. Ask seven questions

Most checks fail on one of these, and seldom on the one people worry about.

1. **Does it change what it measures?** If so, it is not a check. It is the change, run again.
2. **Does it answer at the right layer?** A control plane reports what it believes, and a client reports what it got. Ownership and configuration are different questions from reachability and content.
3. **Can the transition be seen in time?** A sampled state cannot show anything quicker than the sample, so waiting for it fails when the system is healthy and fast.
4. **Does the proof pollute the statistic?** A datapoint published to prove an alarm stays in that alarm's evaluation window.
5. **Could a fallback make it pass?** An end-to-end success proves that at least one path answered, never which.
6. **Can it ever return a positive?** A query for a signal the system never produces returns clean zeros for every input. Zeros everywhere are the sign.
7. **Is there still a baseline?** Once the change ships, the old condition can no longer be sampled.

## 2. Find a better check

| Problem | How to recognize it | Use instead |
|---|---|---|
| It changes the state | The verb is the one that made the change: `refresh`, `apply`, `restart`, `rotate` | The read-only form: `--list`, `--dry-run`, a status column, a state file |
| Wrong layer | A status field names a node, owner, or setting, and the question was reachability or content | A request at the client's layer: a connection to the port, a real `dig`, an HTTP fetch |
| The transition is invisible | It waits for a passing state such as `ConnectionLost`, `draining`, or `unhealthy` | Compare an identity before and after: boot time, process start time, serial, generation number |
| It pollutes the statistic | It writes to the metric, log, or counter the alarm reads | Set the alarm's state directly (`set-alarm-state`), or use a disposable copy. Both prove delivery |
| Several paths | Two routes are live and only the outcome is measured | Record the path each attempt took, pick a target with one route, or remove the others where failure is cheap |
| No possible positive | Zero for every input, age, and filter | Run the same call on a population known to contain the signal |
| The baseline is gone | The change shipped before the measurement was built | Take a rough reading first. A rough "before" is worth more than a careful "after" alone |
| Several variables | Tool, hostname, and address all differ between the failing and passing case | Change exactly one, and say which |
| Nothing is happening | The system is idle, so watching shows nothing | Generate the traffic at a stated rate, and report that it was synthetic |

## 3. Name the control

A control is a reading that would come back differently if the check were broken.

- **For a negative:** a matching population known to contain the signal, queried the same way, in the same account, at the same moment. Without it, ten minutes of empty reads fit a delay, a wrong tag, a failed registration, and a broken check equally well.
- **For a positive:** a target the grant, tunnel, or service does not cover, which must fail. A check that succeeds everywhere shows nothing.
- **For a before-and-after:** the earlier reading, with its population, written in the pull request and not left in a terminal.

## 4. Take care with checks in documents

A weak check in a runbook misleads every reader, and each knows less than its author.

- **State what a success rules out.** If the check would pass with the mechanism switched off, choose another. If readers will use the weak one anyway, say on the page that it proves nothing.
- **Record where the reading was taken.** `curl` from a laptop is not evidence about a phone.

## 5. Run it safely

- **Trip a guard that refuses; never one that only delays.** A refusal stops the operation. A delay lets it succeed later.
- **Do not work around a refusal to get a baseline.** If the reading needs the operator's own hands, say so and name the decision it would change. If it changes none, say that and move on.

## 6. Report

Give these in order:

1. The question, at the layer it was asked.
2. The check, as a command that can be run.
3. The control, and what it returned.
4. What a pass rules out, and what it does not.
5. What the check cannot tell apart, stated as a gap.

Once the command has run, this skill is finished. Use `audit-the-instrument` on the result.
