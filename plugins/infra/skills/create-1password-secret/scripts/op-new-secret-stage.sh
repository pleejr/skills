#!/usr/bin/env bash
# Stage an op-new-secret command in a new terminal pane, split right of the current
# Herdr pane, typed but NOT run: the operator presses Enter and answers the prompts.
#
#   op-new-secret-stage <op-new-secret arguments...>
#
# Arguments carry metadata only (vault, title, type, notes, username, hostname, url, tags).
# The session that calls this never holds the value, so it has none to pass; the refusal
# below only catches a flag that names one by mistake.
# Outside Herdr it prints the command for the operator to run in a terminal of their own.
#
# Exit: 0 staged or printed · 1 herdr failed · 2 usage
set -euo pipefail

# Resolve this file through the bin/ symlink before finding its sibling.
src="${BASH_SOURCE[0]}"
while [ -L "$src" ]; do
  dir="$(cd -P "$(dirname "$src")" && pwd)"; src="$(readlink "$src")"; [[ "$src" == /* ]] || src="$dir/$src"
done
HERE="$(cd -P "$(dirname "$src")" && pwd)"
TOOL="$HERE/op-new-secret.sh"

[ $# -gt 0 ] || { echo "usage: op-new-secret-stage --vault <vault> --title <title> --type <type> [...]" >&2; exit 2; }
for a in "$@"; do
  case "$a" in --password*|--secret*|--credential*|--value*) echo "op-new-secret-stage: refusing $a; secrets are typed at the prompt" >&2; exit 2 ;; esac
  # send-text types into the pane: a Tab would complete and a control character could cancel the line.
  [[ ! "$a" =~ [[:cntrl:]] ]] || { echo "op-new-secret-stage: refusing an argument with a control character" >&2; exit 2; }
done

# Single-quote every word: the pane may run zsh, where printf %q output can still glob
# (an unquoted # is an extended-glob operator) and fail with "no matches found".
sq() { local q="'\\''" s; s="${1//\'/$q}"; printf "'%s'" "$s"; }
# Always the absolute path, run by an absolute bash: the new pane's shell does not inherit
# this session's PATH, so neither a bare `op-new-secret` nor `env bash` can be relied on there.
cmd="$(sq "$(command -v bash)") $(sq "$TOOL")"
for a in "$@"; do
  if [[ "$a" =~ ^--[a-z][a-z-]*$ ]]; then cmd+=" $a"; else cmd+=" $(sq "$a")"; fi
done

# Validate in the session first, so an argument error shows here and never in the pane.
"$TOOL" --check "$@" --staged || exit 2
# The last word is a bare --staged: a plain value pasted before Enter joins it and is refused,
# instead of joining the last real argument and being stored as a tag or note. Shell syntax in
# such a paste still acts before the script runs; that is the accepted risk of typed-not-run.
cmd+=" --staged"

if [ "${HERDR_ENV:-}" != 1 ] || ! command -v herdr >/dev/null 2>&1; then
  echo "not inside Herdr; run this in a terminal of your own:"
  echo "$cmd"
  exit 0
fi

origin="$(herdr pane current 2>/dev/null | jq -r '.result.pane.pane_id // empty' || true)"
# A private empty directory, not the session's repo: a mispaste with a redirect then writes
# there, never into a working tree where it could be committed.
PANE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/op-new-secret.XXXXXX")" && chmod 700 "$PANE_DIR"
out="$(herdr pane split --current --direction right --cwd "$PANE_DIR")" || { echo "op-new-secret-stage: herdr pane split failed" >&2; exit 1; }
pane="$(jq -r '.result.pane.pane_id // empty' <<<"$out")"
[ -n "$pane" ] || { echo "op-new-secret-stage: no pane id in: $out" >&2; exit 1; }

# Wait for the new shell's prompt so the staged text is not swallowed by shell start-up.
herdr pane wait-output "$pane" --regex '(?m)[❯$%#>] ?\s*$' --source visible --timeout 8000 >/dev/null 2>&1 || true

# send-text types without Enter: the command sits at the prompt until the operator runs it.
echo "opened pane $pane"
herdr pane send-text "$pane" "$cmd" >/dev/null || { herdr pane close "$pane" >/dev/null 2>&1; echo "op-new-secret-stage: send-text failed; closed pane $pane" >&2; exit 1; }
# Focus moves by direction from a source pane: the new pane is right of the one we split.
[ -z "$origin" ] || herdr pane focus --pane "$origin" --direction right >/dev/null 2>&1 || true
focused="$(herdr pane get "$pane" 2>/dev/null | jq -r '.result.pane.focused // false')"
echo "staged in pane $pane (not run; focused: $focused): $cmd"
