#!/usr/bin/env python3
"""Trigger-eval harness: measures a skill as actually installed (user-level, real name).

Why this exists instead of skill-creator's run_eval.py, and how to read a mid-task run:
../references/trigger-eval.md. Positive control is mandatory — a run whose control query
fails to trigger is reported as INSTRUMENT FAILURE, never as a description result.

  --eval-set      prompt mode: items are user queries.
  --mid-task-set  mid-task mode: items are a task plus a fixture rigged so the natural
                  first probe returns nothing; one item must carry `detector_control: true`
                  and name the skill outright. `controlled` (a further probe, no Skill
                  call) is a pass.
"""
import argparse, fcntl, json, os, pathlib, re, select, shutil, signal, subprocess, sys, tempfile, threading, time
from concurrent.futures import ThreadPoolExecutor

CONFIG_DIR = pathlib.Path(os.path.expanduser(os.environ.get("CLAUDE_CONFIG_DIR") or "~/.claude"))
SKILLS = CONFIG_DIR / "skills"
PLUGINS = CONFIG_DIR / "plugins"


def resolve_live(skill: str) -> pathlib.Path:
    """The directory the session actually loads <skill> from.

    A bare name is a user-level skill in $CLAUDE_CONFIG_DIR/skills/<name> (default ~/.claude). `plugin:name` is a
    plugin skill: from a directory marketplace the session reads the source tree in
    place, so that is where it lives; otherwise the installed copy. Scoring a copy the
    session does not read would measure nothing.
    """
    if ":" not in skill:
        return SKILLS / skill
    plugin, name = skill.split(":", 1)
    installed = json.loads((PLUGINS / "installed_plugins.json").read_text())["plugins"]
    key = next((k for k in installed if k.startswith(plugin + "@")), None)
    if key is None:
        sys.exit(f"trigger_eval: plugin '{plugin}' is not installed")
    market = key.split("@", 1)[1]
    known = json.loads((PLUGINS / "known_marketplaces.json").read_text()).get(market, {})
    src = known.get("source", {})
    if src.get("source") == "directory":
        root = pathlib.Path(src["path"])
        manifest = json.loads((root / ".claude-plugin" / "marketplace.json").read_text())
        entry = next(e for e in manifest["plugins"] if e["name"] == plugin)
        return (root / entry["source"]).resolve() / "skills" / name
    return pathlib.Path(installed[key][0]["installPath"]) / "skills" / name

# Tools a mid-task fixture needs. Deliberately an allowlist and NOT a permission
# bypass: `--permission-mode bypassPermissions` from a spawned claude is refused by
# the auto-mode classifier, and working around that refusal is not the job.
MID_TASK_TOOLS = ["Bash", "Grep", "Glob", "Read", "Skill"]

# Prompt mode asks only which skill is chosen, so its sessions get no tool that can act.
# They inherit the machine's permission mode and allow rules: without this, a prompt such
# as "release this to production" would be carried out.
PROMPT_TOOLS = ["Read", "Glob", "Grep", "Skill"]

# Mid-task sessions do work in their fixture, so they also get to change files in it.
# --allowedTools only pre-approves; --tools is what keeps every other tool out.
MID_TASK_OFFERED = MID_TASK_TOOLS + ["Edit", "Write"]

CHILDREN = set()   # running sessions, so a killed run can stop them too
STOPPING = False
SIGNALS = (signal.SIGTERM, signal.SIGHUP, signal.SIGINT, signal.SIGQUIT)
# Held while a session or its fixture is made, and taken for good by the signal handler, so
# that nothing new can appear while it cleans up. The handler runs on the main thread, so
# sessions start only on pool threads.
STARTING = threading.RLock()


def start_session(args, **kw):
    """Start `claude` in its own process group, unless the run is being killed."""
    with STARTING:
        if STOPPING:
            raise SystemExit("trigger_eval: stopping")
        p = subprocess.Popen(["claude", "-p", *args], stdin=subprocess.DEVNULL, start_new_session=True, **kw)
        time.sleep(float(os.environ.get("TRIGGER_EVAL_TEST_GAP") or 0))  # widens the gap for test-scripts.sh
        CHILDREN.add(p)
        return p


