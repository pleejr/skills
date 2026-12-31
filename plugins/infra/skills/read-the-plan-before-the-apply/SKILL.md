---
name: read-the-plan-before-the-apply
description: This skill should be used before confirming any Terraform or OpenTofu apply — to check what the plan really changes, by comparing its resource ADDRESSES and the before and after values of every update with an expectation written down BEFORE the plan was opened. Ends in a verdict: proceed, or stop and report the address nobody predicted. Use it whenever an apply is about to be approved, a plan has more changes than expected, a change count needs explaining, or an unrelated resource appears in a diff. Triggers: "is this plan safe to apply", "should I apply this", "the plan has more changes than I expected", "what is this plan actually going to do", "why is that resource in the plan", "read the plan", "gate this apply", "check the blast radius of this plan", "confirm and apply", "is this a no-op", "the plan says 3 to change", "what does this destroy", "this policy document diff is unreadable". Distinct from a run-status check (a green status says nothing about what the plan contains), from `scrutinize` (critiques a written plan document), and from `map-blast-radius` (consumers, before the change exists). NOT for sorting Terraform config (`safe-tfsort`), NOT for whether a run has finished, and NOT for reviewing a pull-request diff.
version: 2.0.0
summary: Gate a Terraform apply by comparing the plan's addresses, and each update's before and after values, with an expectation stated before the plan was opened. Any unexplained address stops the apply.
---

# Read the plan before the apply

**State the expectation first, then open the plan.** Every address in a plan has a plausible story, so "does this look reasonable?" nearly always gets a yes, even for a plan that undoes someone else's work. "Is this what I said would happen?" can only be asked if the answer was written down first.

If the plan is already open and nothing was predicted, say so. Then predict from the source change before reading further, and not from what was just seen.

## 1. State the expectation

From the source change alone, tell whoever approves the apply:

- **Each address,** spelled out: `module.api_dev.aws_cloudwatch_metric_alarm.elb_5xx[0]`, not "the alarm".
- **Its action:** create, update, replace, or destroy.
- **For updates, which attributes move.** "3 to change" is where a vague prediction fails unnoticed.
- **Root outputs that change,** if any.

The totals follow from that list. They are not the prediction.

## 2. Get the whole plan

**Never judge by counts or status.** Two plans with the same `+0 ~2 -0` can touch different things, and a green check means only that planning worked. A plan with 40 destroys gets the same green check.

If the runner publishes its plan, as Atlantis does in a pull-request comment or behind its check, read it there. An attribute it names without values is **unread**, not unchanged. **It counts as unexplained, and so stops the apply,** until a plan that shows its values is read.

For the full document, plan the same commit locally, without a lock and without applying. Use the tool that already manages this state, or the repository's own wrapper:

```bash
plan_dir=$(mktemp -d); echo "$plan_dir"      # set plan_dir to this path again in every later call; section 6 deletes it
tofu plan -lock=false -out="$plan_dir/tfplan" && tofu show -json "$plan_dir/tfplan" > "$plan_dir/plan.json"
```

**Keep both files out of the repository.** They hold every value in clear, secrets included.

- **A local plan matches the runner's only** with the same tool and version, `init`, workspace, `-var-file` arguments, `TF_VAR_*` values, and tree. A runner may plan the merge result and not the branch.
- **The runner's plan is the one that applies.** Compare its counts, addresses, and visible attributes with the local one, and read again after any new plan.
- **If a local plan cannot authenticate** because the credential exists only in the runner, use the full plan or JSON the runner publishes. If it publishes neither, the hidden attributes stay unread, and the verdict is stop.

## 3. Read every address and every update

```bash
python3 "${CLAUDE_SKILL_DIR}/scripts/read-plan.py" "$plan_dir/plan.json"
```

It lists each address with an action, then each attribute that moves in an update, what forces a replacement where the plan names it, and the root outputs that change. A resource that only moved shows as `(moved from …)`, and an old copy left by a failed replacement as `(deposed …)`. This turns "3 target groups change" into "only `health_check.timeout` moves, so nothing restarts".

