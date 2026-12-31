#!/usr/bin/env bash
# test-github-outage-announcer.sh — drive the announcer through an outage with
# fixture readings in dry-run mode (nothing reaches Slack) and check each post.
# Usage: test-github-outage-announcer.sh   (exit 0 = all checks passed)
# No pipefail: grep -q leaves at the first match, and if the command before it is still writing,
# pipefail reports that command as failed. Preventive: not seen with the short output used here.
set -u
unset GITHUB_OUTAGE_NOTIFY_CMD SLACK_BOT_TOKEN SLACK_BOT_TOKEN_OP_REF OP_ACCOUNT   # never reach a real notifier or account
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
A="$here/github-outage-announcer.sh"
work="$(mktemp -d)"; trap 'cp "$work/state/log" "${KEEP_LOG:-/dev/null}" 2>/dev/null; GITHUB_OUTAGE_STATE_DIR="$work/state" "$A" --stop >/dev/null 2>&1; rm -rf "$work"' EXIT
fixture="$work/summary.json"
export GITHUB_STATUS_API="file://$fixture" GITHUB_OUTAGE_STATE_DIR="$work/state" GITHUB_OUTAGE_DRY_RUN=1 \
  GITHUB_OUTAGE_MIN_INTERVAL=1 GITHUB_OUTAGE_INTERVAL=1 GITHUB_OUTAGE_SLACK_CHANNEL=C0TESTCHAN GITHUB_OUTAGE_TZ=America/Chicago \
  CLAUDE_CONFIG_DIR="$work/cfg"
log="$work/state/log"
pass=0; fail=0
check() { if grep -qF -- "$2" "$log"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 — missing: $2"; fi; }
polls() { local n; n="$(grep -cE 'POSTED|NO-CHANGE|NOTHING-TO-ANNOUNCE' "$log" 2>/dev/null)"; echo "${n:-0}"; }
wait_polls() { for _ in $(seq 1 40); do [ "$(polls)" -ge "$1" ] && return 0; sleep 0.25; done; echo "FAIL: timed out waiting for poll $1"; fail=$((fail+1)); }

# reading COMPONENT_STATUS ACTIONS_STATUS INCIDENT_STATUS BODY  (INCIDENT_STATUS "none" = no incident)
reading() {
  jq -n --arg a "$1" --arg i "$2" --arg b "$3" '{
    status: {description: "x"},
    components: [{name:"Git Operations",status:"operational"},{name:"API Requests",status:"operational"},
      {name:"Pull Requests",status:"operational"},{name:"Actions",status:$a},{name:"Webhooks",status:"operational"},
      {name:"Packages",status:"operational"},{name:"Pages",status:"degraded_performance"}],
    incidents: (if $i == "none" then [] else [{id:"abc123", name:"Disruption with GitHub Actions", status:$i, impact:"major", created_at:"2026-12-07T19:29:21.279Z",
      components:[{name:"Actions"},{name:"Pages"}],
      incident_updates:[{status:$i, created_at:"2026-12-07T19:29:21.279Z", body:$b}]}] end),
    scheduled_maintenances: []}' >"$fixture.tmp" && mv "$fixture.tmp" "$fixture"
}

# 1. A clear page with no thread announces nothing and exits.
reading operational none ""
out="$("$A" --start)"; wait_polls 1
case "$out" in NOTHING-TO-ANNOUNCE*) pass=$((pass+1)) ;; *) echo "FAIL: clear start said: $out"; fail=$((fail+1)) ;; esac
check "clear start posts nothing" "NOTHING-TO-ANNOUNCE"
grep -q DRY-RUN "$log" && { echo "FAIL: clear start posted"; fail=$((fail+1)); }
: >"$log"

# 2. Outage: root post, then Affected Services + Timeline.
reading partial_outage investigating "We are investigating reports of degraded availability for Actions"
out="$("$A" --start)"; case "$out" in STARTED*) pass=$((pass+1)) ;; *) echo "FAIL: start: $out"; fail=$((fail+1)) ;; esac
wait_polls 1
check "root post" "*GitHub Outage* — <https://www.githubstatus.com|githubstatus.com>"
check "affected header" "*Affected Services:*"
check "affected Actions" " • \`Actions\` (partial outage)"
check "affected Pages, incident only" " • \`Pages\`"
check "timeline entry" " • 13:29 CST — Investigating: We are investigating reports of degraded availability for Actions"

