#!/usr/bin/env bash
# test-check.sh — fixture suite for check.py. Every marketplace is a local git repo; GitHub
# sources are mapped onto them with PLUGIN_UPDATES_GITHUB_BASE, so nothing touches the network.
# Each case asserts the red (an outdated plugin is named) and the control (a current one is not).
# No pipefail: grep -q leaves at the first match, and the printf it cuts off would then fail the
# check, about once in a thousand under load.
set -u
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$here/check.py"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0; ck() { if [ "$1" -eq 0 ]; then echo "  ok   $2"; else echo "  FAIL $2"; fail=1; fi; }

G="$T/cfg"; GH="$T/gh"; DATA="$T/data"; mkdir -p "$G/plugins" "$GH" "$DATA"
# A fake `claude` on PATH: the check must never run it.
mkdir -p "$T/fakebin"; printf '#!/bin/sh\ntouch "%s/CLAUDE-RAN"\n' "$T" > "$T/fakebin/claude"; chmod +x "$T/fakebin/claude"
export PATH="$T/fakebin:$PATH" CLAUDE_CONFIG_DIR="$G" CLAUDE_PLUGIN_DATA="$DATA" PLUGIN_UPDATES_GITHUB_BASE="$GH"
unset PLUGIN_UPDATES_CHECK PLUGIN_UPDATES_INTERVAL

gitq() { git -c user.email=t@example.invalid -c user.name=t "$@"; }
# repo <dir>: a work tree with a remote bare repo at <dir>.git beside it (the "GitHub" copy).
newrepo() { mkdir -p "$1"; gitq -C "$1" init -q -b main; }
commit() { gitq -C "$1" add -A; gitq -C "$1" commit -qm "$2"; git -C "$1" rev-parse HEAD; }
catalog() { # <dir> <json plugins array>
  mkdir -p "$1/.claude-plugin"
  printf '{"name":"%s","owner":{"name":"t"},"plugins":%s}\n' "$(basename "$1")" "$2" > "$1/.claude-plugin/marketplace.json"; }
manifest() { mkdir -p "$1/.claude-plugin"; if [ -n "${3:-}" ]; then printf '{"name":"%s","version":"%s"}\n' "$2" "$3"; else printf '{"name":"%s"}\n' "$2"; fi > "$1/.claude-plugin/plugin.json"; }
publish() { git -C "$1" push -q "$GH/$(basename "$1").git" HEAD:main --tags 2>/dev/null || { git init -q --bare -b main "$GH/$(basename "$1").git"; git -C "$1" push -q "$GH/$(basename "$1").git" HEAD:main --tags; }; }

# Marketplace "mk" (GitHub source): versioned plugin "ver", unversioned plugins "unv" and "other".
M="$T/src/mk"; newrepo "$M"
manifest "$M/plugins/ver" ver 1.0.0; manifest "$M/plugins/unv" unv; manifest "$M/plugins/other" other
catalog "$M" '[{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":"./plugins/unv"},{"name":"other","source":"./plugins/other"},{"name":"gone","source":"./plugins/other"}]'
S0="$(commit "$M" seed)"; publish "$M"
# Marketplace "eng" (GitHub source) pinning an external repo by tag, like wiki-engine.
catalog "$T/src/eng" '[{"name":"eng","version":"2.0.0","source":{"source":"github","repo":"x/eng","ref":"v2.0.0"}}]'
gitq -C "$T/src/eng" init -q -b main; commit "$T/src/eng" seed >/dev/null; publish "$T/src/eng"
# Marketplace "ext" (GitHub source) whose entry points at ANOTHER repo with no ref and no
# version in the catalog — credential-guard's shape. The version lives in that repo's plugin.json.
X="$T/src/cg"; newrepo "$X"; manifest "$X" cg 0.4.0; CG0="$(commit "$X" seed)"; publish "$X"
XU="$T/src/unv-ext"; newrepo "$XU"; manifest "$XU" uext; UX0="$(commit "$XU" seed)"; publish "$XU"
catalog "$T/src/ext" '[{"name":"cg","source":{"source":"github","repo":"x/cg"}},{"name":"uext","source":{"source":"github","repo":"x/unv-ext"}}]'
gitq -C "$T/src/ext" init -q -b main; commit "$T/src/ext" seed >/dev/null; publish "$T/src/ext"

# Marketplace "dir" (directory source): a local clone with its own upstream.
D="$T/src/dir"; newrepo "$D"; manifest "$D/plugins/dp" dp
catalog "$D" '[{"name":"dp","source":"./plugins/dp"}]'
D0="$(commit "$D" seed)"; git init -q --bare -b main "$T/dir-up.git"; git -C "$D" remote add origin "$T/dir-up.git"; git -C "$D" push -q -u origin main

