---
name: eli5
description: This skill should be used when explaining a technical concept, system, error, or piece of code in plain language to someone who lacks the background — a non-engineer, or an expert from another field. Gives a short answer in four parts: the mechanism in one sentence, an everyday analogy matched to it part by part, where that analogy stops being true, and the real terms to take away. Guards against decorative analogies, jargon swapped for more jargon, and simplifications that are false and not marked. Triggers: "ELI5", "explain like I'm five", "in plain English", "explain this simply", "layman's terms", "no jargon", "give me an analogy for", "how would you explain this to a non-engineer", "how do I explain this to my manager", "dumb this down", "I don't have the background for this", "what does this actually mean". Distinct from `paste-ready-brief` (a message for a competent colleague, which keeps the technical terms) and from `scrutinize` (judges an artifact; this explains one). Distinct from `probe-understanding` (tests what the user knows). NOT for writing docs, tutorials, or a README, and NOT for shortening an answer for an expert — use it when the reader lacks the background, not the time.
version: 1.1.0
summary: Plain-language explanation in four parts — the mechanism in one sentence, an analogy mapped part by part, where it breaks down, and the real terms — with guards against decorative analogies, swapped jargon, and unmarked simplifications.
---

# Explain it simply and keep it true

Making an explanation simple is easy. Keeping it correct is the work. A smooth analogy that teaches the wrong model is worse than none, because the reader now trusts it. Judge the answer by what the reader could correctly predict afterwards.

"Five" describes what the reader already knows, not how clever they are. Never talk down.

## Method

1. **Pin down the mechanism.** State what actually happens in one technically correct sentence before looking for an analogy. An analogy cannot be matched to something still vague.
2. **Choose an analogy that works the same way.** Look in ordinary experience for the same actors, the same limits, and the same ways of failing. "It's like a highway" is a resemblance, not a match.
3. **Match the parts out loud.** Say which part of the analogy stands for which real part. If a piece of the mechanism has no counterpart, extend the analogy or replace it.
4. **Say where it stops being true.** Every analogy fails somewhere. Give the limit in one sentence: "this stops holding once X, because…".
5. **Finish on the real terms.** Name and briefly define them, so the reader can search, read the docs, or ask the next question.

## Checks before answering

- **Is the analogy doing any work?** If it can be deleted and nothing is lost, delete it.
- **What would the reader wrongly predict from it?** If they might act on that, choose another. This is the most common harm.
- **Is jargon explained with more jargon?** "Idempotent means having the property of idempotency" explains nothing; "safe to repeat, because doing it twice changes nothing more" does. A sharp twelve-year-old should follow every sentence.
- **Is any simplification false?** Some are useful and fine to keep. Mark them where they appear: "roughly; it is really more like…".
- **Is this the question that was asked?** Simplify the explanation, never the question. If it cannot be made simple, say so and explain it as plainly as it allows.
- **Is it short?** Aim for about 150 words. Past 300 it has failed; split it into two passes.

## When no analogy fits

Some things have no honest everyday counterpart. Say so, and explain in short, concrete sentences without jargon. A clear literal explanation beats a strained comparison. A partial analogy is fine when its scope is stated: "only the timing works like a queue at a deli counter".

## Output

Write prose without headers, in this order: the mechanism, the analogy with its parts matched, where it fails, the real terms. Do not append the technical version. Offer it in one closing line, since the reader asked for the simple one.
