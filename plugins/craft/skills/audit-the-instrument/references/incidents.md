# The incidents behind the rules

Section numbers match `SKILL.md`. Every entry is a wrong answer that someone held with confidence, and several were acted on.

## 1. Did it run at all?

- **Missing tools.** A job reported all six tests as `*** HUNG *** exit=137`, each at about 20 seconds. Exit 137 means SIGKILL. Neither `timeout` nor `gtimeout` was installed, so the harness killed everything.
- **Hand-run is not wired.** A session-capture hook was recorded as verified because its command, run by hand with a hook-shaped payload, exited 0. The real hook had never succeeded from the usual directory. With no explicit `timeout`, the host stopped that hook type after about a second, and the script needed 3.14.
- **Wrong identity.** Two "successful" runs of an SSH diagnostic used a throwaway test credential. The production credential was never tried.

## 2. Was the input read as intended?

- **Hashed entries.** A grep for a hostname in a hashed `known_hosts` file produced a "missing entry" root cause. The same job's `ssh -v` log said the host key was known.
- **One term instead of five.** A quoted phrase passed to a comma-separated flag matched nothing and returned `FRESH — no prior work matched`, while an open ticket sat in the active sprint. An empty list would have raised a question; the verdict did not.

## 3. What population did it cover?

- **Refs.** An audit read `origin/main` in every repository that used a changed module and concluded "zero exposure". An open pull request, cut before the fix, still carried the old constraint and failed hours later.
- **Copies.** The first pass of that audit read local checkouts up to four commits behind and reported three callers as about to fail. None were. It was caught only because it contradicted merges verified minutes earlier.
- **Denominator.** A sweep of 13 workspaces found no errored runs, but only 5 had run since the change.
- **Index.** A listing of 113 channels did not contain the target, and was reported as "the bot cannot see the channel". The channel was private and the bot was a member. Asking for the bot's own memberships returned it at once, in a list of 11.
- **API traps.** A metric queried on one dimension returned `0 datapoints` because it is published under two. A call capped at 1,440 datapoints returned nothing when the period was too small for the window.

## 4. When did it run, and against which tree?

- **Too early.** A session-start check ran before the step that syncs the store it watches. It reported clean while an update sat unread for the whole session. The check worked for every change made before the sync, so its history looked good. Name order was the only thing deciding which ran first.
- **Impossible place.** A maintenance step pointed at a worktree looked for a deliberately untracked file. Such a file cannot exist there, so the step found nothing and reported success for nine releases in a row.

## 5. Could it tell the difference?

- **Same answer for everything.** Two known abilities on a vendor endpoint returned `204`. The one in question returned `404` under four spellings, read as "not licensed". An invented name also returned `404`. The endpoint does not model that feature at all.
- **Fallback.** Ten end-to-end database checks passed while two resolvers disagreed about the address. Removing the redundant path caused production failures within seconds. Resolving the name many times and counting the answers would have shown it.
- **Own fixture.** Ten tests that issued their own tokens proved the comparison worked. None checked the expected value against what the real producer sends. It was different, and every valid login was refused.

## 6. Did the number really move?

- **Fewer findings, worse image.** A rebuilt image scanned at 195 findings against 5,499. It was missing `build-essential`, `libssl-dev`, and the browser's runtime libraries, and their vulnerabilities had gone with them.
- **Lagging index.** A maintenance-window target came back empty on 20 polls over ten minutes, while the tag and the registration both read correctly. It appeared at about thirty minutes with nothing changed.

## 7. Is it a false green?

- **The reboot that had not happened.** A watcher compared boot time with a baseline, using `sed -n 's/.*sec = \([0-9]*\).*/\1/p'` on `{ sec = …, usec = 361877 }`. It matched `usec`, saw a different value, and declared the reboot on its first poll. Forty-five seconds later it ran every check against a host still shutting down: six passes, exit 0.
  - The output refuted itself. The host was never seen unreachable, uptime was hours, and the login sessions predated the "reboot".
  - The real run showed the service failing twice before it started. The false pass reported one clean start, which would have made a necessary restart setting look removable.
- **One step short.** An unattended backup logged `current` on every run while its snapshot was never committed. It compared the snapshot with the source and never looked at the destination. Writing the snapshot made the check pass, so it could warn only once.

## 8. Did a guard stop a script by mistake?

```sh
i=0
while [ ! -S /var/run/daemon.socket ] && [ $i -lt 30 ]; do i=$((i+1)); done
[ -S /var/run/daemon.socket ] || { echo "FAIL: socket never appeared"; exit 1; }
```

Nothing in the loop waits, so 30 rounds take under a millisecond. Two hosts reported `FAIL` and stopped before the join step, with the old package already removed and the new one installed. The daemon was healthy on both a few hundred milliseconds later.

In the same session, `cmd | grep -v 'noise'; echo rc=$?` reported `rc=1` for a successful command, because `grep -v` exits 1 when it filters out every line.

## 10. When you wrote the check

- **Empty input.** A file searched for four values reported all four `ABSENT`. The file was empty, and only the blank `live set entries:` count showed it.
