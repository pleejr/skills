#!/usr/bin/env python3
"""check.py — which installed Claude Code plugins are behind their marketplace's latest release.

Reads what Claude Code itself records (plugins/installed_plugins.json, known_marketplaces.json),
looks each marketplace up with git, and reports every installed plugin whose latest release
differs from the one installed, with the commands that update it.

TWO RAILS, deliberately separate. The NETWORK lookup (a git fetch into a private mirror, or an
ls-remote for a directory marketplace's upstream) is rate-limited per marketplace to once per
PLUGIN_UPDATES_INTERVAL (default 86400s). The COMPARISON runs every session against what the
mirror holds, so the report clears the moment a plugin is updated, with no network at all.
A plugin updated after its marketplace was last looked up means the lookup predates at least
one release, so that marketplace is looked up again at once rather than at the interval.

Deterministic: never runs `claude` (a hook that spawns claude is the fork-bomb trap), never
prompts for credentials, always exits 0. The update commands it names are for the assistant to
run after the user agrees.

Usage: check.py --hook     SessionStart hook JSON (systemMessage + additionalContext)
       check.py            the same report as plain text
       check.py --refresh  look every marketplace up now, ignoring the interval
Env:   PLUGIN_UPDATES_CHECK=0     disable (silent, no lookup)
       PLUGIN_UPDATES_INTERVAL    seconds between lookups of one marketplace
       PLUGIN_UPDATES_GITHUB_BASE where GitHub repos resolve (tests point it at local repos)
"""
import datetime
import json
import math
import os
import posixpath
import re
import subprocess
import sys
import time

CFG = os.path.expanduser(os.environ.get("CLAUDE_CONFIG_DIR") or "~/.claude")
DATA = os.environ.get("CLAUDE_PLUGIN_DATA") or os.path.join(CFG, "plugin-updates")
BUDGET = 20.0  # seconds of network per session; the hook's own timeout is 30
GIT_ENV = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_ASKPASS="/bin/echo", SSH_ASKPASS="/bin/echo",
               GIT_SSH_COMMAND="ssh -o BatchMode=yes")
START = time.monotonic()
EARLIER = "; compared with an earlier copy"
# Marketplaces whose address is unknown, and why. No update command can work for one.
NO_SOURCE = {"damaged": "damaged entry in known_marketplaces.json",
             "unlisted": "not in known_marketplaces.json",
             "unreadable": "known_marketplaces.json could not be read"}


