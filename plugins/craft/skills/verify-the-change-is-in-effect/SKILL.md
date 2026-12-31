---
name: verify-the-change-is-in-effect
description: This skill should be used when a change has been ACCEPTED and is about to be treated as live — a green `terraform apply`, a merged pull request, a committed config file, an attribute that now reads `true`, or a `Login successful`. Reads the value back from the running system instead of the acknowledgment, names what could be holding the change back (a maintenance window, a launch-template version that was not promoted, a reusable workflow already resolved to an old commit, a credential read at process start), and reports what is in effect against what was only accepted. Triggers: "the apply succeeded but nothing changed", "is this actually live", "did that change take effect", "I merged it and it still does the old thing", "my fix did not work", "the rerun failed identically", "the flag says true but nothing is arriving", "verify this is in effect", "can I call this done", "is it safe to tell them it is done". Distinct from `read-the-plan-before-the-apply` (gates BEFORE the apply), from a run-status check (that status is the misleading signal here), and from `audit-the-instrument` (a check that RAN; here only an acknowledgment exists). NOT for a change that visibly failed, NOT for authorizing one, and NOT for designing the check itself (`design-the-probe-before-you-run-it`).
version: 2.0.0
summary: Confirm that an accepted change is really in effect by reading it back from the running system, and name whatever could be holding it back — a maintenance window, an unpromoted version, an old workflow commit, unloaded config, or a credential in memory.
---

# Confirm that an accepted change is live

Three things can disagree, and only the third matters:

1. **The config:** what the repository says should be true.
2. **The acknowledgment:** `Apply complete`, `Merged`, `Login successful`, an attribute that now reads `true`.
3. **The running system:** what is in effect.

Tools report the first two, and none volunteers the third. A change can be correct, planned, and applied, and still do nothing, with every signal green. Worse, a green signal stops people from looking. One page said `live in prod` for two weeks while the old version ran.

Use this before writing "live", "deployed", or "done" anywhere, before a next step depends on the change, and before handing work over on the strength of it. Use it also when a fix changed nothing, or when a change has "succeeded" twice with the same result.

## 1. Read it from the running system

Ask the system itself, not the state file, the run status, the plan, or the attribute the config just wrote.

- **The state file matches the config by construction.** A plan with no changes fits a change that never took effect.
- **A run marked `applied` describes the run.** It finds the run, and says nothing about its effect.
- **`describe-*` often stops one field short.** Read the attribute and also the field that holds queued changes.

**Name the source and the time next to the answer:** "`describe-db-clusters` reports `IAMDatabaseAuthenticationEnabled: true` at 14:02Z", not "the flag is on".

## 2. Look for what holds it back

Most cases are a commit in two steps, where only the first is acknowledged. Ask what the second step is, and who performs it.

| Accepted | What holds it back | Read instead |
|---|---|---|
| Apply on an RDS cluster or instance | `apply_immediately` is false by default, so the change waits for the maintenance window | the attribute, `PendingModifiedValues`, and `PreferredMaintenanceWindow` |
| Apply on a launch template | it creates a version; `$Default` does not move, and scaling groups often use `$Default` | `describe-launch-templates`: default against latest version |
| `enabled = true` on a log destination | the prefix is outside the bucket policy, or the bucket name is wrong | today's objects at the destination, with a control (section 4) |
| Alarms applied | the SNS topic has no subscription | `list-subscriptions-by-topic` |
| A pull request merged | its run was discarded or never started, so `main` describes something that does not exist | the run's state, then the live value |
| A reusable workflow changed, then a rerun | a rerun keeps the commit that `@main` pointed to at first start | the version line in the log of a **new** run; close and reopen the pull request |
| A version raised in CI | the same pin sits in several jobs, or CI and the applying runner differ | the number of occurrences, and the version on the runner that applies |
| An image built and pushed | `latest` can mean the newest git tag or a registry tag, and moving it may be off | compare **digests** with `describe-images`, never tag names |
| A config file committed | the command never loads it, like `bandit -r .` without `-c` | how the workflow calls the tool |
| A hook or script patched | an earlier branch returns first | the output of the real entry point, given a test payload |
| A green deploy workflow | the job that does the work was skipped, and the run still reports success | each job's conclusion |
| `Login successful` | the process read its credentials at start and still holds the old ones | restart it; a healthy process on the same stored credential is the control |
| A message sent on a one-way channel | sent is not received | the channel's own status query, quoted as the state it names |

## 3. Check that this is the object in use

A change can be fully in effect on something nothing uses, and reading it back only confirms it.

- **Follow the pointer.** A parameter group can be correct while the cluster names a different one. Nine tuned settings once applied to nothing, with clean plans.
- **Read what a value references, not what it equals.** A bucket name passed as plain text gives Terraform no dependency on the bucket's policy, so the two can run in either order.
- **Do not trust a file name.** A file named by a plausible convention can sit unread and look configured.

## 4. Give an empty read a control

"Nothing is arriving" has two causes: the change is not in effect, or nothing has happened yet. Run the identical query on a similar source that did arrive, and check whether the quiet one was active in the same window. Report the pair.

Where the change can be tested directly, test it. Removing the read grants and watching for `403` settled in ten minutes what a vendor would have taken days to answer. Do that only where the change is yours to make and can be undone.

## 5. When the fix "did not work"

A repeated failure often means the fix was never loaded. **Before changing the fix again,** find the line that names the version in effect. An old version number in the log settles it, and says nothing is wrong with the fix.

The reverse also holds: a green rerun shows that the old workflow passed, not the current one.

## 6. Report

```
change      <what was intended>
accepted    <the acknowledgment, and where it came from>
in effect   <the value read back, from what, at what time>
held by     <what could hold it back: checked, or named as unchecked>
control     <what shows an empty result is real>
gap         <what is accepted but not in effect, and how long the wait is>
verdict     live | accepted, not in effect | unverified: <what would settle it>
```

- **`accepted` never means `live`.** Without a live read the verdict is `unverified`, and the sentence says so.
- **Do the quick-sounding checks early.** "Just confirm X" is unverified by definition. Correct the item's scope too, if the check finds more than it described.
- **Do not hold your work open on someone else's.** Ask what this change owed, prove that, and name the handoff. A ticket that delivers a grant is done when the grant works, not when another team's build uses it.

## When this is the wrong skill

- **The apply has not run:** `read-the-plan-before-the-apply`.
- **The live read came back empty or clean and is in doubt:** `audit-the-instrument`.
- **The change is live and the system is still wrong:** this skill is finished; debug the system.
