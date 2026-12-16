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
#   basic-auth      username, password (hidden, may be empty); also stores the
#                   base64 "username:password" Authorization header value -> API Credential item
#
# Metadata (vault, title, notes, username, hostname, url) may come as flags; secrets never do.
# A secret is read from /dev/tty only, so it needs a real terminal: a Claude Code `!` command
# or a Bash tool call has none, and the read returns empty. Values reach `op` on stdin as a JSON
# template, never on any command line; nothing prints a value, only its length.
#
# Exit: 0 created · 1 aborted or failed · 2 usage · 3 no terminal · 4 op missing or signed out ·
#       5 an item with this title already exists in the vault (use --allow-duplicate)
set -euo pipefail

usage() { sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

VAULT="" TITLE="" TYPE="" NOTES="" USERNAME="" HOSTNAME_="" URL="" ONCE=0 DUP=0 TAGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --vault) VAULT="${2:?}"; shift 2 ;;
    --title) TITLE="${2:?}"; shift 2 ;;
    --type) TYPE="${2:?}"; shift 2 ;;
    --notes) NOTES="${2:?}"; shift 2 ;;
    --username) USERNAME="${2:?}"; shift 2 ;;
    --hostname) HOSTNAME_="${2:?}"; shift 2 ;;
    --url) URL="${2:?}"; shift 2 ;;
    --tag) TAGS+=("${2:?}"); shift 2 ;;
    --once) ONCE=1; shift ;;
    --allow-duplicate) DUP=1; shift ;;
    -h|--help) usage ;;
    *) echo "op-new-secret: unknown argument: $1" >&2; usage ;;
  esac
done

case "$TYPE" in password|api-credential|login|basic-auth) ;; *) echo "op-new-secret: --type must be password, api-credential, login, or basic-auth" >&2; usage ;; esac
[ -n "$VAULT" ] && [ -n "$TITLE" ] || { echo "op-new-secret: --vault and --title are required" >&2; usage; }
command -v op >/dev/null || { echo "op-new-secret: 1Password CLI (op) not installed" >&2; exit 4; }
command -v jq >/dev/null || { echo "op-new-secret: jq not installed" >&2; exit 1; }
if ! { exec 3</dev/tty && [ -t 3 ]; } 2>/dev/null; then echo "op-new-secret: no terminal; run this in a terminal pane, not through a Claude Code \`!\` command" >&2; exit 3; fi
exec 3<&-
noinput() { echo "op-new-secret: no input from the terminal" >&2; exit 3; }

# Visible prompt for metadata the flags did not supply.
ask() { local __v; IFS= read -r -p "$1: " __v </dev/tty || noinput; printf '%s' "$__v"; }

# Hidden prompt, entered twice unless --once; warns on surrounding whitespace.
ask_secret() {
  local label="$1" allow_empty="${2:-0}" a b
  while :; do
    IFS= read -r -s -p "$label (hidden): " a </dev/tty || noinput; echo >/dev/tty
    if [ -z "$a" ] && [ "$allow_empty" != 1 ]; then echo "  empty; try again" >/dev/tty; continue; fi
    if [ "$ONCE" != 1 ]; then
      IFS= read -r -s -p "$label again: " b </dev/tty || noinput; echo >/dev/tty
      [ "$a" = "$b" ] || { echo "  the two entries differ; try again" >/dev/tty; continue; }
    fi
    if [[ "$a" =~ ^[[:space:]] || "$a" =~ [[:space:]]$ ]]; then
      IFS= read -r -p "  value starts or ends with whitespace; keep it as entered? [y/N] " k </dev/tty || noinput
      [ "$k" = y ] || continue
    fi
    printf '%s' "$a"; return 0
  done
}

# No `timeout` around op: it moves op into a background process group, where op cannot
# read the terminal and Ctrl-C does not reach it. This call also authorizes and checks the vault.
op vault get "$VAULT" --format json >/dev/null || { echo "op-new-secret: cannot open 1Password vault \"$VAULT\" (signed out, not authorized, or no such vault)" >&2; exit 4; }

if [ "$DUP" != 1 ]; then
  existing="$(op item list --vault "$VAULT" --format json | T="$TITLE" jq -r '.[] | select(.title == env.T) | .id' | head -1)"
  [ -z "$existing" ] || { echo "op-new-secret: \"$TITLE\" already exists in $VAULT as $existing; pass --allow-duplicate to add another" >&2; exit 5; }
fi

