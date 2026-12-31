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

# --- overwriting a file that is already here ------------------------------------------------
O="$T/repo/machines/OldMac"; mkdir -p "$O/hooks" "$T/nocp" "$T/nomv" "$T/clock"
printf '#!/bin/sh\necho new\n' >"$O/hooks/h.sh"; chmod 755 "$O/hooks/h.sh"; echo '# new' >"$O/CLAUDE.md"
printf '#!/bin/sh\necho "cp: disk says no" >&2\nexit 1\n' >"$T/nocp/cp"
printf '#!/bin/sh\nfor a; do l="$a"; done\ncase "$l" in *CLAUDE.md) exit 1 ;; esac\nexec /bin/mv "$@"\n' >"$T/nomv/mv"
printf '#!/bin/sh\necho 20260101000000\n' >"$T/clock/date"; chmod +x "$T/nocp/cp" "$T/nomv/mv" "$T/clock/date"
C="$T/cfg"
mine() { rm -rf "$C"; mkdir -p "$C/hooks"; echo "$T/repo" >"$C/machine-config-repo"
  echo '{"model":"mine"}' >"$C/settings.json"; chmod 600 "$C/settings.json"; echo '# mine' >"$C/CLAUDE.md"; echo mine >"$C/hooks/h.sh"; }

