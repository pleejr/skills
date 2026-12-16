#!/usr/bin/env bash
# Record a new secret in 1Password, prompting for its values on the terminal.
#
#   op-new-secret --vault <vault> --title <title> --type <type> [--notes <text>]
#                 [--username <user>] [--hostname <host>] [--url <url>]
#                 [--tag <tag>]... [--once] [--allow-duplicate] [--check] [--staged]
#
# --check validates the arguments and exits (0 or 2) without a terminal; the stager runs it
# in the session first; with --staged it also requires every metadata flag the type uses, so
# a staged run has no prompt that shows typing. --staged is the stager's last word: a value
# pasted before Enter usually joins it and is refused rather than stored. A paste before Enter
# is shell input all the same (see SKILL.md, Boundaries): it is on screen and in shell history,
# and shell syntax in it (; > | & $) acts before this script runs.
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

usage() { sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

VAULT="" TITLE="" TYPE="" NOTES="" USERNAME="" HOSTNAME_="" URL="" ONCE=0 DUP=0 CHECK=0 TAGS=()
GOT_NOTES=0 GOT_USERNAME=0 GOT_HOSTNAME=0 GOT_URL=0 ERR="" STAGED=0 JOINED=0
# Argument errors are collected, not printed at once: in the pane they wait for the terminal
# to be held (below), so a paste arriving after the error cannot reach the shell.
err() { [ -n "$ERR" ] || ERR="$1"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --vault|--title|--type|--notes|--username|--hostname|--url|--tag)
      if [ $# -lt 2 ]; then err "$1 needs a value"; shift; continue; fi
      case "$1" in
        --vault) VAULT="$2" ;; --title) TITLE="$2" ;; --type) TYPE="$2" ;;
        --notes) NOTES="$2"; GOT_NOTES=1 ;; --username) USERNAME="$2"; GOT_USERNAME=1 ;;
        --hostname) HOSTNAME_="$2"; GOT_HOSTNAME=1 ;; --url) URL="$2"; GOT_URL=1 ;;
        --tag) case "$2" in *,*) err "a tag cannot contain a comma" ;; '') ;; *) TAGS+=("$2") ;; esac ;;
      esac
      shift 2 ;;
    --once) ONCE=1; shift ;;
    --allow-duplicate) DUP=1; shift ;;
    --check) CHECK=1; shift ;;
    --staged) STAGED=1; shift ;;
    --staged?*) JOINED=1; err "a value was pasted before Enter and joined the command line"; shift ;;
    -h|--help) usage ;;
    *) err "unknown argument (not shown, in case it is a value pasted onto the command line)"; shift ;;
  esac
done
case "$TYPE" in password|api-credential|login|basic-auth) ;; *) err "--type must be password, api-credential, login, or basic-auth" ;; esac
[ -n "$VAULT" ] && [ -n "$TITLE" ] || err "--vault and --title are required"
# Refuse a flag the type does not store, rather than preview a field that is then dropped.
case "$TYPE" in
  password) [ "$GOT_USERNAME$GOT_HOSTNAME$GOT_URL" = 000 ] || err "a password item takes no --username, --hostname, or --url" ;;
  api-credential|basic-auth) [ "$GOT_URL" = 0 ] || err "a $TYPE item takes no --url" ;;
  login) [ "$GOT_HOSTNAME" = 0 ] || err "a login item takes no --hostname" ;;
esac
if [ "$TYPE" = basic-auth ] && [ "$GOT_USERNAME" = 1 ]; then case "$USERNAME" in *:*) err "a basic-auth username cannot contain ':' (RFC 7617)" ;; esac; fi
command -v op >/dev/null || err "1Password CLI (op) not installed"
command -v jq >/dev/null || err "jq not installed"

# A staged run passes every metadata flag its type uses, so no prompt shows typing.
if [ "$CHECK" = 1 ] && [ "$STAGED" = 1 ]; then
  [ "$GOT_NOTES" = 1 ] || err "a staged run needs --notes (it may be empty)"
  case "$TYPE" in
    api-credential) [ "$GOT_USERNAME$GOT_HOSTNAME" = 11 ] || err "a staged api-credential needs --username and --hostname (either may be empty)" ;;
    login) [ -n "$USERNAME" ] && [ "$GOT_URL" = 1 ] || err "a staged login needs a non-empty --username and --url (may be empty)" ;;
    basic-auth) [ -n "$USERNAME" ] && [ "$GOT_HOSTNAME" = 1 ] || err "a staged basic-auth needs a non-empty --username and --hostname (may be empty)" ;;
  esac
fi

if [ "$CHECK" = 1 ]; then
  [ -z "$ERR" ] || { echo "op-new-secret: $ERR" >&2; exit 2; }
  exit 0
fi

