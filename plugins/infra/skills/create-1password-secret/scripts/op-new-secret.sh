#!/usr/bin/env bash
# Record a new secret in 1Password, prompting for its values on the terminal.
#
#   op-new-secret --vault <vault> --title <title> --type <type> [--notes <text>]
#                 [--username <user>] [--hostname <host>] [--url <url>]
#                 [--tag <tag>]... [--once] [--allow-duplicate]
#
# Types and what each prompts for (hidden = no echo, entered twice unless --once):
#   password        password (hidden)                              -> Password item
#   api-credential  credential (hidden); username, hostname if not given -> API Credential item
#   login           username, password (hidden); url if not given  -> Login item
#   basic-auth      password (hidden, may be empty), username; also stores the base64
#                   "username:password" token, without the "Basic " prefix -> API Credential item
#
# The secret is asked first, then any metadata no flag supplied. A flag given an empty value
# ("--hostname ''") counts as supplied, so its prompt is skipped, except a login or basic-auth
# username, which cannot be empty.
#
# Metadata (vault, title, notes, username, hostname, url) may come as flags; secrets never do.
# A secret is read from /dev/tty only, so it needs a real terminal; a Claude Code `!` command
# or a Bash tool call has none, and the script exits 3. Terminal echo stays off for the whole
# run except at visible prompts, so nothing typed or pasted out of turn is shown. Values reach
# `op` on stdin as a JSON template, never on a command line; nothing prints a value, only its
# length. One line per secret: multi-line values (PEM, JSON keys) are refused.
#
# Exit: 0 created · 1 aborted or failed · 2 usage · 3 no terminal or Ctrl-D · 4 op missing or signed out ·
#       5 an item with this title already exists in the vault (use --allow-duplicate) ·
#       129 hang-up · 130 Ctrl-C · 131 Ctrl-\
set -euo pipefail

usage() { sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

VAULT="" TITLE="" TYPE="" NOTES="" USERNAME="" HOSTNAME_="" URL="" ONCE=0 DUP=0 TAGS=()
GOT_NOTES=0 GOT_USERNAME=0 GOT_HOSTNAME=0 GOT_URL=0
needval() { [ $# -ge 2 ] || { echo "op-new-secret: $1 needs a value" >&2; usage; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    --vault) needval "$@"; VAULT="$2"; shift 2 ;;
    --title) needval "$@"; TITLE="$2"; shift 2 ;;
    --type) needval "$@"; TYPE="$2"; shift 2 ;;
    --notes) needval "$@"; NOTES="$2"; GOT_NOTES=1; shift 2 ;;
    --username) needval "$@"; USERNAME="$2"; GOT_USERNAME=1; shift 2 ;;
    --hostname) needval "$@"; HOSTNAME_="$2"; GOT_HOSTNAME=1; shift 2 ;;
    --url) needval "$@"; URL="$2"; GOT_URL=1; shift 2 ;;
    --tag) needval "$@"; [ -z "$2" ] || TAGS+=("$2"); shift 2 ;;
    --once) ONCE=1; shift ;;
    --allow-duplicate) DUP=1; shift ;;
    -h|--help) usage ;;
    *) echo "op-new-secret: unknown argument (not shown, in case it is a value pasted onto the command line)" >&2; usage ;;
  esac
done