now_iso() { python3 -c 'import datetime;print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"))'; }
known() { cat > "$G/plugins/known_marketplaces.json" <<J
{"mk":{"source":{"source":"github","repo":"t/mk"},"installLocation":"$T/inst/mk"},
 "eng":{"source":{"source":"github","repo":"t/eng"},"installLocation":"$T/inst/eng"},
 "ext":{"source":{"source":"github","repo":"t/ext"},"installLocation":"$T/inst/ext"},
 "dir":{"source":{"source":"directory","path":"$D"},"installLocation":"$D"}}
J
}
# installed <ver-version> <unv-sha> <eng-version> <dp-sha> [lastUpdated]
installed() { local lu="${5:-2020-01-01T00:00:00.000Z}"; cat > "$G/plugins/installed_plugins.json" <<J
{"version":2,"plugins":{
 "ver@mk":[{"scope":"user","version":"$1","gitCommitSha":"$S0","lastUpdated":"$lu"}],
 "unv@mk":[{"scope":"user","version":"${2:0:12}","gitCommitSha":"$2","lastUpdated":"$lu"}],
$( [ "${GONE:-1}" = 1 ] && printf ' "gone@mk":[{"scope":"user","version":"%s","gitCommitSha":"%s","lastUpdated":"%s"}],' "${S0:0:12}" "$S0" "$lu" )
 "eng@eng":[{"scope":"user","version":"$3","lastUpdated":"$lu"}],
 "cg@ext":[{"scope":"user","version":"${CG:-0.4.0}","lastUpdated":"$lu"}],
 "uext@ext":[{"scope":"user","version":"${UX:-${UX0:0:12}}","gitCommitSha":"${UXS:-$UX0}","lastUpdated":"$lu"}],
 "dp@dir":[{"scope":"user","version":"${4:0:12}","gitCommitSha":"$4","lastUpdated":"$lu"}]}}
J
}
run() { python3 "$CHECK" --hook "$@" < /dev/null 2>"$T/err"; }
msg() { python3 -c 'import json,sys; t=sys.stdin.read(); d=json.loads(t) if t.strip() else {}; print(d.get("systemMessage","")); print("---"); print(d.get("hookSpecificOutput",{}).get("additionalContext",""))'; }
known

# 1 — CONTROL. Everything at the latest release: one line says so, nothing is offered.
installed 1.0.0 "$S0" 2.0.0 "$D0"
# "gone" is in the catalog at seed; drop it later.
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'plugins: 7 current'; then ck 0 "all current: one line says how many were checked"; else ck 1 "all current: $out"; fi
if ! printf '%s' "$out" | grep -q 'claude plugin update'; then ck 0 "all current: nothing offered"; else ck 1 "offered an update with nothing to update: $out"; fi
[ ! -e "$T/CLAUDE-RAN" ]; ck $? "the check never runs claude"

# 2 — upstream moves: ver bumps its version, unv changes, other changes, gone is dropped, eng tags 2.1.0.
manifest "$M/plugins/ver" ver 1.1.0; echo x > "$M/plugins/unv/f"
catalog "$M" '[{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":"./plugins/unv"},{"name":"other","source":"./plugins/other"}]'
S1="$(commit "$M" bump)"; publish "$M"
catalog "$T/src/eng" '[{"name":"eng","version":"2.1.0","source":{"source":"github","repo":"x/eng","ref":"v2.1.0"}}]'
commit "$T/src/eng" bump >/dev/null; publish "$T/src/eng"
# Fresh cache from case 1: the interval has not passed, so nothing new is seen yet (rate limit).
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'plugins: 7 current'; then ck 0 "inside the interval the cached lookup answers"; else ck 1 "re-fetched inside the interval: $out"; fi
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'ver@mk 1.0.0 → 1.1.0'; then ck 0 "a versioned plugin names old → new"; else ck 1 "versioned bump missed: $out"; fi
if printf '%s' "$out" | grep -q "unv@mk ${S0:0:12} → ${S1:0:12}"; then ck 0 "an unversioned plugin whose files changed is named"; else ck 1 "unversioned change missed: $out"; fi
if printf '%s' "$out" | grep -q 'eng@eng 2.0.0 → 2.1.0'; then ck 0 "a tag-pinned external plugin is named"; else ck 1 "tag bump missed: $out"; fi
if printf '%s' "$out" | grep -q 'gone@mk.*no longer in'; then ck 0 "a plugin dropped from its marketplace is reported"; else ck 1 "dropped plugin missed: $out"; fi
if ! printf '%s' "$out" | grep -q 'dp@dir'; then ck 0 "CONTROL: an unchanged directory plugin is not named"; else ck 1 "dp named while current: $out"; fi
if printf '%s' "$out" | grep -q 'claude plugin update ver@mk' && printf '%s' "$out" | grep -q 'claude plugin update eng@eng'; then ck 0 "each outdated plugin carries its update command"; else ck 1 "commands missing: $out"; fi
if printf '%s' "$out" | grep -qi 'reload-plugins'; then ck 0 "the offer says how to load the update"; else ck 1 "no reload instruction: $out"; fi
if ! printf '%s' "$out" | grep -q 'claude plugin update other@mk'; then ck 0 "CONTROL: a plugin not installed is not offered"; else ck 1 "offered an uninstalled plugin"; fi

