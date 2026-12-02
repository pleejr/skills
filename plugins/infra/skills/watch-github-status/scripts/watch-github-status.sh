#!/usr/bin/env bash
# watch-github-status.sh — read githubstatus.com and report whether an outage
# blocks the watched GitHub components; with --watch, poll until it does not.
#
# A reading is one stdout line, and one exit code in --once mode:
#   0   CLEAR              nothing open touches a watched component
#   10  BLOCKING           a watched component is not "operational", or an open
#                          incident or in-progress maintenance names one
#                          ("monitoring" is still open)
#   11  POSSIBLY-BLOCKING  only incidents that name no component are open;
#                          judge them by name
#   2   CONFIG-ERROR       a watched name matches no githubstatus.com component,
#                          or the list is empty — never read as clear
#   3   FETCH-FAILED       the page could not be read or parsed
#
# --remote-host [REMOTE] [--fetch] answers whether a git remote is served by
# github.com: it takes the push URL (the fetch URL with --fetch) of REMOTE, else
# of the remote git itself would use — for a push: pushRemote, pushDefault, the
# branch's remote, origin; for a fetch: the branch's remote, origin; either way a
# repo's only remote when nothing names one and there is no origin. A URL given
# as REMOTE is used as written: insteadOf and pushInsteadOf are not applied — resolves an SSH alias through `ssh -G`, and exits 0 for github.com
# or ssh.github.com, 4 for any other host, 2 when there is no repo or remote.
#
# --watch prints one line per poll and exits 0 after the first CLEAR poll
# (11 counts as blocking there), or 2 on CONFIG-ERROR. The time of the last
# delivered reading is kept in a state file per component list, so a re-armed
# watcher waits out the rest of the interval instead of polling early.
#
# Watched components resolve --components → GITHUB_STATUS_COMPONENTS env →
# skill-config.env in ${CLAUDE_CONFIG_DIR:-~/.claude} → the default below.
set -uo pipefail

API="${GITHUB_STATUS_API:-https://www.githubstatus.com/api/v2/summary.json}"  # override for tests only
DEFAULT_COMPONENTS="Git Operations,API Requests,Pull Requests,Actions,Webhooks,Packages"
MIN_INTERVAL=60

mode=""
interval=1200
components=""
state=""
fresh=0
remote=""
url_kind=push

usage() {
  cat <<'EOF'
usage: watch-github-status --once|--watch|--remote-host [REMOTE] [--fetch] [--components 'A,B'] [--interval SECONDS] [--state FILE] [--fresh]
  --once        one reading; exit 0 clear, 10 blocking, 11 possibly blocking, 2 config error, 3 fetch failed
  --watch       one line per poll every --interval seconds (default 1200, minimum 60); exit 0 once clear
  --components  comma-separated githubstatus.com component names, matched exactly
  --state       file holding the last poll time (default: per component list, under TMPDIR)
  --fresh       forget the last poll time and poll at once
  --remote-host is the remote's push URL (--fetch: fetch URL) served by github.com? exit 0 yes, 4 no, 2 no repo/remote
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --once|--watch|--remote-host)
      if [ -n "$mode" ]; then echo "CONFIG-ERROR give one of --once, --watch or --remote-host"; exit 2; fi
      case "$1" in --once) mode=once ;; --watch) mode=watch ;; --remote-host) mode=remote ;; esac
      [ "$mode" = remote ] || { shift; continue; }
      case "${2:-}" in ''|-*) ;; *) remote="$2"; shift ;; esac ;;
    --interval|--components|--state)
      if [ -z "${2:-}" ]; then echo "CONFIG-ERROR $1 needs a value"; exit 2; fi
      case "$1" in
        --interval) interval="$2" ;;
        --components) components="$2" ;;
        --state) state="$2" ;;
      esac
      shift ;;
    --fresh) fresh=1 ;;
    --fetch) url_kind=fetch ;;
    -h|--help) usage; exit 0 ;;
    *) echo "CONFIG-ERROR unknown argument: $1"; usage >&2; exit 2 ;;
  esac
  shift