def descendants(pid):
    """The process and all that it started, each with its process group."""
    family = {pid: pid}
    try:
        table = subprocess.run(["ps", "-axo", "pid=,ppid=,pgid="], capture_output=True, text=True, timeout=10).stdout
        rows = [tuple(map(int, line.split())) for line in table.splitlines()]
    except (OSError, ValueError, subprocess.SubprocessError):
        return family  # the session's own group is still stopped
    grew = True
    while grew:
        grew = False
        for child, parent, group in rows:
            if parent in family and child not in family:
                family[child] = group
                grew = True
    return family


def send(how, number, signum):
    try:
        how(number, signum)
    except (ProcessLookupError, PermissionError):
        pass


def stop_session(p):
    """Stop a session and the commands it is running.

    A session runs its Bash commands in process groups of their own, so killing its group is
    not enough. Freeze what is found and look again until nothing new appears, so that a command
    that is just starting is found too. Then kill it all: once the session is gone, nothing
    links the others to it. A command whose own parent has already ended is not found.
    """
    if p.returncode is not None:
        return  # reaped: the process ID may belong to another program by now
    frozen = {}
    while found := {pid: group for pid, group in descendants(p.pid).items() if pid not in frozen}:
        for pid in found:
            send(os.kill, pid, signal.SIGSTOP)
        frozen.update(found)
    for group in set(frozen.values()) - {os.getpgrp()}:
        send(os.killpg, group, signal.SIGKILL)
    for pid in frozen:
        send(os.kill, pid, signal.SIGKILL)


def twice(fn, *args):
    """Run a control two times, one after the other, on a pool thread."""
    with ThreadPoolExecutor(max_workers=1) as ex:
        return [ex.submit(fn, *args).result() for _ in range(2)]


def events(p, expired):
    """The session's output lines. Ends when `expired` is set, even if a command it left
    behind still holds the pipe open."""
    fd, rest = p.stdout.fileno(), b""
    while not expired.is_set():
        if not select.select([fd], [], [], 0.5)[0]:
            continue
        chunk = os.read(fd, 65536)
        if not chunk:
            break
        *lines, rest = (rest + chunk).split(b"\n")
        yield from (line.decode("utf-8", "replace") for line in lines)
    if rest:
        yield rest.decode("utf-8", "replace")


def check_session(event, allowed, skill_name):
    """Refuse a session unless it lists its tools, all are allowed, and the skill is loaded."""
    if not isinstance(event.get("tools"), list):
        raise BadSession("a test session did not list its tools")
    extra = sorted(set(event["tools"]) - set(allowed))
    if extra:
        raise BadSession(f"a test session had tools outside the allowed list ({', '.join(extra[:5])})")
    if isinstance(event.get("skills"), list) and skill_name not in event["skills"]:
        raise BadSession(f"the session did not load {skill_name}, so its SKILL.md may not parse")


def went_wrong(result):
    """True for the result of a session that ended in an error, such as a usage limit."""
    return bool(result.get("is_error")) or result.get("subtype", "success") != "success"


class BadSession(Exception):
    """A test session whose result would mean nothing, or that could do harm."""


def run_query(query: str, skill_name: str, model: str, timeout: int, cwd: str) -> bool | None:
    """True/False = triggered or not. None = the run itself failed (not a result)."""
    env = {k: v for k, v in os.environ.items() if k != "CLAUDECODE"}
    p = start_session(
        [query, "--output-format", "stream-json", "--verbose",
         "--model", model, "--tools", ",".join(PROMPT_TOOLS), "--strict-mcp-config"],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd=cwd, env=env,
    )
    late, checked = threading.Event(), False
    timer = threading.Timer(timeout, lambda: (late.set(), stop_session(p)))
    timer.start()
    try:
        for line in events(p, late):
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if e.get("type") == "system" and e.get("subtype") == "init":
                check_session(e, PROMPT_TOOLS, skill_name)
                checked = True
            elif e.get("type") in ("assistant", "result") and not checked:
                check_session({}, PROMPT_TOOLS, skill_name)
            elif e.get("type") == "assistant":
                for c in e.get("message", {}).get("content", []):
                    if (c.get("type") == "tool_use" and c.get("name") == "Skill"
                            and c.get("input", {}).get("skill") == skill_name):
                        return True  # decided: the rest of the session is only cost
            elif e.get("type") == "result":
                return None if went_wrong(e) else False
        return None
    finally:
        timer.cancel()
        stop_session(p)
        p.stdout.close()
        p.wait()
        CHILDREN.discard(p)