# 3. A second session defers and posts nothing.
out="$("$A" --start --incident zzz999)"
case "$out" in DEFERRED*) pass=$((pass+1)) ;; *) echo "FAIL: second start did not defer: $out"; fail=$((fail+1)) ;; esac
if [ "$(grep -c 'announcer started' "$log")" = 1 ]; then pass=$((pass+1)); else echo "FAIL: a second announcer started"; fail=$((fail+1)); fi

# 4. A new update body with no status change posts nothing.
reading partial_outage investigating "Still investigating"
wait_polls 2; check "no change, no post" "NO-CHANGE"
grep -q 'Still investigating' "$log" && { echo "FAIL: posted an unchanged status"; fail=$((fail+1)); }

# 5. Component recovers and incident moves to monitoring: one follow-up.
reading operational monitoring "Mitigated; monitoring"
wait_polls 3
check "component change" "\`Actions\`: partial outage → operational"
check "incident change" "Monitoring: Mitigated; monitoring"

# 6. Resolved: closing entry, then the announcer exits and clears its thread.
reading operational none ""
wait_polls 4
check "incident resolved" "\"Disruption with GitHub Actions\" resolved"
check "resolved line" "Resolved; all core GitHub services operational"
check "finished" "RESOLVED — announcer finished"
check "summary header" "*Summary:*"
check "summary Actions" " • \`Actions\` — "
check "summary Pages" " • \`Pages\` — "
check "summary unaffected" " • \`Git Operations\`, \`API Requests\`, \`Pull Requests\`, \`Webhooks\`, \`Packages\` — 0 min"
sleep 0.5
if [ ! -f "$work/state/thread" ] && [ ! -f "$work/state/pid" ]; then pass=$((pass+1)); else echo "FAIL: thread or lock left behind"; fail=$((fail+1)); fi

# 7. Adopting an existing thread replies there and posts no new root.
reading partial_outage investigating "x"
cp "$log" "${KEEP_LOG:-/dev/null}.outage" 2>/dev/null; : >"$log"; "$A" --start --thread 1796671852.403849 >/dev/null; wait_polls 1
check "adopted thread" "reply-to=1796671852.403849"
grep -q 'GitHub Outage' "$log" && { echo "FAIL: adopted thread got a new root"; fail=$((fail+1)); }
"$A" --stop >/dev/null

# Each case below starts from empty state.
fresh() { "$A" --stop >/dev/null 2>&1; sleep 0.3; rm -rf "$work/state"; mkdir -p "$work/state"; : >"$log"; }
backdate() { perl -e '$t = time - 86400 * $ARGV[1]; utime $t, $t, $ARGV[0]' "$1" "$2"; }   # FILE DAYS
raw() { printf '%s' "$1" >"$fixture.tmp" && mv "$fixture.tmp" "$fixture"; }
COMPS='[{"name":"Git Operations","status":"operational"},{"name":"API Requests","status":"operational"},{"name":"Pull Requests","status":"operational"},{"name":"Actions","status":"operational"},{"name":"Webhooks","status":"operational"},{"name":"Packages","status":"operational"}]'

# 9. Six sessions starting at once: one announcer, one root, one first reply.
fresh; reading major_outage investigating "down"
for _ in 1 2 3 4 5 6; do "$A" --start >"$work/out.$RANDOM" & done; wait
wait_polls 1; sleep 1
n_start="$(grep -c 'announcer started' "$log")"; n_root="$(grep -c 'GitHub Outage' "$log")"; n_aff="$(grep -c '  | \*Affected Services' "$log")"
if [ "$n_start" = 1 ] && [ "$n_root" = 1 ] && [ "$n_aff" = 1 ]; then pass=$((pass+1)); else echo "FAIL: concurrent starts: $n_start announcers, $n_root roots, $n_aff first replies"; fail=$((fail+1)); fi
n_def="$(cat "$work"/out.* | grep -c '^DEFERRED')"; n_st="$(cat "$work"/out.* | grep -c '^STARTED')"; rm -f "$work"/out.*
if [ "$n_st" = 1 ] && [ "$n_def" = 5 ]; then pass=$((pass+1)); else echo "FAIL: concurrent outcomes: $n_st STARTED, $n_def DEFERRED"; fail=$((fail+1)); fi