# 2b — an EXTERNAL plugin repo named with no ref and no catalog version: its own plugin.json
# carries the version, so the check reads it there rather than reporting "not checked".
# Found live on the work machine: credential-guard@pleejr, whose catalog entry is repo-only.
manifest "$X" cg 0.5.0; commit "$X" bump >/dev/null; publish "$X"
echo e > "$XU/f"; UX1="$(commit "$XU" bump)"; publish "$XU"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'cg@ext 0.4.0 → 0.5.0'; then ck 0 "an external plugin repo is compared by its own plugin.json version"; else ck 1 "external version missed: $out"; fi
if printf '%s' "$out" | grep -q "uext@ext ${UX0:0:12} → ${UX1:0:12}"; then ck 0 "an unversioned external plugin repo is compared by its commit"; else ck 1 "external commit missed: $out"; fi
if ! printf '%s' "$out" | grep -q 'not checked'; then ck 0 "no plugin is left unchecked for want of a catalog version"; else ck 1 "still unchecked: $out"; fi
# CONTROL: the external lookup obeys the interval like every other one.
manifest "$X" cg 0.6.0; commit "$X" bump2 >/dev/null; publish "$X"
out="$(run | msg)"
if ! printf '%s' "$out" | grep -qF '→ 0.6.0'; then ck 0 "an external lookup is rate-limited too"; else ck 1 "external repo re-fetched inside the interval: $out"; fi
CG=0.6.0; UX="${UX1:0:12}"; UXS="$UX1"

# 3 — an unversioned plugin is NOT outdated by a commit that only touches another plugin.
GONE=0; installed 1.1.0 "$S1" 2.1.0 "$D0"
echo y > "$M/plugins/other/g"; S2="$(commit "$M" other-only)"; publish "$M"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if ! printf '%s' "$out" | grep -q 'unv@mk'; then ck 0 "a commit elsewhere in the marketplace does not flag an unversioned plugin"; else ck 1 "flagged on an unrelated commit: $out"; fi

# 3b — a recorded gitCommitSha that names no commit: right first 12 digits, padded tail. The
# short commit in `version` still answers. Found live: github@claude-plugins-official read
# "outdated" from a commit to the same commit, and its update command changed nothing.
PAD() { printf '%s00000000%s' "${1:0:12}" "${1:20}"; }
unv_rec() { python3 - "$G/plugins/installed_plugins.json" "$1" "$2" <<'PY'
import json, sys
p, ver, sha = sys.argv[1:]
d = json.load(open(p)); d["plugins"]["unv@mk"][0].update(version=ver, gitCommitSha=sha)
json.dump(d, open(p, "w"))
PY
}
unv_rec "${S2:0:12}" "$(PAD "$S2")"
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'plugins: [0-9]* ' && ! printf '%s' "$out" | grep -q 'unv@mk'; then ck 0 "an unknown recorded commit falls back to the installed short commit"; else ck 1 "flagged against itself: $out"; fi
unv_rec "${S1:0:12}" "$(PAD "$S1")"
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'plugins: [0-9]* ' && ! printf '%s' "$out" | grep -q 'unv@mk'; then ck 0 "the fallback still ignores a commit elsewhere in the marketplace"; else ck 1 "fallback flagged an unrelated commit: $out"; fi
# CONTROL: the fallback must not hide a real change to the plugin's own files.
unv_rec "${S0:0:12}" "$(PAD "$S0")"
out="$(run | msg)"
if printf '%s' "$out" | grep -q "unv@mk ${S0:0:12} → ${S2:0:12}"; then ck 0 "CONTROL: an older plugin with an unknown recorded commit is still named"; else ck 1 "fallback hid a change: $out"; fi
installed 1.1.0 "$S1" 2.1.0 "$D0"

# 4 — SELF-CLEARING and OFFLINE. Remotes gone; installed moves to latest; answered from the cache.
mv "$GH" "$GH.off"
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'plugins: 6 current'; then ck 0 "updating clears the report with no network"; else ck 1 "stale after update: $out"; fi
mv "$GH.off" "$GH"

