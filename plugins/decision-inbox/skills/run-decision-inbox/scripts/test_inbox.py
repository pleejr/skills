#!/usr/bin/env python3
"""python3 test_inbox.py. Uses a fake host, so no session is touched."""
import http.client
import json
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path

from inbox.agents.claude_code import ClaudeCode
from inbox.board import Board, Refused
from inbox.cards import parse
from inbox.hosts.herdr import Herdr
from inbox.model import BLOCKED, WAITING, WORKING, Host, HostError, HostUnsure, Session
from inbox.server import bind

ASK = """Did the work.

- One fact.

**Decision:** Merge it now?

1. **Merge (recommended)**: ships today.
2. **Wait**: ships
   next week.

- **Autonomous**: I keep going.
- **Auto-ultra**: the same, without forks."""


def assistant(uuid, text, mid=None, **more):
    return {"type": "assistant", "uuid": uuid, "timestamp": "2027-01-01T00:00:00Z",
            "message": {"id": mid or uuid, "content": [{"type": "text", "text": text}]}, **more}


def user(text, **more):
    return {"type": "user", "message": {"content": text}, **more}


class FakeHost(Host):
    def __init__(self, on_send=None):
        self.state, self.sent, self.on_send, self.focused = WAITING, [], on_send, []

    def sessions(self):
        return [Session("p1", "claude", "abc", "SER-1", "Topic", self.state)]

    def send(self, session_id, text):
        self.sent.append((session_id, text))
        if self.on_send:
            self.on_send(text)

    def focus(self, session_id):
        self.focused.append(session_id)


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        (self.root / "projects" / "x").mkdir(parents=True)
        self.file = self.root / "projects" / "x" / "abc.jsonl"
        self.write(user("go"), assistant("m1", ASK))
        self.host = FakeHost(lambda text: self.add(user(text)))
        self.board = Board(self.host, {"claude": ClaudeCode(self.root)}, self.root / "log", confirm_seconds=0.5)

    def write(self, *entries):
        self.file.write_text("".join(json.dumps(e) + "\n" for e in entries))

    def add(self, *entries):
        with self.file.open("a") as file:
            file.write("".join(json.dumps(e) + "\n" for e in entries))


class Cards(unittest.TestCase):
    def test_decision(self):
        card = parse(ASK)
        self.assertEqual((card["kind"], card["question"]), ("decision", "Merge it now?"))
        self.assertEqual([o["title"] for o in card["options"]], ["Merge (recommended)", "Wait"])
        self.assertEqual(card["options"][1]["detail"], "ships next week.")
        self.assertEqual([o["title"] for o in card["standing"]], ["Autonomous", "Auto-ultra"])

    def test_quoted_decision_is_not_a_question(self):
        self.assertEqual(parse("Example:\n```\n**Decision:** Fake?\n```\nDone.")["kind"], "idle")

    def test_mention_in_a_sentence_is_not_a_question(self):
        self.assertEqual(parse("The **Decision:** block was removed.")["kind"], "idle")

    def test_option_numbers_match_the_session(self):
        card = parse("**Decision:** Which?\n1. **Merge**: now\n2. Wait a day\n3. **Close**")
        self.assertEqual([(o["mark"], o["title"]) for o in card["options"]],
                         [("1", "Merge"), ("2", "Wait a day"), ("3", "Close")])

    def test_later_steps_and_fences_are_not_options(self):
        card = parse("**Decision:** Go?\n1. **A**: x\n```\n1. echo\n```\n2. **B**: y\n\n**Actions:**\n1. Log in")
        self.assertEqual([o["title"] for o in card["options"]], ["A", "B"])
        self.assertIn("1. echo", card["context"])  # Not an option, but still shown.
        self.assertIn("1. Log in", card["context"])
        card = parse("**Decision:** Go?\n1. **A**: x\n2. **B**: y\n\n**Outside scope:**\n- **Pin**: stale")
        self.assertEqual([o["title"] for o in card["options"]], ["A", "B"])

    def test_a_closing_remark_is_not_part_of_an_option(self):
        card = parse("**Decision:** Go?\n\n1. **A**: keep\n\n   indented\n2. **B**: drop\n\nI recommend A.")
        self.assertEqual([o["detail"] for o in card["options"]], ["keep indented", "drop"])
        self.assertEqual(card["context"], "I recommend A.")

    def test_remarks_after_the_options(self):
        card = parse("**Decision:** Go?\n1. **A**: x\n   **Cost:** none\n2. **B**: y\n\nWhy A:\n- **Speed**: high\n"
                     "- **Autonomous**: on\n\n## Next steps\n1. Log in")
        self.assertEqual([o["title"] for o in card["options"]], ["A", "B"])
        self.assertEqual([o["title"] for o in card["standing"]], ["Autonomous"])
        for text in ("Speed", "Log in", "Why A"):
            self.assertIn(text, card["context"])

    def test_options_are_one_list(self):
        def titles(text):
            return [o["title"] for o in parse("**Decision:** Go?\n" + text)["options"]]
        self.assertEqual(titles("- **Both**: x\n- **One**: y\n\n1. **Import**: z\n2. **Clean**: w"), ["Both", "One"])
        self.assertEqual(titles("1. Merge\n2. Wait\n\nThen I will:\n1. Tag\n3. Close"), ["Merge", "Wait"])

    def test_a_table_or_second_paragraph_is_not_the_question(self):
        card = parse("**Decision:** Which?\n\nMore about it.\n| a | b |\n|---|---|\n\n1. **A**\n2. **Autonomous**\n3. **B**")
        self.assertEqual((card["question"], [o["title"] for o in card["options"]]), ("Which?", ["A", "B"]))
        self.assertIn("More about it.\n| a | b |", card["context"])

    def test_details_and_plain_bullets_are_kept(self):
        card = parse("**Decision:** Which?\n1. **Delete** .env\n2. **Keep** ...")
        self.assertEqual([o["detail"] for o in card["options"]], [".env", "..."])
        card = parse("**Decision:** Which?\n- Merge now\n- Wait")
        self.assertEqual((card["question"], card["context"]), ("Which?", "- Merge now\n- Wait"))

    def test_fences_close_only_on_their_own_mark(self):
        self.assertEqual(parse("````\n```\n**Decision:** Fake?\n```\n````")["kind"], "idle")
        self.assertEqual(parse("```echo hi```\n**Decision:** Real?")["kind"], "decision")

    def test_hard_stop_and_actions(self):
        self.assertTrue(parse("**Decision:** hard stop, which one?\n1. **A**: x\n2. **B**: y")["hardStop"])
        self.assertEqual(parse("Done.\n\n**Actions:**\n1. Run it")["kind"], "action")


