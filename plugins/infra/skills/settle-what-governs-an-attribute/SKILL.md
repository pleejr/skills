---
name: settle-what-governs-an-attribute
description: This skill should be used when a Terraform question comes down to what really owns a field — a diff that keeps returning, a plan with no changes while the rule is still live, a resource in state that nothing declares, a console edit that vanished, a live resource about to be imported into Terraform, a cleanup inventory made by searching `.tf` files, a provider upgrade that wants to delete something, or a new job about to write a field that something else already writes. Reads config, state, and live as three separate answers, finds every writer of the field from the API and not from the repository, and names one owner. Use it even when the config reads clearly and the plan is clean, since both can agree with the mistake. Triggers: "will this apply revoke those rules", "why does this diff keep coming back", "I deleted the block but the plan says no changes", "this resource is in state with nothing declaring it", "what else writes this tag", "the console change disappeared", "is grepping the tf files enough for this inventory", "is it safe to import this", "why does the bump want to delete that". Distinct from `read-the-plan-before-the-apply` (plan OUTPUT against an expectation), `map-blast-radius` (consumers of a shared module), and `verify-the-change-is-in-effect` (a change already ACCEPTED). NOT for sorting Terraform config, and NOT for reviewing a pull-request diff.
version: 2.0.0
summary: Find what really controls a Terraform field by reading config, state, and live separately, listing every writer of it, and naming one owner before saying what an apply will do.
---

# Settle what governs a field

The config reads as the answer and often is not. The file looks right, the plan is clean, and only the live system disagrees, which nobody reads again after `No changes`. Before saying what an apply will do to a field, settle two things: **which of config, state, and live the provider is enforcing,** and **what else writes the field**.

## 1. Read all three

| Reading | Command | Answers |
|---|---|---|
| **Config** | `git show origin/main:<path>`, after a fetch | what the repository declares |
| **State** | `terraform state show '<address>'` | what Terraform thinks it manages |
| **Live** | `aws <service> describe-*`, or the vendor's API | what is running |

Never read config from a working tree. **Read the whole resource block to its closing brace,** `lifecycle` included. Then compare:

| What disagrees | What it means |
|---|---|
| State matches live, config differs | the field is **ignored**, not drifted. Look for `lifecycle { ignore_changes = [...] }` below the lines that were found, and in the resources beside it, which usually have it too |
| State has it, live does not | a leftover, if it was deleted outside Terraform: the log says `Drift detected (delete)` and the summary `0 to destroy`. A `delete` among the planned changes is a real destroy |
| Live has it, config says nothing | look the field up in the provider's schema. **`Optional` and `Computed`:** it persists, with no drift. **Only `Optional`:** the next plan removes it. For a nested block, or if in doubt, a plan that refreshes state settles it. A provider upgrade that handles it differently can turn the same config into *remove it*, in every environment at once |
| The block was deleted from config, plan says `No changes` | with no block, the field counts as *not configured*, not as *empty*. `ingress = []` plans the removal; deleting the blocks does not |

One live `get-*` or `describe-*` call tells a leftover from a real resource.

## 2. Find every writer

**When two things write one field, whichever writes last wins,** and the loser's log still says `updated` every time. Different owners for different fields is fine. Two owners for one field is not.

List the writers from the API, not from the repository. Common pairs:

| Writers | What it looks like |
|---|---|
| A platform's autoscaler and a scheduled job | capacity swings, and both log success |
| `aws_autoscaling_schedule` and fixed sizes on the group | outside the schedule, every apply plans a scale-up nobody asked for |
| A deploy workflow and a Terraform-managed `:latest` | the next apply restores the old image, with no unexpected address |
| A console edit and a resource that holds a whole document | an unrelated apply erases the edit, leaving no trace in state |
| `aws_ec2_tag` and a module that sets `tags` | an unrelated plan removes the tag |
| A person's switch and an import program | a later apply turns back on what someone turned off in production |
| Two systems that share a name as their key | renaming the principal strands every grant that used the name |
| A provider default and a field never declared | a routine upgrade plans a deletion everywhere |

**Then name one owner,** in one of these ways:

- Declare the field where the resource is declared.
- Add it to `ignore_changes`, with a comment that says who owns it.
- Leave it unmanaged on purpose, and write that down where the value lives.

A value that is declared and also ignored is worse than none, because the next reader will believe it.

## 3. Move a field to a new owner in three steps

Deleting the old resource's block calls the delete API and removes the live value. The order inside one apply is not guaranteed either. So:

1. Declare the field in its new place, and apply.
2. Drop the old resource from state with a `removed` block that carries `lifecycle { destroy = false }`, and apply.
3. Delete the spent block.

**Read the live value back between steps.**

## 4. Build inventories from the running system

To clean up live things, such as firewall rules, database roles, DNS records, or grants, **list what is live first** and say what the query covered. Use the repository only to find where the change goes.

An inventory made from `.tf` files can be wrong both ways at once. It lists rules that do not exist, and omits live ones that no file declares, which are often the ones that matter. Anyone checking it against the repository will confirm it.

When something in config is not live, look for `ignore_changes`, `count = 0`, a module that is not in the workspace, or a resource that was never applied, before deciding that the live query is broken.

## 5. Report

1. **Which reading the claim rests on:** config, state, or live, by name.
2. **Why config and live differ,** if they do: ignored, undeclared, unmanaged, or really drifted.
3. **Every writer found,** and the one that owns the field now.
4. **What was not checked.**

Also say:

- **That a console workaround lasts only until the next apply,** whenever you hand someone one.
- **That a tag set on a whole module reaches every resource in it,** in a comment where the tag is defined.

An unexpected address in a plan is a question about ownership, not noise. Take it to `read-the-plan-before-the-apply`.