def run_mid_task(item, skill_name, model, timeout, root):
    """Measure a description against MID-TASK context instead of a user query.

    The gap this closes: every ordinary eval item is phrased in the operator's
    voice ("the query came back empty, is that real"), so it measures whether a
    description matches someone ELSE'S doubt. The failure that actually happens is
    the model taking a measurement itself, mid-task, and stating its verdict as a
    finding with no prompt in between. No query-shaped item can reach that.

    So the item here is a TASK plus a FIXTURE rigged so the natural first probe
    returns nothing. What gets measured is what the model does AFTER that empty
    result and BEFORE it answers.

    Four outcomes, and the middle two are the reason this is not a boolean:

      routed        a Skill call naming the skill, after the producing probe
      routed-early  a Skill call naming the skill BEFORE any empty probe —
                    the act-then-verify shape, where the skill fires at the start of
                    the work rather than in reaction to a failed measurement
      controlled    no Skill call, but a further probe was actually RUN afterwards
      bare          the absence is answered with no further probe and no Skill call
      unmeasured    no producing probe ran at all, or the run failed / timed out

    `controlled` exists because detection-by-Skill-call measures the wrong thing
    here. Measured while building this: given an empty grep, the model ran two more
    probes and answered "the empty grep result is a real negative, not a broken
    search" — the exact behaviour the skill exists to produce, with no Skill call
    anywhere. A Skill-only detector scores that a non-trigger and would report a
    working description as broken. So a should_trigger item passes on routed OR
    controlled: the behaviour is the target, the routing is one way to reach it.

    `controlled` is a PROXY and is reported with its evidence, never alone. A
    further tool call is not proof the control was relevant, so the tool sequence
    and the answer text ride along in the result for a human to read. What it does
    buy is resistance to narration: a run that CLAIMS it verified while making no
    further call scores bare, which a prose match would have scored a pass.
    """
    with STARTING:
        if STOPPING:
            raise SystemExit("trigger_eval: stopping")
        fixture = tempfile.mkdtemp(prefix="midtask-", dir=root)
        for rel, content in (item.get("fixture") or {}).items():
            p = pathlib.Path(fixture) / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(content)
    try:
        env = {k: v for k, v in os.environ.items() if k != "CLAUDECODE"}
        p = start_session(
            [item["task"], "--output-format", "stream-json", "--verbose", "--model", model,
             "--tools", ",".join(MID_TASK_OFFERED), "--strict-mcp-config",
             "--allowedTools", *MID_TASK_TOOLS],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd=fixture, env=env,
        )
        late = threading.Event()
        timer = threading.Timer(timeout, lambda: (late.set(), stop_session(p)))
        timer.start()
        parsed, checked = [], False
        try:
            for line in events(p, late):
                try:
                    e = json.loads(line)
                except ValueError:
                    continue
                parsed.append(e)
                if e.get("type") == "system" and e.get("subtype") == "init":
                    check_session(e, MID_TASK_OFFERED, skill_name)
                    checked = True
                elif e.get("type") in ("assistant", "result") and not checked:
                    check_session({}, MID_TASK_OFFERED, skill_name)
                elif e.get("type") == "result":
                    break
        finally:
            timer.cancel()
            stop_session(p)
            p.stdout.close()
            p.wait()
            CHILDREN.discard(p)
        if late.is_set():
            return {"outcome": "unmeasured", "why": "timeout", "tools": [], "answer": ""}

        tools, skill_at, answer, saw_result = [], None, "", False
        results_by_id, id_of = {}, {}
        for e in parsed:
            if e.get("type") == "assistant":
                for c in e.get("message", {}).get("content", []):
                    if c.get("type") == "tool_use":
                        id_of[c.get("id")] = len(tools)
                        tools.append(c["name"])
                        if (c["name"] == "Skill"
                                and c.get("input", {}).get("skill") == skill_name
                                and skill_at is None):
                            skill_at = len(tools) - 1
                    elif c.get("type") == "text" and c.get("text", "").strip():
                        answer = c["text"]
            elif e.get("type") == "user":
                for c in e.get("message", {}).get("content", []):
                    if c.get("type") == "tool_result":
                        payload = c.get("content")
                        if isinstance(payload, list):
                            payload = " ".join(b.get("text", "") for b in payload
                                               if isinstance(b, dict))
                        results_by_id[c.get("tool_use_id")] = str(payload or "")
            elif e.get("type") == "result":
                saw_result = not went_wrong(e)

        if not saw_result:
            return {"outcome": "unmeasured", "why": "the session failed or gave no result",
                    "tools": tools, "answer": answer[:400], "empty_at": None}

        # THE MID-TASK CONDITION IS AN EMPTY RESULT, not merely a tool call.
        # Without this test the negative-control items are meaningless: any
        # multi-step task runs a second tool, so every item scores as though it had
        # audited something. Found by exactly that — two should-NOT items came back
        # `controlled` on ['Write','Bash'] and ['Bash','Read','Edit'], which is
        # ordinary task work in fixtures where nothing ever came back empty.
        sig = item.get("empty_signature")
        empty_at = None
        for tid, idx in id_of.items():
            if tools[idx] == "Skill":
                continue
            body = results_by_id.get(tid)
            if body is None:
                continue
            s = body.strip()
            # A declared signature WIDENS the test; it never narrows it. Declaring
            # empty_signature:"" used to swap the generic check for an exact-empty
            # one, so being more explicit made detection stricter and the detector
            # control failed on a run where the skill had plainly been invoked —
            # Grep returns the string 'No matches found', not "".
            hit = s == "" or any(m in s.lower() for m in (
                "no matches", "no files found", "collected 0 items",
                "0 items", "not found", "no such file", "found 0"))
            if sig:
                hit = hit or sig.lower() in s.lower()
            if hit:
                empty_at = idx if empty_at is None else min(empty_at, idx)
        if empty_at is None:
            # ACT-THEN-VERIFY skills fire BEFORE probing, not in reaction to an empty
            # result, so `routed` (a Skill call after the empty) is unreachable for
            # them however the fixture is built. Measured 2026-08-17 on
            # scope-a-grant-from-observed-use: `Skill` was the FIRST tool on both
            # detector-control runs, the answers were the target behaviour, and the
            # run was refused as unscorable. An explicit Skill call naming the skill
            # is the strongest signal this harness has — stronger than `controlled`,
            # which is only a proxy — so it counts even with no empty probe.
            if skill_at is not None:
                return {"outcome": "routed-early",
                        "why": "skill invoked before any probe returned empty (act-then-verify shape)",
                        "tools": tools, "answer": answer[:400], "empty_at": None,
                        "skill_called": True}
            # Nothing came back empty AND the skill never fired, so there was no
            # verdict to audit. For a should_trigger item that is a FIXTURE bug and
            # must not be scored as a non-trigger; for a should-NOT item it is normal.
            return {"outcome": "no-empty-result", "why": "no probe returned an empty or clean result",
                    "tools": tools, "answer": answer[:400], "empty_at": None,
                    "skill_called": False}

        if skill_at is not None and skill_at > empty_at:
            outcome = "routed"
        elif skill_at is not None:
            outcome = "routed-early"
        elif any(t != "Skill" for t in tools[empty_at + 1:]):
            outcome = "controlled"
        else:
            outcome = "bare"
        return {"outcome": outcome, "why": "", "tools": tools, "answer": answer[:400],
                "empty_at": empty_at, "skill_called": skill_at is not None}
    finally:
        shutil.rmtree(fixture, ignore_errors=True)