# 5 — REFETCH ON MOVE. A plugin updated after the lookup means the cache predates a release;
# look again inside the interval.
catalog "$T/src/eng" '[{"name":"eng","version":"2.2.0","source":{"source":"github","repo":"x/eng","ref":"v2.2.0"}}]'
commit "$T/src/eng" bump2 >/dev/null; publish "$T/src/eng"
sleep 1; installed 1.1.0 "$S1" 2.1.0 "$D0" "$(now_iso)"
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'eng@eng 2.1.0 → 2.2.0'; then ck 0 "a plugin updated since the lookup triggers a new lookup"; else ck 1 "stale cache hid a release: $out"; fi

# 6 — DIRECTORY marketplace: a commit in the clone flags its plugin; an upstream ahead of the
# clone is reported with the pull it needs.
installed 1.1.0 "$S1" 2.2.0 "$D0"
echo z > "$D/plugins/dp/h"; commit "$D" local >/dev/null
out="$(run | msg)"
if printf '%s' "$out" | grep -q "dp@dir ${D0:0:12} →"; then ck 0 "a directory plugin behind its clone is named"; else ck 1 "directory change missed: $out"; fi
W="$T/other-clone"; git clone -q "$T/dir-up.git" "$W"; echo w > "$W/w"; commit "$W" upstream >/dev/null; git -C "$W" push -q origin main
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q "git -C $D pull --ff-only"; then ck 0 "a clone behind its upstream is reported with the pull"; else ck 1 "upstream lag missed: $out"; fi

# 7 — a marketplace that cannot be reached on first lookup is "not checked", never "current".
rm -rf "$DATA"; mkdir -p "$DATA"; mv "$GH" "$GH.off"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'not checked.*mk' && ! printf '%s' "$out" | grep -q 'plugins: [0-9]* current$'; then ck 0 "an unreachable marketplace is reported as not checked"; else ck 1 "unreachable read as current: $out"; fi
mv "$GH.off" "$GH"

# 7b — the reason survives the interval: the next session, still unreachable and inside the
# interval, repeats why rather than claiming no lookup ever ran. Found live: pleejr-ww
# read "never looked up" three hours after a lookup that failed.
mv "$GH" "$GH.off"
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'mk (lookup failed)'; then ck 0 "a failed lookup's reason is kept inside the interval"; else ck 1 "reason lost inside the interval: $out"; fi
mv "$GH.off" "$GH"

# 7e — a lookup that fails while an EARLIER copy is on disk is "not checked" too, both in that
# run and inside the interval. It used to read "current (looked up just now)".
rm -rf "$DATA"; mkdir -p "$DATA"; installed 1.1.0 "$S1" 2.2.0 "$D0"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if ! printf '%s' "$out" | grep -q 'not checked'; then ck 0 "CONTROL: with every marketplace reachable, nothing is unchecked"; else ck 1 "fixture unreachable: $out"; fi
mv "$GH" "$GH.off"
for when in "in the run that failed" "inside the interval"; do
  if [ "$when" = "inside the interval" ]; then out="$(run | msg)"; else out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"; fi
  if printf '%s' "$out" | grep -q 'not checked:.*mk (lookup failed'; then ck 0 "a failed lookup over an earlier copy is not checked, $when"; else ck 1 "failure hidden $when: $out"; fi
  if printf '%s' "$out" | grep -q 'not checked:.*cg@ext (lookup failed'; then ck 0 "so is an external plugin's, $when"; else ck 1 "external failure hidden $when: $out"; fi
  # dp@dir, the one plugin that was really looked up, is outdated.
  if printf '%s' "$out" | grep -q '1 outdated, 0 current'; then ck 0 "none of them counts as current, $when"; else ck 1 "counted as current $when: $out"; fi
