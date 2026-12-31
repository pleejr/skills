#!/usr/bin/env bash
# Checks read-plan.py on a hand-written plan that holds each case it must tell apart.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail=0
has() { if grep -qF -- "$2" <<<"$out"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
hasnt() { if grep -qF -- "$2" <<<"$out"; then echo "FAIL $1"; fail=1; else echo "ok   $1"; fi; }
count() { if [ "$(grep -cF -- "$3" <<<"$out")" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

python3 - "$work" <<'PY'
import json, os, sys
def rc(address, actions, **change): return {"address": address, "change": {"actions": actions, **change}}
policy = {"Statement": [{"Effect": "Allow", "Action": ["s3:GetObject"], "Resource": "*"}], "Version": "2012-10-17"}
wider = json.loads(json.dumps(policy)); wider["Statement"][0]["Effect"] = "Deny"
plan = {"format_version": "1.2", "planned_values": {},
  "output_changes": {"url": {"actions": ["update"], "before": "hunter2m", "after": "hunter2n"}, "same": {"actions": ["no-op"]}},
  "action_invocations": [{"address": "action.x.restart"}], "complete": False,
  "deferred_changes": [{"reason": "provider_config_unknown", "resource_change": {"address": "a.later", "change": {"actions": ["delete"]}}}, {"resource_change": {"address": "a.waiting", "previous_address": "a.before", "change": {"actions": ["no-op"], "importing": {"id": "i"}}}}],
  "deferred_action_invocations": [{"reason": "instance_count_unknown", "action_invocation": {"address": "action.x.later"}}],
  "resource_changes": [
  rc("a.same", ["no-op"], before={}, after={}),
  rc("a.imported", ["no-op"], before={}, after={}, importing={"id": "x"}),
  rc("a.replaced", ["delete", "create"], before={"n": 1}, after={"n": 2}, before_sensitive={"set": True, "list": [False, True]},
     replace_paths=[["n"], ["s", {"pw": "hunter2g"}], ["set", "hunter2h"], ["list", "hunter2i"], ["list", -5], ["list", 0]]),
  {**rc("a.moved", ["no-op"], before={}, after={}), "previous_address": "a.old"},
  rc("a.keys", ["update"], before={"m": {"hunter2j": "x"}}, after={"m": {"hunter2k": "y"}}, before_sensitive={"m": True}, after_sensitive={"m": True}),
  rc("a.after_mark", ["delete", "create"], before={}, after={}, after_sensitive={"new": True}, replace_paths=[["new", "hunter2o"]]),
  rc("a.shrunk", ["delete", "create"], before={}, after={}, before_sensitive={"d": [{"pw": True}, {"pw": True}]}, after_sensitive={"d": [{"pw": True}]}, replace_paths=[["d", 1, "size"]]),
  {**rc("a.deposed", ["delete"], before={}, after=None), "deposed": "abc123"},
  rc("a.sibling", ["update"], before={"l": {"app": "hunter2p", "app.io/name": "one", "apple": "red"}}, after={"l": {"app": "hunter2q", "app.io/name": "two", "apple": "green"}},
     before_sensitive={"l": {"app": True}}, after_sensitive={"l": {"app": True}}),
  rc("a.twin", ["update"], before={"o": {"a.b": "same", "a": {"b": "one"}}}, after={"o": {"a.b": "same", "a": {"b": "two"}}}),
  rc("a.two_states", ["update"], before={"q": {"hunter2r": 1, "hunter2s": 1, "hunter2t": 1}}, after={"q": {"hunter2r": 2, "hunter2s": 2}}, after_unknown={"q": {"hunter2t": True}},
     before_sensitive={"q": {"hunter2r": True}}, after_sensitive={"q": True}),
  rc("a.unknown_map", ["update"], before={"u": {"k1": 1, "k2": 2}}, after={}, after_unknown={"u": True}),
  rc("a.filled", ["update"], before={"e": {}, "f": {}, "h": {"z": 1}}, after={"e": {"z": 1}, "f": [], "h": {}}),
  rc("a.tagged", ["update"], before={"tags": None, "gone_tags": {"a": 1}}, after={"tags": {"Name": "x"}, "gone_tags": None}),
  rc("a.reads_absent", ["update"], before={"note": "<absent>", "k": "v"}, after={"k": "v"}),
  rc("a.dots", ["delete", "create"], before={}, after={}, replace_paths=[["tags", "a.b"]]),
  rc("a.longer_policy", ["update"], before={"grown": json.dumps({"s": [1]}), "kind": json.dumps({"s": 1})}, after={"grown": json.dumps({"s": [1, 2]}), "kind": json.dumps({"s": True})}),
  rc("a.twice", ["update"], before={"twice": '{"a":1,"a":2}', "script": "one\ntwo"}, after={"twice": '{"a":2}', "script": "one\nthree"}),
  rc("a.late_secret", ["update"], before={"pw": "hunter2l"}, after={}, after_unknown={"pw": True}, before_sensitive={"pw": True}),
  rc("a.new_policy", ["update"], before={"doc": None}, after={"doc": "{}"}),
  rc("a.retyped", ["update"], before={"flag": 1}, after={"flag": True}),
  rc("a.was_secret", ["update"], before={"key": "hunter2a"}, after={"key": "hunter2b"}, before_sensitive={"key": True}),
  rc("a.now_secret", ["update"], before={"key": "hunter2c"}, after={"key": "hunter2d"}, after_sensitive={"key": True}),
  rc("a.whole_secret", ["update"], before={"auth": [{"token": "hunter2e"}]}, after={"auth": [{"token": "hunter2f"}]},
     before_sensitive={"auth": True}, after_sensitive={"auth": True}),
  rc("a.marked_only", ["update"], before={"n": 1}, after={"n": 1}, after_sensitive={"n": True}),
  rc("a.one_line", ["update"], before={"acl": "{a: 1,}"}, after={"acl": "{a: 2,}"}),
  rc("a.timeout", ["update"], before={"check": [{"timeout": 5, "path": "/"}], "gone": "x"},
     after={"check": [{"timeout": 9, "path": "/"}]}, after_unknown={"arn": True}),
  rc("a.secret", ["update"], before={"password": "hunter2old", "tags": {"a": "1"}},
     after={"password": "hunter2new", "tags": {"a": "2"}},
     before_sensitive={"password": True}, after_sensitive={"password": True}),
  rc("a.policy", ["update"], before={"policy": json.dumps(policy)}, after={"policy": json.dumps(wider, indent=4)}),
  rc("a.reformatted", ["update"], before={"policy": json.dumps(policy)}, after={"policy": json.dumps(policy, indent=4)}),
  rc("a.commented", ["update"], before={"acl": "{\n// old\n}"}, after={"acl": "{\n// new\n}"}),
]}
json.dump(plan, open(os.path.join(sys.argv[1], "plan.json"), "w"))
json.dump({**plan, "errored": True}, open(os.path.join(sys.argv[1], "errored.json"), "w"))
json.dump({**plan, "resource_changes": [{"address": "a.broken"}]}, open(os.path.join(sys.argv[1], "broken.json"), "w"))
json.dump({**plan, "resource_changes": [rc("a.n", ["update"], replace_paths=5)]}, open(os.path.join(sys.argv[1], "number.json"), "w"))
json.dump({**plan, "resource_changes": None, "output_changes": None, "action_invocations": None, "complete": None}, open(os.path.join(sys.argv[1], "none.json"), "w"))
json.dump({**plan, "output_changes": {"url": {}}}, open(os.path.join(sys.argv[1], "output.json"), "w"))
json.dump({"values": {}}, open(os.path.join(sys.argv[1], "state.json"), "w"))
PY

out="$(python3 "$here/read-plan.py" "$work/plan.json")"; code=$?
[ "$code" = 0 ] && echo "ok   exit 0" || { echo "FAIL exit $code"; fail=1; }
has   "counts the addresses"            "30 address(es) with an action"
hasnt "leaves out a no-op"              "a.same"
has   "keeps an import"                 "a.imported (import)"
has   "shows a replacement"             "delete+create  a.replaced"
has   "says what forces a replacement"  "replaced because of: n"
has   "hides an element in a path"       "replaced because of: s.<element>"
has   "and one that is a marked value"   "replaced because of: set.<element>"
has   "and one in a list that holds a mark" "replaced because of: list.<element>"
has   "but names a plain index"         "replaced because of: list[0]"
hasnt "and not a number that is a value" "list[-5]"
has   "reads the marks after as well"    "replaced because of: new.<element>"
has   "names an index one side lacks"    "replaced because of: d[1].size"
has   "tells a deposed object apart"     "a.deposed (deposed abc123, not the live object)"
has   "keeps a dotted sibling of a mark" '.l["app.io/name"]: "one" -> "two"'
has   "and one that only starts like it" '.l.apple: "red" -> "green"'
has   "keeps two keys that read alike"   '.o.a.b: "one" -> "two"'
count "one line for each state of a mark" 2 ".q: <sensitive: "
count "one line for an unknown map"      1 ".u: <unknown until apply>"
hasnt "and none for its keys"            ".u.k1"
has   "shows what an empty map gained"   '.e.z: "<absent>" -> 1'
hasnt "without calling the map absent"   ".e: "
hasnt "nor one that was emptied"         ".h: "
has   "and what that one lost"           '.h.z: 1 -> "<absent>"'
has   "calls a new map filled"           '.tags: null -> "<filled: '
has   "and an old one too"               '.gone_tags: "<filled: see the lines for what it holds>" -> null'
has   "quotes a dotted key in a path"    'replaced because of: tags["a.b"]'
has   "sees a longer list in a document" ".grown: 1 structural difference(s)"
has   "and a change of type in one"      ".kind: 1 structural difference(s)"
has   "does not parse a key given twice" '"{\"a\":2}"  (text, not JSON'
has   "flags text of several lines"      '"one\ntwo" -> "one\nthree"  (text, not JSON'
has   "but shows a map become a list"    ".f: {} -> []"
has   "lists the actions"                "actions that will run"
has   "lists the actions"                "action.x.restart"
has   "lists what is deferred"           "delete  a.later  provider_config_unknown"
has   "with its import and move"         "no-op  a.waiting (import) (moved from a.before)"
has   "shows a removed value that reads as absent" '.note: "<absent>" -> "<absent>"'
has   "and deferred actions"             "action.x.later  instance_count_unknown"
has   "says when the plan is partial"    "this plan is not complete"
has   "shows a move"                    "no-op  a.moved (moved from a.old)"
has   "hides the keys of a marked map"  ".m: <sensitive: changed>"
has   "marks an unresolved secret"      ".pw: <sensitive: unknown until apply>"
has   "names an output that changes"    "update  url"
hasnt "and not one that does not"       "no-op  same"
has   "does not call JSON text"          '.doc: null -> "{}"'
has   "sees a change of type"            ".flag: 1 -> true"
has   "hides a value marked before only" ".key: <sensitive: changed>"
has   "hides a value inside a marked list" ".auth: <sensitive: changed>"
has   "says so when only a mark moved"  "no attribute value moved"
has   "flags a one-line document"       '"{a: 1,}" -> "{a: 2,}"  (text, not JSON: read by hand)'
has   "shows a nested attribute"        ".check[0].timeout: 5 -> 9"
hasnt "leaves out what did not move"    ".check[0].path"
has   "shows a removed attribute"       '.gone: "x" -> "<absent>"'
has   "marks an unresolved value"       ".arn: <unknown until apply>"
has   "reports a sensitive change"      ".password: <sensitive: changed>"
hasnt "never prints a sensitive value"  "hunter2"
has   "compares a document by structure" ".policy: 1 structural difference(s)"
has   "names the difference inside it"  '.Statement[0].Effect: "Allow" -> "Deny"'
has   "sees through reformatting"       ".policy: 0 structural difference(s)"
has   "flags text it cannot parse"      "(text, not JSON: read by hand)"
python3 "$here/read-plan.py" "$work/errored.json" >/dev/null 2>&1; [ $? = 1 ] && echo "ok   an errored plan exits 1" || { echo "FAIL errored"; fail=1; }
python3 "$here/read-plan.py" "$work/state.json" >/dev/null 2>&1; [ $? = 2 ] && echo "ok   a state file exits 2" || { echo "FAIL state"; fail=1; }
python3 "$here/read-plan.py" "$work/broken.json" >/dev/null 2>&1; [ $? = 2 ] && echo "ok   a broken entry exits 2" || { echo "FAIL broken"; fail=1; }
python3 "$here/read-plan.py" "$work/number.json" >/dev/null 2>&1; [ $? = 2 ] && echo "ok   a malformed path list exits 2" || { echo "FAIL number"; fail=1; }
python3 "$here/read-plan.py" "$work/output.json" >/dev/null 2>&1; [ $? = 2 ] && echo "ok   a broken output exits 2" || { echo "FAIL output"; fail=1; }
json="$(python3 "$here/read-plan.py" "$work/none.json" 2>/dev/null)" && [[ $json != *"not complete"* ]] && echo "ok   a plan with no changes exits 0" || { echo "FAIL none"; fail=1; }
[[ $out != *'.doc: null -> "{}"  (text'* ]] && echo "ok   and gives JSON no note" || { echo "FAIL note on JSON"; fail=1; }
exit "$fail"
