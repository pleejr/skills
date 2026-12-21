#!/usr/bin/env python3
"""List candidate lists missing the Oxford comma in an HTML page, or in plain text.

Usage: serial-comma-scan.py FILE...   (an index.html, or a plain-text file holding the title and description)

Reads each file whole, drops comments and <style>, turns block tags into a " | " break so
table cells and paragraphs never fuse, keeps the text of title, alt, aria-label, and
content attributes, deletes inline tags, and decodes entities. Then prints each
"A, B and C" shape (and, or, nor, and/or) with its line number and the words after the
conjunction. Items may hold parentheses and in-token dots or colons (sts:AssumeRole, main.tf, v1.2). It still over-matches (two-item lists after a clause comma,
appositives, items that contain "and"); read every hit and fix only real lists of
three or more. Known gaps: an item wrapped across a source line, lists of quoted items
("a", "b" and "c"), text inside backticks, an abbreviation such as "e.g." inside an
item, and a list around an inline tag that carries a title attribute. Prints a final count line; exit 0 always,
since the reading is the check.
"""
import html
import re
import sys

ITEM = r"(?:[^,;\"'`<>|.:\n]|[.:](?!\s)|(?<=\w)'(?=\w))"
PATTERN = re.compile(
    r"(" + ITEM + r"{1,120}),\s+(" + ITEM + r"{1,120}?)\s+(and/or|and|or|nor)\s+(?=(\S+(?:\s+\S+){0,2}))"
)
BLOCK = r"td|th|li|p|div|tr|h\d|ul|ol|table|section|header|footer|nav|figure|pre"
ATTRS = re.compile(r"\b(?:title|alt|aria-label|content)\s*=\s*\"([^\"]*)\"")


def newlines(match, sep=""):
    return ("\n" * match.group(0).count("\n")) or sep


def text_of(raw):
    text = re.sub(r"<!--.*?-->|<style\b.*?</style>", newlines, raw, flags=re.S | re.I)
    text = re.sub(
        r"<[A-Za-z][^>]*>",
        lambda m: " | ".join([""] + ATTRS.findall(m.group(0)) + [""]) + newlines(m)
        if ATTRS.search(m.group(0)) else m.group(0),
        text,
    )
    text = re.sub(r"<br\b[^>]*>", lambda m: newlines(m, " "), text, flags=re.I)
    text = re.sub(r"</?(?:" + BLOCK + r")\b[^>]*>", lambda m: newlines(m, " | "), text, flags=re.I)
    text = re.sub(r"</?[A-Za-z!][^>]*>", newlines, text)
    return html.unescape(text).replace("\u00a0", " ")


hits = 0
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
print(f"serial-comma-scan: {hits} candidate(s) to read")