if ! { exec 3</dev/tty && [ -t 3 ]; } 2>/dev/null; then echo "op-new-secret: ${ERR:-no terminal; run this in a terminal pane, not through a Claude Code \`!\` command}" >&2; exit 3; fi
exec 3<&-
# bash 3.2 leaves echo off when Ctrl-C lands in a hidden read; put the terminal back on any exit.
STTY_SAVED="$(stty -g </dev/tty 2>/dev/null || true)"
# On exit, first discard anything still typed ahead: an early exit would otherwise hand a
# pasted value to the shell as its next command and history line.
trap '{ stty -echo -icanon min 0 time 0; cat >/dev/null; } </dev/tty 2>/dev/null; [ -z "$STTY_SAVED" ] || stty "$STTY_SAVED" </dev/tty 2>/dev/null' EXIT
trap 'exit 130' INT TERM
trap 'exit 131' QUIT
trap 'exit 129' HUP
# Ctrl-Z: after a suspend the shell turns echo back on and `fg` resumes a hidden read with echo
# on, showing the paste. The trap covers this script; the stty below (susp undef) stops the
# terminal sending it at all, which also covers op and other children. Ctrl-C still cancels.
trap '' TSTP TTIN TTOU
noinput() { echo "op-new-secret: no input from the terminal" >&2; exit 3; }

# Echo stays off from here to exit: read -s turns it back on as it returns, so per-read hiding
# left gaps where the rest of a paste, or text typed while 1Password authorizes, was shown.
stty -echo susp undef dsusp undef </dev/tty

# Every exit before the secret is stored ends here: say why, then hold the terminal until Enter,
# reading with echo off and discarding, so a value pasted late never reaches the shell.
hold_exit() {
  local __x
  echo "op-new-secret: $2" >&2
  echo "Nothing was written. Press Enter to close." >/dev/tty
  IFS= read -r -s __x </dev/tty || true
  exit "$1"
}
if [ "$JOINED" = 1 ]; then
  hold_exit 2 "$ERR. That value was shown on screen and is in your shell history: remove that history line and treat the value as exposed."
fi
[ -z "$ERR" ] || hold_exit 2 "$ERR (see --help)"

# Discard anything typed ahead, quietly, so it can never answer the next prompt.
flush_input() {
  local __x __t=0.2; [ "${BASH_VERSINFO[0]}" -ge 4 ] || __t=1
  while IFS= read -r -s -n 1 -t "$__t" __x </dev/tty; do :; done
}

# Yes/no prompt, read with echo off; only the interpreted answer is shown.
ask_yn() {
  local __v
  flush_input
  IFS= read -r -s -p "$1" __v </dev/tty || noinput
  case "$__v" in y|Y|yes|YES|Yes) echo "yes" >/dev/tty; return 0 ;; *) echo "no" >/dev/tty; return 1 ;; esac
}

# Visible prompt (metadata): echo on for its own line only.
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
    case "$a" in $'\xef\xbb\xbf'*) echo "  that entry starts with a byte-order mark; paste it again" >/dev/tty; continue ;; esac
    if ! printf '%s' "$a" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then echo "  not valid UTF-8; try again" >/dev/tty; continue; fi
    if [[ "$a" =~ ^[[:space:]] || "$a" =~ [[:space:]]$ ]]; then
      ask_yn '  value starts or ends with whitespace; keep it as entered? [y/N] ' || continue
    fi
    printf '%s' "$a"; return 0
  done
}

# No `timeout` around op: it moves op into a background process group, where op cannot
# read the terminal and Ctrl-C does not reach it. This call also authorizes and checks the vault.
# stdin from /dev/null: op must never prompt in this terminal, where the operator was told to paste.
op vault get "$VAULT" --format json </dev/null >/dev/null || hold_exit 4 "cannot open 1Password vault \"$VAULT\" (signed out, not authorized, or no such vault)"

if [ "$DUP" != 1 ]; then
  items="$(op item list --vault "$VAULT" --format json </dev/null)" || hold_exit 4 "cannot list items in \"$VAULT\""
  existing="$(printf '%s' "$items" | T="$TITLE" jq -r 'first(.[] | select(.title == env.T) | .id) // empty' 2>/dev/null)" || hold_exit 4 "could not read the item list for \"$VAULT\""
  [ -z "$existing" ] || hold_exit 5 "\"$TITLE\" already exists in $VAULT as $existing; pass --allow-duplicate to add another"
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
    while [ -z "$USERNAME" ] || [[ "$USERNAME" == *:* ]]; do
      [ -z "$USERNAME" ] || echo "  a basic-auth username cannot contain ':'; try again" >/dev/tty
      USERNAME="$(ask 'username (the client id): ')"
    done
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
ask_yn 'Create it? [y/N] ' || { echo "aborted; nothing written" >&2; exit 1; }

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
created="$(printf '%s' "$TEMPLATE" | op item create --vault "$VAULT" ${META_FLAGS[@]+"${META_FLAGS[@]}"} --format json -)" || { unset TEMPLATE; echo "op-new-secret: op item create failed. It may still have been created: check the vault before retrying (a rerun stops at the duplicate check)." >&2; exit 1; }
unset TEMPLATE
summary="$(printf '%s' "$created" | jq -r '"created \(.id) in \(.vault.name)", (.fields[] | select(.type == "CONCEALED") | "reference: \(.reference)")')" || { unset created; echo "op-new-secret: created, but could not summarise op's output; check the vault for \"$TITLE\"" >&2; exit 0; }
unset created
printf '%s\n' "$summary"
echo "If you pasted the value, clear it from your clipboard." >/dev/tty
