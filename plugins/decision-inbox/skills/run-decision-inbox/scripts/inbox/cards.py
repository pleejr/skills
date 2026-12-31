"""Turn a session's closing message into a card. Knows the writing style, not the agent."""
import re

DECISION = re.compile(r"^\s*\*\*Decision:?\*\*:?[ \t]*", re.M)
ACTIONS = re.compile(r"^\s*\*\*Actions?:?\*\*:?", re.M)
# A bold list item, or any numbered one, since skipping one would shift what "2" means.
OPTION = re.compile(r"^(?:(\d+)[.)]|[-*])\s+\*\*(.+?)\*\*\s*(.*)$")
PLAIN = re.compile(r"^(\d+)[.)]\s+(.+)()$")
FENCE = re.compile(r"^\s*(`{3,}|~{3,})(.*)$")
STANDING = ("autonomous", "auto-ultra")


def fences(text):
    """The (start, end) of every code fence. What is inside one is an example, not a question."""
    spans, inside, start, offset = [], "", 0, 0
    for line in text.splitlines(keepends=True):
        fence = FENCE.match(line.rstrip("\r\n"))
        if fence and inside:
            # Only the same mark, at least as long and alone on its line, closes a fence.
            if fence[1].startswith(inside) and not fence[2].strip():
                spans.append((start, offset + len(line)))
                inside = ""
        elif fence and not (fence[1][0] == "`" and "`" in fence[2]):
            inside, start = fence[1], offset
        offset += len(line)
    if inside:
        spans.append((start, offset))
    return spans


def last_outside_fences(pattern, text):
    spans = fences(text)
    hits = [m for m in pattern.finditer(text) if not any(a <= m.end() - 1 < b for a, b in spans)]
    return hits[-1] if hits else None


def parse(text):
    found = last_outside_fences(DECISION, text)
    if not found:
        kind = "action" if last_outside_fences(ACTIONS, text) else "idle"
        return {"kind": kind, "question": "", "context": text, "options": [], "standing": [], "hardStop": False}
    asked_text = text[found.end():]
    for start, end in reversed(fences(asked_text)):
        asked_text = asked_text[:start] + asked_text[end:]
    steps = ACTIONS.search(asked_text)
    question, options, closing, gap = [], [], [], False
    for line in asked_text[:steps.start() if steps else None].splitlines():
        option = OPTION.match(line) or PLAIN.match(line)
        if option:
            options.append({"mark": option[1] or "", "title": option[2].strip().rstrip(":"),
                            "detail": option[3].lstrip(":., ").strip()})
        elif options and line.strip() and gap and not line[0].isspace():
            closing.append(line.strip())  # A remark after the list is not part of its last option.
        elif options and line.strip():
            options[-1]["detail"] = (options[-1]["detail"] + " " + line.strip()).strip()
        elif line.strip():
            question.append(line.strip())
        gap = not line.strip()
    standing = [o for o in options if o["title"].lower().startswith(STANDING)]
    asked = " ".join(question)
    return {
        "kind": "decision", "question": asked, "context": "\n\n".join(filter(None, [text[:found.start()].strip(), *closing])),
        "options": [o for o in options if o not in standing], "standing": standing,
        "hardStop": bool(re.search(r"\bhard stop\b", asked, re.I)),
    }
