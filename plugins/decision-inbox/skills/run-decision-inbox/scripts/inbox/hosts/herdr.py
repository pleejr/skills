"""Herdr: sessions live in terminal panes and take a prompt through its CLI."""
import json
import shutil
import subprocess

from ..model import BLOCKED, UNKNOWN, WAITING, WORKING, Host, HostError, HostTimeout, Session

STATES = {"working": WORKING, "idle": WAITING, "done": WAITING, "blocked": BLOCKED}


class Herdr(Host):
    def __init__(self, run=subprocess.run):
        self._run = run

    def _call(self, *args):
        binary = shutil.which("herdr") or "herdr"
        try:
            done = self._run([binary, *args], stdin=subprocess.DEVNULL, capture_output=True,
                             text=True, timeout=15)
        except subprocess.TimeoutExpired as error:
            raise HostTimeout("herdr did not answer in time") from error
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
            raise HostError(f"herdr: {failure.get('message') or failure.get('code')}")
        if done.returncode:
            raise HostError(f"herdr exited {done.returncode}: {(done.stderr or done.stdout).strip()[:300]}")
        return reply.get("result", {})

    def sessions(self):
        spaces = {w["workspace_id"]: w for w in self._call("workspace", "list").get("workspaces", [])}
        found = []
        for agent in self._call("agent", "list").get("agents", []):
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