done
# A plugin that the earlier copy does not know may be newer than it: never offer to uninstall it.
python3 - "$G/plugins/installed_plugins.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["plugins"]["late@mk"] = [dict(d["plugins"]["ver@mk"][0])]; json.dump(d, open(p, "w"))
PY
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'late@mk (not in the earlier copy)' && ! printf '%s' "$out" | grep -q 'uninstall'; then ck 0 "a plugin missing from an earlier copy is not called dropped"; else ck 1 "offered to uninstall a newer plugin: $out"; fi
# With no marketplace looked up, the report claims no lookup time.
keep="$(cat "$G/plugins/installed_plugins.json")"
python3 - "$G/plugins/installed_plugins.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["plugins"] = {"ver@mk": d["plugins"]["ver@mk"]}; json.dump(d, open(p, "w"))
PY
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'plugins: 0 current · not checked: mk'; then ck 0 "a failed lookup claims no lookup time"; else ck 1 "claimed a lookup: $out"; fi
printf '%s' "$keep" > "$G/plugins/installed_plugins.json"
# A failure stamped by the old version, which kept no reason, is looked up again at once.
python3 - "$DATA/state.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["ext:cg@ext"].pop("error"); json.dump(d, open(p, "w"))
PY
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'cg@ext (lookup failed'; then ck 0 "an entry of the old version is looked up again"; else ck 1 "old failure read as current: $out"; fi
# CONTROL: what the earlier copy already proves outdated is still named.
installed 1.0.0 "$S0" 2.1.0 "$D0"
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'ver@mk 1.0.0 → 1.1.0'; then ck 0 "CONTROL: an update known from the earlier copy is still named"; else ck 1 "known update dropped: $out"; fi
for when in "inside the interval" "in the run that failed"; do
  if [ "$when" = "inside the interval" ]; then out="$(CG=0.4.0; installed 1.0.0 "$S0" 2.1.0 "$D0"; run | msg)"; else out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"; fi
  if printf '%s' "$out" | grep -q 'cg@ext 0.4.0 → 0.6.0' && printf '%s' "$out" | grep -q 'not checked:.*cg@ext (lookup failed'; then ck 0 "CONTROL: so is an external plugin's, $when"; else ck 1 "known external update dropped $when: $out"; fi
done
mv "$GH.off" "$GH"; installed 1.0.0 "$S0" 2.1.0 "$D0"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if ! printf '%s' "$out" | grep -q 'not checked'; then ck 0 "the next good lookup clears it"; else ck 1 "failure stuck: $out"; fi
installed 1.1.0 "$S1" 2.2.0 "$D0"

# The marketplace answers and only the plugin's own repo does not: one fewer is current.
n="$(PLUGIN_UPDATES_INTERVAL=0 run | msg | sed -n 's/.* \([0-9][0-9]*\) current.*/\1/p' | head -1)"
mv "$GH/cg.git" "$GH/cg.off"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q " $((n - 1)) current · not checked: cg@ext (lookup failed"; then ck 0 "an external plugin whose own repo fails is not current"; else ck 1 "counted as current (was $n): $out"; fi
mv "$GH/cg.off" "$GH/cg.git"

# 7f — one plugin with a source this check cannot read must not silence the rest.
cp "$G/plugins/installed_plugins.json" "$T/inst.keep"
catalog "$M" '[{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":{"source":"url","url":"https://example.invalid/x.git"}}]'
commit "$M" url-source >/dev/null; publish "$M"; installed 1.0.0 "$S0" 2.2.0 "$D0"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'ver@mk 1.0.0 → 1.1.0' && printf '%s' "$out" | grep -q "unv@mk (source type 'url' is not checked"; then ck 0 "an unsupported source is not checked, and the others still are"; else ck 1 "unsupported source broke the check: $out"; fi
catalog "$M" '[{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":"./plugins/unv"},{"name":"other","source":"./plugins/other"}]'
commit "$M" back >/dev/null; publish "$M"; cp "$T/inst.keep" "$G/plugins/installed_plugins.json"

# 7g — a file that is JSON but not the expected shape affects only what it describes.
GONE=0 installed 1.0.0 "$S0" 2.2.0 "$D0"
bad() { # <label> <catalog json> <pattern that must appear>
  printf '%s\n' "$2" > "$M/.claude-plugin/marketplace.json"; commit "$M" bad >/dev/null; publish "$M"
  out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
  if printf '%s' "$out" | grep -q "$3" && printf '%s' "$out" | grep -q '[1-9][0-9]* current' && ! printf '%s' "$out" | grep -q '@mk.*uninstall'; then ck 0 "$1"; else ck 1 "$1: $out $(tail -1 "$T/err")"; fi; }
bad "a catalog that is not JSON is not checked, and drops nothing" '{nope' 'mk (no readable catalog)'
bad "a catalog that is a list is not checked, and drops nothing" '[]' 'mk (no readable catalog)'
bad "a catalog without a plugin list is not checked, and drops nothing" '{"name":"mk","plugins":{}}' 'mk (no readable catalog)'
bad "one malformed entry is not checked, and the others still are" \
  '{"name":"mk","plugins":[{"name":["x"]},{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":{"source":"github","repo":7}},{"name":"gone","source":"./plugins/other"}]}' 'unv@mk (could not be read'
