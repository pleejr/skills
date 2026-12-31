#!/usr/bin/env python3
"""Print what a Terraform or OpenTofu plan will do, for comparison with an expectation.

  read-plan.py PLAN.json        PLAN.json is the output of `tofu show -json <planfile>`

First every address with an action, then for each update every attribute that moves.
A replacement is listed with the attributes that force it, where the plan names them.
A string that holds a JSON document (a policy, an ACL, a dashboard) is compared by
structure, because providers rewrite its text and a text diff is mostly reformatting.

Values the provider marks sensitive are never printed, only that they changed. Other
values are printed as they are, so the output is not safe to paste into a report.

Exit: 0 read · 1 the plan errored, so it is incomplete · 2 not a plan
"""
import json
import sys

ABSENT = "<absent>"


def flat(value, path=""):
    if isinstance(value, dict) and value:
        for key, item in value.items():
            yield from flat(item, f"{path}.{key}")
    elif isinstance(value, list) and value:
        for index, item in enumerate(value):
            yield from flat(item, f"{path}[{index}]")
    else:
        yield path, value


def under(path, marks):
    """True when path is one of marks, or inside one."""
    return any(m == "" or path == m or path.startswith((m + ".", m + "[")) for m in marks)


def document(value):
    """The parsed document when value is a string holding a JSON object or list, else None."""
    if not isinstance(value, str) or value.lstrip()[:1] not in ("{", "["):
        return None
    try:
        return json.loads(value)
    except ValueError:
        return None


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
                yield f"{path}.{key}", ABSENT, after[key]
            elif key not in after:
                yield f"{path}.{key}", before[key], ABSENT
            else:
                yield from walk(f"{path}.{key}", before[key], after[key])
    elif isinstance(before, list) and len(before) == len(after):
        for index, pair in enumerate(zip(before, after)):
            yield from walk(f"{path}[{index}]", *pair)
    elif before != after:
        yield path, before, after


def named(path, change):
    """A path to an attribute, without the steps that are a value: an element of a set can be one."""
    marks, steps = [change.get("before_sensitive"), change.get("after_sensitive")], []
    for step in path:
        shown = isinstance(step, (str, int)) and True not in marks
        steps.append(str(step) if shown else "<element>")
        marks = [True if m is True else m.get(step) if isinstance(m, dict) and isinstance(step, str)
                 else m[step] if isinstance(m, list) and type(step) is int and step < len(m) else None
                 for m in marks]
    return ".".join(steps)


def show_update(change):
    before, after = dict(flat(change.get("before"))), dict(flat(change.get("after")))
    secret = [p for side in ("before_sensitive", "after_sensitive")
              for p, v in flat(change.get(side)) if v is True]
    late = [p for p, v in flat(change.get("after_unknown")) if v is True]
    shown = 0
    for path in sorted(set(before) | set(after) | set(late)):
        old, new = before.get(path, ABSENT), after.get(path, ABSENT)
        if under(path, late):
            print(f"    {path}: <unknown until apply>")
            shown += 1
            continue
        if type(old) is type(new) and old == new:
            continue
        shown += 1
        if under(path, secret):
            print(f"    {path}: <sensitive: changed>")
        elif (doc_old := document(old)) is not None and (doc_new := document(new)) is not None:
            found = list(walk("", doc_old, doc_new))
            print(f"    {path}: {len(found)} structural difference(s)")
            for inner, x, y in found:
                print(f"        {inner}: {json.dumps(x)} -> {json.dumps(y)}")
        else:
            note = "  (text, not JSON: read by hand)" if text_document(old) or text_document(new) else ""
            print(f"    {path}: {json.dumps(old)} -> {json.dumps(new)}{note}")
    if not shown:
        print("    no attribute value moved")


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
    changes = [rc for rc in listed
               if rc["change"]["actions"] != ["no-op"] or rc["change"].get("importing")]
    print(f"{len(changes)} address(es) with an action")
    for rc in changes:
        mark = " (import)" if rc["change"].get("importing") else ""
        print(f"  {'+'.join(rc['change']['actions'])}  {rc['address']}{mark}")
        for path in rc["change"].get("replace_paths") or []:
            print(f"    replaced because of: {named(path, rc['change'])}")
    updates = [rc for rc in changes if rc["change"]["actions"] == ["update"]]
    if updates:
        print("\nattributes that move")
    for rc in updates:
        print(f"  {rc['address']}")
        show_update(rc["change"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
