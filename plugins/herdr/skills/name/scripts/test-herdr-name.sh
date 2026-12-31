#!/usr/bin/env bash
# Drives herdr-name.sh against a stub herdr that keeps one label in a file.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
mkdir "$work/bin"
cat >"$work/bin/herdr" <<'SH'
#!/usr/bin/env bash
if [ -e "$STUB/down" ] && [ "$1 $2" != "workspace get" ]; then echo '{"error":"server not reachable"}' >&2; exit 1; fi
case "$1 $2" in
  "workspace get") printf '{"result":{"workspace":{"label":"%s","tokens":{}}}}\n' "$(cat "$STUB/label")" ;;
  "workspace rename") printf '%s' "$4" >"$STUB/label"; echo '{"result":{}}' ;;
  "workspace report-metadata") [ -e "$STUB/nometa" ] && exit 1; printf '%s\n' "$*" >>"$STUB/meta"; echo '{"result":{}}' ;;
  "pane list") cat "$STUB/panes" ;;
esac
SH
chmod +x "$work/bin/herdr"
export STUB="$work" PATH="$work/bin:$PATH" HERDR_ENV=1 HERDR_WORKSPACE_ID=wT HERDR_NAME_STATE_DIR="$work/state"
N="$here/herdr-name.sh"
printf 'General' >"$work/label"
echo '{"result":{"panes":[{"agent":"claude"}]}}' >"$work/panes"

touch "$work/down"
out="$("$N" set "Billing Auth" "Fix token refresh" 2>"$work/err")"; code=$?
check "a failed rename is not reported as done" '[[ $out != *"Billing Auth"* ]]'
check "a failed rename says so"                 'grep -q "rename failed" "$work/err"'
check "a failed rename still exits 0"           '[ "$code" = 0 ]'
check "a failed rename saves no original"       '[ ! -e "$work/state/wT.orig" ]'
rm "$work/down"

"$N" set "Billing Auth" "Fix token refresh" >/dev/null
check "set renames the space"        '[ "$(cat "$work/label")" = "Billing Auth" ]'
check "set sends the topic"          'grep -q "topic=Fix token refresh" "$work/meta"'
"$N" set "Billing Tokens" "Rotate the keys" >/dev/null
check "a second set keeps the first original" '[ "$(cat "$work/state/wT.orig")" = General ]'
err="$("$N" set "Billing Auth" "Untangle every expired refresh token" 2>&1 >/dev/null)"
check "a long topic is trimmed on a word" '[ "$err" = "topic trimmed to 28 chars: Untangle every expired" ]'

touch "$work/nometa"; out="$("$N" set "Billing Auth" "Fix token refresh" 2>"$work/err")"; rm "$work/nometa"
check "a failed topic is not reported as set" '[[ $out == *"Billing Auth"* && $out != *topic* ]] && grep -q "topic failed" "$work/err"'

echo '{"result":{"panes":[{"agent":"claude"},{"agent":"claude"}]}}' >"$work/panes"
"$N" reset >/dev/null
check "reset leaves a shared space alone" '[ "$(cat "$work/label")" = "Billing Auth" ]'
echo '{"result":{"panes":[{"agent":"claude"}]}}' >"$work/panes"
touch "$work/down"; out="$("$N" reset 2>/dev/null)"; rm "$work/down"
check "a failed reset is not reported as done" '[[ $out != *restored* ]]'
check "a failed reset keeps the original"      '[ -e "$work/state/wT.orig" ]'
touch "$work/nometa"; err="$("$N" reset 2>&1 >/dev/null)"; rm "$work/nometa"
check "reset reports a topic it did not clear" '[[ $err == *"topic failed"* ]]'
check "reset restores the original" '[ "$(cat "$work/label")" = General ]'
exit "$fail"
