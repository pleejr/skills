#!/usr/bin/env bash
# github-outage-announcer.sh — announce a confirmed GitHub outage in one Slack
# thread and keep that thread current until GitHub recovers.
#
# The thread: a root post "GitHub Outage — githubstatus.com", a first reply
# with the affected services and a timeline, then one reply per notable change
# (a watched component's status; an incident opening, changing status or
# resolving; maintenance starting or ending), each line stamped with its time,
# and a closing reply with "Resolved" and a summary of outage time per service.
# A poll with no notable change posts nothing.
#
# One announcer per state directory. `--start` hands the work to a detached
# `--run` process in its own session, waits a few seconds at most for its first
# outcome, and returns; the session that started it stays free, and the
# announcer outlives that session. A `--start` while an announcer is alive posts
# nothing; it only adds any --incident ids to the list the running one tracks.
#
# This script never starts `claude`: it is plain bash, curl, jq and perl (for
# setsid), holds a single-instance lock, and exits on recovery, on a Slack
# error that cannot succeed on retry, or after GITHUB_OUTAGE_MAX_HOURS.
#
# Modes:
#   --start [--thread TS [--channel C]] [--incident ID]...  start (or defer to) the announcer
#   --status                                  print the owner, thread and last log lines
#   --stop                                    stop the running announcer; prints STOPPED, or
#                                             STOPPING / STOP-FAILED with exit 3
#   --run                                     the loop itself (started by --start)
#
# --start prints one line: STARTED (posted or posting), DEFERRED (another
# announcer owns the thread), NOTHING-TO-ANNOUNCE (the first poll read clear),
# CONFIG-ERROR, or START-FAILED.
# Exit: 0 started, deferred, nothing to announce, stopped · 2 config error · 3 could not start, or --stop could not confirm the exit
#
# Config resolves flag → env → skill-config.env in ${CLAUDE_CONFIG_DIR:-~/.claude}:
#   GITHUB_OUTAGE_SLACK_CHANNEL  channel ID to post in (required; no default)
#   GITHUB_OUTAGE_COMPONENTS     watched githubstatus.com components (default: the core list below)
#   GITHUB_OUTAGE_INTERVAL       seconds between polls (default 300, minimum 60)
#   GITHUB_OUTAGE_MAX_HOURS      give up after this long (default 48)
#   GITHUB_OUTAGE_TZ             time zone for timestamps (else USER_TIMEZONE, else local)
#   GITHUB_OUTAGE_NOTIFY_CMD     absolute path plus space-separated arguments (no quoting,
#                                no ~), given one more text argument; run when the
#                                announcer gives up or cannot post; for the operator, never the channel
# Slack token: $SLACK_BOT_TOKEN, else the login keychain item claude-slack-bot-token,
# else `op read` of SLACK_BOT_TOKEN_OP_REF (env or skill-config.env).
# GITHUB_OUTAGE_DRY_RUN=1 prints each post to the log instead of sending it and reads no token.
# GITHUB_OUTAGE_TEST_FAIL_FIRST_REPLY=1 (tests only, dry run only) fails the first reply once.
set -uo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
API="${GITHUB_STATUS_API:-https://www.githubstatus.com/api/v2/summary.json}"  # override for tests only
STATUS_URL="https://www.githubstatus.com"
DEFAULT_COMPONENTS="Git Operations,API Requests,Pull Requests,Actions,Webhooks,Packages"
MIN_INTERVAL="${GITHUB_OUTAGE_MIN_INTERVAL:-60}"  # override for tests only
KEYCHAIN_SERVICE=claude-slack-bot-token
MAX_FAILS=3

token_fd=""; mode=""; thread_arg=""; incidents_arg=""; channel=""; components=""; interval=""; nonce=""

usage() {
  cat <<'EOF'
usage: github-outage-announcer --start [--thread TS [--channel C]] [--incident ID]... | --status | --stop
  --start     announce in Slack in the background; posts nothing if an announcer is already running
  --thread    reply in this existing thread (message ts) instead of posting a new root
  --incident  also track this githubstatus.com incident id (an incident that names no component)
  --channel, --components, --interval  override the config values
  --status    print the running announcer, its thread and its last log lines
  --stop      stop the running announcer, finishing any post in flight; posts nothing new
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --start|--run|--status|--stop)
      if [ -n "$mode" ]; then echo "CONFIG-ERROR give one of --start, --status or --stop"; exit 2; fi
      mode="${1#--}" ;;
    --thread|--incident|--channel|--components|--interval|--nonce)
      if [ -z "${2:-}" ]; then echo "CONFIG-ERROR $1 needs a value"; exit 2; fi
      case "$1" in
        --thread) thread_arg="$2" ;;
        --incident) incidents_arg="$incidents_arg $2" ;;
        --channel) channel="$2" ;;
        --components) components="$2" ;;
        --interval) interval="$2" ;;
        --nonce) nonce="$2" ;;
      esac
      shift ;;
    --token-fd) token_fd=3 ;;   # internal: --start passes the token on fd 3
    -h|--help) usage; exit 0 ;;
    *) echo "CONFIG-ERROR unknown argument: $1"; usage >&2; exit 2 ;;
  esac
  shift
