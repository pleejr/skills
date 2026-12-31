#!/usr/bin/env python3
"""Print what a Terraform or OpenTofu plan will do, for comparison with an expectation.

  read-plan.py PLAN.json        PLAN.json is the output of `tofu show -json <planfile>`

First every address with an action, or moved to a new address. Then, for each update, every
attribute that moves. Then the names of the root outputs that change, the actions that will
run, and what is left for a later plan. Drift found outside the plan is not shown.
A replacement is listed with the attributes that force it, where the plan names them.
A string that holds a JSON document (a policy, an ACL, a dashboard) is compared by
structure, because providers rewrite its text and a text diff is mostly reformatting.

Values the provider marks sensitive are never printed, only that they changed. Other
values are printed as they are, so the output is not safe to paste into a report.

Exit: 0 read · 1 the plan errored, so it is incomplete · 2 not a plan
"""
import json
import re
import sys


class Note(str):
    """Text this script prints in place of a value. Its type tells it from a value that reads the same."""


ABSENT = Note("<absent>")
ELEMENT = "<element>"
FILLED = Note("<filled: see the lines for what it holds>")


def flat(value, path=()):
    """Yield (path, value) for each leaf. A path is a tuple: joined text cannot tell a.b from "a.b"."""
    if isinstance(value, dict) and value:
        for key, item in value.items():
            yield from flat(item, path + (key,))
    elif isinstance(value, list) and value:
        for index, item in enumerate(value):
            yield from flat(item, path + (index,))
    else:
        yield path, value


def text(path):
    """A path as Terraform writes it, with a key in quotes where a plain name would mislead."""
    return "".join(f"[{step}]" if isinstance(step, int)
                   else f".{step}" if step == ELEMENT or re.fullmatch(r"[\w-]+", step) else f"[{json.dumps(step)}]"
                   for step in path) or "(the whole value)"


def mark_over(path, marks):
    """The shortest of marks that is path or holds it, else None."""
    return min((m for m in marks if path[:len(m)] == m), key=len, default=None)


def document(value):
    """The parsed document when value is a string holding a JSON object or list, else None."""
    if not isinstance(value, str) or value.lstrip()[:1] not in ("{", "["):
        return None
    try:
        return json.loads(value, object_pairs_hook=once)
    except ValueError:
        return None


def once(pairs):
    """An object from its pairs. One key given twice would hide the first value, so refuse it."""
    if len(dict(pairs)) != len(pairs):
        raise ValueError("a key is given twice")
    return dict(pairs)


def text_document(value):
    """True for a string with several lines, or one that looks like a document but is not JSON."""
    return (isinstance(value, str) and document(value) is None
            and ("\n" in value or value.lstrip()[:1] in ("{", "[")))


def walk(path, before, after):
    """Yield one (path, before, after) for each structural difference."""
    if type(before) is not type(after):
        yield path, before, after
    elif isinstance(before, dict):
        for key in sorted(set(before) | set(after)):
            if key not in before:
                yield path + (key,), ABSENT, after[key]
            elif key not in after:
                yield path + (key,), before[key], ABSENT
            else:
                yield from walk(path + (key,), before[key], after[key])
    elif isinstance(before, list) and len(before) == len(after):
        for index, pair in enumerate(zip(before, after)):
            yield from walk(path + (index,), *pair)
    elif before != after:
        yield path, before, after


def marks_below(marks, step):
    """The sensitive marks, before and after, that apply to what step leads to."""
    in_range = [isinstance(m, list) and type(step) is int and 0 <= step < len(m) for m in marks]
    below = []
    for mark, found in zip(marks, in_range):
        if mark is True:
            below.append(True)
        elif isinstance(mark, dict):
            below.append(mark.get(step) if isinstance(step, str) else None)
        elif found:
            below.append(mark[step])
        else:
            # An index in neither list is an element of a set, by value, so its own mark is not known.
            below.append(isinstance(mark, list) and not any(in_range)
                         and any(value is True for _, value in flat(mark)))
    return below


def named(path, change):
    """A path to an attribute, without the steps that are a value: an element of a set can be one."""
    marks, steps = [change.get("before_sensitive"), change.get("after_sensitive")], []
    for step in path:
        below = marks_below(marks, step)
        by_value = any(isinstance(mark, list) and found is True for mark, found in zip(marks, below))
        shown = isinstance(step, (str, int)) and True not in marks and not by_value
        steps.append(step if shown else ELEMENT)
        marks = below
    return text(steps).lstrip(".")


def shown(value):
    """A value as JSON. A note of ours has no quotes, so a real value with the same text looks different."""
    return str(value) if isinstance(value, Note) else json.dumps(value)