case "$TYPE" in password|api-credential|login|basic-auth) ;; *) echo "op-new-secret: --type must be password, api-credential, login, or basic-auth" >&2; usage ;; esac
[ -n "$VAULT" ] && [ -n "$TITLE" ] || { echo "op-new-secret: --vault and --title are required" >&2; usage; }
if [ "$TYPE" = basic-auth ] && [ "$GOT_USERNAME" = 1 ]; then case "$USERNAME" in *:*) echo "op-new-secret: a basic-auth username cannot contain ':' (RFC 7617)" >&2; exit 2 ;; esac; fi
command -v op >/dev/null || { echo "op-new-secret: 1Password CLI (op) not installed" >&2; exit 4; }
command -v jq >/dev/null || { echo "op-new-secret: jq not installed" >&2; exit 1; }
if ! { exec 3</dev/tty && [ -t 3 ]; } 2>/dev/null; then echo "op-new-secret: no terminal; run this in a terminal pane, not through a Claude Code \`!\` command" >&2; exit 3; fi
exec 3<&-
# bash 3.2 leaves echo off when Ctrl-C lands in a hidden read; put the terminal back on any exit.
STTY_SAVED="$(stty -g </dev/tty 2>/dev/null || true)"
# On exit, first discard anything still typed ahead: an early exit (vault refused, duplicate
# title) would otherwise hand a pasted value to the shell as its next command and history line.
trap '{ stty -echo -icanon min 0 time 0; cat >/dev/null; } </dev/tty 2>/dev/null; [ -z "$STTY_SAVED" ] || stty "$STTY_SAVED" </dev/tty 2>/dev/null' EXIT
trap 'exit 130' INT TERM
trap 'exit 131' QUIT
trap 'exit 129' HUP
# Ignore Ctrl-Z: after a suspend the shell turns echo back on and `fg` resumes a hidden read
# with echo on, showing the paste. Ctrl-C still cancels.
trap '' TSTP TTIN TTOU
noinput() { echo "op-new-secret: no input from the terminal" >&2; exit 3; }

# Echo stays off from here to exit: read -s turns it back on as it returns, so per-read hiding
# left gaps where the rest of a paste, or text typed while 1Password authorizes, was shown.
stty -echo </dev/tty

# Discard anything typed ahead, quietly, so it can never answer the next prompt.
flush_input() {
  local __x __t=0.2; [ "${BASH_VERSINFO[0]}" -ge 4 ] || __t=1
  while IFS= read -r -s -n 1 -t "$__t" __x </dev/tty; do :; done
}

# Visible prompt (metadata, y/N): echo on for its own line only.
ask() {
  local __v
  flush_input
  stty echo </dev/tty
  IFS= read -r -p "$1" __v </dev/tty || { stty -echo </dev/tty; noinput; }
  stty -echo </dev/tty
  printf '%s' "$__v"
}

# One hidden line. -n lifts macOS's 1023-byte line limit (Backspace stops editing, fine for
# a paste); anything still buffered after it means a multi-line paste, whose tail would
# otherwise answer the next prompt, so the value is refused and asked again.
read_hidden() {
  local __v __x __extra=0
  flush_input
  IFS= read -r -s -n 65536 -p "$1" __v </dev/tty || noinput
  # Wait for a full second of quiet: it catches a paste delivered in pieces and absorbs the
  # Enter pressed after a paste that already ended in a newline (bare newlines are ignored).
  local __t=1
  # Drain one raw character at a time: a last pasted line with no newline still counts,
  # and a bare Enter pressed after a paste that ended in a newline does not.
  while IFS= read -r -s -n 1 -t "$__t" __x </dev/tty; do [ -z "$__x" ] || __extra=1; done
  # Raw mode reads Ctrl-D as a character, not end of input: treat it as a cancel.
  case "$__v" in *$'\004'*) echo >/dev/tty; echo "op-new-secret: cancelled" >&2; exit 3 ;; esac
  echo >/dev/tty
  [ "$__extra" = 0 ] || { echo "  that entry held more than one line, or over 65,536 characters; this tool takes one line" >/dev/tty; return 1; }
  # Raw mode stores Backspace, arrows, and bracketed-paste markers as bytes; refuse them.
  [[ ! "$__v" =~ [[:cntrl:]] ]] || { echo "  that entry held a control character (Backspace or an arrow key?); paste it again" >/dev/tty; return 1; }
  printf '%s' "$__v"
}

