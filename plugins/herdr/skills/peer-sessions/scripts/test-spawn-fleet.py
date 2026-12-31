#!/usr/bin/env python3
"""Checks what spawn-fleet.py prints for the teardown. Starts nothing."""
import contextlib, importlib.util, io, pathlib, sys

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here))
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("spawn_fleet", here / "spawn-fleet.py")
fleet = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fleet)

LAYOUT = {"placement": "split", "home": "wE", "panes": {"alpha": "wE:p4", "beta": "wE:p5"}}


def teardown(alpha, beta):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        fleet.print_teardown(LAYOUT, {"alpha": {"pid": alpha, "pane": "wE:p4"},
                                      "beta": {"pid": beta, "pane": "wE:p5"}})
    return out.getvalue()


failed = False
for name, ok in {
    "one missing pid is named, with its pane": "beta: no pid" in teardown(111, None)
    and "--pane wE:p5" in teardown(111, None),
    "the known pid is still in the kill line": "kill 111\n" in teardown(111, None),
    "nothing is named when every pid is known": "no pid" not in teardown(111, 222),
    "no pid at all keeps the general note": "No pid resolved" in teardown(None, None),
}.items():
    print(("ok   " if ok else "FAIL ") + name)
    failed = failed or not ok
sys.exit(failed)