# 9b. Eight sessions starting at once over a dead announcer's leftovers: still one announcer.
for round in 1 2 3 4 5; do
  fresh; reading major_outage investigating "down"
  echo 99998 >"$work/state/pid"; : >"$work/state/run.lock"
  for _ in 1 2 3 4 5 6 7 8; do "$A" --start >/dev/null & done; wait
  wait_polls 1; sleep 1
  n_start="$(grep -c 'announcer started' "$log")"; n_root="$(grep -c '  | \*GitHub Outage' "$log")"
  if [ "$n_start" = 1 ] && [ "$n_root" = 1 ]; then pass=$((pass+1)); else echo "FAIL: stale-lock race round $round: $n_start announcers, $n_root roots"; fail=$((fail+1)); fi
done

# 10. The announcer runs in its own process group, apart from the caller's.
pid="$("$A" --status | sed -n 's/^RUNNING pid=//p')"
if [ -n "$pid" ] && [ "$(ps -o pgid= -p "$pid" | tr -d ' ')" != "$(ps -o pgid= -p $$ | tr -d ' ')" ]; then pass=$((pass+1)); else echo "FAIL: announcer shares the caller's process group"; fail=$((fail+1)); fi

# 11. An untagged incident tracked by --incident: named in Affected Services and timed in the Summary.
fresh
raw "{\"status\":{},\"components\":$COMPS,\"scheduled_maintenances\":[],\"incidents\":[{\"id\":\"unt1\",\"name\":\"Disruption with some GitHub services\",\"status\":\"investigating\",\"created_at\":\"2026-12-07T19:00:00Z\",\"components\":[],\"incident_updates\":[{\"created_at\":\"2026-12-07T19:00:00Z\",\"body\":\"Looking\"}]}]}"
"$A" --start --incident unt1 >/dev/null; wait_polls 1
check "untagged affected" ' • "Disruption with some GitHub services" (no service named yet)'
raw "{\"status\":{},\"components\":$COMPS,\"scheduled_maintenances\":[],\"incidents\":[]}"
wait_polls 2
check "untagged summary" ' • "Disruption with some GitHub services" — '
# shellcheck disable=SC2016  # literal backticks in a Slack post
check "untagged unaffected" ' • `Git Operations`, `API Requests`, `Pull Requests`, `Actions`, `Webhooks`, `Packages` — 0 min'

# 12. Maintenance on a watched component starts and ends.
fresh
raw "{\"status\":{},\"components\":$COMPS,\"incidents\":[],\"scheduled_maintenances\":[{\"name\":\"Git DB work\",\"status\":\"in_progress\",\"components\":[{\"name\":\"Git Operations\"}]}]}"
"$A" --start >/dev/null; wait_polls 1
check "maintenance in progress" "Maintenance in progress: Git DB work"
raw "{\"status\":{},\"components\":$COMPS,\"incidents\":[],\"scheduled_maintenances\":[]}"
wait_polls 2
check "maintenance ended" "Maintenance ended: Git DB work"

# 13. A component missing from one reading is not reported as recovered.
fresh; reading major_outage none ""
"$A" --start >/dev/null; wait_polls 1
raw "{\"status\":{},\"components\":[{\"name\":\"Git Operations\",\"status\":\"operational\"},{\"name\":\"API Requests\",\"status\":\"operational\"},{\"name\":\"Pull Requests\",\"status\":\"operational\"},{\"name\":\"Webhooks\",\"status\":\"operational\"},{\"name\":\"Packages\",\"status\":\"operational\"}],\"incidents\":[],\"scheduled_maintenances\":[]}"
sleep 2.5
grep -q 'major outage → operational' "$log" && { echo "FAIL: a missing component read as recovered"; fail=$((fail+1)); }
check "missing component mid-outage is reported" "no longer lists watched component(s): Actions"
if [[ "$("$A" --status)" == RUNNING* ]]; then pass=$((pass+1)); else echo "FAIL: announcer exited on a missing component"; tail -5 "$log"; fail=$((fail+1)); fi