# Hidden prompt, entered twice unless --once; refuses invalid UTF-8, warns on surrounding whitespace.
ask_secret() {
  local label="$1" allow_empty="${2:-0}" a b rc
  while :; do
    a="$(read_hidden "$label (hidden, paste then Enter): ")" || { rc=$?; [ "$rc" = 1 ] && continue; exit "$rc"; }
    if [ -z "$a" ] && [ "$allow_empty" != 1 ]; then echo "  empty; try again" >/dev/tty; continue; fi
    if [ "$ONCE" != 1 ]; then
      b="$(read_hidden "$label again: ")" || { rc=$?; [ "$rc" = 1 ] && continue; exit "$rc"; }
      # A late stray Enter answers "again" with nothing; ask once more rather than call it a mismatch.
      if [ -n "$a" ] && [ -z "$b" ]; then
        b="$(read_hidden "$label again (paste the value): ")" || { rc=$?; [ "$rc" = 1 ] && continue; exit "$rc"; }
      fi
      [ "$a" = "$b" ] || { echo "  the two entries differ; try again" >/dev/tty; continue; }
    fi
    if ! printf '%s' "$a" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then echo "  not valid UTF-8; try again" >/dev/tty; continue; fi
    if [[ "$a" =~ ^[[:space:]] || "$a" =~ [[:space:]]$ ]]; then
      ans="$(ask '  value starts or ends with whitespace; keep it as entered? [y/N] ')" || exit $?
      case "$ans" in y|Y|yes|YES|Yes) ;; *) continue ;; esac
    fi
    printf '%s' "$a"; return 0
  done
}

# No `timeout` around op: it moves op into a background process group, where op cannot
# read the terminal and Ctrl-C does not reach it. This call also authorizes and checks the vault.
# stdin from /dev/null: op must never prompt in this terminal, where the operator was told to paste.
op vault get "$VAULT" --format json </dev/null >/dev/null || { echo "op-new-secret: cannot open 1Password vault \"$VAULT\" (signed out, not authorized, or no such vault)" >&2; exit 4; }

if [ "$DUP" != 1 ]; then
  items="$(op item list --vault "$VAULT" --format json </dev/null)" || { echo "op-new-secret: cannot list items in \"$VAULT\"" >&2; exit 4; }
  existing="$(printf '%s' "$items" | T="$TITLE" jq -r 'first(.[] | select(.title == env.T) | .id) // empty')"
  [ -z "$existing" ] || { echo "op-new-secret: \"$TITLE\" already exists in $VAULT as $existing; pass --allow-duplicate to add another" >&2; exit 5; }
fi

echo "New $TYPE item \"$TITLE\" in vault $VAULT" >/dev/tty
# Secret first: the operator was told to paste at the first prompt, so it must be the hidden one.
S1="" S2=""
case "$TYPE" in
  password) CATEGORY=PASSWORD; S1="$(ask_secret password)" ;;
  api-credential) CATEGORY=API_CREDENTIAL; S1="$(ask_secret credential)" ;;
  login) CATEGORY=LOGIN; S1="$(ask_secret password)" ;;
  basic-auth) CATEGORY=API_CREDENTIAL; S1="$(ask_secret 'password, Enter alone if none' 1)" ;;
esac

case "$TYPE" in
  api-credential)
    [ "$GOT_USERNAME" = 1 ] || USERNAME="$(ask 'username (blank for none): ')"
    [ "$GOT_HOSTNAME" = 1 ] || HOSTNAME_="$(ask 'hostname (blank for none): ')" ;;
  login)
    while [ -z "$USERNAME" ]; do USERNAME="$(ask 'username: ')"; done
    [ "$GOT_URL" = 1 ] || URL="$(ask 'url (blank for none): ')" ;;
  basic-auth)
    while [ -z "$USERNAME" ]; do USERNAME="$(ask 'username (the client id): ')"; done
    case "$USERNAME" in *:*) echo "op-new-secret: a basic-auth username cannot contain ':' (RFC 7617)" >&2; exit 1 ;; esac
    [ "$GOT_HOSTNAME" = 1 ] || HOSTNAME_="$(ask 'hostname (blank for none): ')"
    S2="$(printf '%s:%s' "$USERNAME" "$S1" | base64 | tr -d '\n')" ;;