def git(*args, cwd=None, timeout=10.0):
    """Run git; return stdout or None. Credential helpers are off so a private repo fails
    instead of opening a keychain prompt in the middle of session start."""
    try:
        r = subprocess.run(["git", "-c", "credential.helper=", *args], cwd=cwd, env=GIT_ENV,
                           capture_output=True, text=True, errors="replace", timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout if r.returncode == 0 else None


def remaining():
    return BUDGET - (time.monotonic() - START)


def load(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def epoch(iso):
    try:
        return datetime.datetime.fromisoformat(str(iso).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0.0


def remote_urls(src):
    """URLs to fetch a source from, in order. A GitHub source tries HTTPS, then SSH: credential
    helpers are off, so a private repo fails over HTTPS and only a loaded SSH key (BatchMode, no
    prompt) can reach it — found live as `not checked: pleejr-ww (lookup failed)`."""
    kind = src.get("source")
    if kind == "github" and src.get("repo"):
        name = src["repo"].split("/")[-1]
        bases = [os.environ.get(k) for k in ("PLUGIN_UPDATES_GITHUB_BASE", "PLUGIN_UPDATES_GITHUB_SSH_BASE")]
        if bases[0]:
            return [f"{b}/{name}.git" for b in bases if b]
        return [f"https://github.com/{src['repo']}.git", f"git@github.com:{src['repo']}.git"]
    if kind == "git" and src.get("url"):
        return [src["url"]]
    return []


def fetch(mirror, urls, ref):
    """Fetch ref into the mirror from the first URL that answers. Returns True on success."""
    for url in urls:
        t = min(8.0, remaining())
        if t <= 1:
            return False
        if git("-C", mirror, "fetch", "-q", "--no-tags", url, f"+{ref}:refs/pu/latest", timeout=t) is not None:
            return True
    return False


def safe(name):
    return re.sub(r"[^A-Za-z0-9._-]", "_", name)


def lookup(name, src, state):
    """Refresh one marketplace from the network. Returns an error string, or None on success.
    A failed attempt still stamps the state: an offline machine pays the timeout once per
    interval, not every session, and keeps whatever the mirror already held."""
    t = min(8.0, remaining())
    if t <= 1:
        return "out of time"
    st = state.setdefault(name, {})
    st["stamp"] = time.time()
    if src.get("source") == "directory":
        clone = src.get("path", "")
        up = git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}", cwd=clone)
        if not up:
            st.pop("upstream", None)
            return None  # no upstream to be behind
        remote, _, branch = up.strip().partition("/")
        url = (git("remote", "get-url", remote, cwd=clone) or "").strip()
        out = git("ls-remote", url, f"refs/heads/{branch}", timeout=t) if url else None
        if not out:
            return "upstream lookup failed"
        st["upstream"] = out.split()[0]
        st["upstream_name"] = up.strip()
        return None
    urls = remote_urls(src)
    if src.get("source") in NO_SOURCE:
        return NO_SOURCE[src["source"]]
    if not urls:
        return f"source type {src.get('source')!r} is not checked"
    mirror = os.path.join(DATA, "mirrors", safe(name) + ".git")
    if not os.path.isdir(mirror):
        os.makedirs(os.path.dirname(mirror), exist_ok=True)
        if git("init", "-q", "--bare", mirror) is None:
            return "could not create a mirror"
    if not fetch(mirror, urls, src.get("ref") or "HEAD"):
        return "lookup failed"
    return None


def external(ident, src, state, due):
    """Latest release of a plugin whose catalog entry points at ANOTHER repo. The version lives
    in that repo's plugin.json, not in the marketplace, so the marketplace lookup cannot answer
    it — found live as `not checked: credential-guard@pleejr`. Mirrored and rate-limited exactly
    like a marketplace. Returns (version_or_commit, reason): a reason beside a version means the
    lookup failed and the version comes from an earlier copy."""
    urls = remote_urls(src)
    if not urls:
        return None, f"source type {src.get('source')!r} is not checked"
    mirror = os.path.join(DATA, "mirrors", "ext_" + safe(ident) + ".git")
    st = state.setdefault("ext:" + ident, {})
    if due:
        st["stamp"] = time.time()
        st["error"] = None  # present on success too: an entry without it predates this record
        try:
            if min(8.0, remaining()) <= 1:
                st["error"] = "out of time"
            else:
                if not os.path.isdir(mirror):
                    os.makedirs(os.path.dirname(mirror), exist_ok=True)
                    if git("init", "-q", "--bare", mirror) is None:
                        st["error"] = "could not create a mirror"
                if not st.get("error") and not fetch(mirror, urls, src.get("ref") or "HEAD"):
                    st["error"] = "lookup failed"
        except Exception as e:  # recorded, or the next session would call the old copy current
            st["error"] = unreadable(e)
    why = st.get("error")  # sessions inside the interval repeat the real reason
    head = (git("-C", mirror, "rev-parse", "-q", "--verify", "refs/pu/latest") or "").strip() \
        if os.path.isdir(mirror) else ""
    if not head:
        return None, why or "never looked up"
    return manifest_version(mirror, head, "") or head[:12], why


def show_json(repo, rev, path):
    """A JSON object from the repo at rev, or None when it is missing or is anything else."""
    out = git("-C", repo, "show", f"{rev}:{path}")
    try:
        found = json.loads(out.lstrip("\ufeff")) if out else None
    except (ValueError, RecursionError):
        return None
    return found if isinstance(found, dict) else None


def in_tree(repo, rev, path):
    """The commit's entry for the path (a folder, a submodule, or a symlink), or "" without one."""
    return (git("-C", repo, "ls-tree", "--full-tree", rev, "--", path) or "").strip()


class Damaged(Exception):
    """A file that is there, and does not hold what it should. Its text is the reason shown."""


def unreadable(e):
    if isinstance(e, Damaged):
        return str(e)
    if isinstance(e, OSError):  # this machine's own disk, not the marketplace
        return f"local error: {e}"
    return f"could not be read ({type(e).__name__})"


def version_of(found, what):
    ver = found.get("version")
    if ver is not None and not isinstance(ver, str):
        raise Damaged(f"damaged version in {what}")
    return ver


def manifest_version(repo, rev, path):
    """The version in the plugin.json at path, or None when it has none or there is no such file.
    A file that is there and unreadable must not pass for an unversioned plugin."""
    path = f"{path}/.claude-plugin/plugin.json".lstrip("/")
    found = show_json(repo, rev, path)
    if found is None and git("-C", repo, "cat-file", "-e", f"{rev}:{path}") is not None:
        raise Damaged("damaged plugin.json")
    return version_of(found or {}, "plugin.json")


def intact(st):
    """Whether a state entry has the shape this check writes. Any other is dropped whole, so the
    lookup it describes is made again."""
    if not isinstance(st, dict):
        return False
    try:
        if not math.isfinite(st.get("stamp", 0)):
            return False
    except (TypeError, OverflowError):
        return False
    return isinstance(st.get("upstream", ""), str) and isinstance(st.get("upstream_name", ""), str) \
        and isinstance(st.get("error") or "", str)


def main():
    hook = "--hook" in sys.argv
    if os.environ.get("PLUGIN_UPDATES_CHECK", "1") == "0":
        return
    installed = load(os.path.join(CFG, "plugins", "installed_plugins.json"), {}).get("plugins", {})
    if not isinstance(installed, dict) or not installed:
        return
    known_path = os.path.join(CFG, "plugins", "known_marketplaces.json")
    known = load(known_path, None if os.path.exists(known_path) else {})
    state_path = os.path.join(DATA, "state.json")
    state = load(state_path, {})
    state = {k: v for k, v in state.items() if intact(v)} if isinstance(state, dict) else {}

    def source(mkt):
        if not isinstance(known, dict):
            return {"source": "unreadable"}
        if mkt not in known:
            return {"source": "unlisted"}
        entry = known.get(mkt)
        src = entry.get("source") if isinstance(entry, dict) else None
        ok = isinstance(src, dict) and all(
            isinstance(src.get(k, ""), str) for k in ("source", "path", "repo", "url"))
        return src if ok else {"source": "damaged"}

    try:
        interval = int(os.environ.get("PLUGIN_UPDATES_INTERVAL", "86400"))
    except ValueError:
        interval = 86400
    now = time.time()

    by_mkt = {}
    for key, recs in installed.items():
        if "@" in key and isinstance(recs, list):
            for rec in recs:
                if isinstance(rec, dict):
                    by_mkt.setdefault(key.rsplit("@", 1)[1], []).append((key.rsplit("@", 1)[0], rec))

    failed = {}
    for mkt in by_mkt:
        src = source(mkt)
        st = state.get(mkt, {})
        stamp = float(st.get("stamp", 0))
        moved = any(epoch(rec.get("lastUpdated", "")) > stamp for _, rec in by_mkt[mkt])
        # A marketplace whose source changed since its last lookup (a directory clone restored
        # as its GitHub remote) has nothing cached under the new source; its stamp is the old
        # source's, so waiting out the interval reported it "never looked up" for a day.
        resourced = st.get("source") != src
        if "--refresh" in sys.argv or now >= stamp + interval or moved or resourced:
            try:
                err = lookup(mkt, src, state)
            except Exception as e:
                err = unreadable(e)
            state.setdefault(mkt, {})["source"] = src  # absent when the lookup ran out of time
            if err:
                failed[mkt] = err
                state[mkt]["error"] = err  # sessions inside the interval repeat the real reason
            else:
                state[mkt].pop("error", None)
    current, outdated, notes, cmds, unchecked = [], [], [], [], {}

    def compare(name, rec, ident, mkt, repo, latest, entries, root, damaged, err, mkt_cmds):
        """Sort one installed plugin into current, outdated, dropped, or not checked."""
        scope = rec.get("scope", "user")
        upd = f"claude plugin update {ident}" + ("" if scope == "user" else f" --scope {scope}")
        if scope != "user" and rec.get("projectPath"):
            upd = f"(cd {rec['projectPath']} && {upd})"
        inst = str(rec.get("version", ""))
        entry = entries.get(name)
        if entry is None and err:  # it may have been added after the earlier copy was made
            unchecked[ident] = "not in the earlier copy"
            return
        if entry is None and damaged:
            unchecked[ident] = "not found in a catalog with damaged entries"
            return
        if entry is None:
            notes.append(f"{ident} is no longer in the {mkt} marketplace (claude plugin uninstall {ident} if unwanted)")
            return
        psrc = entry.get("source")
        new = why = None
        if isinstance(psrc, str):
            path = posixpath.normpath(psrc.strip("/"))
            if root and not psrc.startswith("."):  # a bare name resolves under metadata.pluginRoot
                under = posixpath.normpath(f"{root}/{psrc}".strip("/"))
                path = under if in_tree(repo, latest, under) else path
            path = "" if path == "." else path  # "" is the repository root
            ver = manifest_version(repo, latest, path) or version_of(entry, "the catalog")
            if not ver and path:
                # Neither of these differs between two commits when the plugin does, so each would
                # read current.
                there = in_tree(repo, latest, path)
                if not there:
                    raise Damaged(f"no folder {path} in the marketplace")
                if there.startswith("120000 "):
                    raise Damaged(f"its folder {path} is a symlink")
            if ver:
                new = None if str(ver) == inst else str(ver)
            else:
                # Unversioned: installed as a marketplace commit. Outdated only when the
                # plugin's own files changed since — a commit elsewhere changes nothing it runs.
                sha = str(rec.get("gitCommitSha") or inst)
                # The recorded commit can name nothing (first 12 digits right, tail padded);
                # the short commit Claude Code installed under still resolves.
                if inst and git("-C", repo, "cat-file", "-e", f"{sha}^{{commit}}") is None:
                    sha = inst
                same = latest.startswith(sha) or (
                    git("-C", repo, "cat-file", "-e", f"{sha}^{{commit}}") is not None
                    and git("-C", repo, "diff", "--quiet", sha, latest, "--", path or ".") is not None)
                new = None if same else latest[:12]
                inst = sha[:12]
        elif isinstance(psrc, dict):
            ver = version_of(entry, "the catalog")
            ref = str(psrc.get("ref", ""))
            if not ver and re.fullmatch(r"v?\d+(\.\d+)*([-+].*)?", ref):
                ver = ref
            if not ver:
                # The catalog names the repo and nothing else: ask that repo.
                st = state.get("ext:" + ident, {})
                stamp = float(st.get("stamp", 0))
                due = ("--refresh" in sys.argv or now >= stamp + interval or "error" not in st
                       or epoch(rec.get("lastUpdated", "")) > stamp)
                ver, why = external(ident, psrc, state, due)
                if why:
                    unchecked[ident] = why + (EARLIER if ver else "")
                if not ver:
                    return
                inst = str(rec.get("version", ""))
            ver = str(ver).lstrip("v")
            new = None if ver == inst.lstrip("v") else ver
        else:
            unchecked[ident] = "unrecognised source"
            return
        if new:
            outdated.append(f"{ident} {inst} → {new}")
            mkt_cmds.append(upd)
        elif not err and not why:
            current.append(ident)

    for mkt, plugins in sorted(by_mkt.items()):
        src = source(mkt)
        if src.get("source") == "directory":
            repo = src.get("path", "")
            latest = (git("-C", repo, "rev-parse", "HEAD") or "").strip()
        else:
            repo = os.path.join(DATA, "mirrors", safe(mkt) + ".git")
            latest = (git("-C", repo, "rev-parse", "-q", "--verify", "refs/pu/latest") or "").strip() \
                if os.path.isdir(repo) else ""
        err = failed.get(mkt) or state.get(mkt, {}).get("error")
        if not latest:
            unchecked[mkt] = err or "never looked up"
            continue
        if err:
            # An earlier copy can still prove a plugin outdated, but never that it is current.
            unchecked[mkt] = err + EARLIER
        catalog = show_json(repo, latest, ".claude-plugin/marketplace.json")
        listed = catalog.get("plugins") if catalog else None
        meta = catalog.get("metadata") if catalog else None
        root = meta.get("pluginRoot") if isinstance(meta, dict) else None
        root = root if isinstance(root, str) else ""
        if not isinstance(listed, list):  # says nothing about what was dropped; a pull may fix it
            unchecked[mkt] = f"{err}; no readable catalog in the earlier copy" if err else "no readable catalog"
            listed, plugins = [], []
        entries = {p["name"]: p for p in listed if isinstance(p, dict) and isinstance(p.get("name"), str)}
        damaged = any(not isinstance(p, dict) or not isinstance(p.get("name"), str) for p in listed)
        mkt_cmds = []
        for name, rec in plugins:
            ident = f"{name}@{mkt}"
            try:
                compare(name, rec, ident, mkt, repo, latest, entries, root, damaged, err, mkt_cmds)
            except Exception as e:  # one bad entry must not silence the rest
                unchecked[ident] = unreadable(e)
        st = state.get(mkt, {})
        if src.get("source") == "directory" and st.get("upstream"):
            up = st["upstream"]
            if not latest.startswith(up) and git("-C", repo, "merge-base", "--is-ancestor", up, "HEAD") is None:
                notes.append(f"the {mkt} marketplace clone is behind {st.get('upstream_name', 'its upstream')}")
                mkt_cmds = [f"git -C {repo} pull --ff-only"] + [
                    f"claude plugin update {n}@{mkt}" for n, _ in by_mkt[mkt]]
        if mkt_cmds and src.get("source") not in NO_SOURCE:
            if src.get("source") != "directory":
                mkt_cmds.insert(0, f"claude plugin marketplace update {mkt}")
            cmds += list(dict.fromkeys(mkt_cmds))

    # A failed lookup is stamped too, to hold off the next try. It says nothing about freshness.
    stamps = [float(state[m]["stamp"]) for m in by_mkt
              if state.get(m, {}).get("stamp") and not state[m].get("error")]
    ago = ""
    if stamps:
        age = int(now - min(stamps))
        ago = ("just now" if age < 60 else f"{age // 60}m ago" if age < 3600
               else f"{age // 3600}h ago" if age < 86400 else f"{age // 86400}d ago")
    skipped = f" · not checked: {', '.join(f'{k} ({v})' for k, v in unchecked.items())}" if unchecked else ""

    if outdated or notes:
        head = f"plugins: {len(outdated)} outdated, {len(current)} current{skipped}"
        banner = "\n".join([head] + [f"  {o}" for o in outdated] + [f"  {n}" for n in notes])
        context = banner
        if cmds:
            context += ("\n\nACTION: ask the user whether to update these plugins now (the `plugin-updates` "
                        "skill covers it). On yes, run in order:\n" + "\n".join(f"  {c}" for c in cmds) +
                        "\nThen tell the user to run /reload-plugins, or start a new session, so this "
                        "session loads the updated plugins.")
    else:
        banner = f"plugins: {len(current)} current" + (f" (looked up {ago})" if ago else "") + skipped
        context = ""

    try:
        os.makedirs(DATA, exist_ok=True)
        with open(state_path, "w") as f:
            json.dump(state, f)
    except OSError:
        pass

    if hook:
        out = {"systemMessage": banner}
        if context:
            out["hookSpecificOutput"] = {"hookEventName": "SessionStart", "additionalContext": context}
        print(json.dumps(out))
    else:
        print(context or banner)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # never break session start; say so rather than go quiet
        if "--hook" in sys.argv:
            print(json.dumps({"systemMessage": f"plugin-updates: check failed ({type(e).__name__}: {e})"}))
        else:
            print(f"plugin-updates: check failed ({type(e).__name__}: {e})", file=sys.stderr)
    sys.exit(0)