if printf '%s' "$out" | grep -q 'ver@mk 1.0.0 → 1.1.0'; then ck 0 "and the outdated plugin beside it is still named"; else ck 1 "lost ver@mk: $out"; fi
for mf in '[1]' '{nope' '{"version":{}}' '' $'\xff'; do
printf '%s\n' "$mf" > "$M/plugins/ver/.claude-plugin/plugin.json"
bad "a damaged plugin.json is not checked, never outdated: '$mf'" '{"name":"mk","plugins":[{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":"./plugins/unv"},{"name":"gone","source":"./plugins/other"}]}' 'ver@mk (damaged '
if printf '%s' "$out" | grep -q 'ver@mk .*→'; then ck 1 "offered as an update: $out"; else ck 0 "and is not offered as an update"; fi
done
bad "a plugin whose folder is missing is not checked, never current" '{"name":"mk","plugins":[{"name":"ver","source":"./plugins/typo"},{"name":"unv","source":"./plugins/unv"}]}' 'ver@mk (no folder plugins/typo in the marketplace)'
manifest "$M/plugins/ver" ver 1.1.0; printf '\xef\xbb\xbf%s' "$(cat "$M/plugins/ver/.claude-plugin/plugin.json")" > "$M/plugins/ver/.claude-plugin/plugin.json"
bad "a plugin.json that starts with a byte-order mark is read" '{"name":"mk","plugins":[{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":"./plugins/unv"}]}' 'ver@mk 1.0.0 → 1.1.0'
bad "a bare name resolves under metadata.pluginRoot" '{"name":"mk","metadata":{"pluginRoot":"./plugins"},"plugins":[{"name":"ver","source":"ver"},{"name":"unv","source":"./plugins/unv"}]}' 'ver@mk 1.0.0 → 1.1.0'
bad "a leading slash is the repository root" '{"name":"mk","metadata":{"pluginRoot":"/plugins"},"plugins":[{"name":"ver","source":"ver"},{"name":"unv","source":"/plugins/unv"}]}' 'ver@mk 1.0.0 → 1.1.0'
if printf '%s' "$out" | grep -q 'no folder'; then ck 1 "slash: $out"; else ck 0 "and no folder is called missing for it"; fi
bad "and a path from the repository root still works beside it" '{"name":"mk","metadata":{"pluginRoot":"./plugins"},"plugins":[{"name":"ver","source":"plugins//ver/"},{"name":"unv","source":"unv"}]}' 'ver@mk 1.0.0 → 1.1.0'
bad "a version in the catalog needs no folder to compare" '{"name":"mk","plugins":[{"name":"ver","version":"1.2.0","source":"./plugins/typo"},{"name":"unv","source":"./plugins/unv"}]}' 'ver@mk 1.0.0 → 1.2.0'
ln -s ver "$M/plugins/link"
bad "a folder that is a symlink is not checked, never current" '{"name":"mk","plugins":[{"name":"ver","source":"./plugins/link"},{"name":"unv","source":"./plugins/unv"}]}' 'ver@mk (its folder plugins/link is a symlink)'
rm "$M/plugins/link"
bad "a catalog nested too deep to read is not checked" "$(printf '[%.0s' $(seq 200000))" 'mk (no readable catalog)'
bad "a damaged version in the catalog is not checked" '{"name":"mk","plugins":[{"name":"ver","version":["1"],"source":{"source":"github","repo":"x/cg"}},{"name":"unv","source":"./plugins/unv"}]}' 'ver@mk (damaged version'
for en in '{"nmae":"ver"}' '"ver"' '{"name":["ver"]}'; do
bad "a damaged entry does not read as a dropped plugin: $en" '{"name":"mk","plugins":['"$en"',{"name":"unv","source":"./plugins/unv"}]}' 'ver@mk (not found in a catalog with damaged entries'
done
manifest "$M/plugins/ver" ver 1.1.0
catalog "$M" '[{"name":"ver","source":"./plugins/ver"},{"name":"unv","source":"./plugins/unv"},{"name":"other","source":"./plugins/other"}]'
commit "$M" back >/dev/null; publish "$M"
for st in '[]' '{"mk":5,"dir":[]}' '{"mk":{"stamp":"x"},"dir":{"stamp":null,"upstream":7}}' '{"mk":{"stamp":NaN},"dir":{"stamp":Infinity}}' "{\"mk\":{\"stamp\":1$(printf '0%.0s' $(seq 400))}}"; do
  printf '%s\n' "$st" > "$DATA/state.json"; out="$(run | msg)"
  if printf '%s' "$out" | grep -q 'ver@mk 1.0.0 → 1.1.0' && ! printf '%s' "$out" | grep -q 'could not be read'; then ck 0 "a damaged state.json is replaced: $st"; else ck 1 "state $st: $out $(tail -1 "$T/err")"; fi
done
# The same with a recent stamp and the right source, which nothing else would look up again.
# "dir" is behind its upstream by now, and only a lookup can say so.
for kv in 'upstream=7' 'error=["x"]'; do
  PLUGIN_UPDATES_INTERVAL=0 run >/dev/null
  python3 - "$DATA/state.json" "$kv" <<'P'
