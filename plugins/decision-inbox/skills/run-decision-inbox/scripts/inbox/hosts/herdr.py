"""Herdr: sessions live in terminal panes and take a prompt through its CLI."""
import json
import shutil
import subprocess

from ..model import BLOCKED, UNKNOWN, WAITING, WORKING, Host, HostError, HostUnsure, Session

STATES = {"working": WORKING, "idle": WAITING, "done": WAITING, "blocked": BLOCKED}
# The refusals that come before any input. After any other failure the text may be in.
NOT_SENT = ("agent_blocked", "agent_not_found")


class Herdr(Host):
    def __init__(self, run=subprocess.run):
        self._run = run

    def _call(self, *args):
        binary = shutil.which("herdr") or "herdr"
        try:
            done = self._run([binary, *args], stdin=subprocess.DEVNULL, capture_output=True,
                             text=True, timeout=15)
        except subprocess.TimeoutExpired as error:
            raise HostUnsure("herdr did not answer in time") from error
        except OSError as error:
            raise HostError(f"herdr could not run: {error}") from error
        reply = {}
        for stream in (done.stdout, done.stderr):
            try:
                reply = json.loads(stream)
                break
            except ValueError:
                continue
        failure = reply.get("error") if isinstance(reply, dict) else None
        if failure:
            kind = HostError if failure.get("code") in NOT_SENT else HostUnsure
            raise kind(f"herdr: {failure.get('message') or failure.get('code')}")
        if done.returncode:
            raise HostUnsure(f"herdr exited {done.returncode}: {(done.stderr or done.stdout).strip()[:300]}")
        return reply.get("result", {}) if isinstance(reply, dict) else {}

    def _list(self, noun, key):
        found = self._call(noun, "list").get(key)
        if found is None:  # An unreadable reply must not look like an empty inbox.
            raise HostError(f"herdr {noun} list gave no {key}")
        return found

    def sessions(self):
        spaces = {w["workspace_id"]: w for w in self._list("workspace", "workspaces")}
        found = []
        for agent in self._list("agent", "agents"):
            native = (agent.get("agent_session") or {}).get("value")
            if not native or not agent.get("pane_id"):
                continue
            space = spaces.get(agent.get("workspace_id"), {})
            found.append(Session(
                id=agent["pane_id"], agent=agent.get("agent", ""), native_id=native,
                label=space.get("label") or agent.get("name") or agent["pane_id"],
                topic=(space.get("tokens") or {}).get("topic") or agent.get("terminal_title_stripped") or "",
                state=STATES.get(agent.get("agent_status"), UNKNOWN)))
        return found

    def send(self, session_id, text):
        self._call("agent", "prompt", session_id, text)

    def focus(self, session_id):
        self._call("agent", "focus", session_id)