mine; out="$(PATH="$T/nocp:$PATH" run "$here/restore.sh" --from OldMac)"; code=$?
check "no backup, no overwrite"                     'grep -q mine "$C/settings.json" && grep -q mine "$C/CLAUDE.md" && grep -q mine "$C/hooks/h.sh"'
check "and it exits 4 and lists all three"          '[ "$code" = 4 ] && [ "$(sed -n "/NOT COMPLETE/,\$p" <<<"$out" | grep -c "^  ")" = 3 ]'
check "and never says that a backup was kept"       '! grep -q "backup kept" <<<"$out"'
check "and still prints the manual checklist"       'grep -q "gh auth login" <<<"$out"'
# The marketplace step rewrites settings.json as well, and must not touch one that was refused.
git init -q "$T/gh"; git -C "$T/gh" remote add origin git@github.com:someone/mkt.git
mine; printf '{"extraKnownMarketplaces":{"gh":{"source":{"source":"directory","path":"%s"}}}}\n' "$T/gh" >"$C/settings.json"; cp "$C/settings.json" "$T/before.json"
out="$(PATH="$T/nocp:$PATH" run "$here/restore.sh" --from OldMac)"
check "a refused settings.json is not rewritten later" 'cmp -s "$C/settings.json" "$T/before.json" && grep -q "marketplaces not checked" <<<"$out"'
chmod 555 "$C"; out="$(run "$here/remote-marketplaces.sh")"; code=$?; chmod 755 "$C"
check "marketplaces: a failed write leaves it whole"  '[ "$code" != 0 ] && cmp -s "$C/settings.json" "$T/before.json" && grep -q "could not write" <<<"$out"'
chmod 444 "$C/settings.json"; out="$(run "$here/remote-marketplaces.sh")"; code=$?
check "marketplaces: a read-only file is refused"     '[ "$code" != 0 ] && cmp -s "$C/settings.json" "$T/before.json" && grep -q "read-only" <<<"$out"'
chmod 644 "$C/settings.json"; cp "$T/before.json" "$O/settings.json"; chmod 555 "$C"
out="$(run "$here/restore.sh" --from OldMac)"; code=$?; chmod 755 "$C"; echo '{"model":"old"}' >"$O/settings.json"
check "and restore does not call that complete"       '[ "$code" = 4 ] && grep -q "^  the plugin marketplaces" <<<"$out"'
mkdir -p "$C/plugins"; sed 's/^{"extraKnownMarketplaces"://; s/}$//' "$T/before.json" >"$C/plugins/known_marketplaces.json"; chmod 444 "$C/plugins/known_marketplaces.json"
run "$here/remote-marketplaces.sh" >/dev/null
check "marketplaces: a second run still sees the work" 'run "$here/remote-marketplaces.sh" --check >/dev/null; [ $? = 1 ]'
rm -rf "$C/plugins"
chmod 640 "$C/settings.json"; run "$here/remote-marketplaces.sh" >/dev/null
check "marketplaces: CONTROL, it writes, same mode"   'grep -q someone/mkt "$C/settings.json" && [ "$(ls -l "$C/settings.json" | cut -c1-10)" = "-rw-r-----" ]'
# A rename that succeeds and still reports a failure: the backup is then the only old text.
mkdir "$T/liar"; printf '#!/bin/sh\n/bin/mv "$@"\nexit 1\n' >"$T/liar/mv"; chmod +x "$T/liar/mv"
mine; PATH="$T/liar:$PATH" run "$here/restore.sh" --from OldMac >/dev/null
check "a backup that differs is never dropped"      'grep -q mine "$C"/CLAUDE.md.bak.* 2>/dev/null'
mine; out="$(PATH="$T/nomv:$PATH" run "$here/restore.sh" --from OldMac)"; code=$?
check "one failed write leaves that file whole"     '[ "$code" = 4 ] && grep -q mine "$C/CLAUDE.md" && ! ls "$C"/CLAUDE.md.* >/dev/null 2>&1'
check "and the others are restored"                 'grep -q old "$C/settings.json" && grep -q new "$C/hooks/h.sh"'
mine; out="$(run "$here/restore.sh" --from OldMac)"; code=$?
check "CONTROL: nothing fails, it exits 0"          '[ "$code" = 0 ] && ! grep -q "NOT RESTORED\|NOT COMPLETE" <<<"$out"'
check "each old text is in a backup"                'grep -q mine "$C"/settings.json.bak.* && grep -q mine "$C"/CLAUDE.md.bak.* && grep -q mine "$C"/hooks/h.sh.bak.*'
check "a restored hook is executable"               '[ -x "$C/hooks/h.sh" ]'
check "settings.json stays private"                 '[ "$(ls -l "$C/settings.json" | cut -c1-10)" = "-rw-------" ]'
check "and so does its backup"                      '[ "$(ls -l "$C"/settings.json.bak.* | cut -c1-10)" = "-rw-------" ]'
rm -rf "$C"/*.bak.*; for n in 1 2; do echo "mine $n" >"$C/CLAUDE.md"; PATH="$T/clock:$PATH" run "$here/restore.sh" --from OldMac >/dev/null; done
check "two backups in one second are both kept"     '[ "$(cat "$C"/CLAUDE.md.bak.* | sort | tr "\n" " ")" = "mine 1 mine 2 " ]'
mine; run "$here/restore.sh" --from OldMac --dry-run >/dev/null
check "a dry run writes nothing"                    'grep -q mine "$C/settings.json" && ! ls "$C"/*.bak.* >/dev/null 2>&1'

# --- install.sh, which edits settings.json --------------------------------------------------
wired() { grep -q autosave.sh "$C/settings.json"; }
mine; mkdir "$C/session-checks.d"
out="$(PATH="$T/nocp:$PATH" run "$here/install.sh")"; code=$?
check "install: no backup, no edit"                 '[ "$code" = 2 ] && ! wired && grep -q "could not back up" <<<"$out"'
check "install: and does not go on to the links"    '[ -z "$(ls -A "$C/session-checks.d")" ]'
sed 's/CLAUDE.md/settings.json/' "$T/nomv/mv" >"$T/mv2"; cp "$T/mv2" "$T/nomv/mv"
out="$(PATH="$T/nomv:$PATH" run "$here/install.sh")"; code=$?
check "install: a failed write changes nothing"     '[ "$code" = 2 ] && ! wired && grep -q mine "$C/settings.json" && ! ls "$C"/settings.json.* >/dev/null 2>&1'
run "$here/install.sh" >/dev/null
check "install: CONTROL, it wires the hook"         'wired && grep -q mine "$C/settings.json" && ls "$C"/settings.json.bak.* >/dev/null'
run "$here/install.sh" --remove >/dev/null
check "install: and removes it"                     '! wired && grep -q mine "$C/settings.json"'
echo '{"hooks":{"SessionEnd":[{"matcher":"x"}]}}' >"$C/settings.json"; run "$here/install.sh" >/dev/null
run "$here/install.sh" --remove >/dev/null; code=$?
check "install: an entry without hooks is kept"     '[ "$code" = 0 ] && ! wired && [ "$(jq -c .hooks.SessionEnd "$C/settings.json")" = "[{\"matcher\":\"x\"}]" ]'
echo '{"hooks":{"SessionEnd":["x",5]}}' >"$C/settings.json"; run "$here/install.sh" --remove >/dev/null
check "install: and so is one that is no object"    '[ "$(jq -c .hooks.SessionEnd "$C/settings.json")" = "[\"x\",5]" ]'
for bad in "" "[]" '{"hooks":"x"}'; do
  printf '%s' "$bad" >"$C/settings.json"; out="$(run "$here/install.sh")"; code=$?
  check "install: says it cannot edit '$bad'"       '[ "$code" = 2 ] && [ "$(cat "$C/settings.json")" = "$bad" ] && ! grep -q "already present" <<<"$out"'
done
exit "$fail"
