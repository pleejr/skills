"""Combine a host and its readers into cards, and carry one answer back."""
import json
import re
import threading
import time
from datetime import datetime

from .cards import parse
from .model import BLOCKED, WAITING, HostError

ORDER = {"decision": 0, "blocked": 1, "action": 2, "idle": 3}
LIMIT = 4000


class Refused(Exception):
    """The answer was not sent. status is the HTTP code for the reason."""

    def __init__(self, status, reason):
        super().__init__(reason)
        self.status = status


class Board:
    def __init__(self, host, readers, log, confirm_seconds=6):
        self.host, self.readers, self.log = host, readers, log
        self.confirm_seconds = confirm_seconds
        self._answered = {}
        self._sending = threading.Lock()

    def _card(self, session):
        reader = self.readers.get(session.agent)
        if reader is None or not reader.exists(session.native_id):
            return None
        base = {"session": session.id, "label": session.label, "topic": session.topic}
        message = reader.last_message(session.native_id)
        if session.state == BLOCKED:
            return {**base, "message": "", "at": message.at if message else "", "kind": "blocked",
                    "question": "Waiting on a permission prompt", "context": "", "options": [],
                    "standing": [], "hardStop": False}
        if session.state != WAITING or message is None or self._answered.get(session.id) == message.id:
            return None
        return {**base, "message": message.id, "at": message.at, **parse(message.text)}

    def cards(self):
        sessions = self.host.sessions()
        unreadable = [s.label for s in sessions
                      if s.agent not in self.readers or not self.readers[s.agent].exists(s.native_id)]
        cards = [card for card in map(self._card, sessions) if card]
        cards.sort(key=lambda c: (ORDER[c["kind"]], c["at"]))
        return {"cards": cards, "open": len(sessions), "unreadable": unreadable}

    def answer(self, session_id, message_id, text):
        text = text.strip()
        if not 0 < len(text) <= LIMIT or re.search(r"[\x00-\x08\x0b-\x1f\x7f]", text):
            raise Refused(400, f"Write an answer of 1 to {LIMIT} characters.")
        with self._sending:
            session = next((s for s in self.host.sessions() if s.id == session_id), None)
            card = session and self._card(session)
            # The session may have moved on since the page drew this card.
            if not card or card["kind"] == "blocked" or card["message"] != message_id:
                raise Refused(409, "This session moved on. Read its card again before you answer.")
            # The prefix also stops a leading "/" or "-" from being read as a command or a flag.
            sent = f"My answer: {text}"
            try:
                self.host.send(session_id, sent)
            except HostError as error:
                self._record(session, message_id, sent, "failed")
                raise Refused(502, str(error)) from error
            self._answered[session_id] = message_id
            arrived = self._arrived(session, message_id)
            self._record(session, message_id, sent, "arrived" if arrived else "unconfirmed")
            return arrived

    def _arrived(self, session, message_id):
        reader, deadline = self.readers[session.agent], time.monotonic() + self.confirm_seconds
        while time.monotonic() < deadline:
            message = reader.last_message(session.native_id)
            if message is None or message.id != message_id:
                return True
            time.sleep(0.2)
        return False

    def _record(self, session, message_id, text, outcome):
        line = {"at": datetime.now().astimezone().isoformat(timespec="seconds"), "session": session.native_id,
                "label": session.label, "message": message_id, "text": text, "outcome": outcome}
        with self.log.open("a", encoding="utf-8") as file:
            file.write(json.dumps(line, ensure_ascii=False) + "\n")