import json,sys
p=sys.argv[1]; k,v=sys.argv[2].split("=",1); d=json.load(open(p)); d["dir"][k]=json.loads(v); json.dump(d,open(p,"w"))
P
  out="$(run | msg)"
  if printf '%s' "$out" | grep -q 'dir marketplace clone is behind'; then ck 0 "a damaged entry is looked up again inside the interval: $kv"; else ck 1 "state $kv: $out $(tail -1 "$T/err")"; fi
done
# A clone whose own catalog is damaged, and whose upstream has the fix: the pull is still named.
git -C "$D" update-ref refs/keep HEAD; echo '{nope' > "$D/.claude-plugin/marketplace.json"; commit "$D" broken >/dev/null
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'dir (no readable catalog)' && printf '%s' "$out" | grep -q "git -C $D pull --ff-only" && printf '%s' "$out" | grep -q 'claude plugin update dp@dir'; then ck 0 "a damaged catalog does not hide that the clone is behind"; else ck 1 "pull lost: $out"; fi
git -C "$D" reset -q --hard refs/keep
# An external lookup that raises is still not checked in the next session.
cp "$T/src/ext/.claude-plugin/marketplace.json" "$T/ext.keep"
catalog "$T/src/ext" '[{"name":"cg","source":{"source":"git","url":5}},{"name":"uext","source":{"source":"github","repo":"x/unv-ext"}}]'
commit "$T/src/ext" bad-url >/dev/null; publish "$T/src/ext"; PLUGIN_UPDATES_INTERVAL=0 run >/dev/null
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'cg@ext (could not be read'; then ck 0 "an external lookup that raised is not current in the next session"; else ck 1 "second session: $out"; fi
cp "$T/ext.keep" "$T/src/ext/.claude-plugin/marketplace.json"; commit "$T/src/ext" back >/dev/null; publish "$T/src/ext"
# A damaged source in Claude Code's own list, and a data folder that cannot be written.
cp "$G/plugins/known_marketplaces.json" "$T/known.bad"
sed -i.bak 's|"directory","path":"[^"]*"|"directory","path":5|' "$G/plugins/known_marketplaces.json"
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'ver@mk 1.0.0 → 1.1.0' && printf '%s' "$out" | grep -q 'dir (damaged entry in known_marketplaces.json)'; then ck 0 "a damaged marketplace source does not stop the others"; else ck 1 "known: $out $(tail -1 "$T/err")"; fi
python3 - "$G/plugins/known_marketplaces.json" <<'P'
import json,sys
d=json.load(open(sys.argv[1])); del d["dir"]; json.dump(d,open(sys.argv[1],"w"))
P
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'dir (not in known_marketplaces.json)'; then ck 0 "a marketplace that is no longer listed says so"; else ck 1 "unlisted: $out"; fi
python3 - "$G/plugins/known_marketplaces.json" <<'P'
import json,sys
d=json.load(open(sys.argv[1])); del d["mk"]; json.dump(d,open(sys.argv[1],"w"))
P
out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'ver@mk 1.0.0 → 1.1.0' && ! printf '%s' "$out" | grep -q 'claude plugin.*mk'; then ck 0 "and offers no command that cannot work"; else ck 1 "unlisted commands: $out"; fi
echo '{nope' > "$G/plugins/known_marketplaces.json"; out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"
if printf '%s' "$out" | grep -q 'mk (known_marketplaces.json could not be read'; then ck 0 "an unreadable list is named as the cause"; else ck 1 "unreadable list: $out"; fi
cp "$T/known.bad" "$G/plugins/known_marketplaces.json"; rm -f "$G/plugins/known_marketplaces.json.bak"
echo x > "$T/notadir"
out="$(CLAUDE_PLUGIN_DATA="$T/notadir" run | msg)"
if printf '%s' "$out" | grep -q "mk (local error: .*$T/notadir"; then ck 0 "a local disk error is named as one, with its path"; else ck 1 "disk: $out $(tail -1 "$T/err")"; fi