esac
[ "$GOT_NOTES" = 1 ] || NOTES="$(ask 'notes (blank for none): ')"

echo >/dev/tty
echo "About to create:" >/dev/tty
echo "  vault $VAULT · title \"$TITLE\" · category $CATEGORY" >/dev/tty
[ -z "$USERNAME" ] || echo "  username: $USERNAME" >/dev/tty
[ -z "$HOSTNAME_" ] || echo "  hostname: $HOSTNAME_" >/dev/tty
[ -z "$URL" ] || echo "  url: $URL" >/dev/tty
echo "  notes: ${NOTES:-(none)}" >/dev/tty
echo "  secret: ${#S1} characters" >/dev/tty
[ -z "$S2" ] || echo "  basic-auth token (base64 user:password, no 'Basic ' prefix): ${#S2} characters" >/dev/tty
ans="$(ask 'Create it? [y/N] ')" || exit $?
case "$ans" in y|Y|yes|YES|Yes) ;; *) false ;; esac || { echo "aborted; nothing written" >&2; exit 1; }

# Secrets reach jq and op on stdin; only metadata travels by environment. Never a command line.
# Tags and URL go as documented flags: they are metadata, so a command line is fine for them.
META_FLAGS=()
if [ "${#TAGS[@]}" -gt 0 ]; then META_FLAGS+=(--tags "$(IFS=,; printf '%s' "${TAGS[*]}")"); fi
[ -z "$URL" ] || META_FLAGS+=(--url "$URL")
TEMPLATE="$(
  printf '%s\n%s\n' "$S1" "$S2" |
  T="$TITLE" C="$CATEGORY" TY="$TYPE" N="$NOTES" U="$USERNAME" H="$HOSTNAME_" jq -Rn '
    def f($id; $type; $purpose; $lbl; $v): {id: $id, type: $type, label: $lbl, value: $v} + (if $purpose then {purpose: $purpose} else {} end);
    [inputs] as [$s1, $s2] |
    {title: env.T, category: env.C,
     fields: (
       [f("notesPlain"; "STRING"; "NOTES"; "notesPlain"; env.N)]
       + (if env.TY == "password" then [f("password"; "CONCEALED"; "PASSWORD"; "password"; $s1)]
          elif env.TY == "login" then [f("username"; "STRING"; "USERNAME"; "username"; env.U), f("password"; "CONCEALED"; "PASSWORD"; "password"; $s1)]
          else [f("username"; "STRING"; null; "username"; env.U), f("credential"; "CONCEALED"; null; "credential"; $s1), f("hostname"; "STRING"; null; "hostname"; env.H)]
               + (if env.TY == "basic-auth" then [f("basic_auth_token"; "CONCEALED"; null; "basic_auth_token"; $s2)] else [] end)
          end))}'
)"
unset S1 S2

# op's JSON output carries the concealed values; only its id and references are kept.
created="$(printf '%s' "$TEMPLATE" | op item create --vault "$VAULT" ${META_FLAGS[@]+"${META_FLAGS[@]}"} --format json -)" || { unset TEMPLATE; echo "op-new-secret: op item create failed; nothing written" >&2; exit 1; }
unset TEMPLATE
summary="$(printf '%s' "$created" | jq -r '"created \(.id) in \(.vault.name)", (.fields[] | select(.type == "CONCEALED") | "reference: \(.reference)")')" || { unset created; echo "op-new-secret: created, but could not summarise op's output; check the vault for \"$TITLE\"" >&2; exit 0; }
unset created
printf '%s\n' "$summary"
echo "If you pasted the value, clear it from your clipboard." >/dev/tty