done
if [ -z "$mode" ]; then echo "CONFIG-ERROR give one of --start, --status or --stop"; usage >&2; exit 2; fi

for tool in curl jq perl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "CONFIG-ERROR $tool is not installed"; exit 2; }
done

cfg_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
# shellcheck disable=SC2088  # matches a literal ~/ left unexpanded in the variable
case "$cfg_dir" in "~/"*) cfg_dir="$HOME/${cfg_dir#\~/}" ;; esac

# skill-config.env: one KEY=value line, optionally exported, quoted, or carrying
# a trailing comment; CRLF tolerated (same rules as watch-github-status.sh).
config_value() {
  local cfg="$cfg_dir/skill-config.env"
  [ -r "$cfg" ] || return 0
  tr -d '\r' <"$cfg" \
    | sed -n -E "s/^[[:space:]]*(export[[:space:]]+)?$1=//p" | tail -n 1 \
    | sed -E -e 's/[[:space:]]+#.*$//' -e 's/[[:space:]]+$//' \
        -e 's/^"(.*)"$/\1/' -e "s/^'(.*)'$/\1/"
}
# flag value, else env, else config file, else default
resolve() { local v="$1" name="$2" def="$3"; [ -n "$v" ] || v="${!name:-}"; [ -n "$v" ] || v="$(config_value "$name")"; printf '%s' "${v:-$def}"; }

channel="$(resolve "$channel" GITHUB_OUTAGE_SLACK_CHANNEL "")"
components="$(resolve "$components" GITHUB_OUTAGE_COMPONENTS "$DEFAULT_COMPONENTS")"
interval="$(resolve "$interval" GITHUB_OUTAGE_INTERVAL 300)"
max_hours="$(resolve "" GITHUB_OUTAGE_MAX_HOURS 48)"
tz="$(resolve "" GITHUB_OUTAGE_TZ "$(config_value USER_TIMEZONE)")"
notify_cmd="$(resolve "" GITHUB_OUTAGE_NOTIFY_CMD "")"
dry_run="${GITHUB_OUTAGE_DRY_RUN:-0}"
[ -n "$tz" ] && export TZ="$tz"

case "$interval" in ''|*[!0-9]*) echo "CONFIG-ERROR interval must be whole seconds"; exit 2 ;; esac
interval=$((10#$interval))
[ "$interval" -ge "$MIN_INTERVAL" ] || { echo "CONFIG-ERROR interval must be at least $MIN_INTERVAL seconds"; exit 2; }
case "$max_hours" in ''|*[!0-9]*) echo "CONFIG-ERROR GITHUB_OUTAGE_MAX_HOURS must be whole hours"; exit 2 ;; esac
max_hours=$((10#$max_hours))
[ "$max_hours" -gt 0 ] || { echo "CONFIG-ERROR GITHUB_OUTAGE_MAX_HOURS must be above 0"; exit 2; }
case "$thread_arg" in ''|[0-9]*.[0-9]*) ;; *) echo "CONFIG-ERROR --thread needs a message ts like 1796671852.403849"; exit 2 ;; esac
for id in $incidents_arg; do
  case "$id" in *[!a-z0-9]*) echo "CONFIG-ERROR incident id '$id' is not a githubstatus.com id"; exit 2 ;; esac
done

state_dir="${GITHUB_OUTAGE_STATE_DIR:-$cfg_dir/state/github-outage}"
lock="$state_dir/run.lock"             # held with flock by the running announcer for its whole life
pid_file="$state_dir/pid"              # that announcer's PID, for --start, --status and --stop
thread_file="$state_dir/thread"        # "<channel> <ts>" of the open thread
snap_file="$state_dir/snapshot.json"   # the last reading the thread reflects, rewritten every poll
clocks_file="$state_dir/clocks.json"   # outage clocks of readings whose first reply failed
inc_file="$state_dir/incidents"        # extra incident ids to track, one per line
log="$state_dir/log"

now() { date '+%Y-%m-%d %H:%M %Z'; }
log() { echo "$(now) $*" >&2; }   # stderr: in --run it is the log, and never captured by $(...)
mtime() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null || echo 0; }

# The PID of the live announcer, if any. Only a `--run` process counts, so an
# editor, a `tail` or a session's own `--start` command line never does.
owner_pid() {
  local pid
  pid="$(cat "$pid_file" 2>/dev/null)" || return 1
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  ps -p "$pid" -o command= 2>/dev/null | grep -q 'github-outage-announcer.* --run' || return 1
  echo "$pid"
}

add_incidents() {
  local id
  for id in $incidents_arg; do
    grep -qx "$id" "$inc_file" 2>/dev/null || echo "$id" >>"$inc_file"
  done
}