class Reading(Case):
    def last(self):
        return ClaudeCode(self.root).last_message("abc")

    def test_ignores_subagents_tools_and_meta(self):
        self.add(assistant("s", "subagent", isSidechain=True), user("note", isMeta=True))
        self.assertEqual(self.last().id, "m1")

    def test_ignores_commands_and_notices(self):
        self.add(user("<command-name>/model</command-name>"), user("<local-command-stdout>x</local-command-stdout>"),
                 user("<bash-input>ls</bash-input>"), user("<task-notification>x"), user("Summary", isCompactSummary=True))
        self.assertEqual(self.last().id, "m1")

    def test_person_spoke_last(self):
        self.add(user("yes"))
        self.assertIsNone(self.last())

    def test_joins_one_message_split_over_lines(self):
        self.write(user("go"), assistant("a", "First.", "m"), assistant("b", "Second.", "m"))
        self.assertEqual(self.last().text, "First.\n\nSecond.")

    def test_long_tail_after_the_message(self):
        self.add(*[{"type": "system", "pad": "x" * 1000} for _ in range(1500)])
        self.assertEqual(self.last().id, "m1")

    def test_a_message_longer_than_one_read(self):
        self.write(user("go"), assistant("a", "First.", "m"), {"type": "system", "pad": "x" * 600_000},
                   assistant("b", "Second.", "m"))
        self.assertEqual(self.last().text, "First.\n\nSecond.")

    def test_only_the_exact_prompt_confirms(self):
        reader = ClaudeCode(self.root)
        self.add(user("half typed My answer: yes"))
        self.assertFalse(reader.has_prompt("abc", 0, "My answer: yes"))
        self.add(user('<pasted_content id="1">\nMy answer: yes\n</pasted_content id="1">'))
        self.assertTrue(reader.has_prompt("abc", 0, "My answer: yes"))

    def test_rejects_a_path_as_an_id(self):
        self.assertFalse(ClaudeCode(self.root).exists("../x/abc"))


