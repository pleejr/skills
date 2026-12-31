"""Claude Code: one JSON line per event in <config>/projects/<folder>/<session>.jsonl."""
import json
import os
import re
from pathlib import Path

from ..cards import fences
from ..model import DISTILL, EXIT, Message, Reader

CHUNK = 512 * 1024
# Recorded as "user", but written by the harness: slash commands, "!" commands and notices.
HARNESS = re.compile(r"\s*<(?:command-|local-command-|bash-|task-notification|system-reminder)")
COMMAND = re.compile(r"<command-name>(.*?)</command-name>(?:\s*<command-args>(.*?)</command-args>)?", re.S)
# The verdict that ends wiki-engine's distill skill, in that skill's own form. Sessions that only
# paused write "SAFE TO CLOSE:", and a quoted, listed, or fenced verdict is about another session.
DISTILLED = re.compile(r"^(?:\*\*)?SAFE TO CLOSE(?:\*\*)?\s*[—–-]", re.M)
NOT_DISTILLED = re.compile(r"^[\s*>`-]*NOT SAFE TO CLOSE\b", re.M)
PASTED = re.compile(r"</?pasted_content[^>]*>")


def person_text(entry):
    """What the person typed, or None when this entry is not their prompt."""
    if (entry.get("type") != "user" or entry.get("isSidechain") or entry.get("isMeta")
            or entry.get("isCompactSummary")):
        return None
    content = (entry.get("message") or {}).get("content")
    if isinstance(content, list):
        if any(b.get("type") == "tool_result" for b in content):
            return None
        content = "\n".join(b.get("text", "") for b in content if b.get("type") == "text")
    return None if HARNESS.match(content or "") else (content or "")


def command_text(entry):
    """The slash command the person ran, with its arguments, or None."""
    content = (entry.get("message") or {}).get("content")
    if entry.get("type") != "user" or entry.get("isSidechain") or entry.get("isMeta") or not isinstance(content, str):
        return None
    found = HARNESS.match(content) and COMMAND.search(content)
    return f"{found[1]} {found[2] or ''}".strip() if found else None


class ClaudeCode(Reader):
    def __init__(self, config=None):
        config = Path(config or os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
        self.projects, self.plugins = config / "projects", config / "plugins" / "installed_plugins.json"
        self._paths, self._seen = {}, {}

    def _path(self, native_id):
        if not re.fullmatch(r"[0-9A-Za-z-]+", native_id):
            return None
        path = self._paths.get(native_id)
        if path is None or not path.exists():
            path = next(self.projects.glob(f"*/{native_id}.jsonl"), None)
            self._paths[native_id] = path
        return path

    def exists(self, native_id):
        return self._path(native_id) is not None

    def last_message(self, native_id):
        path = self._path(native_id)
        if path is None:
            return None
        stat = path.stat()
        key = (stat.st_size, stat.st_mtime_ns)
        if self._seen.get(native_id, (None,))[0] != key:
            self._seen[native_id] = (key, self._read(path, stat.st_size))
        return self._seen[native_id][1]

    def bookmark(self, native_id):
        return self._path(native_id).stat().st_size

    def has_prompt(self, native_id, bookmark, text):
        # The whole prompt, since text left in the prompt box would have changed the answer.
        wanted = " ".join(text.split())
        with self._path(native_id).open("rb") as file:
            file.seek(bookmark)
            for line in file:
                try:
                    entry = json.loads(line)
                    typed = person_text(entry) or command_text(entry)
                except ValueError:
                    continue
                if typed and wanted == " ".join(PASTED.sub(" ", typed).split()):
                    return True
        return False

    def closing_step(self, text):
        quoted = fences(text)
        if not NOT_DISTILLED.search(text) and any(
                not any(a <= m.start() < b for a, b in quoted) for m in DISTILLED.finditer(text)):
            return EXIT, "/exit"
        try:
            installed = '"wiki-engine@' in self.plugins.read_text(encoding="utf-8")
        except OSError:
            installed = False
        return (DISTILL, "/wiki-engine:distill") if installed else None

    def _read(self, path, size):
        """Read back from the end, further only when the answer is not there yet."""
        span = CHUNK
        while True:
            with path.open("rb") as file:
                file.seek(max(0, size - span))
                lines = file.read(size).split(b"\n")
            if span < size:
                lines = lines[1:]  # The first line is cut.
            found, message = self._scan(lines, whole=span >= size)
            if found or span >= size:
                return message
            span *= 4

    @staticmethod
    def _scan(lines, whole):
        """(True, message or None) once the last turn is settled, (False, None) to read further."""
        parts, first, returned = [], None, set()
        for line in reversed(lines):
            if b'"assistant"' not in line and b'"user"' not in line:
                continue
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            kind = entry.get("type")
            if kind not in ("assistant", "user") or entry.get("isSidechain"):
                continue
            message = entry.get("message") or {}
            content = message.get("content")
            blocks = content if isinstance(content, list) else []
            returned.update(b.get("tool_use_id") for b in blocks if b.get("type") == "tool_result")
            if kind == "assistant":
                if not first and any(b.get("type") == "tool_use" and b.get("id") not in returned for b in blocks):
                    return True, Message(entry.get("uuid", ""), "", entry.get("timestamp", ""), dialog=True)
                text = "".join(b.get("text", "") for b in content if b.get("type") == "text") \
                    if isinstance(content, list) else (content or "")
                if first and message.get("id") != first["message"].get("id"):
                    break
                if text.strip():
                    first = first or entry
                    parts.append(text)
            elif first:
                break
            elif person_text(entry) is None:
                continue
            else:
                return True, None  # The person spoke last, so nothing is waiting on them.
        else:
            if not first or not whole:  # The message may start further back.
                return False, None
        return True, Message(first.get("uuid", ""), "\n\n".join(reversed(parts)).strip(), first.get("timestamp", ""))
