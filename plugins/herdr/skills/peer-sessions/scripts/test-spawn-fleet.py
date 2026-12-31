#!/usr/bin/env python3
"""Checks the trust test of spawn-fleet.py and what it prints for the teardown. Starts no session."""
import contextlib, importlib.util, io, os, pathlib, shutil, subprocess, sys, tempfile

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here))
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("spawn_fleet", here / "spawn-fleet.py")
fleet = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fleet)

LAYOUT = {"placement": "split", "home": "wE", "panes": {"alpha": "wE:p4", "beta": "wE:p5"}}


def teardown(alpha, beta):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        fleet.print_teardown(LAYOUT, {"alpha": {"pid": alpha, "pane": "wE:p4"},
                                      "beta": {"pid": beta}})
    return out.getvalue()


def git(*args, cwd):
    clean = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *args],
                   cwd=cwd, env=clean, check=True, capture_output=True)


work = pathlib.Path(tempfile.mkdtemp())
repo, plain = work / "repo", work / "plain"
(repo / "sub").mkdir(parents=True)
(plain / "sub").mkdir(parents=True)
for root in (repo, repo / "nested", plain / "clone"):
    root.mkdir(exist_ok=True)
    git("init", "-q", cwd=root)
git("commit", "-q", "--allow-empty", "-m", "x", cwd=repo)
git("worktree", "add", "-q", str(work / "tree"), cwd=repo)
git("-c", "protocol.file.allow=always", "submodule", "--quiet", "add", str(repo), "module", cwd=plain / "clone")
(plain / "clone" / "module" / "deep").mkdir()
git("init", "-q", "--bare", str(plain / "bare.git"), cwd=plain)
for name, own in (("rules", ".claude/settings.json"), ("local", ".claude/settings.local.json"), ("connector", ".mcp.json")):
    (plain / name / own).parent.mkdir(parents=True)
    (plain / name / own).write_text("{}")
(plain / "connector" / "below").mkdir()
(plain / "rules" / "below").mkdir()
(plain / "locked" / ".claude").mkdir(parents=True)
(plain / "locked" / ".claude").chmod(0)
(plain / ".claude").mkdir()
(plain / ".claude" / "settings.json").write_text("{}")
trusted = {str(repo), str(plain), str(plain / "clone" / "module")}
os.environ["GIT_DIR"] = str(repo / ".git")  # as in a git hook; it must not be taken for the answer
trust = {place: fleet.is_trusted(str(work / place), trusted)
         for place in ("repo", "repo/sub", "tree", "repo/nested", "plain/sub", "plain/clone", "plain/clone/module/deep", "plain/bare.git", "plain", "plain/rules", "plain/local", "plain/connector", "plain/connector/below", "plain/rules/below", "plain/locked", ".")}
(plain / "locked" / ".claude").chmod(0o755)

# A git that speaks another language unless it is asked for C, then no git at all.
(work / "bin").mkdir()
stub = work / "bin" / "git"
stub.write_text("#!/bin/sh\n[ \"$LC_ALL\" = C ] && echo 'fatal: not a git repository (or any of the parent directories)' >&2"
                " || echo 'fatal: Kein Git-Repository' >&2\nexit 128\n")
stub.chmod(0o755)
os.environ["LC_ALL"] = "de_DE.UTF-8"
path, os.environ["PATH"] = os.environ["PATH"], str(work / "bin")
translated = fleet.is_trusted(str(plain / "sub"), trusted)
stub.unlink()
gitless = fleet.is_trusted(str(plain / "sub"), trusted)
os.environ["PATH"] = path

said = io.StringIO()
fleet.trusted_directories = lambda: None
with contextlib.redirect_stderr(said):
    fleet.warn_untrusted([("alpha", str(repo))])

failed = False
for name, ok in {
    "a repository's subfolder and worktree share its trust": trust["repo"] and trust["repo/sub"] and trust["tree"],
    "a subfolder outside a repository shares it too": trust["plain/sub"],
    "a nested repository does not": not trust["repo/nested"] and not trust["plain/clone"],
    "a trusted submodule covers its own subfolder": trust["plain/clone/module/deep"],
    "a folder that git cannot place is not trusted through its parent": not trust["plain/bare.git"],
    "a trusted folder may have settings of its own": trust["plain"],
    "a subfolder with its own settings or connectors needs its own answer":
        not trust["plain/rules"] and not trust["plain/local"] and not trust["plain/connector"],
    "connectors declared above it count, and settings above it do not":
        not trust["plain/connector/below"] and trust["plain/rules/below"],
    "a folder that cannot be read is not trusted": not trust["plain/locked"] or os.getuid() == 0,
    "git is asked in English": translated,
    "without git nothing is trusted, and nothing crashes": not gitless,
    "an unreadable list trusts nothing, and says so": "could not be read" in said.getvalue() and str(repo) in said.getvalue(),
    "a parent of a trusted folder does not": not trust["."],
    "one missing pid is named, with its pane": "beta: no pid" in teardown(111, None)
    and "--pane wE:p5" in teardown(111, None),
    "the known pid is still in the kill line": "kill 111\n" in teardown(111, None),
    "nothing is named when every pid is known": "no pid" not in teardown(111, 222),
    "no pid at all still names each pane": "--pane wE:p4" in teardown(None, None)
    and "--pane wE:p5" in teardown(None, None),
}.items():
    print(("ok   " if ok else "FAIL ") + name)
    failed = failed or not ok
shutil.rmtree(work)
sys.exit(failed)
