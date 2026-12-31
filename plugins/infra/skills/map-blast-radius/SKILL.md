---
name: map-blast-radius
description: This skill should be used before changing something that other things consume — a Terraform module, a shared GitHub Actions workflow, a job whose tables others read — to list the live consumers FIRST, while the change is still being designed. Searches for the resource type the module CREATES and not only its source address, so copies are found too; counts what root modules really instantiate in each environment; asks what an unused new feature renders as; and checks whether consumers' version pins float. Produces a consumer inventory per environment, and a list of what the search could not see. Triggers: "who uses this module", "what will this break", "is this change backwards compatible", "it's additive so it's a no-op right", "before I release this module version", "who consumes this workflow", "how many call sites are there", "what is the blast radius of this change", "is it safe to add this field", "what reads this table", "can I pause this job", "will this reach prod". Distinct from `read-the-plan-before-the-apply` (gates ONE plan, after the change exists; this runs before it is written, across consumers). NOT for scoping a permission grant (`scope-a-grant-from-observed-use`), and NOT for confirming that a released change is live (`verify-the-change-is-in-effect`).
version: 2.0.0
summary: List the live consumers of a shared thing before changing it — search for what it creates and not only its address, count real instantiations per environment, ask what an unused feature renders as, and check whether the pins float.
---

# Map the consumers before the change

The failure here is a correct change whose reach nobody measured. One module release narrowed permissions on 20 services when its ticket named six. One check merged to a shared workflow reached 38 repositories at once, and was reverted within the hour.

**Make the inventory before the diff.** Afterwards, every question about scope gets answered from what was written, not from what consumes it.

The commands below use `git grep` on `origin/main`, with `$d` as the path to a clone. The longer ones are in `references/pins-and-probes.md`.

## 1. Name the shared thing, and what it creates

Write down both:

- **The address consumers use:** a module source, `<org>/<repo>/.github/workflows/<file>.yml@main`, or `<schema>.<table>`.
- **What it creates:** the resource type or artifact, such as `aws_ecs_service`, or the tables a job loads. This finds consumers that the address cannot.

## 2. Search for what it creates, not only its address

A search for the module's address finds everyone who calls it and nobody who **copied** it. A copy is then missing from the inventory and from the list of places that still need the fix, so it looks compliant.

```bash
# defines the resource: callers' modules AND copies
git -C "${d:?path to a clone}" grep -l -E 'resource "aws_ecs_(service|task_definition)"' origin/main -- '*.tf' '*.tofu'
# calls the module
git -C "${d:?path to a clone}" grep -n -E 'source *= *".*[/-]<module>(\.git)?[/?"]' origin/main -- '*.tf' '*.tofu'
```

- **A file that defines the resource and never calls the module is the finding.** Read this file by file, since one caller elsewhere in the repository hides a copy.
- **Try the second pattern on a known caller first.** A name joined to its version (`<module>-4.2.1.zip`) needs its own pattern. A hit on `//modules/<name>` calls that submodule and not the module.
- **Read `origin/main` after a fetch, never the working tree.** When consumers' pins float (section 5), search the remote branches too, because the release reaches them as well.
- **Remove duplicate clones before counting.** Compare `git remote get-url origin` for each directory.
- **Record how each site is shaped, not only that it exists.** The same six actions can sit in a policy with a different purpose, where the same fix would break something.

## 3. Count what is really instantiated

A `module` block inside a wrapper that nothing calls is **zero** live uses. Follow two hops: who references the shared module, then who calls that wrapper, and from which environment. Use the second command above for both, first with the module's name and then with the wrapper's.

**Report each environment separately.** "Called in QA and not in prod" decides whether a fix reaches production, so it belongs in the row.

At the second hop, also check:

- **Guards:** a `precondition`, `validation`, or `lifecycle` block exists only in the module that holds it.
- **Inputs:** a consumer can set a variable only if the wrapper passes it on. One that is not passed on raises no error and shows in no plan. Look for it in the wrapper's `variables.tf` on `origin/main`.

## 4. Ask what an unused feature renders as

