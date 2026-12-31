#!/usr/bin/env bash
# restore.sh on a replacement machine: which snapshot it picks when none is named.
set -uo pipefail
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
snapshot() { mkdir -p "$1"; echo "{\"model\":\"$2\"}" >"$1/settings.json"; printf '# repos\n' >"$1/repos.txt"; }
run() { env -u MACHINE_CONFIG_REPO CLAUDE_CONFIG_DIR="$T/cfg" MACHINE_CONFIG_HOST=NewMac MC_REPOS_DIR="$T/none" "$@" 2>&1; }

snapshot "$T/repo/machines/OldMac" old; git init -q "$T/repo"
mkdir "$T/cfg"
run "$here/init.sh" "$T/repo" >/dev/null
out="$(run "$here/restore.sh")"
check "after init, the only real snapshot is used"  'grep -q "using the only one available" <<<"$out"'
check "after init, its settings arrive"             'grep -q old "$T/cfg/settings.json" 2>/dev/null'

snapshot "$T/repo/machines/ThirdMac" third
rm -rf "$T/cfg"; mkdir "$T/cfg"; echo "$T/repo" >"$T/cfg/machine-config-repo"
out="$(run "$here/restore.sh")"; code=$?
check "with two snapshots it refuses"               '[ "$code" = 1 ] && [ ! -e "$T/cfg/settings.json" ]'
check "and lists them"                              'grep -q OldMac <<<"$out" && grep -q ThirdMac <<<"$out"'
check "and leaves out the empty one"                '! grep -q "^  NewMac" <<<"$out"'
run "$here/restore.sh" --from ThirdMac >/dev/null
check "--from picks one"                            'grep -q third "$T/cfg/settings.json"'

snapshot "$T/repo/machines/NewMac" own
run "$here/restore.sh" >/dev/null
check "this machine's own snapshot comes first"     'grep -q own "$T/cfg/settings.json"'
exit "$fail"
