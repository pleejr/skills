---
name: scrutinize
description: This skill should be used for a rigorous, skeptical review of any artifact — code, design/architecture doc, infra-as-code, config, API contract, or plan — to surface missed bugs, design flaws, anti-patterns, best-practice/idiom deviations, security vulnerabilities, observability gaps, short-sightedness (decisions that hurt later), redundancy, missing edge cases, and operational risk. Reports ranked, evidence-backed findings, each with a concrete failure or cost scenario and a fix — a broad design/system-level quality sweep across artifact types. Triggers: "scrutinize", "review critically", "poke holes in", "stress-test", "red team", "find flaws/weaknesses in", "what's wrong with this", "what am I missing", "is this sound", "tear this apart". Distinct from a line-level diff bug-hunt or a security-only pass — NOT for reviewing a narrow code diff (use /code-review) or a security-only branch pass (use /security-review); reach for scrutinize for everything else. Also distinct from `audit-the-instrument` (which re-runs and controls a measurement whose verdict is already suspect) and from `diagnose-denial` (which walks the gates of an access path after a request was refused): scrutinize reads an artifact and never executes anything, so reach for those two when the question is about a result that came back rather than about the artifact itself.
version: 2.0.0
summary: Skeptical review of any artifact (code, design, infrastructure, config, API, plan) across twelve lenses, reported as ranked, evidence-backed findings that each carry a concrete failure scenario and a fix.
---

# Review an artifact critically

Find where the artifact is wrong, unsafe, unconventional, or short-sighted, and report ranked findings. Two things make the review worth having: it covers many kinds of fault, and it reports nothing without a concrete scenario.

Read and reason only; do not run the artifact. For a code diff or a security-only pass, use the host's own tools where they exist. This skill does not depend on them.

## 1. Learn what "good" means here

Before criticizing, establish:

- **Intent:** what it is for, and what success looks like.
- **Guarantees:** what must always hold, such as consistency, availability, access control, ordering, idempotency, or budget.
- **Conventions:** the standards and habits of this stack and team.
- **Trust:** who and what is trusted, and where untrusted input enters.
- **Limits and direction:** scale, latency, cost, compliance, team size, and expected growth. A decision is short-sighted only against where things are really going.

If something that matters is unstated, **ask, or state the assumption.** Never review against requirements you invented.

## 2. Review

1. **Assume there are flaws.** Read as a careful reviewer, an attacker, an unlucky user, the person on call at 3 a.m., and whoever inherits this in a year.
2. **Go through every lens in section 3,** and report only what turns something up. Do not let the review shrink into a security pass.
3. **Write a scenario for each candidate:** a named actor, input, state, or timing that leads to a bad result, or a likely change that becomes too costly. **No scenario, no finding.** For a broken convention, the scenario is the harm the convention prevents, not "it isn't idiomatic".
4. **Test each finding** (section 4), rank it by severity and likelihood (and, for a decision that hurts later, by what it will cost then), and attach the smallest fix that works.

**Depth.** The default is one thorough pass over all lenses. For a quick check, use correctness, design, conventions, and security. For a large target, offer one subagent per lens or service, then merge and remove duplicates; it costs more, so let the user choose.

## 3. Lenses

- **Correctness:** logic errors, code that does not match its intent, empty and null cases, races, ordering, retries and idempotency, partial failure, time zones, off-by-one, unbounded growth, numeric limits.
- **Design:** tight coupling, single points of failure, blast radius, leaking or wrong abstractions, hidden global state, circular dependencies, misplaced responsibility.
- **Conventions:** departures from the stack's or team's patterns, a standard solution rebuilt, inconsistent naming, an undocumented public surface.
- **Longevity:** no room where change is expected, hard-coded assumptions, needless one-way decisions, lock-in, versioning and migration ignored.
- **Security and abuse:** authentication and authorization gaps, trusted input, injection, SSRF, secret handling, privilege escalation, dependency trust, denial of service, tenant isolation.
- **Resilience and scale:** bottlenecks, missing timeouts or backpressure, retry storms, capacity limits, failures that spread, no circuit breaker.
- **Observability:** can an operator tell whether it is healthy, and debug it from what it emits? Look for structured logs with levels and request ids; rate, errors, and duration for services; utilization, saturation, and errors for resources; health checks; tracing or an id carried across boundaries; error capture; a dashboard; and alerts tied to symptoms, with an owner. For each gap, the scenario is the incident found late or never explained.
- **Operability:** unseen failures, no rollback, rollout risk, config drift, stale feature flags, on-call load, runbook gaps.
- **Data:** consistency model, migrations in both directions, backups with tested restores, personal data, retention and deletion, schema change.
- **Simplicity:** duplication, dead code, unused generality, needless dependencies, an abstraction with one caller.
- **Anti-patterns:** known-bad patterns for the stack, premature optimization, a distributed monolith, chatty interfaces, shared mutable state.
- **People:** easy mistakes, unclear contracts, comments that no longer match, surprising defaults, hard onboarding.

## 4. Test each finding before reporting it

- Does a concrete path to failure or cost exist?
- Is it already handled elsewhere in the system?
- Does it break a stated or reasonable guarantee, a convention, or the known direction?

If one of these cannot be confirmed, mark the finding **speculative** and say why. Never present a guess as a confirmed problem. If it is only taste, drop it or label it as taste.

## 5. Report

Open with a one-line **verdict**: sound, salvageable, or fundamentally flawed. Then list findings, most severe first:

```
### [SEV] Short title              (SEV = crit | high | med | low)
Lens: <lens>   Confidence: confirmed | speculative
Where: <file:line, or document section>
Scenario: <actor, input, state, or timing → bad result; or likely change → its cost>
Fix: <smallest correction, mitigation, or redesign>
```

Close with:

- **What is solid:** one to three things done well, so the reader can calibrate.
- **What remains:** risk left after the fixes, and what was not examined.

A long list of equal-weight nits is a failed review. Put severity first, and give every flaw a fix.

## 6. In a wiki vault only

Skip this section unless `$WIKI_PATH` points at a wiki-engine vault, one with an `index.md`.

- **Before:** load earlier lessons about the target through `wiki-context`.
- **After:** offer to save confirmed findings that generalize as `lesson` notes. Ask before writing, record the lesson and not the sensitive detail, never write a secret, keep to the vault's declared boundary, and never do this from a hook.
