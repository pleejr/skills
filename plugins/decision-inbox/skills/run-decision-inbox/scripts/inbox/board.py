"""Combine a host and its readers into cards, and carry one answer back."""
import json
import re
import sys
import threading
import time
from datetime import datetime

from .cards import parse
from .model import BLOCKED, EXIT, WAITING, HostError, HostUnsure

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
        self._answered, self._unconfirmed = {}, {}
        self._sending = threading.Lock()

    def _card(self, session):
        reader = self.readers.get(session.agent)
        if reader is None or not reader.exists(session.native_id):
            return None
        base = {"session": session.id, "label": session.label, "topic": session.topic}
        if session.state not in (WAITING, BLOCKED):
            return None
        message = reader.last_message(session.native_id)
        if session.state == BLOCKED or message and message.dialog:
            return {**base, "message": "", "at": message.at if message else "", "kind": "blocked",
                    "question": "Waiting on a prompt in its terminal", "context": "", "options": [],
                    "standing": [], "hardStop": False, "unconfirmed": False, "closing": None}
        if message is None or self._answered.get(session.id) == message.id:
            return None
        step = reader.closing_step(message.text)
        return {**base, "message": message.id, "at": message.at, **parse(message.text),
                "closing": step and step[0],
                "unconfirmed": self._unconfirmed.get(session.id) == message.id}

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
        # The prefix also stops a leading "/" or "-" from being read as a command or a flag.
        return self._deliver(session_id, message_id, lambda session: f"My answer: {text}")

    def close(self, session_id, message_id, step):
        """Run the closing step the card offered: distill first, and exit only once that is done."""
        def command(session):
            reader = self.readers[session.agent]
            message = reader.last_message(session.native_id)
            offered = message and message.id == message_id and reader.closing_step(message.text)
            if not offered or offered[0] != step:
                raise Refused(409, "This session moved on. Read its card again first.")
            return offered[1]
        return self._deliver(session_id, message_id, command, leaves=step == EXIT)

    def _deliver(self, session_id, message_id, compose, leaves=False):
        with self._sending:
            session = next((s for s in self.host.sessions() if s.id == session_id), None)
            card = session and self._card(session)
            # The session may have moved on since the page drew this card.
            if not card or card["kind"] == "blocked" or card["message"] != message_id:
                raise Refused(409, "This session moved on. Read its card again before you answer.")
            sent = compose(session)
            bookmark = self.readers[session.agent].bookmark(session.native_id)
            try:
                # Written first, so nothing is ever sent without a trace.
                self._record(session, message_id, sent, "sending")
            except OSError as error:
                raise Refused(500, f"Nothing was sent, because the log cannot be written: {error}") from error
            unclear = ""
            try:
                self.host.send(session_id, sent)
            except HostUnsure as error:
                unclear = f": {error}"  # It may have gone in, so look for it as usual.
            except HostError as error:
                self._outcome(session, message_id, sent, "failed")
                raise Refused(502, f"Nothing was sent. {error}") from error
            arrived = self._gone(session) if leaves else self._arrived(session, bookmark, sent)
            # An unconfirmed card stays, since the session may still be waiting.
            if arrived:
                self._unconfirmed.pop(session_id, None)
            if not (arrived and leaves):  # A conversation resumed here later is waiting again.
                (self._answered if arrived else self._unconfirmed)[session_id] = message_id
            self._outcome(session, message_id, sent, "arrived" if arrived else "unconfirmed" + unclear)
            return arrived

    def _arrived(self, session, bookmark, sent):
        reader, deadline = self.readers[session.agent], time.monotonic() + self.confirm_seconds
        while time.monotonic() < deadline:
            if reader.has_prompt(session.native_id, bookmark, sent):
                return True
            time.sleep(0.2)
        return False

    def _gone(self, session):
        """An exit is recorded nowhere, so it is confirmed by the session leaving the host."""
        deadline = time.monotonic() + self.confirm_seconds
        while time.monotonic() < deadline:
            try:
                if (session.id, session.native_id) not in {(s.id, s.native_id) for s in self.host.sessions()}:
                    return True
            except HostError:
                pass  # An unreadable list proves nothing.
            time.sleep(0.2)
        return False

    def _outcome(self, *line):
        try:
            self._record(*line)
        except OSError as error:  # The answer is already out, so its result still has to be shown.
            print(f"The outcome was not logged: {error}", file=sys.stderr)

    def _record(self, session, message_id, text, outcome):
        line = {"at": datetime.now().astimezone().isoformat(timespec="seconds"), "session": session.native_id,
                "label": session.label, "message": message_id, "text": text, "outcome": outcome}
        with self.log.open("a", encoding="utf-8") as file:
            file.write(json.dumps(line, ensure_ascii=False) + "\n")