echo "New $TYPE item \"$TITLE\" in vault $VAULT" >/dev/tty
S1="" S2=""
case "$TYPE" in
  password)
    CATEGORY=PASSWORD
    S1="$(ask_secret password)" ;;
  api-credential)
    CATEGORY=API_CREDENTIAL
    [ -n "$USERNAME" ] || USERNAME="$(ask 'username (blank for none)')"
    [ -n "$HOSTNAME_" ] || HOSTNAME_="$(ask 'hostname (blank for none)')"
    S1="$(ask_secret credential)" ;;
  login)
    CATEGORY=LOGIN
    [ -n "$USERNAME" ] || USERNAME="$(ask username)"
    [ -n "$URL" ] || URL="$(ask 'url (blank for none)')"
    S1="$(ask_secret password)" ;;
  basic-auth)
    CATEGORY=API_CREDENTIAL
    [ -n "$USERNAME" ] || USERNAME="$(ask 'username (the client id)')"
    case "$USERNAME" in *:*) echo "op-new-secret: a basic-auth username cannot contain ':' (RFC 7617)" >&2; exit 1 ;; esac
    [ -n "$HOSTNAME_" ] || HOSTNAME_="$(ask 'hostname (blank for none)')"
    S1="$(ask_secret 'password (Enter for empty)' 1)"
    S2="$(printf '%s:%s' "$USERNAME" "$S1" | base64 | tr -d '\n')" ;;
esac
[ -n "$NOTES" ] || NOTES="$(ask 'notes (blank for none)')"

echo >/dev/tty
echo "About to create:" >/dev/tty
echo "  vault $VAULT · title \"$TITLE\" · category $CATEGORY" >/dev/tty
[ -z "$USERNAME" ] || echo "  username: $USERNAME" >/dev/tty
[ -z "$HOSTNAME_" ] || echo "  hostname: $HOSTNAME_" >/dev/tty
[ -z "$URL" ] || echo "  url: $URL" >/dev/tty
echo "  secret: ${#S1} characters" >/dev/tty
[ -z "$S2" ] || echo "  basic-auth token (base64 user:password, no 'Basic ' prefix): ${#S2} characters" >/dev/tty
IFS= read -r -p "Create it? [y/N] " ok </dev/tty || noinput
[ "$ok" = y ] || { echo "aborted; nothing written" >&2; exit 1; }

# Values travel by environment into jq and by stdin into op; never on a command line.
TAGS_JSON="$(printf '%s\n' "${TAGS[@]+"${TAGS[@]}"}" | jq -R . | jq -sc 'map(select(length > 0))')"
TEMPLATE="$(
  printf '%s\n%s\n' "$S1" "$S2" |
  T="$TITLE" C="$CATEGORY" TY="$TYPE" N="$NOTES" U="$USERNAME" H="$HOSTNAME_" L="$URL" TG="$TAGS_JSON" jq -Rn '
    def f($id; $type; $purpose; $lbl; $v): {id: $id, type: $type, label: $lbl, value: $v} + (if $purpose then {purpose: $purpose} else {} end);
    [inputs] as [$s1, $s2] |
    {title: env.T, category: env.C, tags: (env.TG | fromjson),
     fields: (
       [f("notesPlain"; "STRING"; "NOTES"; "notesPlain"; env.N)]
       + (if env.TY == "password" then [f("password"; "CONCEALED"; "PASSWORD"; "password"; $s1)]
          elif env.TY == "login" then [f("username"; "STRING"; "USERNAME"; "username"; env.U), f("password"; "CONCEALED"; "PASSWORD"; "password"; $s1)]
          else [f("username"; "STRING"; null; "username"; env.U), f("credential"; "CONCEALED"; null; "credential"; $s1), f("hostname"; "STRING"; null; "hostname"; env.H)]
               + (if env.TY == "basic-auth" then [f("basic_auth_token"; "CONCEALED"; null; "basic_auth_token"; $s2)] else [] end)
          end))}
    + (if env.L != "" then {urls: [{href: env.L, primary: true}]} else {} end)'
)"
unset S1 S2

# op's JSON output carries the concealed values; only its id and references are kept.
created="$(printf '%s' "$TEMPLATE" | op item create --vault "$VAULT" --format json -)" || { unset TEMPLATE; echo "op-new-secret: op item create failed; nothing written" >&2; exit 1; }
unset TEMPLATE
summary="$(printf '%s' "$created" | jq -r '"created \(.id) in \(.vault.name)", (.fields[] | select(.type == "CONCEALED") | "reference: \(.reference)")')"
unset created
printf '%s\n' "$summary"
