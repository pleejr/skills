"""The types every adapter speaks. Nothing here names a host or an agent product.

A HOST knows which sessions are open and can type into one (see hosts/).
A READER knows how one agent product stores its conversation (see agents/).
The board only ever combines the two, so replacing either leaves the page alone.
"""
from dataclasses import dataclass

WORKING, WAITING, BLOCKED, UNKNOWN = "working", "waiting", "blocked", "unknown"
DISTILL, EXIT = "distill", "exit"


class HostError(Exception):
    """The host refused or failed. The message is shown to the person."""


class HostUnsure(HostError):
    """The host failed in a way that leaves it open whether the text went in."""


@dataclass(frozen=True)
class Session:
    id: str         # what the host needs to address this session
    agent: str      # which reader to use, such as "claude"
    native_id: str  # the agent's own id for the conversation
    label: str
    topic: str
    state: str      # WORKING, WAITING, BLOCKED or UNKNOWN


@dataclass(frozen=True)
class Message:
    id: str   # changes whenever the session says something new
    text: str
    at: str   # ISO time
    dialog: bool = False  # a question or approval is open, so typed text would land in it


class Host:
    def sessions(self):
        raise NotImplementedError

    def send(self, session_id, text):
        """Type text into the session as its next prompt."""
        raise NotImplementedError

    def focus(self, session_id):
        raise NotImplementedError


class Reader:
    def exists(self, native_id):
        raise NotImplementedError

    def last_message(self, native_id):
        """The closing message, or None when the last word was the person's."""
        raise NotImplementedError

    def bookmark(self, native_id):
        """Where the conversation ends now, for has_prompt."""
        raise NotImplementedError

    def has_prompt(self, native_id, bookmark, text):
        """Whether the person's prompt text, or slash command, was recorded after the bookmark."""
        raise NotImplementedError

    def closing_step(self, text):
        """The (DISTILL or EXIT, command to type) that closes a session whose last message is text, or None."""
        return None
