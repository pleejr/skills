"""Turn a session's closing message into a card. Knows the writing style, not the agent."""
import re

DECISION = re.compile(r"^\s*\*\*Decision:?\*\*:?[ \t]*", re.M)
ACTIONS = re.compile(r"^\s*\*\*Actions?:?\*\*:?", re.M)
# A bold list item, or any numbered one, since skipping one would shift what "2" means.
# A later section, such as "**Actions:**" or "**Outside scope:**", ends the options.
HEADING = re.compile(r"^(?:#{1,6}\s|\*\*[^*]+(?::\*\*|\*\*:|\*\*$))")
OPTION = re.compile(r"^(?:(\d+)[.)]|[-*])\s+\*\*(.+?)\*\*\s*(.*)$")
PLAIN = re.compile(r"^(\d+)[.)]\s+(.+)()$")
ITEM = re.compile(r"^(?:\d+[.)]|[-*])\s")
SEPARATOR = re.compile(r"^\s*[:.,](?=\s|$)")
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


def is_standing(title):
    return title.lower().startswith(STANDING)


def follows(options, mark):
    """The options are one list: the same kind of marker throughout, and numbers that count up."""
    marks = [o["mark"] for o in options if o["mark"] or not is_standing(o["title"])]
    if not marks:
        return True
    return int(mark) == int(marks[-1]) + 1 if mark and marks[-1] else mark == marks[-1]


def parse(text):
    found = last_outside_fences(DECISION, text)
    if not found:
        kind = "action" if last_outside_fences(ACTIONS, text) else "idle"
        return {"kind": kind, "question": "", "context": text, "options": [], "standing": [], "hardStop": False}
    question, options, rest = [], [], []  # rest is everything else, still shown on the card.
    asked_text = text[found.end():]
    spans, offset, gap, closed, ended = fences(asked_text), 0, False, False, False
    for raw in asked_text.splitlines(keepends=True):
        line, fenced = raw.rstrip(), any(a <= offset < b for a, b in spans)
        offset += len(raw)
        ended = ended or (not fenced and bool(options) and bool(HEADING.match(line)))
        item = None if fenced or ended else OPTION.match(line) or PLAIN.match(line)
        if item and (is_standing(item[2]) or not closed and follows(options, item[1] or "")):
            options.append({"mark": item[1] or "", "title": item[2].strip().rstrip(":"),
                            "detail": SEPARATOR.sub("", item[3]).strip()})
        elif options and line and line[0].isspace() and not (fenced or ended or closed):
            options[-1]["detail"] = (options[-1]["detail"] + " " + line.strip()).strip()
        elif options and line and not (fenced or ended or closed or gap or ITEM.match(line)):
            options[-1]["detail"] = (options[-1]["detail"] + " " + line.strip()).strip()
        elif options or rest or fenced or ITEM.match(line) or line.startswith("|") or (question and gap):
            rest.append(line)
            closed = closed or bool(options and line and not fenced)
        elif line:
            question.append(line.strip())
        gap = not line
    standing = [o for o in options if o["title"].lower().startswith(STANDING)]
    asked, before = " ".join(question), text[:found.start()].strip()
    return {
        "kind": "decision", "question": asked, "context": "\n\n".join(filter(None, [before, "\n".join(rest).strip()])),
        "options": [o for o in options if o not in standing], "standing": standing,
        "hardStop": bool(re.search(r"\bhard stop\b", asked, re.I)),
    }
