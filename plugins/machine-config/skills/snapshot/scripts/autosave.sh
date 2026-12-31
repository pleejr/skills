#!/usr/bin/env bash
# autosave.sh — snapshot, commit and push this machine's Claude config, unattended.
# Deterministic; git only; NEVER spawns `claude`. Always exits 0 so it cannot block a hook.
#
# WHY THIS WRITES WHERE session-check.sh ONLY WARNED. The original stance was that a human
# should be present to see the secret scan fail. That was weak: the owner of this setup does
# not read diffs and does not want to run commands, so the "present human" was not adding
# safety — the real choice is between a deterministic fail-closed scan and *no backup at all*.
# A snapshot nobody takes protects nothing.
#
# RESIDUAL RISK, STATED PLAINLY: if the secret pattern in lib.sh has a gap, a credential can
# now be committed AND pushed with nobody watching. Mitigations: the scan runs on the source
# files before anything is copied, so a refusal blocks the whole run; and a refusal is not
# silent — it is surfaced at the next session start by session-check.sh, which reports that
# nothing is being recorded. Widen MC_SECRET_RE rather than working around a refusal.
#
# Bounded and locked because it runs unattended: the watchdog stops a hung push from leaving
# the detached run alive, and two sessions ending together must not race the git index.
#
# The whole run is detached from the hook. Claude Code cancels a SessionEnd hook when the session
# is torn down (window or pane closed, a second Ctrl-C) or its budget runs out ("Hook cancelled").
# Detaching only the push was not enough: the drift check alone takes ~0.8s and a run with a
# change to commit ~2s, so the hook was cancelled before it committed. The hook now hands the run
# to a child in its own session, with all three standard streams sent to /dev/null so no pipe
# holds the hook open, and returns at once; the child outlives the cancellation.
#
# Usage: autosave.sh [--run | --no-push | --push-now]
#   (none)      hook mode: detach `--run` and return immediately
#   --run       snapshot, commit, and bounded push, in the foreground (what the detached child runs)
#   --no-push   snapshot and commit in the foreground, no push
#   --push-now  bounded push of any unpushed commits, in the foreground (manual catch-up)
set -uo pipefail
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$here/lib.sh"

mode="${1:-hook}"
push=1
[ "$mode" = "--no-push" ] && push=0

repo="$(mc_repo 2>/dev/null)" || exit 0     # not configured on this machine: nothing to do
[ -d "$repo/.git" ] || exit 0
host="$(mc_host)"

log() { [ -n "${MACHINE_CONFIG_VERBOSE:-}" ] && printf 'autosave: %s\n' "$*"; return 0; }

# Commits not yet on the upstream. No upstream counts as unpushed, so the push sets nothing
# up but still gets tried.
unpushed() {
  local n
  n="$(git -C "$repo" rev-list --count '@{u}..HEAD' 2>/dev/null)" || n=1
  [ "${n:-0}" -gt 0 ]
}

# Bounded push: no credential prompt can hang it, and a watchdog kills a stalled network call.
# Failure is fine — the commits are local, and the next run pushes them. mc_publish falls back
# to a pull request when the branch refuses direct pushes, hence the wider default timeout.
push_now() {
  git -C "$repo" remote get-url origin >/dev/null 2>&1 || return 0
  unpushed || return 0
  (
    mc_publish "$repo" "$host" &
    p=$!
    ( sleep "${MACHINE_CONFIG_PUSH_TIMEOUT:-60}"; kill -TERM "$p" 2>/dev/null; sleep 1; kill -KILL "$p" 2>/dev/null ) &
    w=$!
    wait "$p"; kill -TERM "$w" 2>/dev/null; wait "$w"
  ) >/dev/null 2>&1
  log "pushed"
}

# Push at the end of a run, unless --no-push.
push_maybe() {
  [ "$push" -eq 1 ] || return 0
  push_now
}

# Run this script with ARGS in a child in its own session (setsid via perl, present on macOS
# and Linux), so cancelling the hook's process or group does not take the child with it.
detach() {
  if command -v perl >/dev/null 2>&1; then
    nohup perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' bash "$here/autosave.sh" "$@" \
      </dev/null >/dev/null 2>&1 &
  else
    nohup bash "$here/autosave.sh" "$@" </dev/null >/dev/null 2>&1 &
  fi
}

case "$mode" in
  hook)       detach --run; log "run detached"; exit 0 ;;
  --push-now) push_now; exit 0 ;;
esac

# One writer at a time; break a lock left by a killed session.
lock="$repo/.git/machine-config-autosave.lock"
if ! mkdir "$lock" 2>/dev/null; then
  [ -n "$(find "$lock" -maxdepth 0 -mmin +5 2>/dev/null)" ] || exit 0
  rmdir "$lock" 2>/dev/null; mkdir "$lock" 2>/dev/null || exit 0
fi
trap 'rmdir "$lock" 2>/dev/null || true' EXIT
# Every path releases the lock before pushing, so a slow push never blocks the next session's
# commit. The push's pull-request fallback does merge into the working tree (lib.sh mc_publish),
# so a commit racing it can fail; that run exits 0 and the next SessionEnd picks the change up.
release_lock() { rmdir "$lock" 2>/dev/null; trap - EXIT; }

# Nothing changed? Do nothing — no empty commits, no pointless pushes.
#
# "Nothing changed" has to mean BOTH that the snapshot matches ~/.claude AND that it is in
# git. Testing only the first is how this reports success while backing up nothing: any run
# that writes the snapshot without committing it — a manual backup.sh, a commit that errored,
# a push that never landed — leaves the files matching ~/.claude forever, so every later run
# early-exits "current" and the snapshot never reaches the remote. That is the mirror of the
# secret-scan failure this header warns about: no backup, wearing a green checkmark.
snapshot_committed() {
  git -C "$repo" diff --quiet HEAD -- "machines/$host" 2>/dev/null &&
    [ -z "$(git -C "$repo" ls-files -o --exclude-standard -- "machines/$host" 2>/dev/null)" ]
}
if "$here/backup.sh" --check >/dev/null 2>&1 && snapshot_committed; then
  log "current"
  release_lock
  push_maybe           # an earlier run may have committed and lost its push
  exit 0
fi

# backup.sh exits 2 when it REFUSES (credential-shaped content, missing jq). Leave the repo
# untouched and let session-check.sh be the loud channel — a hook has no reader.
out="$("$here/backup.sh" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  log "refused: $out"
  exit 0
fi

# Only ever stage this machine's own snapshot. Someone else's half-edited shared/ change in
# the same working tree is not ours to commit — `git add -A` here would sweep it up, and so
# would a commit without the path, which takes everything already staged. With the path, git
# commits that folder alone and leaves the rest staged. During an unfinished merge git refuses
# such a commit, and the snapshot waits for the next run.
git -C "$repo" add "machines/$host" >/dev/null 2>&1
git -C "$repo" diff --cached --quiet -- "machines/$host" 2>/dev/null && { log "nothing staged"; release_lock; push_maybe; exit 0; }

files="$(git -C "$repo" diff --cached --name-only -- "machines/$host" | sed "s|^machines/$host/||" | tr '\n' ' ')"
git -C "$repo" -c user.useConfigOnly=false commit -q \
  -m "chore($host): autosave Claude config — ${files:-snapshot}" \
  -m "Unattended snapshot by the machine-config skill. Secret-scanned before capture." \
  -- "machines/$host" \
  >/dev/null 2>&1 || { log "commit failed"; exit 0; }
log "committed: $files"

release_lock
push_maybe
exit 0
