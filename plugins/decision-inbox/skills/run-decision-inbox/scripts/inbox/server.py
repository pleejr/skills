"""Serve the page and a small JSON API to this computer only."""
import hashlib
import hmac
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from .board import Refused
from .model import HostError

HERE = Path(__file__).resolve().parent
PAGE = (HERE / "page.html").read_text(encoding="utf-8")  # Kept, since an update can delete this folder.


def version():
    """Changes with the code, so that start can replace a server left over from before an update."""
    files = sorted([*HERE.rglob("*.py"), HERE / "page.html"])
    return "decision-inbox " + hashlib.sha256(b"\0".join(f.read_bytes() for f in files)).hexdigest()[:16]


VERSION = version()
POLICY = ("default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
          "connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")


class Handler(BaseHTTPRequestHandler):
    board = token = None

    def log_message(self, *args):
        pass

    def reply(self, status, body, kind="application/json"):
        body = (body if isinstance(body, str) else json.dumps(body)).encode()
        self.send_response(status)
        for name, value in {"Content-Type": kind + "; charset=utf-8", "Content-Length": str(len(body)),
                            "Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
                            "X-Content-Type-Options": "nosniff", "Content-Security-Policy": POLICY}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def part(self):
        """The path after the secret, or None. The Host check stops DNS rebinding."""
        host = self.headers.get("Host", "").rsplit(":", 1)[0]
        _, token, *rest = self.path.split("/", 2) + [""]
        if host not in ("127.0.0.1", "localhost") or not hmac.compare_digest(token.encode(), self.token.encode()):
            return None
        return rest[0]

    def do_GET(self):
        part = self.part()
        if part == "":
            return self.reply(200, PAGE, "text/html")
        if part == "ping":
            return self.reply(200, VERSION, "text/plain")
        if part != "cards":
            return self.reply(404, {"error": "Not found"})
        try:
            self.reply(200, self.board.cards())
        except HostError as error:
            self.reply(503, {"error": str(error)})

    def do_POST(self):
        part = self.part()
        if part not in ("answer", "close", "focus", "stop"):
            return self.reply(404, {"error": "Not found"})
        if (self.headers.get("Origin") != "http://" + self.headers.get("Host", "")
                or self.headers.get("Content-Type") != "application/json"):
            return self.reply(403, {"error": "Reload the page first."})
        if part == "stop":
            self.reply(200, {"stopped": True})
            return threading.Thread(target=self.server.shutdown).start()
        try:
            size = int(self.headers.get("Content-Length", ""))
            if not 0 < size <= 50_000:
                raise ValueError
            data = json.loads(self.rfile.read(size))
            names = {"answer": ("session", "message", "text"), "close": ("session", "message", "step")}
            fields = [data[k] for k in names.get(part, ("session",))]
            if not all(isinstance(f, str) for f in fields):
                raise ValueError
        except (ValueError, KeyError, TypeError):
            return self.reply(400, {"error": "That request could not be read."})
        try:
            if part == "answer":
                return self.reply(200, {"arrived": self.board.answer(*fields)})
            if part == "close":
                return self.reply(200, {"arrived": self.board.close(*fields)})
            if fields[0] not in {s.id for s in self.board.host.sessions()}:
                return self.reply(409, {"error": "That session is gone."})
            self.board.host.focus(fields[0])
            self.reply(200, {"focused": True})
        except Refused as error:
            self.reply(error.status, {"error": str(error)})
        except HostError as error:
            self.reply(502, {"error": str(error)})


def bind(board, token, port):
    handler = type("BoundHandler", (Handler,), {"board": board, "token": token})
    try:
        return ThreadingHTTPServer(("127.0.0.1", port), handler)
    except OSError:  # Something else took the old port.
        return ThreadingHTTPServer(("127.0.0.1", 0), handler)
