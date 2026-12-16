#!/usr/bin/env bash
# Stage an op-new-secret command in a new terminal pane, split right of the current
# Herdr pane, typed but NOT run: the operator presses Enter and answers the prompts.
#
#   op-new-secret-stage <op-new-secret arguments...>
#
# Arguments carry metadata only (vault, title, type, notes, username, hostname, url, tags);
# the script refuses anything else, so a secret can never be staged on a command line.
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
done

# Single-quote every word: the pane may run zsh, where printf %q output can still glob
# (an unquoted # is an extended-glob operator) and fail with "no matches found".
sq() { local s="${1//\'/\'\\\'\'}"; printf "'%s'" "$s"; }
# Prefer the bare bin/ command when it is on PATH; it reads better in the pane.
if command -v op-new-secret >/dev/null 2>&1; then cmd="op-new-secret"; else cmd="$(sq "$TOOL")"; fi
for a in "$@"; do
  if [[ "$a" =~ ^--[a-z][a-z-]*$ ]]; then cmd+=" $a"; else cmd+=" $(sq "$a")"; fi
done

if [ "${HERDR_ENV:-}" != 1 ] || ! command -v herdr >/dev/null 2>&1; then
  echo "not inside Herdr; run this in a terminal of your own:"
  echo "$cmd"
  exit 0
fi

out="$(herdr pane split --current --direction right --cwd "$PWD")" || { echo "op-new-secret-stage: herdr pane split failed" >&2; exit 1; }
pane="$(jq -r '.result.pane.pane_id // empty' <<<"$out")"
[ -n "$pane" ] || { echo "op-new-secret-stage: no pane id in: $out" >&2; exit 1; }

# Wait for the new shell's prompt so the staged text is not swallowed by shell start-up.
herdr pane wait-output "$pane" --regex '[❯$%#>] ?$' --source visible --timeout 8000 >/dev/null 2>&1 || sleep 2

# send-text types without Enter: the command sits at the prompt until the operator runs it.
herdr pane send-text "$pane" "$cmd" >/dev/null
herdr pane focus --current --direction right >/dev/null 2>&1 || true
echo "staged in pane $pane (not run): $cmd"
