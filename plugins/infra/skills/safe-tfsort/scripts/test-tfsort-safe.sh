#!/usr/bin/env bash
# Checks tfsort_safe.py against a stub that behaves like the tfsort versions that
# dropped comments: it sorts the blocks and prints no comment at all.
# No pipefail: grep -q leaves at the first match, and if the command before it is still writing,
# pipefail reports that command as failed. Preventive: not seen with the short output used here.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

# The result must not depend on which of terraform and tofu this machine has.
mkdir "$work/bin"; printf '#!/bin/sh\nexit 0\n' >"$work/bin/terraform"; chmod +x "$work/bin/terraform"
export PATH="$work/bin:$PATH"

cat >"$work/stub" <<'PY'
#!/usr/bin/env python3
import re, sys
text = open(sys.argv[1]).read()
blocks = re.findall(r'(?ms)^(?:variable|output) "[^"]+" \{.*?^\}$', text)
open(sys.argv[1], "w").write("\n\n".join(sorted(blocks)) + "\n")
PY
chmod +x "$work/stub"

cat >"$work/v.tf" <<'TF'
# File header.

# Zebra is the stripe count.
variable "zebra" {
  type = number
}

# variable "old" {
#   type = string
# }

# Alpha is first.
variable "alpha" {
  type = string
}
TF
cp "$work/v.tf" "$work/orig"
run() { python3 "$here/tfsort_safe.py" --tfsort-bin "$work/stub" "$@"; }

out="$(run --dry-run "$work/v.tf")"
check "dry run reports restored" '[[ $out == *restored* ]]'
check "dry run writes nothing" 'cmp -s "$work/v.tf" "$work/orig"'
run "$work/v.tf" >/dev/null
check "no line is lost" '[ "$(grep -v "^$" "$work/v.tf" | sort)" = "$(grep -v "^$" "$work/orig" | sort)" ]'
check "alpha comes first" '[ "$(grep -n "^variable" "$work/v.tf" | head -1 | cut -d: -f2-)" = "variable \"alpha\" {" ]'
check "file header stays at the top" '[ "$(head -1 "$work/v.tf")" = "# File header." ]'
check "first block keeps its own comment" 'grep -B1 "^variable \"zebra\"" "$work/v.tf" | grep -q "Zebra is the stripe count"'

# A header that holds a blank line must stay whole: cut there, a block lands inside it.
printf '%s\n' '/* Inputs for the module.' '' 'Keep these sorted. */' 'variable "zebra" {' '}' '' 'variable "alpha" {' '}' >"$work/c.tf"
run "$work/c.tf" >/dev/null
check "a block comment at the top stays whole" '[ "$(sed -n 3p "$work/c.tf")" = "Keep these sorted. */" ]'
printf '%s\n' 'locals {' '  a = 1' '' '  b = 2' '}' 'variable "zebra" {' '}' '' 'variable "alpha" {' '}' >"$work/l.tf"
run "$work/l.tf" >/dev/null
check "another block at the top stays whole" '[ "$(sed -n 1,5p "$work/l.tf" | tr "\n" "|")" = "locals {|  a = 1||  b = 2|}|" ]'
# Version 0.7.1 kept a comment that touches its block, and dropped one that stands apart.
cat >"$work/attached-stub" <<'PY'
#!/usr/bin/env python3
import re, sys
text = open(sys.argv[1]).read()
found = re.findall(r'(?ms)^((?:#[^\n]*\n)*)((?:variable|output) "[^"]+" \{.*?^\}$)', text)
open(sys.argv[1], "w").write("\n\n".join(c + b for c, b in sorted(found, key=lambda f: f[1])) + "\n")
PY
chmod +x "$work/attached-stub"
printf '%s\n' '# --- network ---' '' 'variable "zeta" {' '}' '' '# --- compute ---' '' 'variable "alpha" {' '}' >"$work/s.tf"
out="$(python3 "$here/tfsort_safe.py" --tfsort-bin "$work/attached-stub" "$work/s.tf")"
check "a comment that stands apart is restored, still apart" '[[ $out == *restored* ]] && grep -A1 "compute" "$work/s.tf" | tail -1 | grep -q "^$"'

# A brace in a heredoc ends the block early for a line-based parser. The stub reads the
# heredoc, so the blocks it finds in the rebuilt file are not the same.
cat >"$work/heredoc-stub" <<'PY'
#!/usr/bin/env python3
import sys
blocks, block, end = [], None, None
for line in open(sys.argv[1]).read().split("\n"):
    if block is None and line.startswith(("variable ", "output ")):
        block = []
    if block is None:
        continue
    block.append(line)
    if end:
        end = None if line.strip() == end else end
    elif "<<" in line:
        end = line.split("<<")[1].strip("-")
    elif line.startswith("}"):
        blocks.append("\n".join(block)); block = None
open(sys.argv[1], "w").write("\n\n".join(sorted(blocks)) + "\n")
PY
chmod +x "$work/heredoc-stub"
printf '%s\n' '# c' 'variable "beta" {' '}' '' 'variable "alpha" {' '  description = <<EOT' 'ends with }' 'EOT' '  type = string' '}' >"$work/h.tf"
cp "$work/h.tf" "$work/h.orig"
out="$(python3 "$here/tfsort_safe.py" --tfsort-bin "$work/heredoc-stub" "$work/h.tf")"; code=$?
check "a block that would land inside a heredoc is reverted" '[[ $code = 1 && $out == *"same blocks"* ]] && cmp -s "$work/h.tf" "$work/h.orig"'
exit "$fail"