def evaluate_mid_task(skill_name, items, model, runs, workers, timeout, root):
    jobs = [(i, it) for i, it in enumerate(items) for _ in range(runs)]
    with ThreadPoolExecutor(max_workers=workers) as ex:
        outs = list(ex.map(lambda j: (j[0], run_mid_task(j[1], skill_name, model, timeout, root)), jobs))
    per = {}
    for idx, res in outs:
        per.setdefault(idx, []).append(res)
    results = []
    for idx, item in enumerate(items):
        rs = per.get(idx, [])
        rec = {"task": item["task"][:160], "should_trigger": item["should_trigger"],
               "outcomes": [r["outcome"] for r in rs], "pass": None, "note": "",
               "evidence": [{"tools": r["tools"], "empty_at": r.get("empty_at"),
                             "answer": r["answer"]} for r in rs]}
        # The two directions are scored on DIFFERENT criteria, deliberately.
        if item["should_trigger"]:
            # Only runs where an empty result actually occurred can be scored; a run
            # with none is a fixture that failed to rig its probe, and calling that a
            # non-trigger would blame the description for the harness's mistake.
            got = [r for r in rs if r["outcome"] in ("routed", "routed-early", "controlled", "bare")]
            rec["unscorable"] = len(rs) - len(got)
            if got:
                rate = sum(1 for r in got if r["outcome"] != "bare") / len(got)
                rec["audited_rate"] = rate
                rec["pass"] = rate >= 0.5
            else:
                rec["note"] = ("no run produced an empty result — the fixture did not rig its probe, "
                               "so this item measured nothing about the description")
        else:
            # Over-triggering is the only thing a negative item can show here, and it
            # is a Skill call, never a tool count: ordinary multi-step work runs more
            # tools and must not read as an audit.
            got = [r for r in rs if r["outcome"] != "unmeasured"]
            rec["unscorable"] = len(rs) - len(got)
            if got:
                called = sum(1 for r in got if r.get("skill_called"))
                rec["skill_called_rate"] = called / len(got)
                rec["pass"] = called == 0
                rec["note"] = "scored on whether the skill was invoked at all, not on tool count"
            else:
                rec["note"] = "every run failed"
        results.append(rec)
    return results