# ---------------------------------------------------------------- --status / --stop
if [ "$mode" = status ]; then
  if pid="$(owner_pid)"; then echo "RUNNING pid=$pid"; else echo "NOT-RUNNING"; fi
  [ -f "$thread_file" ] && echo "THREAD $(cat "$thread_file")"
  [ -f "$log" ] && tail -n 3 "$log"
  exit 0
fi
if [ "$mode" = stop ]; then
  if pid="$(owner_pid)"; then
    kill "$pid" || { echo "STOP-FAILED cannot signal pid=$pid"; exit 3; }
    # Wait out a post in flight (a root and its first reply, each under 30 s), so a --start right
    # after this never defers to an announcer that is about to exit.
    for _ in $(seq 1 130); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$pid" 2>/dev/null; then echo "STOPPING pid=$pid has not exited yet"; exit 3; fi
    echo "STOPPED pid=$pid — the thread stays open; the next --start resumes it while it is current"
  else echo "NOT-RUNNING"; fi
  exit 0
fi

# ---------------------------------------------------------------- shared checks
if [ -z "$channel" ]; then
  echo "CONFIG-ERROR no Slack channel: set GITHUB_OUTAGE_SLACK_CHANNEL in $cfg_dir/skill-config.env"; exit 2
fi
[[ $channel =~ ^[CG][A-Z0-9]{6,}$ ]] || { echo "CONFIG-ERROR channel must be a Slack channel ID like C0123ABCD, got '$channel'"; exit 2; }

slack_token() {
  if [ -n "${SLACK_BOT_TOKEN:-}" ]; then printf '%s' "$SLACK_BOT_TOKEN"; return 0; fi
  if command -v security >/dev/null 2>&1; then
    local kc; kc="$(security find-generic-password -s "$KEYCHAIN_SERVICE" -w 2>/dev/null)" && [ -n "$kc" ] && { printf '%s' "$kc"; return 0; }
  fi
  local ref; ref="$(resolve "" SLACK_BOT_TOKEN_OP_REF "")"
  if [ -n "$ref" ] && command -v op >/dev/null 2>&1; then
    # Bounded: a locked 1Password can wait on an approval nobody sees, and the detached
    # loop would then hold the lock and post nothing. OP_ACCOUNT (env or config) pins the account.
    local to=() acct=() t secs="${GITHUB_OUTAGE_OP_TIMEOUT:-20}"   # override for tests only
    [[ "$secs" =~ ^[1-9][0-9]*$ ]] || secs=20
    if command -v timeout >/dev/null 2>&1; then to=(timeout --foreground -k 5 "$secs"); elif command -v gtimeout >/dev/null 2>&1; then to=(gtimeout --foreground -k 5 "$secs"); else to=(perl -e '$t = shift; $p = fork // exit 127; if (!$p) { exec @ARGV or exit 127 } $SIG{ALRM} = sub { kill TERM => $p; sleep 2; kill KILL => $p; exit 124 }; alarm $t; waitpid $p, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$secs"); fi   # fork, TERM then KILL the child: op (Go) ignores SIGALRM
    t="$(resolve "" OP_ACCOUNT "")"; [ -n "$t" ] && acct=(--account "$t")
    t="$(${to[@]+"${to[@]}"} op read ${acct[@]+"${acct[@]}"} "$ref")" && [ -n "$t" ] && { printf '%s' "$t"; return 0; }
    echo "slack_token: op read of SLACK_BOT_TOKEN_OP_REF failed or timed out" >&2
  fi
  return 1
}

{ mkdir -p "$state_dir" && chmod 700 "$state_dir"; } || { echo "CONFIG-ERROR cannot create $state_dir"; exit 2; }

# ---------------------------------------------------------------- --start
if [ "$mode" = start ]; then
  add_incidents
  if pid="$(owner_pid)"; then
    echo "DEFERRED announcer pid=$pid already owns $(cat "$thread_file" 2>/dev/null || echo 'the announcement') — this session posts nothing"
    exit 0
  fi
  # Read the token once, here, where a slow 1Password read is waited on; the --run
  # process gets it on inherited fd 3, never through argv. A SLACK_BOT_TOKEN already in the
  # caller's environment is inherited as-is; --run unsets it once the token is read.
  tok=""
  if [ "$dry_run" != 1 ] && ! tok="$(slack_token)"; then
    echo "CONFIG-ERROR no Slack bot token (SLACK_BOT_TOKEN, keychain $KEYCHAIN_SERVICE, or SLACK_BOT_TOKEN_OP_REF)"; exit 2
  fi
  # The lock is never touched here: only a --run process takes or clears it.
  nonce="$$.$RANDOM"; outcome="$state_dir/outcome.$nonce"
  args=(--run --token-fd --nonce "$nonce" --channel "$channel" --components "$components" --interval "$interval")
  [ -n "$thread_arg" ] && args+=(--thread "$thread_arg")
  # Own session and process group: a signal to the caller's group (a closing
  # session, an aborted tool call) never reaches the announcer.
  nohup perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or exit 127' "$SELF" "${args[@]}" >>"$log" 2>&1 </dev/null 3< <(printf '%s' "$tok") &
  tok=""
  disown 2>/dev/null || true
  # Wait at most 10 s for the first outcome; the announcer carries on regardless.
  for _ in $(seq 1 20); do
    if [ -s "$outcome" ]; then
      line="$(cat "$outcome")"; rm -f "$outcome"; echo "$line"
      case "$line" in CONFIG-ERROR*) exit 2 ;; START-FAILED*) exit 3 ;; *) exit 0 ;; esac
    fi
    sleep 0.5
  done
  rm -f "$outcome"
  if pid="$(owner_pid)"; then echo "STARTED announcer pid=$pid (first poll still running) log=$log"; exit 0; fi
  echo "START-FAILED see $log"; tail -n 5 "$log" 2>/dev/null; exit 3
