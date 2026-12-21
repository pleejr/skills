#!/usr/bin/env python3
"""List candidate lists missing the Oxford comma in an HTML page's text.

Usage: serial-comma-scan.py index.html
Strips tags, then prints each "A, B and C" / "A, B or C" shape with its line number.
It over-matches (two-item lists, appositives, compound items), so read every hit and fix
only real lists of three or more. Exit 0 always: the reading is the check.
"""
import re
import sys

PATTERN = re.compile(r"([^,.;:()\n]{1,60}), ([^,.;:()\n]{1,60}?) (and|or) ")

for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as handle:
        for number, line in enumerate(handle, 1):
            text = re.sub(r"<[^>]+>", "", line)
            for match in PATTERN.finditer(text):
                if re.match(r"(and|or) ", match.group(2)):
                    continue  # ", and X or": the serial comma is already there
                print(f"{path}:{number}: …{match.group(0)[-70:]}")