class Answering(Case):
    def test_reaches_the_session_once(self):
        self.assertTrue(self.board.answer("p1", "m1", "/merge\nand  tidy"))
        self.assertEqual(self.host.sent, [("p1", "My answer: /merge\nand  tidy")])
        with self.assertRaises(Refused):
            self.board.answer("p1", "m1", "again")
        self.assertEqual(len(self.host.sent), 1)
        self.assertEqual(self.outcomes(), ["sending", "arrived"])

    def outcomes(self):
        return [json.loads(line)["outcome"] for line in (self.root / "log").read_text().splitlines()]

    def test_a_notice_is_not_an_arrival(self):
        self.host.on_send = lambda text: self.add(user("<task-notification>x"), assistant("m2", "Noted"))
        self.assertFalse(self.board.answer("p1", "m1", "yes"))

    def test_nothing_is_sent_without_a_log(self):
        self.board.log = self.root
        with self.assertRaises(Refused):
            self.board.answer("p1", "m1", "yes")
        self.assertEqual(self.host.sent, [])

    def test_an_unsure_host_is_unconfirmed(self):
        def late(text):
            raise HostUnsure("late")
        self.host.on_send = late
        self.assertFalse(self.board.answer("p1", "m1", "yes"))
        self.assertEqual(self.outcomes(), ["sending", "unconfirmed: late"])

    def test_stale_working_and_blocked_are_refused(self):
        self.add(user("typed in the terminal"), assistant("m2", "New question"))
        with self.assertRaises(Refused):
            self.board.answer("p1", "m1", "yes")
        for state in (WORKING, BLOCKED):
            self.host.state = state
            with self.assertRaises(Refused):
                self.board.answer("p1", "m2", "yes")
        self.assertEqual(self.host.sent, [])

    def test_unconfirmed_and_failed_are_reported(self):
        self.host.on_send = None
        self.assertFalse(self.board.answer("p1", "m1", "yes"))
        self.assertTrue(self.board.cards()["cards"][0]["unconfirmed"])

        def fail(text):
            raise HostError("no pane")
        self.host.on_send = fail
        self.add(user("x"), assistant("m2", "Q"))
        with self.assertRaises(Refused) as caught:
            self.board.answer("p1", "m2", "yes")
        self.assertEqual(caught.exception.status, 502)
        self.assertEqual(len(self.board.cards()["cards"]), 1)

    def test_an_open_dialog_takes_no_answer(self):
        ask = assistant("m2", "")
        ask["message"]["content"] = [{"type": "tool_use", "name": "AskUserQuestion", "input": {}}]
        self.add(user("go on"), ask)
        self.assertEqual(self.board.cards()["cards"][0]["kind"], "blocked")
        with self.assertRaises(Refused):
            self.board.answer("p1", "m2", "yes")
        self.assertEqual(self.host.sent, [])

    def test_a_dialog_beside_a_finished_tool(self):
        def tool(uuid, tool_id):
            entry = assistant(uuid, "", "m2")
            entry["message"]["content"] = [{"type": "tool_use", "id": tool_id}]
            return entry
        done = {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "bash"}]}}
        self.add(user("go on"), tool("a", "ask"), tool("b", "bash"), done)
        self.assertEqual(self.board.cards()["cards"][0]["kind"], "blocked")

    def distillable(self, text=ASK):
        (self.root / "plugins").mkdir(exist_ok=True)
        (self.root / "plugins" / "installed_plugins.json").write_text('{"plugins": {"wiki-engine@x": []}}')
        self.write(user("go"), assistant("m1", text))
        return self.board.cards()["cards"][0]["closing"]

    def test_exit_replaces_distill_only_after_the_verdict(self):
        self.assertIsNone(self.board.cards()["cards"][0]["closing"])  # No wiki-engine, no Distill.
        self.assertEqual(self.distillable(), "distill")
        for text in ("SAFE TO CLOSE — distilled 2 note(s).", "Done.\n\n**SAFE TO CLOSE — nothing outstanding.**",
                     "**SAFE TO CLOSE** — done."):
            self.assertEqual(self.distillable(text), "exit", text)
        for text in ("NOT SAFE TO CLOSE — 1 outstanding:", "It ends with `SAFE TO CLOSE` when done.",
                     "It printed:\n```\nSAFE TO CLOSE — distilled 2\n```\nStill to do: push.",
                     "**SAFE TO CLOSE**\n\n- PR #12 needs a merge.", "SAFE TO CLOSE - only after #12",
                     "SAFE TO CLOSE: I stopped SER-1, and the ticket is back in To Do.",
                     "> SAFE TO CLOSE — distilled 2\n\n3 PRs are open.", "- SAFE TO CLOSE - only after #12",
                     "SAFE TO CLOSE — was the old verdict.\nNOT SAFE TO CLOSE — 1 outstanding"):
            self.assertEqual(self.distillable(text), "distill", text)

    def test_distill_runs_the_command_and_is_confirmed(self):
        self.distillable()
        self.host.on_send = lambda text: self.add(user(
            f"<command-message>x</command-message>\n<command-name>{text}</command-name>"))
        self.assertTrue(self.board.close("p1", "m1", "distill"))
        self.assertEqual(self.host.sent, [("p1", "/wiki-engine:distill")])
        self.assertEqual(self.board.cards()["cards"], [])

    def test_exit_is_refused_before_distill_or_on_an_old_card(self):
        self.distillable()
        for message, step in (("m1", "exit"), ("old", "distill"), ("m1", "rm")):
            with self.assertRaises(Refused):
                self.board.close("p1", message, step)
        self.assertEqual(self.host.sent, [])

    def test_exit_is_confirmed_by_the_session_leaving(self):
        self.distillable("SAFE TO CLOSE — done.")
        self.host.on_send = None  # Claude Code records no entry for /exit.
        self.assertFalse(self.board.close("p1", "m1", "exit"))  # Still there, so not confirmed.
        self.assertTrue(self.board.cards()["cards"][0]["unconfirmed"])
        self.host.on_send = lambda text: setattr(self.host, "sessions", lambda: [])
        self.assertTrue(self.board.close("p1", "m1", "exit"))
        self.assertEqual(self.host.sent[-1], ("p1", "/exit"))
        del self.host.sessions  # The conversation is resumed in the same place.
        self.assertEqual(self.board.cards()["cards"][0]["closing"], "exit")
        self.assertFalse(self.board.cards()["cards"][0]["unconfirmed"])

    def test_blocked_card_offers_no_answer(self):
        self.host.state = BLOCKED
        self.assertEqual(self.board.cards()["cards"][0]["kind"], "blocked")