fi

# ---------------------------------------------------------------- --run
outcome="$state_dir/outcome.${nonce:-none}"
find "$state_dir" -maxdepth 1 -name 'outcome.*' -mmin +1 -delete 2>/dev/null   # left by a --start that gave up waiting
report() { [ -n "$nonce" ] && printf '%s\n' "$1" >"$outcome"; }

# Take the lock: an exclusive flock on fd 9, held for this process's life and
# released by the kernel when it dies, so there is no stale lock to take over.
# Children get fd 9 closed (9>&-) so a leftover sleep cannot keep it held.
exec 9>>"$lock"
if ! perl -MFcntl=:flock -e 'open(my $fh, ">>&=", 9) or exit 2; flock($fh, LOCK_EX | LOCK_NB) or exit 1'; then
  pid="$(owner_pid)"; report "DEFERRED announcer pid=${pid:-starting} already owns the announcement — this session posts nothing"
  log "another announcer holds $lock — exiting without posting"; exit 0
fi
if ! { echo $$ >"$pid_file.$$" && mv -f "$pid_file.$$" "$pid_file"; }; then report "START-FAILED cannot write $pid_file"; exit 3; fi
release() { [ "$(cat "$pid_file" 2>/dev/null)" = "$$" ] && rm -f "$pid_file"; }
napper=""; stopping=0
trap 'release' EXIT
# TERM only sets a flag (and ends the current nap): a post and its snapshot
# write are never split, so a resume cannot repeat a post.
trap 'stopping=1; [ -n "$napper" ] && kill "$napper" 2>/dev/null' TERM INT HUP
nap() {
  sleep "$1" 9>&- & napper=$!
  [ "$stopping" = 1 ] && kill "$napper" 2>/dev/null   # a TERM that landed before napper was set
  wait "$napper" 2>/dev/null; napper=""
}
log "announcer started pid=$$ channel=$channel interval=${interval}s components=$components"

notify_operator() {
  log "NOTIFY $1"
  [ -n "$notify_cmd" ] || return 0
  # shellcheck disable=SC2086  # the configured command may carry its own arguments
  # At most 10 s for the command and everything it starts (its own process
  # group is killed), so a hung command never holds the loop or a --stop.
  perl -e '$p = fork // exit 127; if (!$p) { setpgrp; exec @ARGV or exit 127 }
    $SIG{ALRM} = sub { kill KILL => -$p; exit 124 }; alarm 10; waitpid $p, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' $notify_cmd "github-outage-announcer: $1" >/dev/null 2>&1 9>&- || log "notify command failed: $notify_cmd"
}

if [ "$dry_run" != 1 ]; then
  # --start hands the token over on fd 3; a --run started some other way reads it itself.
  token=""
  if [ "$token_fd" = 3 ]; then token="$(cat <&3)"; exec 3<&-; fi
  [ -n "$token" ] || token="$(slack_token)" || token=""
  if [ -z "$token" ]; then
    report "CONFIG-ERROR no Slack bot token"; log "CONFIG-ERROR no Slack bot token"
    notify_operator "announcer could not read the Slack bot token and stopped; nothing was posted"
    exit 2
  fi
  unset SLACK_BOT_TOKEN   # curl and the notify command never inherit it
fi

# A thread is resumed only while it is current: its snapshot was written within
# three intervals, or an incident it tracks is still open. Otherwise a new
# outage gets a new thread. --thread names the thread to use; it replaces the
# current one only once there is something to post, so a clear first reading
# leaves an earlier unresolved thread to be resumed.