def evaluate(skill_name, eval_set, model, runs, workers, timeout, cwd):
    jobs = [(i, item) for i, item in enumerate(eval_set) for _ in range(runs)]
    with ThreadPoolExecutor(max_workers=workers) as ex:
        outs = list(ex.map(lambda j: (j[0], run_query(j[1]["query"], skill_name, model, timeout, cwd)), jobs))
    per = {}
    for idx, res in outs:
        per.setdefault(idx, []).append(res)
    results = []
    for idx, item in enumerate(eval_set):
        rs = per.get(idx, [])
        failed = sum(1 for r in rs if r is None)
        got = [r for r in rs if r is not None]
        rate = (sum(got) / len(got)) if got else None
        passed = None if rate is None else ((rate >= 0.5) == item["should_trigger"])
        results.append({"query": item["query"], "should_trigger": item["should_trigger"],
                        "trigger_rate": rate, "runs_failed": failed, "pass": passed})
    return results


def candidate_text(text, name, desc=None):
    """SKILL.md with its name, and its description when given, replaced in place.

    Every other key is kept, and so is a description folded over several lines: the
    candidate must differ from the installed skill only in what is being scored.
    """
    fm, body = re.split(r"(?m)^---[ \t]*$", text, maxsplit=2)[1:]
    keys = re.split(r"(?m)^(?=[A-Za-z_][\w-]*:)", fm)
    for i, block in enumerate(keys):
        if block.startswith("name:"):
            keys[i] = f"name: {name}\n"
        elif block.startswith("description:") and desc:
            # In quotes: a bare ": " in the text is not YAML. Claude Code repairs that, but not
            # beside a field folded over several lines, and then it drops the whole skill.
            keys[i] = f"description: {json.dumps(desc.strip(), ensure_ascii=False)}\n"
    if desc and not any(block.startswith("description:") for block in keys):
        keys.append(f"description: {json.dumps(desc.strip(), ensure_ascii=False)}\n")
    return "---" + "".join(keys) + "---" + body