class HerdrCli(unittest.TestCase):
    def test_error_reply_raises(self):
        reply = '{"error":{"code":"agent_blocked","message":"agent is blocked"}}'
        host = Herdr(lambda *a, **k: subprocess.CompletedProcess(a, 1, "", reply))
        with self.assertRaisesRegex(HostError, "agent is blocked"):
            host.send("p1", "x")

    def test_other_failures_may_have_been_sent(self):
        for out, err in (("", '{"error":{"code":"timeout"}}'), ("", "broken pipe")):
            with self.assertRaises(HostUnsure):
                Herdr(lambda *a, **k: subprocess.CompletedProcess(a, 1, out, err)).send("p1", "x")

    def test_an_unreadable_list_is_not_empty(self):
        with self.assertRaises(HostError):
            Herdr(lambda *a, **k: subprocess.CompletedProcess(a, 0, "", "")).sessions()


class Http(Case):
    def setUp(self):
        super().setUp()
        self.server = bind(self.board, "secret", 0)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.origin = f"127.0.0.1:{self.server.server_address[1]}"

    def ask(self, method, path, body=None, **headers):
        link = http.client.HTTPConnection(self.origin, timeout=5)
        link.request(method, path, body, {"Content-Type": "application/json", **headers})
        reply = link.getresponse()
        return reply.status, reply.read()

    def test_get(self):
        self.assertEqual(self.ask("GET", "/secret/")[0], 200)
        self.assertEqual(len(json.loads(self.ask("GET", "/secret/cards")[1])["cards"]), 1)

    def test_refuses_wrong_secret_host_and_origin(self):
        body = json.dumps({"session": "p1", "message": "m1", "text": "yes"})
        self.assertEqual(self.ask("GET", "/wrong/cards")[0], 404)
        self.assertEqual(self.ask("GET", "/secret/cards", Host="evil.example")[0], 404)
        self.assertEqual(self.ask("POST", "/secret/answer", body)[0], 403)
        self.assertEqual(self.ask("POST", "/secret/answer", body, Origin="http://evil.example")[0], 403)
        self.assertEqual(self.host.sent, [])

    def test_answer(self):
        body = json.dumps({"session": "p1", "message": "m1", "text": "yes"})
        self.assertEqual(self.ask("POST", "/secret/answer", body, Origin="http://" + self.origin)[0], 200)
        self.assertEqual(self.ask("POST", "/secret/answer", body, Origin="http://" + self.origin)[0], 409)
        self.assertEqual(self.ask("POST", "/secret/answer", "[]", Origin="http://" + self.origin)[0], 400)


if __name__ == "__main__":
    unittest.main()