- **An output is shown by name only.** The name is enough for one that was predicted. **One that was not is unexplained.** Look for its value in the full plan.
- **`actions that will run`** and **`left for a later plan`** count as addresses. Predict them, or explain them.
- **`this plan is not complete`** means that another plan and apply must follow. Read that one as well. OpenTofu does not record this, so there check the plan command for `-target` or `-exclude`.
- **Drift is not shown.** For something changed outside Terraform, read `resource_drift` in the JSON.
- **`<unknown until apply>`**, or `<sensitive: unknown until apply>`, means unverified. Never report it as no change.
- **`<sensitive: changed>`** names the marked attribute and not the keys inside it. It counts as read on an attribute that was predicted. On any other, it is unexplained.
- **`no attribute value moved`** under an update: as a rule, only the mark for sensitive moved.
- **`N structural difference(s)`** compares a policy, ACL, or dashboard by its content. Providers rewrite the text of these, so one new group member can show as a 211-line diff. Report the structural count, never the line count, and read what each difference is.
- **`text, not JSON: read by hand`** covers formats such as HuJSON. Remove the comments and parse both sides rather than trusting a text diff.

Only values marked sensitive are hidden. **Never paste raw values into a report.**

**An apply of a whole-document resource overwrites anything added in the console,** with no warning. When the plan refreshed state, which is the default, `before` is the live document. A comparison that shows only the intended change is then evidence that nothing was added outside. Say that this is inferred from the plan and not read directly.

## 4. Explain every address nobody predicted

The causes need opposite responses:

| What appears | Likely cause | How to tell | Response |
|---|---|---|---|
| An update to something the change does not touch, with values unknown until apply | a data source waits for a pending change, so everything that reads it is listed | nothing that the data source reads has changed | a side effect of the graph; say so explicitly |
| Something that looks like console drift, being undone | **the branch is older than the last apply** | check the merge base | rebase and plan again; applying would undo someone's change |
| A clean plan on something believed to be correct, such as a fresh import | two resource types can share one API object, and the type is never compared | an attribute that the declared type must have is empty | a clean plan cannot answer this; read the live object |
| An empty list on a membership or attachment resource | the API refuses `[]` | it fails at apply, not at plan | do not take a clean plan as proof that the apply will work |
| A credential error on an import or a local operation | every provider in the configuration is set up, not only the one in use | the error names an unrelated provider | supply that provider's credentials |

If none of these fits, the address is **unexplained**.

## 5. Give the verdict

**One unexplained address, or one unread attribute, stops the whole plan,** not only that address. A prediction that was wrong once cannot vouch for the rest. Never report "mostly as expected".

```
Expected: <addresses and actions, as stated before the plan>
Plan:     <+N ~N -N>
            <action> <address>   [predicted | explained: <cause> | UNEXPLAINED | UNREAD: <attribute>]
Updates:  <attribute>: <before> -> <after>
Verdict:  proceed | stop — <the unexplained address, or the unread attribute>
```

**A clean match does not make a one-way change safe.** Deleting production data, releasing an address, destroying an identity, or overwriting something with no saved copy needs a person's decision, however well the plan matched.

## 6. Apply exactly the plan that was read

- **Use the runner's own approval,** such as an `atlantis apply` comment. Never apply locally around a runner, and never call its API directly. Find the route in the repository's README before the first attempt, not after a denial.
- **Name the plan.** A bare `atlantis apply` applies every pending plan on the pull request, including ones nobody read. Name the project (`-p`, or `-d` and `-w`), and the run ID where the runner prints one. Without a run ID, check right before commenting that there is no newer commit or plan.
- **With no runner,** apply the saved file (`tofu apply "$plan_dir/tfplan"`), never a fresh `apply`, which plans again.
- **Delete the saved plan** once nothing more will be read or applied from it, whatever the verdict: `rm -rf "${plan_dir:?set it to the path printed in section 2}"`.

The plan shows what the provider intends. Afterwards, `verify-the-change-is-in-effect` checks what really changed.