dry_seq=0; post_fails=0; decide_fails=0; fetch_fails=0
# post CHANNEL TEXT [THREAD_TS] — prints the new message ts; 1 on a retryable
# failure, 4 or 5 on one that cannot succeed on retry (5: the thread or channel)
post() {
  local ch="$1" text="$2" parent="${3:-}" body out err
  if [ "$dry_run" = 1 ]; then
    # Test hook: fail the first reply once, as a retryable error would.
    if [ -n "${GITHUB_OUTAGE_TEST_FAIL_FIRST_REPLY:-}" ] && [ -n "$parent" ] && [ ! -e "$state_dir/.failed-once" ]; then
      : >"$state_dir/.failed-once"; log "POST-FAILED test: simulated retryable failure"; return 1
    fi
    dry_seq=$((dry_seq + 1))
    printf 'DRY-RUN %s\n' "${parent:+reply-to=$parent}" | sed 's/ $//; s/^DRY-RUN$/DRY-RUN root/' >&2
    printf '%s\n' "$text" | sed 's/^/  | /' >&2
    echo "0000000000.$(printf '%06d' "$dry_seq")"; return 0
  fi
  body="$(jq -n --arg c "$ch" --arg t "$parent" --arg x "$text" \
    '{channel:$c, text:$x, unfurl_links:false, unfurl_media:false} + (if $t == "" then {} else {thread_ts:$t} end)')"
  # The token goes through a config on a file descriptor, never on the command line.
  out="$(curl -fsS --max-time 30 -X POST 9>&- --config <(printf 'header = "Authorization: Bearer %s"\n' "$token") \
    -H 'Content-Type: application/json; charset=utf-8' --data "$body" https://slack.com/api/chat.postMessage 2>&1)" \
    || { log "POST-FAILED curl: ${out:0:200}"; return 1; }
  if [ "$(jq -r '.ok' <<<"$out" 2>/dev/null)" != true ]; then
    err="$(jq -r '.error // "unparseable"' <<<"$out" 2>/dev/null)"
    log "POST-FAILED slack: $err"
    case "$err" in
      # The thread or channel cannot take the post: 5. The token or the message cannot: 4.
      thread_not_found|cannot_reply_to_message|channel_not_found|not_in_channel|is_archived|restricted_action*)
        return 5 ;;
      invalid_auth|not_authed|account_inactive|token_revoked|token_expired|missing_scope|msg_too_long|no_text|invalid_blocks)
        return 4 ;;
    esac
    return 1
  fi
  jq -r '.ts' <<<"$out"
}
# After a failed post: give up on a permanent error, warn after repeated ones.
post_failed() {
  if [ "$1" -ge 4 ]; then
    report "START-FAILED Slack refused the post — see $log"
    notify_operator "Slack refused the post for good (see $log); announcer stopped with the outage unannounced or the thread unfinished"; exit 3
  fi
  post_fails=$((post_fails + 1))
  [ "$post_fails" -eq "$MAX_FAILS" ] && notify_operator "$MAX_FAILS posts in a row failed; still retrying (see $log)"
}
save_snapshot() { jq -c '.snapshot' <<<"$decision" >"$snap_file.tmp" && mv -f "$snap_file.tmp" "$snap_file"; }

# The reading: watched components, open incidents that name one of them or are
# tracked by id, and in-progress maintenance on them. Then the change against the
# previous reading, as reply text. Times are each event's own time in local TZ.
# shellcheck disable=SC2016  # a jq program: its $names are jq variables
DECIDE='
def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
def clean: tostring | gsub("[[:cntrl:]]"; " ") | gsub("\\s+"; " ") | esc;
def pretty: gsub("_"; " ");
def trunc($n): if length > $n then .[:$n-1] + "…" else . end;
# Truncate before escaping, so a cut never splits an entity.
def body($n): tostring | gsub("[[:cntrl:]]"; " ") | gsub("\\s+"; " ") | trunc($n) | esc;
def epoch: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
def hm: if . == null then null else (epoch | localtime | strftime("%H:%M")) end;
def ehm: localtime | strftime("%H:%M");
def eday: localtime | strftime("%Y%m%d");
def span($a; $b): if ($a | eday) == ($b | eday) then "\($a | ehm)–\($b | ehm)"
  else "\($a | localtime | strftime("%b %d %H:%M"))–\($b | localtime | strftime("%b %d %H:%M"))" end;
def dur: ((. + 30) / 60 | floor) as $m
  | if $m < 1 then "<1 min" elif $m >= 60 then "\($m / 60 | floor) h \($m % 60) min" else "\($m) min" end;
def svclabel($labels): if startswith("incident:") then "\"\($labels[.] // .[9:])\"" else "`\(.)`" end;
($core | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))) as $watch
| def watched($n): any($watch[]; . == $n);
  ($watch - [$s.components[].name]) as $unknown
# An unknown name is fatal on the first reading only; mid-outage a component
# missing from one reading is skipped, so the thread still gets its Resolved.
| if ($unknown | length) > 0 and $isfirst then {error: "unknown component(s): \($unknown | join(", ")) — valid: \([$s.components[].name] | join(", "))"} else
  ($s.components | map(select(watched(.name)))) as $wc