def show_update(change):
    before, after = dict(flat(change.get("before"))), dict(flat(change.get("after")))
    secret = [p for side in ("before_sensitive", "after_sensitive")
              for p, v in flat(change.get(side)) if v is True]
    late = [p for p, v in flat(change.get("after_unknown")) if v is True]
    # Only leaves have a value of their own, so note what holds something.
    holders = [{p[:i] for p in side for i in range(len(p))} for side in (before, after)]
    printed = set()

    def say(line):
        if line not in printed:
            print(f"    {line}")
            printed.add(line)

    for path in sorted(set(before) | set(after) | set(late), key=text):
        old, new = (side.get(path, FILLED if path in held else ABSENT)
                    for side, held in zip((before, after), holders))
        unknown, over = mark_over(path, late), mark_over(path, secret)
        if unknown is None and type(old) is type(new) and old == new:
            continue
        # The keys below a mark are as private as the values, so name only the marked attribute.
        if over is not None:
            say(f"{text(over)}: <sensitive: {'changed' if unknown is None else 'unknown until apply'}>")
        elif unknown is not None:
            say(f"{text(unknown)}: <unknown until apply>")
        elif old in ({}, []) and new is FILLED or new in ({}, []) and old is FILLED:
            continue  # it was empty on one side; the lines for what it holds say the rest
        elif (doc_old := document(old)) is not None and (doc_new := document(new)) is not None:
            found = list(walk((), doc_old, doc_new))
            say(f"{text(path)}: {len(found)} structural difference(s)")
            for inner, x, y in found:
                print(f"        {text(inner)}: {shown(x)} -> {shown(y)}")
        else:
            note = "  (text, not JSON: read by hand)" if text_document(old) or text_document(new) else ""
            say(f"{text(path)}: {shown(old)} -> {shown(new)}{note}")
    if not printed:
        print("    no attribute value moved")


def remarks(entry):
    """What else an entry does: an import, a move, or work on an object that is no longer live."""
    said = " (import)" if (entry.get("change") or {}).get("importing") else ""
    if entry.get("deposed"):
        said += f" (deposed {entry['deposed']}, not the live object)"
    if entry.get("previous_address"):
        said += f" (moved from {entry['previous_address']})"
    return said


def rows(plan, field, inner=None):
    """The entries of an optional list in the plan, each as its address, its actions, and its reason."""
    for entry in plan.get(field) or []:
        item = entry.get(inner) or {} if inner else entry
        actions = "+".join((item.get("change") or {}).get("actions") or [])
        yield item.get("address", "<no address>") + remarks(item), actions, entry.get("reason", "")


def main():
    if len(sys.argv) != 2 or sys.argv[1] in ("-h", "--help"):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    try:
        with open(sys.argv[1]) as handle:
            plan = json.load(handle)
    except (OSError, ValueError) as error:
        print(f"read-plan: cannot read {sys.argv[1]}: {error}", file=sys.stderr)
        return 2
    if not isinstance(plan, dict) or "format_version" not in plan or "planned_values" not in plan:
        print("read-plan: this is not `show -json` output for a saved plan", file=sys.stderr)
        return 2
    if plan.get("errored"):
        print("read-plan: the plan errored, so it is incomplete", file=sys.stderr)
        return 1

    listed = plan.get("resource_changes")
    listed = [] if listed is None else listed
    if not isinstance(listed, list) or not all(
            isinstance(rc, dict) and "address" in rc and isinstance(rc.get("change"), dict)
            and isinstance(rc["change"].get("actions"), list)
            and all(isinstance(a, str) for a in rc["change"]["actions"])
            and isinstance(rc["change"].get("replace_paths") or [], list)
            and all(isinstance(p, list) for p in rc["change"].get("replace_paths") or [])
            for rc in listed):
        print("read-plan: an entry in resource_changes has no address or change", file=sys.stderr)
        return 2
    moving = plan.get("output_changes") or {}
    if not isinstance(moving, dict) or not all(
            isinstance(c, dict) and isinstance(c.get("actions"), list) for c in moving.values()):
        print("read-plan: an entry in output_changes has no actions", file=sys.stderr)
        return 2
    changes = [rc for rc in listed
               if rc["change"]["actions"] != ["no-op"] or rc["change"].get("importing")
               or rc.get("previous_address")]
    print(f"{len(changes)} address(es) with an action")
    for rc in changes:
        print(f"  {'+'.join(rc['change']['actions'])}  {rc['address']}{remarks(rc)}")
        for path in rc["change"].get("replace_paths") or []:
            print(f"    replaced because of: {named(path, rc['change'])}")
    updates = [rc for rc in changes if rc["change"]["actions"] == ["update"]]
    if updates:
        print("\nattributes that move")
    for rc in updates:
        print(f"  {rc['address']}")
        show_update(rc["change"])
    outputs = {name: change["actions"] for name, change in moving.items()
               if change["actions"] != ["no-op"]}
    if outputs:
        print("\noutputs that change")
    for name, actions in sorted(outputs.items()):
        print(f"  {'+'.join(actions)}  {name}")
    invoked = list(rows(plan, "action_invocations"))
    if invoked:
        print("\nactions that will run")
    for address, _, _ in invoked:
        print(f"  {address}")
    waiting = list(rows(plan, "deferred_changes", "resource_change")) \
        + list(rows(plan, "deferred_action_invocations", "action_invocation"))
    if waiting:
        print("\nleft for a later plan")
    for address, actions, reason in waiting:
        print("  " + "  ".join(part for part in (actions, address, reason) if part))
    if plan.get("complete") is False:
        print("\nthis plan is not complete: another plan and apply must follow")
    return 0


if __name__ == "__main__":
    sys.exit(main())
