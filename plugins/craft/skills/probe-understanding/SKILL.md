---
name: probe-understanding
description: This skill should be used when the user wants their OWN grasp of a technical topic tested and improved by teaching it back in this session — a system just investigated, a document just read, or a mechanism they must explain to someone tomorrow. Builds a sourced rubric first (session, vault, repo, live reads, web), then OFFERS a lesson on each sub-area before asking closed-book questions one at a time. Scores each sub-area 0 to 5 on mechanism, why, failure modes, and boundaries, with the file, line, or command behind every grade. A weak area gets a hint, then a sourced explanation, then a fresh round, until every sub-area scores 5 or the user stops. Triggers: "probe my understanding", "quiz me on this", "do I actually understand this", "make me explain it back", "check my mental model", "teach me this then test me", "teach me first, I don't know this yet", "I want to actually learn this, not just ship it". Distinct from `eli5` (explains once, to a reader without the background; this makes the user produce the mechanism) and `scrutinize` (judges an artifact, never a person's grasp). NOT for documentation to hand to someone else, NOT for grading another person, and NOT for a factual lookup.
version: 2.0.0
summary: Teach-back drill — builds a sourced rubric, offers a lesson per sub-area, asks closed-book questions one at a time, and scores each sub-area 0-5 with evidence behind every grade, repeating until the score is perfect or the user stops.
---

# Have the user teach it back, and grade it against evidence

Understanding is what someone can predict and rebuild without help, not what they recognize when shown. So keep the material back, ask for the mechanism in the user's own words, and score the answer against a rubric built from sources beforehand.

Three rules decide whether this helps or harms:

- **Every answer to the user's questions has a source too,** during a lesson as well. Without one, say that it is not verified.
- **Every grade cites evidence.** A grade from memory can mark a right answer wrong, and the user will believe it. What cannot be sourced is not graded.
- **Lessons are offered, never given by default.** The drill is worth most without them, and nothing at all to someone who never met the material.
- **Corrections cost points.** Otherwise the score measures exposure and not understanding.

## 1. Agree on the topic

Take the topic given. If there is none, read the current session and propose one. In a single turn, state:

- the topic, in a phrase;
- 2 to 6 sub-areas, each a separate mechanism, chosen so that a gap in one does not imply a gap in another. "How the credential is fetched" and "what happens when it expires" are two sub-areas; "part one" and "part two" are not;
- that a lesson will be offered for each, and that everything after the first question is closed-book.

**Stop for confirmation.** Only the user knows which part they care about.

## 2. Build the rubric from sources

For each sub-area, write down privately what a 5 looks like on all four dimensions (section 5), with a source for every point. Look in this order:

1. This session's files, commands, and output.
2. The vault, through `wiki-context`, where one is installed.
3. The repository or the live system, with read-only commands. Prefer a value read now over a recorded one.
4. The web, for standards, provider behaviour, and documented defaults.

**Drop any point without a source.** Do not ask, score, teach, or hint at it. Name the dropped points before the lesson on that sub-area, and again in the closing report, so a perfect score never claims more than it covered. Do not show the rubric itself.

## 3. Offer the lessons

List the sub-areas and offer three choices in one turn:

- **Cold:** straight to questions. Recommend it when the material was worked on recently, since a lesson would destroy the measurement.
- **Teach everything first:** recommend it when the topic is new, or the user must soon explain it to someone.
- **Teach these:** lessons on the sub-areas the user names, and the rest cold.

No answer is not consent to teach.

**What a lesson contains.** All four dimensions, in order: mechanism, why, failure, boundaries. The score is the lowest of the four, so a lesson that skips one sets the user up to fail on it. Give every point its source (`path/file.tf:88`, a command, a document). Include nothing that is not in the rubric. Tell the user that the lesson is the rubric spoken aloud: producing it unprompted scores 5, and nothing hidden is marked.

**What it costs.** Nothing before the first question. The user may ask about a lesson, dispute it, or hear it again. After the first question, asking for the material is remediation (section 6).

**How to question a taught sub-area.** Do not ask for the lesson back, because that measures short-term memory.
- Ask about a new scenario, a changed input, or a consequence the lesson did not state.
- Reverse the direction: given this symptom, which step failed?
- Put another sub-area's questions between a lesson and its own drill.

## 4. Ask one question at a time

Ask one question per turn and nothing else. Choose the next from the answer just given.

- **Ask for prediction or reconstruction.** "What happens to in-flight requests when this rotates?" tells you something; "what is a key policy?" invites a recital.
- **Never offer options, and never put the answer in the wording,** the hint, or the choice of question.
- **Skip trivia** such as flag spellings and version numbers, unless recalling those is the user's goal.
- **Score "I don't know" as the gap it is,** 0 or 1, and go to section 6. Give no points for honesty.
- **Take a partial answer as partial.** Asking "anything else?" once is fine. Asking until the user finds the answer is coaching, and caps the score like a correction.

## 5. Score

| Dimension | Question it answers |
|---|---|
| **mechanism** | What happens, step by step, in the right order? |
| **why** | What is it for, and what goes wrong without it? |
| **failure** | How does it break, and what does that look like from outside? |
| **boundaries** | Where does it stop applying, and what is it confused with? |

- **0:** nothing relevant, a guess, or "I don't know".
- **1:** the vocabulary, with no working mechanism behind it.
- **2:** part of the mechanism, with an error that would mislead a real decision.
- **3:** right in outline, with gaps that needed correcting.
- **4:** right and complete, but only after a correction, a hint, or repeated prompting.
- **5:** right, complete, and unprompted.

**A sub-area scores its lowest dimension.** A confident mechanism with no idea how it fails is dangerous, and an average hides it.

**A correction or hint caps that dimension at 4 for the round.** A 5 must be earned in a later round. A lesson taken before the first question is not a correction and caps nothing.

## 6. Help in steps

1. **First miss: a hint.** Ask a narrower question, or give the one fact that unblocks the rest. The effort of recalling is what teaches.
2. **Second miss: the full explanation,** in the shape of a lesson, saying what the answer got wrong and what is true. The same applies to a lesson requested during the drill: give it, and cap that sub-area's round at 4.
3. **Then a fresh round** on that sub-area, with new questions from a different angle. Go back to asking at once.

If an answer seems wrong but the rubric cannot source it, say "I think that is wrong, not verified, and this would settle it", and drop the point.

## 7. Keep a grading turn short

```
<sub-area> — mechanism 4 · why 5 · failure 2 · boundaries 3
```

Add only the corrections that change something, each with its source, then the next question. No praise, no recap, and no comment on the score. Show the full table when asked, when a sub-area first reaches 5, and at the end.

## 8. Finish

Stop when every sourced sub-area scores 5 on all four dimensions, or when the user stops. Close with exactly three things:

1. The score table by sub-area and dimension, marking the ones taught first. A 5 after a lesson is a real 5, and a different claim from a cold one.
2. What was never covered, and why: no source, or the drill ended first.
3. The sources the rubric used.

**Write nothing to disk:** no vault note, project page, log entry, or branch. If the user wants the gaps kept, `distill` does that. Do not offer another drill, a study plan, or reading, and do not widen the topic.
