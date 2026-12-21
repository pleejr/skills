#!/usr/bin/env python3
"""List candidate comma faults in an HTML page or a plain-text file.

Usage: serial-comma-scan.py FILE...   (an index.html or a plain-text file holding the title and description)

Two sections: lists of three or more missing the Oxford comma, then commas before a
conjunction that close no list (the conjunction section below names which).

Reads each file whole, drops comments and <style> (scripts stay: their strings render as text), turns block tags into a " | " break so
table cells and paragraphs never fuse, keeps the text of title, alt, aria-label, and
content attributes, deletes inline tags, and decodes entities. Then prints each
"A, B and C" shape (and, or, nor, and/or, &) with its line number and the words after the
conjunction. Items may hold parentheses and in-token dots or colons (sts:AssumeRole, main.tf, v1.2). It still over-matches (two-item lists after a clause comma,
appositives, items that contain "and"); read every hit and fix only real lists of
three or more. Known gaps: an item wrapped across a source line, lists of quoted items
("a", "b" and "c", or single-quoted), text inside backticks, an abbreviation such as "e.g." inside an
item, and a list around an inline tag that carries a title, alt, aria-label, or content
attribute. The conjunction section checks and, but, or, nor, so, yet, and the common subordinators
(since, because, although, though, unless, whereas, while, whenever, when, wherever,
whether, once, if, until); it passes a
clause comma in a sentence that already holds a comma (an introductory phrase, an aside)
as a list close; it flags a correct Oxford comma after an item longer than six words or
between quoted items. Commas inside numbers (1,200) are masked before both sections run. Plural possessives
(users' roles) end an item. In script code a comparison such as a<b reads as a tag and hides
the text up to the next >; a literal < or > in prose ends an item. Multi-word subordinators
(even though, as long as) are not scanned. Prints a final count line and exits 0: the reading is the check.
"""
import html
import re
import sys

ITEM = r"(?:[^,;\"'`<>|.:\n]|[.:](?!\s)|(?<=\w)'(?=\w))"
PATTERN = re.compile(
    r"(?i)(" + ITEM + r"{1,120}),\s+(" + ITEM + r"{1,120}?)\s+(and/or|and|or|nor|&)\s+(?=(\S+(?:\s+\S+){0,2}))"
)
BLOCK = r"td|th|li|p|div|tr|h\d|ul|ol|table|section|header|footer|nav|figure|pre|dt|dd|caption|summary|button|blockquote|main|article|aside|figcaption|label|text"
ATTRS = re.compile(r"(?<![\w-])(?:title|alt|aria-label|content)\s*=\s*(?:\"([^\"]*)\"|'([^']*)')")


def newlines(match, sep=""):
    return ("\n" * match.group(0).count("\n")) or sep


def text_of(raw):
    text = re.sub(r"<!--.*?-->|<style\b.*?</style>", newlines, raw, flags=re.S | re.I)
    text = re.sub(
        r"<[A-Za-z][^>]*>",
        lambda m: " | ".join([""] + ["".join(v) for v in ATTRS.findall(m.group(0))] + [""]) + newlines(m)
        if ATTRS.search(m.group(0)) else m.group(0),
        text,
    )
    text = re.sub(r"<br\b[^>]*>", lambda m: newlines(m, " "), text, flags=re.I)
    text = re.sub(r"</?(?:" + BLOCK + r")\b[^>]*>", lambda m: newlines(m, " | "), text, flags=re.I)
    text = re.sub(r"</?[A-Za-z!][^>]*>", newlines, text)
    text = html.unescape(text).replace("\u00a0", " ")
    return re.sub(r"(?<=\d),(?=\d{3}\b)", "\u2009", text)  # mask digit-group commas


CONJ = re.compile(
    r",\s+(and/or|and|or|but|so|nor|yet|&|since|because|although|though|unless|whereas|while|whenever|when|wherever|whether|once|if|until)(?=[\s,\u2013\u2014])",
    re.I,
)

hits = 0
conj = 0
for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as handle:
        text = text_of(handle.read())
    for match in PATTERN.finditer(text):
        if re.match(r"(and|or|nor)\s", match.group(2)):
            continue  # ", and X or": the serial comma is already there
        hits += 1
        line = text.count("\n", 0, match.start()) + 1
        shown = " ".join((match.group(0) + match.group(4)).split())
        print(f"{path}:{line}: …{shown[-100:]}")
    offset = 0
    for segment in re.split(r'((?<=[.;:?!|])[)\u201d\u2019\']?\s+|\n\s*\n|")', text):
        for match in CONJ.finditer(segment):
            chunks = segment[:match.start()].split(",")
            if (len(chunks) >= 2 and len(chunks[-1].split()) <= 6 and match.group(1).lower() in ("and", "or", "nor", "and/or", "&")
                    and not re.match(r"\s*(and|or)\s", chunks[-1])):
                continue  # closes a list: "a, b, and c"
            conj += 1
            line = text.count("\n", 0, offset + match.start()) + 1
            shown = " ".join(segment[max(0, match.start() - 50):match.end() + 25].split())
            print(f"{path}:{line}: conjunction comma: …{shown}")
        offset += len(segment)
print(f"serial-comma-scan: {hits} list candidate(s), {conj} conjunction comma(s) to read")