# 14. A stopped announcer's old thread is not reused for a later outage.
fresh; reading major_outage none ""
"$A" --start >/dev/null; wait_polls 1; "$A" --stop >/dev/null; sleep 0.5
backdate "$work/state/snapshot.json" 6
: >"$log"; "$A" --start >/dev/null; wait_polls 1
check "stale thread replaced" "is stale — a new outage gets a new thread"
check "stale thread gets a new root" "GitHub Outage"

# 16. A failed first reply does not lead to a second root (simulated: the first post of a reply fails once).
fresh; reading major_outage none ""
GITHUB_OUTAGE_TEST_FAIL_FIRST_REPLY=1 "$A" --start >/dev/null; sleep 3.5
n_root="$(grep -c '  | \*GitHub Outage' "$log")"
if [ "$n_root" = 1 ] && grep -q '  | \*Affected Services' "$log"; then pass=$((pass+1)); else echo "FAIL: failed first reply: $n_root roots"; tail -8 "$log"; fail=$((fail+1)); fi
"$A" --stop >/dev/null

# 16b. A failed first reply followed by a clear reading still closes the announcer's own thread,
# with the outage time kept. The start runs in the background so the fixture turns clear first.
fresh; reading major_outage none ""
GITHUB_OUTAGE_INTERVAL=2 GITHUB_OUTAGE_TEST_FAIL_FIRST_REPLY=1 "$A" --start >/dev/null &
for _ in $(seq 1 40); do grep -q 'POST-FAILED test' "$log" && break; sleep 0.1; done
reading operational none ""; wait; sleep 3
if grep -q 'RESOLVED — announcer finished' "$log" && grep -q '  | \*Timeline:\*' "$log" && ! grep -q '  | \*Affected Services' "$log"; then pass=$((pass+1)); else echo "FAIL: own thread orphaned after a failed first reply"; tail -8 "$log"; fail=$((fail+1)); fi
# shellcheck disable=SC2016  # literal backticks
check "outage time kept across a failed first reply" ' • `Actions` — '

# 16c. The same with an adopted --thread: the adopted thread gets its Resolved.
fresh; reading major_outage none ""
GITHUB_OUTAGE_INTERVAL=2 GITHUB_OUTAGE_TEST_FAIL_FIRST_REPLY=1 "$A" --start --thread 1796671852.403849 >/dev/null &
for _ in $(seq 1 40); do grep -q 'POST-FAILED test' "$log" && break; sleep 0.1; done
reading operational none ""; wait; sleep 3
if grep -q 'RESOLVED — announcer finished' "$log" && grep -q 'reply-to=1796671852.403849' "$log"; then pass=$((pass+1)); else echo "FAIL: adopted thread orphaned after a failed first reply"; tail -8 "$log"; fail=$((fail+1)); fi

# 16d. Giving the same --thread again after a stop resumes it: no second first reply.
fresh; reading major_outage none ""
"$A" --start --thread 1796671852.403849 >/dev/null; wait_polls 1; "$A" --stop >/dev/null
"$A" --start --thread 1796671852.403849 >/dev/null; sleep 2.5
n_aff="$(grep -c '  | \*Affected Services' "$log")"
if [ "$n_aff" = 1 ]; then pass=$((pass+1)); else echo "FAIL: same --thread got $n_aff first replies"; fail=$((fail+1)); fi
"$A" --stop >/dev/null

# 16e. The same --thread given again over a stale snapshot keeps the thread and posts a fresh first reply.
fresh; reading major_outage none ""
"$A" --start --thread 1796671852.403849 >/dev/null; wait_polls 1; "$A" --stop >/dev/null
backdate "$work/state/snapshot.json" 3
"$A" --start --thread 1796671852.403849 >/dev/null; sleep 1
n_aff="$(grep -c '  | \*Affected Services' "$log")"
if [ "$n_aff" = 2 ] && ! grep -q '  | \*GitHub Outage' "$log" && grep -q 'given again with a stale reading' "$log"; then pass=$((pass+1)); else echo "FAIL: same --thread over a stale snapshot: $n_aff first replies"; tail -6 "$log"; fail=$((fail+1)); fi
"$A" --stop >/dev/null