# 7h — a plugin that IS the marketplace repository ("./"), versioned and not.
RT="$T/src/root"; newrepo "$RT"; manifest "$RT" rp 1.0.0; catalog "$RT" '[{"name":"rp","source":"./"}]'
R0="$(commit "$RT" seed)"; publish "$RT"
cp "$G/plugins/known_marketplaces.json" "$T/known.keep"
sed -i.bak 's|^{"mk"|{"root":{"source":{"source":"github","repo":"t/root"}},"mk"|' "$G/plugins/known_marketplaces.json"
root() { printf '{"version":2,"plugins":{"rp@root":[{"scope":"user","version":"%s","gitCommitSha":"%s","lastUpdated":"2020-01-01T00:00:00.000Z"}]}}\n' "$1" "$R0" > "$G/plugins/installed_plugins.json"; out="$(PLUGIN_UPDATES_INTERVAL=0 run | msg)"; }
root 1.0.0; if printf '%s' "$out" | grep -q 'plugins: 1 current'; then ck 0 "a plugin at the repository root is current at its version"; else ck 1 "root, versioned: $out"; fi
manifest "$RT" rp 1.1.0; commit "$RT" bump >/dev/null; publish "$RT"
root 1.0.0; if printf '%s' "$out" | grep -q 'rp@root 1.0.0 → 1.1.0'; then ck 0 "and outdated when its version moves"; else ck 1 "root, bumped: $out"; fi
catalog "$RT" '[{"name":"rp","source":"."}]'; commit "$RT" dot >/dev/null; publish "$RT"
root 1.0.0; if printf '%s' "$out" | grep -q 'rp@root 1.0.0 → 1.1.0'; then ck 0 "and the same when its source is a bare dot"; else ck 1 "root, dot: $out"; fi
manifest "$RT" rp; R0="$(commit "$RT" unversioned)"; publish "$RT"
root "${R0:0:12}"; if printf '%s' "$out" | grep -q 'plugins: 1 current'; then ck 0 "an unversioned root plugin is current at its commit"; else ck 1 "root, unversioned: $out"; fi
echo x > "$RT/f"; commit "$RT" change >/dev/null; publish "$RT"
root "${R0:0:12}"; if printf '%s' "$out" | grep -q 'plugins: 1 outdated'; then ck 0 "and outdated when any file changes"; else ck 1 "root, changed: $out"; fi
cp "$T/known.keep" "$G/plugins/known_marketplaces.json"; rm -f "$G/plugins/known_marketplaces.json.bak"; cp "$T/inst.keep" "$G/plugins/installed_plugins.json"

# 7d — a GitHub source HTTPS cannot reach (private, no credential helper) is fetched over SSH.
# Found live: a private marketplace read `not checked: pleejr-ww (lookup failed)` every session.
# 7 above is the control: with no SSH route either, the same marketplace is still not checked.
rm -rf "$DATA"; mkdir -p "$DATA"; mv "$GH" "$GH.ssh"
out="$(PLUGIN_UPDATES_INTERVAL=0 PLUGIN_UPDATES_GITHUB_SSH_BASE="$GH.ssh" run | msg)"
if ! printf '%s' "$out" | grep -q 'not checked.*mk'; then ck 0 "a GitHub source HTTPS cannot reach is fetched over SSH"; else ck 1 "SSH fallback unused: $out"; fi
mv "$GH.ssh" "$GH"

# 7c — a marketplace whose SOURCE changed is looked up at once, not after the interval.
# machine-config restores a directory marketplace as its GitHub remote; the directory
# lookup's stamp then held the new source's first fetch off for a day.
publish "$D"
PLUGIN_UPDATES_INTERVAL=0 run >/dev/null
sed -i.bak 's|"dir":{"source":{"source":"directory","path":"[^"]*"}|"dir":{"source":{"source":"github","repo":"t/dir"}|' "$G/plugins/known_marketplaces.json"; rm -f "$G/plugins/known_marketplaces.json.bak"
grep -q '"repo":"t/dir"' "$G/plugins/known_marketplaces.json" || { echo "  FAIL fixture: dir was not switched to github"; fail=1; }
out="$(run | msg)"
if ! printf '%s' "$out" | grep -q 'not checked.*dir'; then ck 0 "a marketplace whose source changed is looked up at once"; else ck 1 "re-sourced marketplace waited out the interval: $out"; fi
# CONTROL: the same source inside the interval is still rate-limited — no lookup, same answer.
git -C "$DATA/mirrors/dir.git" update-ref -d refs/pu/latest 2>/dev/null
out="$(run | msg)"
if printf '%s' "$out" | grep -q 'not checked.*dir'; then ck 0 "CONTROL: an unchanged source is not re-fetched inside the interval"; else ck 1 "fetched again inside the interval: $out"; fi

# 8 — opt-out is silent and does no lookup; corrupt input never breaks the session.
out="$(PLUGIN_UPDATES_CHECK=0 run)"; rc=$?
if [ -z "$out" ] && [ "$rc" -eq 0 ]; then ck 0 "PLUGIN_UPDATES_CHECK=0 is silent"; else ck 1 "opt-out spoke: $out"; fi
echo '{nope' > "$G/plugins/installed_plugins.json"
out="$(run)"; rc=$?
if [ "$rc" -eq 0 ]; then ck 0 "corrupt installed_plugins.json exits 0"; else ck 1 "corrupt input exit $rc"; fi
[ ! -e "$T/CLAUDE-RAN" ]; ck $? "the check never ran claude in any case"
exit "$fail"