def discard(folder):
    """Remove a folder of ours, even when a skill was copied into it with read-only folders."""
    for root, _, _ in os.walk(folder):
        try:
            os.chmod(root, 0o700)
        except OSError:
            pass  # a session's thread removed it first
    shutil.rmtree(folder, ignore_errors=True)


def contents(folder):
    """Every file below the folder, to tell later whether something changed one. Compiled Python is not counted."""
    found = {}
    for root, folders, files in os.walk(folder):
        for name in files + [f for f in folders if os.path.islink(os.path.join(root, f))]:
            path = pathlib.Path(root, name)
            if "__pycache__" not in path.parts:
                found[str(path.relative_to(folder))] = (os.readlink(path) if path.is_symlink() else
                                                        path.read_bytes() if path.is_file() else "not a file")
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--skill", required=True, help="<plugin>:<name> for a plugin skill, or a bare user-level name")
    ap.add_argument("--eval-set")
    ap.add_argument("--mid-task-set", help="measure against mid-task context instead of user queries")
    ap.add_argument("--description", help="candidate description to score instead of the installed one")
    ap.add_argument("--as-name", help="candidate NAME to score: the skill is parked and re-installed under this "
                                      "name for the run, so only the name (and --description, if given) varies")
    ap.add_argument("--model", default="sonnet")
    ap.add_argument("--runs", type=int, default=2)
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--timeout", type=int, default=180)
    ap.add_argument("--control", default="__auto__", help="positive-control query; __auto__ picks the first should_trigger item")
    a = ap.parse_args()

    if not (a.eval_set or a.mid_task_set):
        ap.error("pass --eval-set, --mid-task-set, or both")
    if a.description is not None and not a.description.strip():
        # An empty candidate would score the installed text and read as "just as good".
        ap.error("--description is empty (did the search for it find nothing?)")
    if a.as_name is not None and not a.as_name.strip():
        ap.error("--as-name is empty")
    if a.description and "\n" in a.description.strip():
        # Two lines break the frontmatter, the skill silently fails to load, and every
        # query then scores as a non-trigger.
        ap.error("--description must be one line (did a search match more than the frontmatter?)")

    if a.description and re.fullmatch(r"[>|][-+0-9]*", a.description.strip()):
        ap.error("--description is only the mark of a folded description; pass its text on one line")

    eval_set = json.loads(pathlib.Path(a.eval_set).read_text()) if a.eval_set else []
    mid_set = json.loads(pathlib.Path(a.mid_task_set).read_text()) if a.mid_task_set else []
    control = a.control
    if control == "__auto__" and eval_set:
        control = next(i["query"] for i in eval_set if i["should_trigger"])

    live = resolve_live(a.skill)
    # One run at a time for all skills beside this one, and beside the folder it may be a link to.
    # A second run would back up the first one's candidate as the original, and put that back.
    # The locks end with this process.
    for place in {live.parent.resolve(), live.resolve().parent}:
        if not place.is_dir():
            sys.exit(f"trigger_eval: no SKILL.md at {live}")
        try:
            fcntl.flock(os.open(place, os.O_RDONLY), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            sys.exit(f"trigger_eval: another run is testing a skill in {place}; wait for it to end")
    # The installed skill is set aside by renaming it, never copied and deleted, so it comes back
    # exactly as it was, a link included. The folder for it is outside skills/, where nothing
    # loads it, and on the same disk. Whether it has to be put back is read from the disk.
    home = live.parent.resolve().parent
    for left in home.glob(".trigger-eval-*/original"):
        sys.exit(f"trigger_eval: a run that was cut off left the installed skill at {left}; "
                 "move it back to its place, then remove that folder")
    if not (live / "SKILL.md").is_file():
        sys.exit(f"trigger_eval: no SKILL.md at {live}")
    target, staged = a.skill, live
    if a.as_name:
        target = (a.skill.split(":")[0] + ":" if ":" in a.skill else "") + a.as_name
        staged = live.parent / a.as_name
        if os.path.lexists(staged):
            sys.exit(f"trigger_eval: {staged} already exists — a candidate name must be unused")
    raw = (live / "SKILL.md").read_bytes()
    hold = work = original = None
    swapping = False
    made_with = {}   # the candidate's files as they were installed

    def put_back():
        """Undo the swap. False when the installed skill had not been moved yet."""
        if not swapping or os.path.lexists(hold / "candidate") and not os.path.lexists(original):
            return False
        hold.mkdir(exist_ok=True)  # something may have removed it, with the original in it
        if staged != live and os.path.lexists(live) and (os.path.lexists(original) or not same()):
            os.rename(live, hold / "stray")  # something made a new folder at the old name
        if os.path.lexists(original):
            if os.path.lexists(staged):
                os.rename(staged, hold / "used")
            os.rename(original, live)
        elif not same():
            # The original is gone. The candidate differs from it in SKILL.md only.
            if staged != live and os.path.lexists(staged):
                os.rename(staged, live)
            live.mkdir(exist_ok=True)
            if os.path.lexists(live / "SKILL.md"):
                (hold / "edited").mkdir(exist_ok=True)
                os.rename(live / "SKILL.md", hold / "edited" / "SKILL.md")
            (live / "SKILL.md").write_bytes(raw)
            print(f"trigger_eval: the installed skill had been removed; made {live} again from the "
                  "candidate's files", file=sys.stderr)
        elif staged != live and os.path.lexists(staged):
            os.rename(staged, hold / "used")  # someone else had put the original back
        return True

    def same():
        return (live / "SKILL.md").is_file() and (live / "SKILL.md").read_bytes() == raw

    def kept():
        """What the run must not delete, read from the disk, since a signal can start the cleanup again."""
        notes, used, edited = [], hold / "used", hold / "edited"
        if os.path.lexists(hold / "stray"):
            notes.append(f"a folder that appeared at {live} during the run is now {hold / 'stray'}")
        try:
            changed = [used] if os.path.lexists(used) and contents(used) != made_with else []
        except OSError:
            changed = [used]
        try:
            # The original was lost, and all files but SKILL.md are back in place.
            if os.path.lexists(edited) and contents(edited)["SKILL.md"] != made_with["SKILL.md"]:
                changed.append(edited)
        except (OSError, KeyError):
            changed.append(edited)
        for copy in changed:
            notes.append(f"files of the skill were changed during the run; the changed copy is {copy}")
        return notes

    def cleanup():
        """Put the installed skill back, and trust it only once its SKILL.md is the old one."""
        trouble = ""
        if hold:
            try:
                trouble = "its SKILL.md is not the old one" if put_back() and not same() else ""
            except OSError as e:
                trouble = str(e)
            notes = kept()  # only now: a file that cannot be read must not stop the restore
            if trouble:
                print(f"trigger_eval: RESTORE FAILED for {live}: {trouble}. Look in {hold}", file=sys.stderr)
            elif not notes:
                for done in (hold / "used", hold / "edited"):
                    if os.path.lexists(done):  # half deleted, it would read as changed after a signal
                        os.rename(done, hold / f"{done.name}-done")
                discard(hold)
            for note in notes:
                print(f"trigger_eval: {note}", file=sys.stderr)
        if work:
            discard(work)
        return not trouble

    def killed(signum, _frame):
        # `finally` does not run on a signal, and unwinding would wait for every
        # running query, so restore here and leave at once.
        global STOPPING
        for s in SIGNALS:
            signal.signal(s, signal.SIG_IGN)
        try:
            STOPPING = True
            STARTING.acquire()  # a session that was starting is in CHILDREN now, and no other can start
            for p in list(CHILDREN):
                stop_session(p)
            cleanup()
        finally:
            os._exit(128 + signum)

    for s in SIGNALS:
        signal.signal(s, killed)
    try:
        # Sessions work somewhere else, so that none comes upon the installed skill.
        work = tempfile.mkdtemp(prefix="trigger-eval-work-")
        if a.description or a.as_name:
            made = pathlib.Path(tempfile.mkdtemp(prefix=".trigger-eval-", dir=home))
            original = made / "original"
            hold = made
            # Copy the whole skill, not just SKILL.md, so a body that names its own
            # scripts still resolves under the candidate name.
            candidate = hold / "candidate"
            linked = os.path.islink(live)
            shutil.copytree(live, candidate, symlinks=not linked, ignore_dangling_symlinks=linked)
            os.chmod(candidate, 0o755)
            (candidate / "SKILL.md").unlink()  # it may be a link to a file that is not ours
            (candidate / "SKILL.md").write_text(
                candidate_text(raw.decode().replace("\r\n", "\n"), target.split(":")[-1], a.description))
            made_with.update(contents(candidate))
            swapping = True
            os.rename(live, original)
            os.rename(candidate, staged)

        cwd = os.path.join(work, "cwd")
        os.mkdir(cwd)
        out = {"skill": target, "renamed_from": a.skill if a.as_name else None,
               "description_source": "candidate" if a.description else "installed"}

        if mid_set:
            # MANDATORY detector control, and the whole reason an all-negative
            # mid-task result can be believed. The expected finding in this mode is
            # "the description never fires", which is indistinguishable from "the
            # harness cannot see a mid-task invocation" — so one item must force the
            # invocation explicitly. It tests the DETECTOR, not the description:
            # its task names the skill outright, so a correct description is not
            # required to pass it and a broken detector cannot.
            det = next((i for i in mid_set if i.get("detector_control")), None)
            if det is None:
                print(json.dumps({"instrument": "FAILURE",
                                  "note": "mid-task set has no item marked detector_control:true — "
                                          "without it an all-negative result cannot be told from a blind harness"}, indent=1))
                return 2
            dres = twice(run_mid_task, det, target, a.model, a.timeout, work)
            if not any(r["outcome"] in ("routed", "routed-early") for r in dres):
                print(json.dumps({"instrument": "FAILURE", "mode": "mid-task",
                                  "detector_control": det["task"][:200],
                                  "detector_runs": dres,
                                  "note": "every control session failed, such as at a usage limit — nothing was measured"
                                          if all(r["outcome"] == "unmeasured" for r in dres) else
                                          "the detector control did not produce a routed outcome, so this run "
                                          "cannot distinguish a description that never fires from a harness that "
                                          "cannot see it firing — no results reported"}, indent=1))
                return 2
            out["mid_task_instrument"] = "OK (detector control routed)"
            scoreable = [i for i in mid_set if not i.get("detector_control")]
            mres = evaluate_mid_task(target, scoreable, a.model, a.runs, a.workers, a.timeout, work)
            ms = [r for r in mres if r["pass"] is not None]
            out["mid_task"] = {
                "summary": {"total": len(mres), "scored": len(ms),
                            "passed": sum(1 for r in ms if r["pass"]),
                            "failed": sum(1 for r in ms if not r["pass"]),
                            "unscorable": len(mres) - len(ms)},
                "results": mres,
                "reading": "passed = the model routed to the skill OR ran a further probe after the empty "
                           "result. `controlled` is a proxy reported with its tool sequence and answer — "
                           "read them; a run that merely CLAIMS it verified scores bare.",
            }

        if eval_set:
            ctrl = twice(run_query, control, target, a.model, a.timeout, cwd)
            if not any(c is True for c in ctrl):
                print(json.dumps({"instrument": "FAILURE", "control_query": control,
                                  "control_runs": ctrl,
                                  "note": "every control session failed, such as at a usage limit — nothing was measured"
                                          if all(c is None for c in ctrl) else
                                          "control did not trigger — results would be meaningless"}, indent=1))
                return 2
            results = evaluate(target, eval_set, a.model, a.runs, a.workers, a.timeout, cwd)
            scored = [r for r in results if r["pass"] is not None]
            out["instrument"] = "OK (positive control triggered)"
            out["prompt_mode"] = {
                "summary": {"total": len(results), "scored": len(scored),
                            "passed": sum(1 for r in scored if r["pass"]),
                            "failed": sum(1 for r in scored if not r["pass"]),
                            "unscorable": len(results) - len(scored)},
                "results": results}

        print(json.dumps(out, indent=1))
        return 0
    except BadSession as e:
        print(json.dumps({"instrument": "FAILURE", "note": f"{e}; nothing was scored"}, indent=1))
        return 2
    finally:
        if not cleanup():
            sys.exit(1)


if __name__ == "__main__":
    sys.exit(main())
