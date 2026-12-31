"""Turn a session's closing message into a card. Knows the writing style, not the agent."""
import re

DECISION = re.compile(r"^\s*\*\*Decision:?\*\*:?[ \t]*", re.M)
ACTIONS = re.compile(r"^\s*\*\*Actions?:?\*\*:?", re.M)
OPTION = re.compile(r"^(?:\d+[.)]|[-*])\s+\*\*(.+?)\*\*\s*(.*)$")
FENCE = re.compile(r"^\s*(```|~~~)")
STANDING = ("autonomous", "auto-ultra")


def last_outside_fences(pattern, text):
    """A quoted example inside a code fence is not a question."""
    spans, inside, start, offset = [], False, 0, 0
    for line in text.splitlines(keepends=True):
        if FENCE.match(line):
            if inside:
                spans.append((start, offset + len(line)))
            else:
                start = offset
            inside = not inside
        offset += len(line)
    if inside:
        spans.append((start, offset))
    hits = [m for m in pattern.finditer(text) if not any(a <= m.end() - 1 < b for a, b in spans)]
    return hits[-1] if hits else None


def parse(text):
    found = last_outside_fences(DECISION, text)
    if not found:
        kind = "action" if last_outside_fences(ACTIONS, text) else "idle"
        return {"kind": kind, "question": "", "context": text, "options": [], "standing": [], "hardStop": False}
    question, options = [], []
    for line in text[found.end():].splitlines():
        option = OPTION.match(line)
        if option:
            title = option[1].strip().rstrip(":")
            options.append({"title": title, "detail": option[2].lstrip(":., ").strip()})
        elif options and line.strip():
            options[-1]["detail"] = (options[-1]["detail"] + " " + line.strip()).strip()
        elif line.strip():
            question.append(line.strip())
    standing = [o for o in options if o["title"].lower().startswith(STANDING)]
    asked = " ".join(question)
    return {
        "kind": "decision", "question": asked, "context": text[:found.start()].strip(),
        "options": [o for o in options if o not in standing], "standing": standing,
        "hardStop": bool(re.search(r"\bhard stop\b", asked, re.I)),
    }