# 16f. The same --thread over a stale snapshot on a clear reading posts nothing.
fresh; reading major_outage none ""
"$A" --start --thread 1796671852.403849 >/dev/null; wait_polls 1; "$A" --stop >/dev/null
backdate "$work/state/snapshot.json" 3; reading operational none ""; : >"$log"
out="$("$A" --start --thread 1796671852.403849)"
case "$out" in NOTHING-TO-ANNOUNCE*) pass=$((pass+1)) ;; *) echo "FAIL: stale same --thread on a clear reading said: $out"; fail=$((fail+1)) ;; esac
grep -q DRY-RUN "$log" && { echo "FAIL: stale same --thread on a clear reading posted"; fail=$((fail+1)); }

# 16h. A stale same --thread whose first reply fails, then a clear reading: the thread still gets its closing reply.
fresh; reading major_outage none ""
"$A" --start --thread 1796671852.403849 >/dev/null; wait_polls 1; "$A" --stop >/dev/null
backdate "$work/state/snapshot.json" 3; : >"$log"
GITHUB_OUTAGE_INTERVAL=2 GITHUB_OUTAGE_TEST_FAIL_FIRST_REPLY=1 "$A" --start --thread 1796671852.403849 >/dev/null &
for _ in $(seq 1 40); do grep -q 'POST-FAILED test' "$log" && break; sleep 0.1; done
reading operational none ""; wait; sleep 3
# shellcheck disable=SC2016  # literal backticks
if grep -q 'RESOLVED — announcer finished' "$log" && grep -q ' • `Actions` — ' "$log" && [ ! -f "$work/state/clocks.json" ]; then pass=$((pass+1)); else echo "FAIL: stale same --thread after a failed first reply"; tail -6 "$log"; fail=$((fail+1)); fi

# 16g. A restart after a failed first reply keeps the outage time.
fresh; reading major_outage none ""
GITHUB_OUTAGE_INTERVAL=60 GITHUB_OUTAGE_TEST_FAIL_FIRST_REPLY=1 "$A" --start >/dev/null &
for _ in $(seq 1 40); do grep -q 'POST-FAILED test' "$log" && break; sleep 0.1; done
sleep 0.3; "$A" --stop >/dev/null; wait
reading operational none ""; GITHUB_OUTAGE_INTERVAL=60 "$A" --start >/dev/null; sleep 1
# shellcheck disable=SC2016  # literal backticks
if grep -q ' • `Actions` — ' "$log"; then pass=$((pass+1)); else echo "FAIL: outage time lost across a restart"; tail -6 "$log"; fail=$((fail+1)); fi

# 17b. --thread on a clear first reading leaves an earlier unresolved thread in place.
fresh; reading major_outage none ""
"$A" --start >/dev/null; wait_polls 1; "$A" --stop >/dev/null
reading operational none ""
"$A" --start --thread 1796671852.403849 >/dev/null
if grep -q '0000000000.000001' "$work/state/thread" 2>/dev/null; then pass=$((pass+1)); else echo "FAIL: --thread on a clear reading dropped the earlier thread"; fail=$((fail+1)); fi

# 17. --thread on a clear first reading posts nothing.
fresh; reading operational none ""
out="$("$A" --start --thread 1796671852.403849)"
case "$out" in NOTHING-TO-ANNOUNCE*) pass=$((pass+1)) ;; *) echo "FAIL: clear --thread said: $out"; fail=$((fail+1)) ;; esac
grep -q DRY-RUN "$log" && { echo "FAIL: clear --thread posted"; fail=$((fail+1)); }

# 18. --start exits 2 on a CONFIG-ERROR from the run.
fresh; reading major_outage none ""
"$A" --start --components 'Git Operations,Nope' >/dev/null; rc=$?
if [ "$rc" = 2 ]; then pass=$((pass+1)); else echo "FAIL: config error exit $rc"; fail=$((fail+1)); fi