done
if [ -z "$mode" ]; then echo "CONFIG-ERROR give one of --once, --watch or --remote-host"; usage >&2; exit 2; fi
case "$interval" in ''|*[!0-9]*) echo "CONFIG-ERROR --interval must be whole seconds"; exit 2 ;; esac
interval=$((10#$interval))
if [ "$interval" -lt "$MIN_INTERVAL" ]; then echo "CONFIG-ERROR --interval must be at least $MIN_INTERVAL seconds"; exit 2; fi
# Resolve the host a git remote really reaches; an SSH alias (Host github-work →
# HostName github.com) never shows in the URL itself.
remote_host() {
  local name="$remote" url rest host resolved branch via_ssh=0 defaulted=0 re='^[A-Za-z0-9][A-Za-z0-9._-]*$'
  if ! git rev-parse --git-dir >/dev/null 2>&1; then
    echo "CONFIG-ERROR not inside a git repository: $(pwd)"; return 2
  fi
  if [ -z "$name" ]; then
    # git's own order: a plain `git push` reads pushRemote, then pushDefault;
    # a plain `git fetch` or `git pull` reads neither.
    branch="$(git symbolic-ref --short -q HEAD 2>/dev/null || true)"
    if [ "$url_kind" = push ]; then
      if [ -n "$branch" ]; then name="$(git config "branch.$branch.pushRemote" 2>/dev/null || true)"; fi
      [ -n "$name" ] || name="$(git config remote.pushDefault 2>/dev/null || true)"
    fi
    if [ -z "$name" ] && [ -n "$branch" ]; then name="$(git config "branch.$branch.remote" 2>/dev/null || true)"; fi
    if [ -z "$name" ] || [ "$name" = "." ]; then name=origin; defaulted=1; fi
  fi
  # No remote chosen and no origin: git falls back to a repo's only remote.
  if [ "$defaulted" -eq 1 ] && ! git remote get-url origin >/dev/null 2>&1 && [ "$(git remote | wc -l | tr -d ' ')" = 1 ]; then
    name="$(git remote)"
  fi
  if [ "$url_kind" = fetch ]; then
    url="$(git remote get-url "$name" 2>/dev/null)" || url=""
  else
    url="$(git remote get-url --push "$name" 2>/dev/null)" || url=""
  fi
  if [ -z "$url" ]; then
    case "$name" in
      # git accepts a URL where a remote name goes; take it, and never print it.
      # Anything else that fails to resolve (a typo, a ref like origin/main) is
      # no remote at all, which is exit 2, never "another host".
      *://*|[!/]*:*) url="$name"; name="(URL)" ;;
      *) echo "CONFIG-ERROR no git remote named $(printf '%s' "$name" | LC_ALL=C tr -d '\000-\037\177')"; return 2 ;;
    esac
  fi
  # The URL itself is never printed: it can carry credentials.
  case "$url" in
    file://*) echo "REMOTE $name → local path, not GitHub"; return 4 ;;
    *://*)
      case "$url" in ssh://*|git+ssh://*|ssh+git://*) via_ssh=1 ;; esac
      rest="${url#*://}"
      rest="${rest%%[/?#]*}"   # authority only, so an @ in the path cannot pose as the host
      host="${rest##*@}"
      case "$host" in
        \[*) host="${host%%]*}]" ;;   # bracketed IPv6 literal
        *)   host="${host%%:*}" ;;
      esac ;;
    *:*)
      rest="${url%%:*}"
      case "$rest" in */*) echo "REMOTE $name → local path, not GitHub"; return 4 ;; esac
      host="${rest##*@}"; via_ssh=1 ;;
    *) echo "REMOTE $name → local path, not GitHub"; return 4 ;;
  esac
  resolved="$host"
  # Only an ssh transport consults ~/.ssh/config, and only a plain hostname
  # reaches ssh, so a crafted URL cannot pass it an option.
  if [ "$via_ssh" -eq 1 ] && [[ $host =~ $re ]] && command -v ssh >/dev/null 2>&1; then
    resolved="$(ssh -G "$host" 2>/dev/null | awk '/^hostname /{print $2; exit}')"
    resolved="${resolved:-$host}"
  fi
  # A control character is never part of a real host: refuse it, and print it stripped.
  if [[ $resolved == *[[:cntrl:]]* ]]; then
    echo "REMOTE $name ($url_kind URL) → host $(printf '%s' "$resolved" | LC_ALL=C tr -d '\000-\037\177') (contains control characters)"
    return 4
  fi
  resolved="$(printf '%s' "$resolved" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  echo "REMOTE $name ($url_kind URL) → host $resolved"
  case "$resolved" in github.com|ssh.github.com) return 0 ;; *) return 4 ;; esac
}

if [ "$mode" = remote ]; then
  remote_host
  exit $?
fi

for tool in curl jq shasum; do
  command -v "$tool" >/dev/null 2>&1 || { echo "CONFIG-ERROR $tool is not installed"; exit 2; }
done

# skill-config.env: one KEY=value line, optionally exported, quoted, or carrying
# a trailing comment; CRLF tolerated (same rules as machine-config's lib.sh).
config_value() {
  local cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
  # shellcheck disable=SC2088  # matches a literal ~/ left unexpanded in the variable
  case "$cfg" in "~/"*) cfg="$HOME/${cfg#\~/}" ;; esac
  cfg="$cfg/skill-config.env"
  [ -r "$cfg" ] || return 0
  tr -d '\r' <"$cfg" \
    | sed -n -E "s/^[[:space:]]*(export[[:space:]]+)?$1=//p" | tail -n 1 \
    | sed -E -e 's/[[:space:]]+#.*$//' -e 's/[[:space:]]+$//' \
        -e 's/^"(.*)"$/\1/' -e "s/^'(.*)'$/\1/"
}

[ -n "$components" ] || components="${GITHUB_STATUS_COMPONENTS:-}"
[ -n "$components" ] || components="$(config_value GITHUB_STATUS_COMPONENTS)"
components="${components:-$DEFAULT_COMPONENTS}"

if [ -z "$state" ]; then
  key="$(printf '%s' "$components" | shasum | cut -c1-12)"
  state="${TMPDIR:-/tmp}/watch-github-status.$key.last-poll"
fi
if [ "$fresh" -eq 1 ]; then rm -f "$state"; fi

now() { date '+%Y-%m-%d %H:%M %Z'; }

# Prints one line; returns the exit code listed in the header.
read_status() {
  local body line
  if ! body="$(curl -fsS --max-time 30 "$API" 2>&1)"; then
    echo "$(now) FETCH-FAILED $API: $body"
    return 3
  fi
  if ! line="$(jq -r --arg w "$components" '
    ($w | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))) as $watch
    | def watched($n): any($watch[]; . == $n);
    def tagged: any((.components // [])[]; watched(.name));
    def clean: tostring | gsub("[[:cntrl:]]"; " ");
    def part($label; $xs): if ($xs | length) > 0 then " \($label): \($xs | join("; "))" else "" end;
    ($watch - [.components[].name]) as $unknown
    | if ($watch | length) == 0 then "CONFIG-ERROR no component names to watch"
      elif ($unknown | length) > 0 then
        "CONFIG-ERROR unknown component(s): \($unknown | join(", ") | clean) — valid: \([.components[].name] | join(", ") | clean)"
      else
        ([.components[] | select(watched(.name)) | select(.status != "operational")
           | "\(.name | clean)=\(.status | clean)"]) as $degraded
        | ([.incidents[] | select(.status != "resolved" and .status != "postmortem")]) as $inc
        | ([$inc[] | select(tagged) | "\"\(.name | clean)\" [\(.status | clean), \(.impact | clean)] \(.shortlink | clean)"]) as $open
        | ([$inc[] | select((.components // []) | length == 0)
           | "\"\(.name | clean)\" [\(.status | clean), \(.impact | clean)] \(.shortlink | clean)"]) as $untagged
        | ([(.scheduled_maintenances // [])[] | select(.status == "in_progress" or .status == "verifying") | select(tagged)
           | "\"\(.name | clean)\" \(.shortlink | clean)"]) as $maint
        | if ($degraded | length) + ($open | length) + ($maint | length) > 0 then
            "BLOCKING" + part("degraded"; $degraded) + part("open"; $open)
              + part("maintenance"; $maint) + part("untagged"; $untagged)
          elif ($untagged | length) > 0 then
            "POSSIBLY-BLOCKING" + part("untagged"; $untagged)
          else "CLEAR watched: \($watch | join(", ")) — overall: \(.status.description | clean)"
          end
      end' <<<"$body" 2>&1)"; then
    echo "$(now) FETCH-FAILED unparseable response from $API: ${line:0:200}"
    return 3
  fi
  echo "$(now) $line"
  case "$line" in
    CLEAR*) return 0 ;;
    CONFIG-ERROR*) return 2 ;;
    POSSIBLY-BLOCKING*) return 11 ;;
    *) return 10 ;;
  esac
}

if [ "$mode" = once ]; then
  read_status
  exit $?
fi

# --watch keeps a state file: refuse anything there but a regular file or nothing.
if [ -L "$state" ] || { [ -e "$state" ] && [ ! -f "$state" ]; }; then
  echo "CONFIG-ERROR state path $state is a symlink or not a regular file"
  exit 2
fi

# Wait out the remainder of the previous interval, if a prior arm polled.
if [ -f "$state" ]; then
  last="$(cat "$state" 2>/dev/null || echo 0)"
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  wait_for=$(( last + interval - $(date +%s) ))
  # A future timestamp (clock skew, a stray file) must not stall the watch.
  if [ "$wait_for" -gt "$interval" ]; then wait_for=$interval; fi
  if [ "$wait_for" -gt 0 ]; then
    echo "$(now) RE-ARMED next poll in $(( (wait_for + 59) / 60 )) min"
    sleep "$wait_for"
  fi
fi

while true; do
  read_status
  rc=$?
  case "$rc" in
    0) rm -f "$state"; echo "$(now) RESOLVED — stopping the watch"; exit 0 ;;
    2) rm -f "$state"; exit 2 ;;
  esac
  # Record only a delivered reading, so a kill mid-fetch does not cost a poll.
  # Write through a temp file and rename, so a reader never sees a half-written file.
  if tmp="$(mktemp "$state.XXXXXX")"; then
    if ! { date +%s >"$tmp" && mv -f "$tmp" "$state"; }; then rm -f "$tmp"; fi
  fi
  sleep "$interval"
done
