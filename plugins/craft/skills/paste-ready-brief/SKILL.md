---
name: paste-ready-brief
description: This skill should be used when a finding, correction, or status has to reach a colleague in a human thread — Slack, Jira, email, or a pull-request comment — as text the user pastes, at exactly the length asked for: a one-sentence tl;dr, a brief of 3 to 5 paragraphs, or a full write-up. Produces one fenced block of unwrapped paragraphs with exact dates and identifiers, inferences marked as inferences, secret values left out, and one ask at the end. The message is handed over, not sent. Triggers: "write me a tl;dr", "tl;dr for the team", "quick write-up for Slack", "write this up so I can paste it", "correct what they said", "what should I tell them", "put this in a paste-ready form", "summarize this for the channel", "summarise this for the channel". Distinct from a tool that posts or drafts inside the chat app itself — this one hands over text to paste anywhere. Distinct from `eli5` (explains a concept to someone without the background) — this reports a finding to a peer who has it. Distinct from a wiki page — this is a one-off message. NOT for reporting your own turn to the user, and NOT for sending, which needs an explicit request.
version: 2.0.0
summary: Write a message ready to paste into a human thread, at the length asked for — a one-line tl;dr, a short brief, or a full write-up — in one fence, unwrapped, with inferences marked and secrets left out.
---

# Write a message a colleague will read

A report to the user and a message to a colleague are different jobs. The colleague was not here, sees it among many others, and will act on it. Three things make it work: the right length, a shape that survives pasting, and claims whose limits are stated.

## 1. Match the length asked for

These are three documents, not one cut three ways.

| Asked for | Length | Contents |
|---|---|---|
| "tl;dr" | one sentence, 15 to 20 words | the conclusion that changes what the reader does next |
| "quick write-up", "brief" | 3 to 5 short paragraphs | the conclusion, its evidence, one ask |
| "write it up", a correction | as long as the evidence needs | the mechanism, quoted output, caveats, consequences |

**A tl;dr is one sentence.** It is read in a notification preview. Five paragraphs under the word "tl;dr" are a mislabelled brief, and this is the most common mistake here.

**Write what changes the reader's plan, not what you did.**

- Good: *"The reports don't use that credential; Airflow's failure email does, and it's been broken since March."*
- Bad: *"I traced the send path through the DAG code and found that email is sent via the SES API rather than SMTP."*

If the next length up would help, offer it in one clause outside the fence. Do not pad the tl;dr.

## 2. Make it survive the paste

- **Put the whole message in one fenced block, and nothing else in it.** The user copies all of it.
- **Set the fence between two `---` lines, each with a blank line before and after.** The terminal draws no border, so these show where the paste starts and ends. A `---` directly under text turns that text into a heading.
- **Do not wrap lines.** Each paragraph is one long line, because every destination reflows text itself. This is the correction users make most.
- **Put a blank line between paragraphs.**
- **Use bullets rarely,** one line each, for a real list. A bulleted message reads as a status report.
- **Never leave a `<placeholder>` in a link, command, or identifier.** If a value is unknown, drop the sentence and say so outside the fence.
- **Quote real output exactly,** on its own line. An error message persuades better than a paraphrase.

## 3. Show how far each claim goes

The user knows what you measured. The colleague does not, so mark it inside the message.

- **Separate measured from inferred.** "The scheduler log shows this repeatedly" is measured. "That fits the Airflow 3 upgrade" is an inference, and "fits" says so where "because of" would not.
- **Include the caveat that limits the claim:** *"that write happens before the send, so all I can say is the task stopped reaching that line, not why."* A reader who finds the limit alone stops trusting the rest.
- **Give dates and identifiers:** `2026-03-05`, the exact log group, the exact function. Those are what people search for.
- **Never include a secret value,** at any length, however private the channel. A key id, variable name, file path, or resource identifier is fine. Point to the ticket or page that holds the rest.

## 4. Correct the premise, not the person

- **Start with the mechanism:** "The reports never touch that credential; here is the send path." Not "that isn't right".
- **Do not quote their belief back to them.** They said it in good faith with less evidence.
- **Say what it changes for them.** A correction that changes nothing did not need sending.
- **Keep what they had right.** Usually the mechanism was wrong and the priority was not.
- **Put an unrelated finding last,** in its own paragraph, labelled as unrelated.

## 5. Hand it over

- **Do not send it** without an explicit "send it". "Write it" is not that. For Slack, follow the Slack drafting skill's sending rule where one is installed (`slack-draft` in `ww-slack`).
- **If told to send, send what was shown.** The fence was the preview, so do not rewrite it.
- **Read it once as the recipient.** Cut unknown acronyms, identifiers only this session has seen, and sentences that make sense only to someone who watched the work.
- **Add at most one line outside the fence:** what is still owed, or the choice to make.

## 6. Check before handing over

- [ ] The length matches the request, and a tl;dr is one sentence of 15 to 20 words.
- [ ] The first line says what changes for the reader.
- [ ] The message is alone in one fence, between `---` lines, with unwrapped paragraphs.
- [ ] Inferences read as inferences, and the limiting caveat is there.
- [ ] Dates, identifiers, and quotes are exact, with no secrets and no placeholders.
- [ ] There is one ask, and it comes last.