**An added input changes nothing only if leaving it out renders as nothing.** Setting a key to an empty value is not the same:

```hcl
mountPoints = local.efs_mount_points   # [] when unused: still a change
```

`container_definitions` is one JSON string, so `"mountPoints":[]` differs from no key. Every service on the module gets a new task-definition revision and a redeploy. Merge the key in only when it is used:

```hcl
main_container = merge(local.main_container_base, local.efs_enabled ? {
  mountPoints = local.efs_mount_points
} : {})
```

This applies to anything the provider compares as one block of text: `jsonencode`d policies and container definitions, `user_data`, and templated config files. There an added empty key, a new order, or a change of spacing is a real difference.

**Measure both cases.** Run `jsonencode(before) == jsonencode(after)` on the real expressions. It must be `true` with the feature off and **`false` with it on**. If both say `true`, it is measuring nothing.

**When a new variable takes over part of an old one's meaning,** search the whole module for the **old** variable, and decide for each use which meaning it wanted. A missed one still returns a valid number, so nothing fails. One alarm kept reading the old count and stayed silent while a service could lose half its tasks.

## 5. Check whether the pins float

- **Exact pin** (`v4.25.2.tar.gz`, `?ref=v4.25.2`, a commit hash): nothing moves until the consumer edits it. The inventory is the list of repositories to bump.
- **Floating pin** (a version range, a branch such as `@main`, a moving tag, no version at all): the release arrives in every consumer at its next run, with no commit, pull request, or notice there.

Search for floating pins with the commands in `references/pins-and-probes.md`, and **follow them through wrappers**. A consumer often pins the wrapper exactly while the wrapper floats on the base module.

| Release | Exact pins | Range with an upper limit | Branch, bare `>=`, or no version |
|---|---|---|---|
| Minor | nothing until bumped | arrives everywhere at once, open branches included, if the range allows it (`~> 4.5.0` takes patches only) | arrives everywhere at once |
| Major | nothing until bumped | does not arrive | arrives at the next init |

**Where consumers float, state the cost of both levels before choosing one.**

To see what a range resolves to, run the probe in that reference instead of arguing about it.

## 6. When the shared thing is a data producer

Pausing or changing a job moves the effect downstream, and the scheduler does not know about it. Search the deployed code for the tables the job writes, and list what reads them:

```bash
grep -rniE '<schema>\.<table>' <deployed-code>/
```

- **Separate the readers from the writers by eye.** A quoted name, a templated one, or one without its schema needs its own search. Until those have run, "nothing reads it" is not an answer.
- **Compare schedules.** Every reader that runs while the job is paused is affected, not only the next one. Readers left running on a paused job's tables do not fail; they act on old data, such as sending a message to the wrong audience.
- **Ask how the job finds new data.** One that reads from a saved point catches up later. One that compares against its last snapshot permanently loses anything that appeared and disappeared during the pause.

## 7. Report

```
Shared thing: <address consumers use> — creates <resource type or artifact>
Consumers:    <site> — <calls | copies> — <environments> — <pin shape>
Per env:      qa <n>, prod <n>   (instantiated from root modules, origin/main)
Absence:      <what the unused feature renders as; both measured results>
Pin:          <exact | floating: which consumers, which shape>
Not covered:  <what the search did not reach>
```

**Always fill in the last line:** branches not searched, repositories not cloned, consumers reached only through a floating pin. A count made in passing is a minimum. Three instances noticed by chance became 154 across 22 repositories once they were counted properly.

## 8. What the inventory decides

- **No live consumers:** the change is free. Say so.
- **One working consumer and a second arriving:** give the second a copy. Moving the resource into a shared module changes its address, which Terraform plans as destroy and create unless a `moved` block covers every one. Share it at the third consumer, or when the first is being changed anyway.
- **Many consumers on floating pins:** the release **is** the deployment. Say so in the release notes, and apply the owning workspace first, so that later plans elsewhere are clean.
- **Consumers that could not be listed:** stop. This is not a footnote.

Then `read-the-plan-before-the-apply` gates each workspace's plan once the change exists.
