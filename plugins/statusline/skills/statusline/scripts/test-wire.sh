#!/usr/bin/env bash
#
# test-wire.sh — proves the renderer draws what it is given and the wiring
# refuses what is not ours. No network, no writes outside a temp directory:
# every case runs against its own settings.json with --settings.
#
#   ./test-wire.sh
set -uo pipefail
# Hermetic: a launcher's opt-in must never reach real AWS or real state from here.
unset STATUSLINE_AWS_SSO_SESSION STATUSLINE_AWS_SSO_PROFILE STATUSLINE_AWS_SSO_HOURS STATUSLINE_STATE_DIR
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/statusline-tests.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export CLAUDE_PLUGIN_DATA="$tmp/state"
pass=0; fail=0

ok()   { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad()  { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; [ $# -gt 1 ] && printf '       %s\n' "$2"; }
has()  { case "$2" in *"$1"*) return 0;; *) return 1;; esac; }

full_payload='{"model":{"display_name":"Opus 5"},"workspace":{"current_dir":"/tmp/demo"},"session_id":"T1","context_window":{"used_percentage":86.4},"rate_limits":{"five_hour":{"used_percentage":12.9},"seven_day":{"used_percentage":71.2}}}'
bare_payload='{"model":{"display_name":"Opus 5"},"workspace":{"current_dir":"/tmp/demo"},"session_id":"T2"}'

echo "renderer"
out="$(printf '%s' "$full_payload" | NO_COLOR=1 "$here/statusline.sh")"
has 'Opus 5 | demo' "$out" && ok "model and directory" || bad "model and directory" "$out"
has 'ctx 86% — distill now' "$out" && ok "red band at 85%+, truncated not rounded" || bad "ctx band" "$out"
has '5h 12%' "$out" && has '7d 71%' "$out" && ok "both usage windows" || bad "usage windows" "$out"

out="$(printf '%s' "$bare_payload" | NO_COLOR=1 "$here/statusline.sh")"
has 'ctx' "$out" && bad "absent fields draw no segment" "$out" || ok "absent fields draw no segment"
[ -n "$out" ] && ok "still renders without them" || bad "still renders without them"

echo "aws sso"
st="$tmp/sso-state"; bin="$tmp/bin"; calls="$tmp/aws-calls"; mkdir -p "$st" "$bin"
# A stand-in aws: records each call; AWS_STUB_STS picks the sts outcome, with the
# CLI's real messages (an offline refresh names the ".../token" endpoint).
cat > "$bin/aws" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$AWS_CALLS"
[ "$1" = sts ] && echo "home=$HOME rolecache=$([ -e "$HOME/.aws/cli/cache" ] && echo yes || echo no) ssolink=$(readlink "$HOME/.aws/sso")" >> "$AWS_CALLS.env"
case "$1 ${AWS_STUB_STS:-ok}" in
  "sts ok") exit 0 ;;
  "sts expired") echo "Error when retrieving token from sso: Token has expired and refresh failed" >&2; exit 255 ;;
  "sts ssl") echo 'SSL validation failed for https://oidc.us-east-1.amazonaws.com/token [SSL: CERTIFICATE_VERIFY_FAILED]' >&2; exit 255 ;;
  "sts net") echo 'Could not connect to the endpoint URL: "https://oidc.us-east-1.amazonaws.com/token"' >&2; exit 255 ;;
  sso*) [ "${AWS_STUB_LOGIN:-ok}" = ok ] && exit 0; exit 1 ;;