# A watched component missing from this reading keeps its last known status.
| ((($p.components // {}) | with_entries(select(.key as $k | $unknown | index($k))))
  + ($wc | map({key: .name, value: .status}) | from_entries)) as $comps
| ($wc | map({key: .name, value: (.updated_at // null)}) | from_entries) as $cupd
| ([$s.incidents[] | select(.status != "resolved" and .status != "postmortem")
    | select((.id as $i | $tracked | index($i)) or any((.components // [])[]; watched(.name)))
    | {key: .id, value: {name: (.name | clean), status, comps: [(.components // [])[].name | clean],
        start: .created_at, at: (.incident_updates[0].created_at // .updated_at),
        body: ((.incident_updates[0].body // "") | body(200))}}]
   | from_entries) as $incs
| ([($s.scheduled_maintenances // [])[] | select(.status == "in_progress" or .status == "verifying")
    | select(any((.components // [])[]; watched(.name)))]) as $mlist
| ($mlist | map(.name | clean)) as $maint
| ([$mlist[] | (.components // [])[].name | select(watched(.))] | unique) as $mcomps
# Outage time per service: a service is down while its component is not
# operational or an open incident names it, from the earlier of the component
# change and the incident start; an incident that names no service is timed
# under its own name. "down" holds open periods, "total" closed seconds.
| (($p.labels // $c.labels // {}) + ([$incs | to_entries[] | {key: "incident:\(.key)", value: .value.name}] | from_entries)) as $labels
# Before the first successful reply, $c carries the clocks of readings whose post failed.
| ($p.down // $c.down // {}) as $pd | ($p.total // $c.total // {}) as $pt
| ($p.first // $c.first // {}) as $pf | ($p.last // $c.last // {}) as $pl
| def since($x): ($x | if . == null then $nowe else (epoch | if . > $nowe then $nowe else . end) end);
  ([$comps | to_entries[] | select(.value != "operational") | {key, value: since($cupd[.key])}]
   + [$incs | to_entries[] | .key as $id | .value | since(.start) as $st
      | if (.comps | length) > 0 then (.comps[] | {key: ., value: $st}) else {key: "incident:\($id)", value: $st} end]
   | group_by(.key) | map({key: .[0].key, value: (map(.value) | min)}) | from_entries) as $affnow
| ($affnow | with_entries(.value = ($pd[.key] // ([.value, ($pl[.key] // 0)] | max)))) as $down
| ($pd | to_entries | map(select($affnow[.key] == null))) as $ended
| ($pt + ($ended | map({key, value: (($pt[.key] // 0) + ($nowe - .value))}) | from_entries)) as $total
| ($pf + ($down | with_entries(.value = ($pf[.key] // .value)))) as $first
| ($pl + ($ended | map({key, value: $nowe}) | from_entries)) as $last
| {components: $comps, incidents: $incs, maintenance: $maint, mcomps: $mcomps, down: $down, total: $total, first: $first, last: $last, labels: $labels} as $cur
| ([$comps | to_entries[] | select(.value != "operational")] | length == 0
   and ($incs | length) == 0 and ($maint | length) == 0) as $clear
| ($nowhm) as $t
| def cap: (.[:1] | ascii_upcase) + .[1:];
  def entry($when; $what): " • \($when) \($tzl) — \($what)";
  def inc_entry: entry(.at | hm // $t; "\(.status | cap): \(.body)");
  entry($t; "Resolved; all core GitHub services operational") as $resolved
| ("\n\n*Summary:*\n"
   + ([$total | to_entries | sort_by(.key)[]
       | " • \(.key | svclabel($labels)) — \(.value | dur) (\(span($first[.key]; $last[.key])) \($tzl))"]
      + ($watch - ($total | keys) | if length > 0 then [" • " + (map("`\(.)`") | join(", ")) + " — 0 min"] else [] end)
      | join("\n"))) as $summary
| (if $p == null then
     # First reply on a thread: the affected services, then the timeline so far.
     if $clear then {text: "*Timeline:*\n\($resolved)\($summary)"}
     else
       ([$comps | to_entries[] | select(.value != "operational") | " • `\(.key)` (\(.value | pretty))"]
        + ([$incs[] | .comps[]] | unique | map(select(. as $n | $comps[$n] == null or $comps[$n] == "operational"))
           | map(" • `\(.)`"))
        + [$incs[] | select((.comps | length) == 0) | " • \"\(.name)\" (no service named yet)"]
        + [$mcomps[] | select(. as $n | ($comps[$n] // "operational") == "operational") | " • `\(.)` (maintenance)"]) as $aff
       | {text: ("*Affected Services:*\n" + ($aff | join("\n"))
           + "\n\n*Timeline:*\n"
           + ([($incs | to_entries | sort_by(.value.at)[] | .value | inc_entry), ($maint[] | entry($t; "Maintenance in progress: \(.)"))]
              | if length > 0 then join("\n") else entry($t; "Outage confirmed") end))}
     end
   else
     # Follow-up reply: only the notable changes since the last post. A component
     # missing from either reading is skipped, never read as a recovery.
     ([$comps | keys[] as $k | select($p.components[$k] != null)
        | $p.components[$k] as $a | $comps[$k] as $b
        | select($a != $b) | entry($t; "`\($k)`: \($a | pretty) → \($b | pretty)")]
      + [$incs | to_entries | sort_by(.value.at)[] | .key as $k | .value as $v | ($p.incidents[$k]) as $o
         | if $o == null then entry($v.at | hm // $t; "New incident \"\($v.name)\": \($v.body)")
           elif $o.status != $v.status then ($v | inc_entry)
           else empty end]
      + [$p.incidents | to_entries[] | select($incs[.key] == null) | entry($t; "\"\(.value.name)\" resolved")]
      + [$maint - $p.maintenance | .[] | entry($t; "Maintenance started: \(.)")]
      + [$p.maintenance - $maint | .[] | entry($t; "Maintenance ended: \(.)")]
      + (if $clear then [$resolved] else [] end)
     ) as $lines
     | {text: (($lines | join("\n")) + (if $clear and ($lines | length) > 0 then $summary else "" end))}
   end) as $out
| {snapshot: $cur, clear: $clear, text: $out.text, missing: $unknown}
end
'

resume_checked=0; missing_warned=""; clocks=null; same_thread=0; fresh_resume=0
# --thread naming the thread already stored is a resume of it: the thread is
# kept, and a stale snapshot is dropped so the new outage gets a fresh first reply.
if [ -n "$thread_arg" ] && [ "$(cat "$thread_file" 2>/dev/null)" = "$channel $thread_arg" ]; then
  thread_arg=""; same_thread=1
fi
adopt_pending=0; [ -n "$thread_arg" ] && adopt_pending=1

# Is the stored thread current? Its last reading (before its first reply, its
# root post or its last first-reply attempt) is under three intervals old, or an
# incident it tracked is still open.
thread_current() {
  local ref age still_open
  ref="$snap_file"; [ -f "$ref" ] || ref="$thread_file"
  age=$(( $(date +%s) - $(mtime "$ref") ))
  [ "$age" -le $((interval * 3)) ] && return 0
  still_open="$(jq -r --argjson s "$summary" '[.incidents | keys[] as $k | $s.incidents[] | select(.id == $k and .status != "resolved" and .status != "postmortem")] | length' "$snap_file" 2>/dev/null || echo 0)"
  [ "${still_open:-0}" != 0 ]
}

start_epoch="$(date +%s)"; deadline=$((start_epoch + max_hours * 3600)); first=1

while [ "$stopping" = 0 ]; do
  if [ "$(date +%s)" -ge "$deadline" ]; then
    notify_operator "stopped after ${max_hours}h with the thread still open ($(cat "$thread_file" 2>/dev/null)); posted nothing further"
    exit 0
  fi
  if ! summary="$(curl -fsS --max-time 30 "$API" 2>&1 9>&-)" || ! jq -e '.components' >/dev/null 2>&1 <<<"$summary"; then
    fetch_fails=$((fetch_fails + 1)); log "FETCH-FAILED ($fetch_fails in a row) ${summary:0:200}"
    [ "$fetch_fails" -eq "$MAX_FAILS" ] && notify_operator "cannot read $API ($MAX_FAILS failures in a row); still retrying"
    nap "$interval"; continue
  fi
  fetch_fails=0
  [ "$stopping" = 1 ] && break
  tracked='[]'
  [ -f "$inc_file" ] && tracked="$(jq -R . <"$inc_file" | jq -sc 'map(select(length > 0))')"
  # A thread is resumed only while current (see above).
  # Checked once per process, so this announcer never judges its own new thread stale.
  if [ "$resume_checked" = 0 ] && [ -z "$thread_arg" ] && [ -f "$thread_file" ] && ! thread_current; then
    if [ "$same_thread" = 1 ]; then
      log "thread $(cat "$thread_file") given again with a stale reading — it gets a fresh first reply"
      rm -f "$snap_file" "$clocks_file"; fresh_resume=1
    else
      log "previous thread $(cat "$thread_file") is stale — a new outage gets a new thread"
      rm -f "$thread_file" "$snap_file" "$clocks_file"
    fi
  fi
  resume_checked=1
  prev=null
  # Clocks of failed first replies survive a restart of the same thread.
  if [ "$adopt_pending" = 0 ] && [ -f "$clocks_file" ] && jq -e . "$clocks_file" >/dev/null 2>&1; then clocks="$(cat "$clocks_file")"; fi
  # Until a --thread is adopted, the stored snapshot belongs to another thread.
  if [ -f "$snap_file" ] && [ "$adopt_pending" = 0 ]; then
    if jq -e . "$snap_file" >/dev/null 2>&1; then
      prev="$(cat "$snap_file")"
      # Incidents in the previous reading stay tracked until they resolve, even if their tag changes.
      tracked="$(jq -c --argjson t "$tracked" '$t + (.incidents | keys) | unique' "$snap_file")"
    else
      log "snapshot unreadable — discarded"; rm -f "$snap_file"
    fi
  fi
  if ! decision="$(jq -n --argjson s "$summary" --argjson p "$prev" --argjson c "$clocks" --argjson tracked "$tracked" \
      --arg core "$components" --arg nowhm "$(date +%H:%M)" --argjson nowe "$(date +%s)" --arg tzl "$(date +%Z)" --argjson isfirst "$([ "$first" = 1 ] && echo true || echo false)" "$DECIDE")"; then
    decide_fails=$((decide_fails + 1)); log "DECIDE-FAILED ${decision:0:300}"
    if [ "$first" = 1 ]; then
      report "START-FAILED the first reading could not be processed — see $log"
      [ -f "$thread_file" ] && notify_operator "a reading could not be processed (see $log); stopped with thread $(cat "$thread_file") unfinished"
      exit 3
    fi
    [ "$decide_fails" -eq "$MAX_FAILS" ] && notify_operator "$MAX_FAILS readings in a row could not be processed (see $log)"
    nap "$interval"; continue
  fi
  decide_fails=0
  if err="$(jq -er '.error' <<<"$decision")"; then
    log "CONFIG-ERROR $err"; report "CONFIG-ERROR $err"; notify_operator "CONFIG-ERROR $err"; exit 2
  fi
  missing="$(jq -r '.missing | join(", ")' <<<"$decision")"
  if [ -n "$missing" ] && [ "$missing_warned" != "$missing" ]; then
    missing_warned="$missing"; notify_operator "githubstatus.com no longer lists watched component(s): $missing — skipped until they return"
  fi
  clear="$(jq -r '.clear' <<<"$decision")"
  text="$(jq -r '.text' <<<"$decision")"

  [ "$stopping" = 1 ] && break   # a --stop during the fetch or decide: change nothing more
  # A --thread is adopted on the first reading that is not clear; a clear one
  # leaves everything as it was. Once adopted (or for the announcer's own root,
  # once posted) the thread always gets its replies through to Resolved.
  if [ "$adopt_pending" = 1 ]; then
    if [ "$clear" = true ]; then
      log "NOTHING-TO-ANNOUNCE watched components are clear"
      report "NOTHING-TO-ANNOUNCE the watched components read clear; nothing was posted"; exit 0
    fi
    if [ -f "$thread_file" ]; then
      if thread_current; then
        notify_operator "thread $(cat "$thread_file") was left unresolved; continuing the announcement in $channel $thread_arg"
      else log "replacing stale thread $(cat "$thread_file") with $channel $thread_arg"; fi
    fi
    echo "$channel $thread_arg" >"$thread_file"; rm -f "$snap_file" "$clocks_file"; clocks=null; adopt_pending=0
  fi
  # A stale thread given again on a clear reading: no fresh outage to report.
  if [ "$fresh_resume" = 1 ] && [ "$clear" = true ]; then
    log "NOTHING-TO-ANNOUNCE watched components are clear"
    report "NOTHING-TO-ANNOUNCE the watched components read clear; nothing was posted"; exit 0
  fi
  fresh_resume=0   # the first reading only; after that the thread is carried through to Resolved
  if [ ! -f "$thread_file" ]; then
    if [ "$clear" = true ]; then
      log "NOTHING-TO-ANNOUNCE watched components are clear"
      report "NOTHING-TO-ANNOUNCE the watched components read clear; nothing was posted"; exit 0
    fi
    root="$(post "$channel" "*GitHub Outage* — <$STATUS_URL|githubstatus.com>")" || { post_failed $?; nap "$interval"; continue; }
    echo "$channel $root" >"$thread_file"; log "THREAD $channel $root"
  fi
  read -r thread_ch thread_ts <"$thread_file"

  if [ -n "$text" ]; then
    if post "$thread_ch" "$text" "$thread_ts" >/dev/null; then
      post_fails=0; save_snapshot; clocks=null; rm -f "$clocks_file"
      log "POSTED $(head -n 1 <<<"$text")"
    else
      rc=$?
      # Nothing recorded, so the same change posts next poll; keep the outage clocks meanwhile.
      if [ "$prev" = null ]; then
        clocks="$(jq -c '.snapshot | {down, first, last, total, labels}' <<<"$decision")"
        printf '%s\n' "$clocks" >"$clocks_file.tmp" && mv -f "$clocks_file.tmp" "$clocks_file"
        # The root stays current while its first reply keeps failing for a reason that can pass.
        # A thread Slack will not take is forgotten, so the next start posts a new root;
        # after a token or message error the thread itself is fine and stays.
        if [ "$rc" -eq 5 ]; then rm -f "$thread_file" "$clocks_file"; else touch "$thread_file"; fi
      fi
      post_failed "$rc"; nap "$interval"; continue
    fi
  else
    save_snapshot   # keeps the outage clocks current
    log "NO-CHANGE"
  fi
  [ "$first" = 1 ] && report "STARTED announcer pid=$$ thread=$thread_ch $thread_ts log=$log"
  first=0
  if [ "$clear" = true ]; then
    rm -f "$thread_file" "$snap_file" "$clocks_file" "$inc_file"
    log "RESOLVED — announcer finished"; exit 0
  fi
  nap "$interval"
done
log "stopped by signal"
