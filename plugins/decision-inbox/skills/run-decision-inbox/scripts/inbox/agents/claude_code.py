"""Claude Code: one JSON line per event in <config>/projects/<folder>/<session>.jsonl."""
import json
import os
import re
from pathlib import Path

from ..model import Message, Reader

CHUNK = 512 * 1024
# Recorded as "user", but written by the harness: slash commands, "!" commands and notices.
HARNESS = re.compile(r"\s*<(?:command-|local-command-|bash-|task-notification|system-reminder)")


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


class ClaudeCode(Reader):
    def __init__(self, config=None):
        self.projects = Path(config or os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "projects"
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
                    typed = person_text(json.loads(line))
                except ValueError:
                    continue
                if typed and wanted == " ".join(PASTED.sub(" ", typed).split()):
                    return True
        return False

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
        parts, first, returned = [], None, False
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
            if isinstance(content, list) and any(b.get("type") == "tool_result" for b in content):
                returned = True
            if kind == "assistant":
                if not first and not returned and isinstance(content, list) \
                        and any(b.get("type") == "tool_use" for b in content):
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