esac
STUB
chmod +x "$bin/aws"
now() { date +%s; }
AMB=$'\033[33m'; RD=$'\033[31m'; DM=$'\033[2m'
render() {
  printf '%s' "$bare_payload" | env -u NO_COLOR PATH="$bin:$PATH" AWS_CALLS="$calls" STATUSLINE_STATE_DIR="$st" \
    STATUSLINE_AWS_SSO_SESSION=tsess STATUSLINE_AWS_SSO_PROFILE=tprof "$@" "$here/statusline.sh"
}
waitfor() { for _ in $(seq 1 25); do grep -q "$1" "$2" 2>/dev/null && return 0; sleep 0.2; done; return 1; }
reset_sso() { rm -rf "$st"/* "$calls" "$calls.env"; }
stamp() { echo $(( $(now) - $1 )) > "$st/sso-login-tsess"; }
checked() { printf '%s %s\n' "$(now)" "$1" > "$st/sso-check-tsess"; mkdir -p "$st/sso-slot-check-tsess-$(( $(now) / 300 ))"; }

reset_sso; checked ok; stamp $(( 5 * 3600 - 90 ))
out="$(render)"; has "${DM}sso 3h01m" "$out" && ok "session clock from the login stamp, dim" || bad "session clock from the login stamp, dim" "$out"
out="$(render STATUSLINE_AWS_SSO_HOURS=012)"; has "sso 7h01m" "$out" && ok "session length is a variable, leading zero ok" || bad "session length is a variable, leading zero ok" "$out"
out="$(render STATUSLINE_AWS_SSO_HOURS=08 2>&1 >/dev/null)"; [ -z "$out" ] && ok "no stderr on the countdown path" || bad "no stderr on the countdown path" "$out"

reset_sso; checked ok; stamp $(( 7 * 3600 + 1830 ))
out="$(render 2>"$tmp/err")"; has "${AMB}sso 29m — login soon" "$out" && ok "amber in the final hour" || bad "amber in the final hour" "$out"
[ -s "$tmp/err" ] && bad "no stderr on the final-hour path" "$(cat "$tmp/err")" || ok "no stderr on the final-hour path"
sleep 1; grep -q 'sso login' "$calls" 2>/dev/null && bad "the final hour starts no login" "$(cat "$calls")" || ok "the final hour starts no login"

reset_sso; stamp $(( 9 * 3600 )); printf '%s ok\n' "$(( $(now) - 400 ))" > "$st/sso-check-tsess"
render AWS_STUB_STS=expired >/dev/null
waitfor "sso login --sso-session tsess" "$calls" && ok "the check that first sees expiry starts a login" || bad "the check that first sees expiry starts a login" "$(cat "$calls" 2>/dev/null)"
for _ in $(seq 1 25); do [ "$(cat "$st/sso-login-tsess")" -ge $(( $(now) - 5 )) ] && break; sleep 0.2; done
[ "$(cat "$st/sso-login-tsess")" -ge $(( $(now) - 5 )) ] && ok "a successful login restamps the clock" || bad "a successful login restamps the clock"
grep -q ' ok$' "$st/sso-check-tsess" && ok "a successful login clears the red" || bad "a successful login clears the red" "$(cat "$st/sso-check-tsess")"

reset_sso; stamp $(( 9 * 3600 )); printf '%s fail\n' "$(( $(now) - 400 ))" > "$st/sso-check-tsess"
out="$(render AWS_STUB_STS=expired 2>"$tmp/err")"; has "${RD}sso expired — aws sso login --sso-session tsess" "$out" && ok "expiry turns red with the login hint" || bad "expiry turns red with the login hint" "$out"
[ -s "$tmp/err" ] && bad "no stderr on the expired path" "$(cat "$tmp/err")" || ok "no stderr on the expired path"
waitfor "sts" "$calls"; sleep 1
grep -q 'sso login' "$calls" && bad "a still-failing check starts no second login" "$(cat "$calls")" || ok "a still-failing check starts no second login"
reset_sso; printf '%s fail\n' "$(now)" > "$st/sso-check-tsess"; mkdir -p "$st/sso-slot-check-tsess-$(( $(now) / 300 ))"
render >/dev/null; sleep 1
[ -f "$calls" ] && bad "a stale fail alone starts nothing" "$(cat "$calls")" || ok "a stale fail alone starts nothing"

reset_sso; checked ok
out="$(render)"; has "${DM}sso ok" "$out" && ok "no stamp yet: sso ok" || bad "no stamp yet: sso ok" "$out"
reset_sso; checked ok; stamp $(( 9 * 3600 ))
out="$(render)"; has "${DM}sso ok" "$out" && ok "past the assumed length, still passing: sso ok" || bad "past the assumed length: sso ok" "$out"
sleep 1; [ -f "$calls" ] && bad "past the assumed length starts no login" "$(cat "$calls")" || ok "past the assumed length starts no login"

reset_sso; stamp 3630
render AWS_STUB_STS=expired AWS_STUB_LOGIN=fail >/dev/null; render AWS_STUB_STS=expired AWS_STUB_LOGIN=fail >/dev/null
waitfor "sts get-caller-identity --profile tprof" "$calls" && ok "a new window starts a live check" || bad "a new window starts a live check"
waitfor fail "$st/sso-check-tsess"; sleep 0.5
[ "$(grep -c 'sts' "$calls")" = 1 ] && ok "one live check per 5-minute window" || bad "one live check per 5-minute window" "$(cat "$calls")"
out="$(render AWS_STUB_LOGIN=fail)"; has "${RD}sso expired" "$out" && ok "a failed live check turns red" || bad "a failed live check turns red" "$out"
out="$(render AWS_STUB_LOGIN=fail 2>&1 >/dev/null)"; [ -z "$out" ] && ok "no stderr on the red path" || bad "no stderr on the red path" "$out"

reset_sso; stamp 3630
render AWS_STUB_STS=net >/dev/null; waitfor error "$st/sso-check-tsess"
out="$(render)"; has "${DM}sso 6h59m" "$out" && ok "offline (token endpoint unreachable) is not an expiry" || bad "offline is not an expiry" "$out"

grep -q "ssolink=$HOME/.aws/sso" "$calls.env" && ok "the check keeps the real token cache" || bad "the check keeps the real token cache" "$(cat "$calls.env" 2>/dev/null)"
grep -q "rolecache=no" "$calls.env" && ! grep -q "home=$HOME " "$calls.env" && ok "the check runs without cached role credentials" || bad "the check runs without cached role credentials" "$(cat "$calls.env" 2>/dev/null)"
reset_sso; stamp 3630
render AWS_STUB_STS=ssl >/dev/null; waitfor error "$st/sso-check-tsess"
grep -q error "$st/sso-check-tsess" && ok "a TLS fault on the token endpoint is not an expiry" || bad "TLS fault is not an expiry" "$(cat "$st/sso-check-tsess")"

reset_sso; stamp $(( 9 * 3600 )); printf '%s fail\n' "$(( $(now) - 400 ))" > "$st/sso-check-tsess"
render AWS_STUB_LOGIN=fail >/dev/null; waitfor ok "$st/sso-check-tsess"; sleep 0.3
grep -q 'sso login' "$calls" && bad "fail then ok starts no login" "$(cat "$calls")" || ok "fail then ok starts no login"
[ "$(cat "$st/sso-login-tsess")" -ge $(( $(now) - 5 )) ] && ok "fail then ok restamps: a login made elsewhere" || bad "fail then ok restamps"
reset_sso; stamp $(( 9 * 3600 )); printf '%s ok\n' "$(( $(now) - 400 ))" > "$st/sso-check-tsess"
render >/dev/null; sleep 1
[ "$(cat "$st/sso-login-tsess")" -le $(( $(now) - 9 * 3600 + 5 )) ] && ok "ok then ok leaves the stamp alone" || bad "ok then ok leaves the stamp alone"

reset_sso; out="$(render 2>&1 >/dev/null)"; [ -z "$out" ] && ok "no stderr with no state yet" || bad "no stderr with no state yet" "$out"
reset_sso
out="$(render STATUSLINE_AWS_SSO_PROFILE= )"; has 'sso' "$out" && bad "no profile: no segment" "$out" || ok "no profile: no segment"
sleep 1; [ -f "$calls" ] && bad "no profile: nothing spawned" || ok "no profile: nothing spawned"
out="$(printf '%s' "$bare_payload" | NO_COLOR=1 STATUSLINE_STATE_DIR="$st" "$here/statusline.sh")"
has 'sso' "$out" && bad "no segment unless opted in" "$out" || ok "no segment unless opted in"
reset_sso

echo "idle stamp"
idle="${TMPDIR:-/tmp}/.claude-idle-start-T3"; frame="${TMPDIR:-/tmp}/.claude-statusline-frame-T3"
printf '{"session_id":"T3"}' | "$here/idle.sh" stamp
[ -f "$idle" ] && ok "Stop stamps the session's file" || bad "Stop stamps the session's file"
out="$(printf '{"model":{"display_name":"M"},"workspace":{"current_dir":"/x"},"session_id":"T3"}' | NO_COLOR=1 "$here/statusline.sh")"
has '⏳ idle' "$out" && ok "the stamp reaches the status line" || bad "the stamp reaches the status line" "$out"
printf '{"session_id":"T3"}' | "$here/idle.sh" clear
[ -f "$idle" ] && bad "UserPromptSubmit clears it" || ok "UserPromptSubmit clears it"
printf '{"session_id":"T3"}' | "$here/idle.sh" stamp; : > "$frame"
printf '{"session_id":"T3"}' | "$here/idle.sh" clean
[ -f "$idle" ] || [ -f "$frame" ] && bad "SessionEnd drops both files" || ok "SessionEnd drops both files"
out="$(printf '{"session_id":"T3"}' | "$here/idle.sh" stamp)"
[ -z "$out" ] && ok "the hooks print nothing" || bad "the hooks print nothing" "$out"
rm -f "$idle" "$frame"

echo "wiring"
s="$tmp/empty.json"; echo '{"model":"opus"}' > "$s"
"$here/wire.sh" wire --settings "$s" >/dev/null
cmd="$(jq -r '.statusLine.command' "$s")"
has 'CC_STATUSLINE=pleejr' "$cmd" && ok "wire sets a marked command" || bad "wire sets a marked command" "$cmd"
[ "$(jq -r '.statusLine.refreshInterval' "$s")" = "1" ] && ok "refreshInterval 1 by default" || bad "refreshInterval 1 by default"
[ "$(jq -r '.model' "$s")" = "opus" ] && ok "the rest of settings.json survives" || bad "the rest of settings.json survives"
ls "$s".bak-statusline-* >/dev/null 2>&1 && ok "a backup was taken" || bad "a backup was taken"

s="$tmp/foreign.json"; echo '{"statusLine":{"type":"command","command":"/usr/local/bin/mine.sh","padding":2}}' > "$s"
"$here/wire.sh" wire --settings "$s" >/dev/null
has 'CC_STATUSLINE=pleejr' "$(jq -r '.statusLine.command' "$s")" && ok "wire replaces a foreign line when asked" || bad "wire replaces a foreign line when asked"
"$here/wire.sh" unwire --settings "$s" >/dev/null
[ "$(jq -r '.statusLine.command' "$s")" = "/usr/local/bin/mine.sh" ] \
  && [ "$(jq -r '.statusLine.padding' "$s")" = "2" ] \
  && ok "unwire restores it exactly, padding included" || bad "unwire restores it exactly" "$(jq -c '.statusLine' "$s")"

s="$tmp/ours.json"; echo '{}' > "$s"
"$here/wire.sh" wire --settings "$s" >/dev/null
"$here/wire.sh" unwire --settings "$s" >/dev/null
[ "$(jq -r 'has("statusLine")' "$s")" = "false" ] && ok "unwire removes the key when there was nothing before" || bad "unwire removes the key"

echo "options on an entry that is already wired"
s="$tmp/opts.json"; echo '{}' > "$s"
line() { jq -c '.statusLine | [.refreshInterval, .padding]' "$s"; }
"$here/wire.sh" wire --settings "$s" >/dev/null
out="$("$here/wire.sh" wire --padding 2 --settings "$s")"
[ "$(line)" = '[1,2]' ] && ok "a new padding is applied" || bad "a new padding is applied" "$(line) $out"
has 'already wired' "$out" && bad "and is not called already wired" "$out" || ok "and is not called already wired"
"$here/wire.sh" wire --interval 5 --settings "$s" >/dev/null
[ "$(line)" = '[5,2]' ] && ok "a new interval is applied, the padding stays" || bad "a new interval is applied" "$(line)"
rm -f "$s".bak-statusline-*
out="$("$here/wire.sh" wire --interval 5 --padding 2 --settings "$s")"
has 'already wired' "$out" && ! ls "$s".bak-statusline-* >/dev/null 2>&1 \
  && ok "the same options again write nothing" || bad "the same options again write nothing" "$out"
"$here/wire.sh" wire --settings "$s" >/dev/null
[ "$(line)" = '[5,2]' ] && ok "a plain wire keeps the options" || bad "a plain wire keeps the options" "$(line)"
"$here/wire.sh" wire --interval 0 --settings "$s" >/dev/null
[ "$(jq -c '.statusLine | has("refreshInterval")' "$s")" = false ] && ok "interval 0 removes the timed refresh" || bad "interval 0 removes the timed refresh" "$(line)"
out="$("$here/wire.sh" wire --padding x --settings "$s" 2>&1)"; rc=$?
[ "$rc" != 0 ] && [ "$(line)" = '[null,2]' ] && ok "a bad value fails and changes nothing" || bad "a bad value fails and changes nothing" "rc=$rc $(line) $out"
jq 'del(.statusLine.type)' "$s" > "$s.t" && mv "$s.t" "$s"
"$here/wire.sh" wire --settings "$s" >/dev/null
[ "$(jq -r '.statusLine.type' "$s")" = command ] && ok "wire repairs a missing type" || bad "wire repairs a missing type"
jq '.statusLine.command = "CC_STATUSLINE=pleejr \"/old/0.0.1/statusline.sh\""' "$s" > "$s.t" && mv "$s.t" "$s"
"$here/wire.sh" wire --settings "$s" >/dev/null
has "$here/statusline.sh" "$(jq -r '.statusLine.command' "$s")" && [ "$(line)" = '[null,2]' ] \
  && ok "wire over a stale path keeps the options" || bad "wire over a stale path keeps the options" "$(jq -c .statusLine "$s")"

echo "heal"
s="$tmp/stale.json"
jq -n '{statusLine:{type:"command",command:"CC_STATUSLINE=pleejr \"/old/version/0.0.1/statusline.sh\"",refreshInterval:1}}' > "$s"
out="$("$here/wire.sh" heal --settings "$s")"
has "$here/statusline.sh" "$(jq -r '.statusLine.command' "$s")" && ok "heal follows a version bump" || bad "heal follows a version bump" "$out"
out="$("$here/wire.sh" heal --settings "$s")"
[ -z "$out" ] && ok "heal is silent once current" || bad "heal is silent once current" "$out"

s="$tmp/theirs.json"; echo '{"statusLine":{"type":"command","command":"/usr/local/bin/mine.sh"}}' > "$s"
out="$("$here/wire.sh" heal --settings "$s")"; rc=$?
[ "$(jq -r '.statusLine.command' "$s")" = "/usr/local/bin/mine.sh" ] && [ -z "$out" ] \
  && ok "heal leaves an unmarked statusLine alone" || bad "heal leaves an unmarked statusLine alone" "$out"
[ "$rc" = 0 ] && ok "heal exits 0 so it cannot block session start" || bad "heal exits 0" "rc=$rc"
"$here/wire.sh" heal --settings "$tmp/does-not-exist.json" >/dev/null 2>&1
[ $? = 0 ] && ok "heal exits 0 with no settings file at all" || bad "heal exits 0 with no settings file"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