# 15. Zero-padded and zero max hours.
out="$(GITHUB_OUTAGE_MAX_HOURS=00 "$A" --start)"; case "$out" in CONFIG-ERROR*) pass=$((pass+1)) ;; *) echo "FAIL: max hours 00: $out"; fail=$((fail+1)) ;; esac
fresh; reading major_outage none ""
out="$(GITHUB_OUTAGE_MAX_HOURS=08 "$A" --start)"; case "$out" in STARTED*) pass=$((pass+1)) ;; *) echo "FAIL: max hours 08: $out"; fail=$((fail+1)) ;; esac
fresh

# 8. Config errors.
out="$(GITHUB_OUTAGE_SLACK_CHANNEL='' "$A" --start)"; case "$out" in CONFIG-ERROR*) pass=$((pass+1)) ;; *) echo "FAIL: missing channel: $out"; fail=$((fail+1)) ;; esac
out="$("$A" --start --thread nope)"; case "$out" in CONFIG-ERROR*) pass=$((pass+1)) ;; *) echo "FAIL: bad thread: $out"; fail=$((fail+1)) ;; esac

# 19. Live mode with fake op, curl and security: the token reaches curl only through
# --config, never argv, and a hung op read is a CONFIG-ERROR within its timeout.
fresh; reading major_outage none ""
fake="$work/fake"; mkdir -p "$fake"; curl_log="$work/curl.log"; : >"$curl_log"
printf '#!/bin/sh\n[ -n "${FAKE_OP_HANG:-}" ] && exec perl -e '"'"'$SIG{ALRM}="IGNORE"; sleep 30'"'"'\nprintf xoxb-fake-token-19\n' >"$fake/op"   # one process, ignoring ALRM, like the real op
printf '#!/bin/sh\nexit 44\n' >"$fake/security"
cat >"$fake/curl" <<'FAKE'
#!/bin/bash
prev=""; slack=0
for a in "$@"; do
  printf 'ARG %s\n' "$a" >>"$FAKE_CURL_LOG"
  [ "$prev" = --config ] && { printf 'CONFIG '; cat "$a"; } >>"$FAKE_CURL_LOG"
  case "$a" in *slack.com*) slack=1 ;; esac; prev="$a"
done
[ "$slack" = 1 ] && { printf '{"ok":true,"ts":"1792778982.890919"}'; exit 0; }
case " $* " in *" file://"*) exec /usr/bin/curl "$@" ;; esac
echo "fake curl: refusing a non-file, non-Slack URL" >&2; exit 7
FAKE
chmod +x "$fake/op" "$fake/security" "$fake/curl"
live() { env -u SLACK_BOT_TOKEN PATH="$fake:$PATH" GITHUB_OUTAGE_DRY_RUN=0 FAKE_CURL_LOG="$curl_log" \
  SLACK_BOT_TOKEN_OP_REF=op://Fake/item/credential "$@"; }
out="$(live "$A" --start)"
case "$out" in STARTED*) pass=$((pass+1)) ;; *) echo "FAIL: live start: $out"; fail=$((fail+1)) ;; esac
for _ in $(seq 1 40); do grep -q '^CONFIG ' "$curl_log" && break; sleep 0.25; done
if grep -q '^CONFIG header = "Authorization: Bearer xoxb-fake-token-19"' "$curl_log"; then pass=$((pass+1)); else echo "FAIL: token not handed to curl via --config"; fail=$((fail+1)); fi
if grep '^ARG ' "$curl_log" | grep -q xoxb-fake-token-19; then echo "FAIL: token on curl argv"; fail=$((fail+1)); else pass=$((pass+1)); fi
fresh
start_s=$(date +%s); out="$(live env FAKE_OP_HANG=1 GITHUB_OUTAGE_OP_TIMEOUT=2 "$A" --start)"; rc=$?
if [ "$rc" = 2 ] && [ $(( $(date +%s) - start_s )) -lt 10 ]; then pass=$((pass+1)); else echo "FAIL: hung op gave rc=$rc out=$out"; fail=$((fail+1)); fi
fresh

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
