#!/usr/bin/env bash
# Fixture pass for trigger_eval.py and rename_sweep.py. A stub stands in for `claude`, so
# it costs nothing and touches no installed skill. Run from anywhere: scripts/test-scripts.sh
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; fail=0
ok()  { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }
has() { grep -qF -- "$2" "$1" 2>/dev/null; }

mkdir -p "$T/bin" "$T/cfg/skills/demo-skill" "$T/tmp"
SKILL="$T/cfg/skills/demo-skill/SKILL.md"; SNAP="$T/snap"
printf -- '---\nname: demo-skill\ndescription: >-\n  Real folded description\n  second line.\nallowed-tools: Bash\n---\nbody\n' > "$SKILL"
cp "$SKILL" "$T/original"
printf '[{"query":"q","should_trigger":true}]' > "$T/set.json"
# The stub records the SKILL.md a session would have loaded, then reports a Skill call.
cat > "$T/bin/claude" <<'S'
#!/bin/sh
cat "$CLAUDE_CONFIG_DIR"/skills/*/SKILL.md > "$SNAP"
# Like a real session, run a command in a process group of its own, and one in the session's group.
[ -n "${HANG:-}" ] && {
  python3 -c 'import os,sys,time; os.setsid(); time.sleep(3); open(sys.argv[1],"w")' "$SNAP.command" &
  { sleep 3; touch "$SNAP.child"; } &
  sleep 3; touch "$SNAP.survived"; exit; }
echo "$@" > "$SNAP.args"
[ -n "${DURING:-}" ] && (cd "$CLAUDE_CONFIG_DIR" && sh -c "$DURING")
[ -n "${LEAVE:-}" ] && { python3 -c 'import os,sys,time; os.setsid(); time.sleep(2); open(sys.argv[1],"w")' "$SNAP.left" & }
[ -n "${LOOK:-}" ] && { ls -aR .. >> "$SNAP.beside"; ls -a "$CLAUDE_CONFIG_DIR/skills" >> "$SNAP.skills"; rm -rf "$CLAUDE_CONFIG_DIR"/.trigger-eval-*/original; }
[ -n "${ORPHAN:-}" ] && { python3 -c 'import os,time; os.setsid(); time.sleep(8)' & }
[ -n "${PAIR:-}" ] && { mkdir "$SNAP.pair" 2>/dev/null || touch "$SNAP.overlap"; sleep 0.5; rmdir "$SNAP.pair"; }
[ -n "${NOINIT:-}" ] || printf '{"type":"system","subtype":"init","tools":[%s]%s}\n' "${TOOLS:-\"Read\",\"Skill\"}" "${LOADED:+,\"skills\":[\"$LOADED\"]}"
[ -n "${ONLYRESULT:-}" ] && { echo '{"type":"result"}'; exit; }
[ -n "${TOOLS:-}" ] && { sleep 1; touch "$SNAP.acted"; }
[ -n "${HANGLATE:-}" ] && [ "$2" != q0 ] && { sleep 2; date +%s > "$SNAP.late"; }
case "$*${LIMITED:-}" in *LIMIT*) echo '{"type":"result","subtype":"success","is_error":true}'; exit;; esac
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"%s"}}]}}\n' "$ROUTED"
[ -n "${LINGER:-}" ] && { sleep 1; touch "$SNAP.acted"; }
[ -n "${EMPTY:-}" ] && cat <<'J'
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"b1","name":"Bash","input":{}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"b1","content":""}]}}
J
[ -n "${ORPHAN:-}" ] && exit
case "$*" in *BADEND*) echo '{"type":"result","subtype":"error_during_execution"}'; exit;; esac
echo '{"type":"result"}'
S
chmod +x "$T/bin/claude"
ev() { env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED="$ROUTED" HANG="${HANG:-}" TOOLS="${TOOLS:-}" LINGER="${LINGER:-}" \
       python3 "$HERE/trigger_eval.py" --skill demo-skill --eval-set "$T/set.json" --runs 1 "$@"; }

export DURING="" LEAVE="" LOOK="" ORPHAN="" NOINIT="" PAIR="" LOADED="" ONLYRESULT="" LIMITED="" TRIGGER_EVAL_TEST_GAP=""
echo "trigger_eval.py"
ROUTED=demo-skill; out="$(ev)"
case "$out" in *'"passed": 1'*) ok "an installed skill is scored";; *) bad "installed run: $out";; esac
ROUTED=other-skill; out="$(ev)"
case "$out" in *'"instrument": "FAILURE"'*) ok "a control that routes elsewhere refuses to score";; *) bad "control miss was scored: $out";; esac
grep -q -- "--strict-mcp-config" "$SNAP.args" && grep -qE -- "--tools Read,Glob,Grep,Skill( |$)" "$SNAP.args" && ok "a test session is offered read-only tools and no connectors" || bad "test sessions can act: $(cat "$SNAP.args")"
ROUTED=demo-skill; TOOLS='"Read","Bash"'; out="$(ev)"; sleep 1.5
case "$out" in *'"instrument": "FAILURE"'*Bash*) ok "a session offered a tool that can act stops the run, naming it";; *) bad "an unsafe session was scored: $out";; esac
[ ! -e "$SNAP.acted" ] && ok "and is stopped before it can act" || bad "the unsafe session kept running"
TOOLS=""; rm -f "$SNAP.acted"; LINGER=1; out="$(ev)"; sleep 1.5; LINGER=""
case "$out" in *'"passed": 1'*) [ ! -e "$SNAP.acted" ] && ok "a session is stopped once the skill is called" || bad "the session ran on after routing";; *) bad "routed run not scored: $out";; esac
rm -f "$SNAP.left"; LINGER=1; LEAVE=1; ev >/dev/null; LINGER=""; LEAVE=""; sleep 2.5
[ ! -e "$SNAP.left" ] && ok "with the commands it was running" || bad "a routed session's command ran on"
ROUTED=new-demo; ev --as-name new-demo >/dev/null
has "$SNAP" "Real folded description" && ok "--as-name keeps a folded description" || bad "folded description lost: $(head -3 "$SNAP" | tr '\n' '|')"
has "$SNAP" "name: new-demo" && ok "--as-name installs the candidate name" || bad "candidate name absent"
ROUTED=demo-skill; ev --description "CANDIDATE TEXT" >/dev/null
has "$SNAP" 'description: "CANDIDATE TEXT"' && ! has "$SNAP" "Real folded" && ok "--description replaces the whole old description" || bad "candidate description wrong"
has "$SNAP" "allowed-tools: Bash" && ok "a candidate keeps the other frontmatter keys" || bad "allowed-tools dropped from the candidate"
rm -f "$SNAP"; ev --description "$(printf 'one\ntwo')" >/dev/null 2>&1
[ ! -e "$SNAP" ] && ok "a description with a line break is refused before anything is swapped" || bad "a multi-line candidate was installed, which breaks the frontmatter"
cmp -s "$SKILL" "$T/original" && ok "the installed skill is restored after a run" || bad "skill not restored"
[ -z "$(ls -A "$T/tmp")" ] && ok "no temporary directories are left behind" || bad "left in TMPDIR: $(ls "$T/tmp" | tr '\n' ' ')"
rm -f "$SNAP"; HANG=1; ( exec env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=x HANG=1 \
  python3 "$HERE/trigger_eval.py" --skill demo-skill --eval-set "$T/set.json" --runs 1 --description KILLED ) >/dev/null 2>&1 & pid=$!
for _ in $(seq 50); do [ -s "$SNAP" ] && break; sleep 0.1; done
has "$SNAP" KILLED && ok "(the run was killed while the candidate was installed)" || bad "the kill test never saw the candidate"
kill -TERM "$pid"; wait "$pid" 2>/dev/null; HANG=""
cmp -s "$SKILL" "$T/original" && ok "a killed run restores the installed skill" || bad "SIGTERM left the candidate installed"
sleep 3.5; [ ! -e "$SNAP.survived" ] && ok "and stops its sessions" || bad "a session outlived the killed run"
[ ! -e "$SNAP.child" ] && ok "with what they started" || bad "a session's child outlived the killed run"
[ ! -e "$SNAP.command" ] && ok "and the commands they run in a group of their own" || bad "a session's command outlived the killed run"
# Kill a run while many sessions start. The gap makes a session that is not yet recorded likely.
python3 -c 'import json; print(json.dumps([{"query": f"q{i}", "should_trigger": True} for i in range(40)]))' > "$T/many.json"
for try in 1 2 3; do for gap in 0 0.1; do for at in 0.3 1; do
  rm -f "$SNAP" "$SNAP".*; ( exec env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=demo-skill HANGLATE=1 TRIGGER_EVAL_TEST_GAP=$gap \
    python3 "$HERE/trigger_eval.py" --skill demo-skill --eval-set "$T/many.json" --runs 2 --workers 8 --description MANY ) >/dev/null 2>&1 & pid=$!
  for _ in $(seq 50); do [ -s "$SNAP" ] && break; sleep 0.05; done; sleep "$at"; kill -TERM "$pid"; wait "$pid" 2>/dev/null; gone="$(date +%s)"
  sleep 2.5; [ "$(cat "$SNAP.late" 2>/dev/null || echo 0)" -gt "$gone" ] && echo "$gap/$at" >> "$T/survivors"; cmp -s "$SKILL" "$T/original" || echo "$gap/$at" >> "$T/lost"
done; done; done
[ ! -e "$T/survivors" ] && ok "a run killed while sessions start leaves none behind" || bad "sessions outlived the kill at gap/time: $(tr '\n' ' ' < "$T/survivors")"
[ ! -e "$T/lost" ] && ok "and the skill is restored each time" || bad "skill lost at $(tr '\n' ' ' < "$T/lost")"
python3 -c 'import fcntl,os,sys,time; fcntl.flock(os.open(sys.argv[1],os.O_RDONLY),fcntl.LOCK_EX); print("held",flush=True); time.sleep(30)' "$T/cfg/skills" > "$T/held" & pid=$!
for _ in $(seq 50); do [ -s "$T/held" ] && break; sleep 0.1; done; rm -f "$SNAP"; out="$(ev --description SECOND 2>&1)"; kill "$pid"; wait "$pid" 2>/dev/null
[ ! -e "$SNAP" ] && case "$out" in *"another run"*) true;; *) false;; esac && ok "a second run beside a running one is refused" || bad "two runs overlapped: $out"
printf '[{"query":"q","should_trigger":true},{"query":"LIMIT","should_trigger":false}]' > "$T/limit.json"
out="$(ev --eval-set "$T/limit.json")"
case "$out" in *'"unscorable": 1'*) ok "a session that ends in an error is not a score";; *) bad "an error was scored: $out";; esac
NOINIT=1; out="$(ev)"; NOINIT=""
case "$out" in *'"instrument": "FAILURE"'*"did not list"*) ok "a session that does not list its tools stops the run";; *) bad "an unlisted session was scored: $out";; esac
NOINIT=1; ONLYRESULT=1; out="$(ev)"; NOINIT=""; ONLYRESULT=""
case "$out" in *'"instrument": "FAILURE"'*"did not list"*) ok "also when it gives only a result";; *) bad "a bare result was scored: $out";; esac
LOADED=other-skill; out="$(ev)"; LOADED=demo-skill; out2="$(ev)"; LOADED=""
case "$out" in *"did not load demo-skill"*) ok "a session that did not load the skill stops the run";; *) bad "a skill that never loaded was scored: $out";; esac
case "$out2" in *'"passed": 1'*) ok "and one that did is scored";; *) bad "a loaded skill was refused: $out2";; esac
LIMITED=LIMIT; out="$(ev)"; LIMITED=""
case "$out" in *"every control session failed"*) ok "a limit during the control is named as one";; *) bad "a limit was blamed on the description: $out";; esac
PAIR=1; ev >/dev/null; PAIR=""; [ ! -e "$SNAP.overlap" ] && ok "the two control sessions do not overlap" || bad "the controls ran together"
rm -f "$SNAP"; ev --as-name "" >/dev/null 2>&1
[ ! -e "$SNAP" ] && ok "an empty candidate name is refused" || bad "an empty name scored the installed skill"
rm -f "$SNAP"; ev --description "" >/dev/null 2>&1
[ ! -e "$SNAP" ] && ok "an empty candidate description is refused" || bad "an empty candidate scored the installed text"
ev --description "one --- two" >/dev/null; has "$SNAP" 'description: "one --- two"' && has "$SNAP" "allowed-tools: Bash" && ok "dashes inside a candidate are kept" || bad "dashes broke the candidate"
printf -- '---\nname: demo-skill\ndescription: a --- b\nallowed-tools: Bash\n---\nbody\n' > "$SKILL"
ev --description "NEW" >/dev/null; printf -- '---\nname: demo-skill\ndescription: "NEW"\nallowed-tools: Bash\n---\nbody\n' | cmp -s - "$SNAP" && ok "dashes inside the installed description are not the delimiter" || bad "the installed text was split at the wrong dashes"
cp "$T/original" "$SKILL"
mv "$T/cfg/skills/demo-skill" "$T/real"; ln -s "$T/real" "$T/cfg/skills/demo-skill"
ev --description "LINKED" >/dev/null
[ "$(readlink "$T/cfg/skills/demo-skill")" = "$T/real" ] && cmp -s "$T/real/SKILL.md" "$T/original" && ok "a linked skill comes back as a link" || bad "the link became a copy"
rm "$T/cfg/skills/demo-skill"; mv "$T/real" "$T/cfg/skills/demo-skill"
mv "$SKILL" "$T/ext.md"; ln -s "$T/ext.md" "$SKILL"; ev --description "THROUGH" >/dev/null
has "$SNAP" THROUGH && [ "$(readlink "$SKILL")" = "$T/ext.md" ] && cmp -s "$T/ext.md" "$T/original" && ok "a linked SKILL.md is not written through" || bad "the candidate was written into the user's own file"
rm "$SKILL"; mv "$T/ext.md" "$SKILL"
mkdir "$T/cfg/skills/demo-skill/data"; echo x > "$T/cfg/skills/demo-skill/data/f"; chmod 555 "$T/cfg/skills/demo-skill/data"; ev --description "LOCKED" >/dev/null 2>&1
has "$SNAP" LOCKED && cmp -s "$SKILL" "$T/original" && [ -z "$(ls -d "$T"/cfg/.trigger-eval-* 2>/dev/null)" ] && ok "a skill with a read-only folder is restored, and nothing is left" || bad "a read-only folder broke the restore"
chmod 755 "$T/cfg/skills/demo-skill/data"; rm -r "$T/cfg/skills/demo-skill/data"
rm -f "$SNAP"; HANG=1; ( exec env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=x HANG=1 python3 -c 'import os,signal,sys
signal.signal(signal.SIGQUIT, signal.SIG_DFL); os.execvp("python3", ["python3", *sys.argv[1:]])' "$HERE/trigger_eval.py" --skill demo-skill --eval-set "$T/set.json" --runs 1 --description QUIT ) >/dev/null 2>&1 & pid=$!
for _ in $(seq 50); do [ -s "$SNAP" ] && break; sleep 0.1; done; kill -QUIT "$pid"; wait "$pid" 2>/dev/null; HANG=""
has "$SNAP" QUIT && cmp -s "$SKILL" "$T/original" && ok "Ctrl-\\ restores the skill too" || bad "SIGQUIT left the candidate installed"
mkdir "$T/cfg/.trigger-eval-old"; mv "$T/cfg/skills/demo-skill" "$T/cfg/.trigger-eval-old/original"; rm -f "$SNAP"; out="$(ev 2>&1)"
mv "$T/cfg/.trigger-eval-old/original" "$T/cfg/skills/demo-skill"; rmdir "$T/cfg/.trigger-eval-old"
[ ! -e "$SNAP" ] && case "$out" in *"cut off"*) true;; *) false;; esac && ok "a run after one that was cut off refuses, and says where the skill is" || bad "a lost skill was ignored: $out"
DURING='echo mine > skills/demo-skill/added'; out="$(ev --description EDITED 2>&1 >/dev/null)"; code=$?; DURING=""
case "$out" in *"were changed during the run"*) true;; *) false;; esac && [ "$code" = 0 ] && cmp -s "$SKILL" "$T/original" && [ "$(cat "$T"/cfg/.trigger-eval-*/used/added)" = mine ] \
  && ok "an edit made during a run is kept, and its place is named" || bad "an edit was lost: $out"; rm -rf "$T"/cfg/.trigger-eval-*
DURING='mkdir -p skills/demo-skill/__pycache__; echo x > skills/demo-skill/__pycache__/a.pyc'; out="$(ev --description COMPILED 2>&1 >/dev/null)"; DURING=""
[ -z "$out" ] && [ -z "$(ls -d "$T"/cfg/.trigger-eval-* 2>/dev/null)" ] && ok "compiled Python is not an edit" || bad "a compiled file was kept: $out"; rm -rf "$T"/cfg/.trigger-eval-*
DURING='echo mine > skills/demo-skill/shut; chmod 000 skills/demo-skill/shut; mkfifo skills/demo-skill/pipe'; out="$(ev --description SHUT 2>&1 >/dev/null)"; code=$?; DURING=""
case "$out" in *"were changed during the run"*) true;; *) false;; esac && [ "$code" = 0 ] && cmp -s "$SKILL" "$T/original" && [ -e "$(ls -d "$T"/cfg/.trigger-eval-*)/used/shut" ] \
  && ok "a file that cannot be read does not stop the restore" || bad "an unreadable file broke the restore ($code): $out"; rm -rf "$T"/cfg/.trigger-eval-*
cat > "$T/twice.py" <<'P'
import os, signal, sys
sys.path.insert(0, sys.argv.pop(1)); sys.dont_write_bytecode = True
import trigger_eval as t
real = t.contents
def contents(folder):
    if str(folder).endswith("used") and signal.getsignal(signal.SIGTERM) != signal.SIG_IGN:
        os.kill(os.getpid(), signal.SIGTERM)
    return real(folder)
t.contents = contents
t.main()
P
DURING='echo mine > skills/demo-skill/added'; out="$(env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=demo-skill python3 "$T/twice.py" "$HERE" \
  --skill demo-skill --eval-set "$T/set.json" --runs 1 --description TWICE 2>&1 >/dev/null)"; code=$?; DURING=""
[ "$code" = 143 ] && cmp -s "$SKILL" "$T/original" && [ "$(cat "$T"/cfg/.trigger-eval-*/used/added)" = mine ] && ok "a signal during the cleanup loses no edit" || bad "a signal in the cleanup lost the edit ($code): $out"; rm -rf "$T"/cfg/.trigger-eval-*
DURING='rm -rf .trigger-eval-*/original; echo mine >> skills/demo-skill/SKILL.md'; out="$(ev --description GONE 2>&1 >/dev/null)"; DURING=""
cmp -s "$SKILL" "$T/original" && grep -q mine "$T"/cfg/.trigger-eval-*/edited/SKILL.md && ok "an edit to SKILL.md is kept also when the original is gone" || bad "the edit was overwritten: $out"; rm -rf "$T"/cfg/.trigger-eval-*
mkdir "$T/cfg/skills/demo-skill/refs"; echo x > "$T/cfg/skills/demo-skill/refs/old.md"
for edit in 'rm skills/demo-skill/refs/old.md' 'ln -s /tmp skills/demo-skill/link'; do
  DURING="$edit"; out="$(ev --description LESS 2>&1 >/dev/null)"; DURING=""
  case "$out" in *"were changed during the run"*) true;; *) false;; esac && [ -e "$T/cfg/skills/demo-skill/refs/old.md" ] && [ -d "$(ls -d "$T"/cfg/.trigger-eval-*)/used" ] \
    && ok "a run notices: ${edit%% *} of a file or a link to a folder" || bad "an edit was dropped (${edit%% *}): $out"; rm -rf "$T"/cfg/.trigger-eval-*
done; rm -r "$T/cfg/skills/demo-skill/refs"
DURING='mv .trigger-eval-*/original skills/demo-skill'; ROUTED=new-demo; out="$(ev --as-name new-demo 2>&1 >/dev/null)"; code=$?; DURING=""; ROUTED=demo-skill
[ "$code" = 0 ] && cmp -s "$SKILL" "$T/original" && [ ! -e "$T/cfg/skills/new-demo" ] && [ -z "$(ls -d "$T"/cfg/.trigger-eval-* 2>/dev/null)" ] \
  && ok "a candidate goes also when someone else put the original back" || bad "the candidate stayed installed ($code): $out"; rm -rf "$T"/cfg/.trigger-eval-* "$T/cfg/skills/new-demo"
cat > "$T/early.py" <<'P'
import pathlib, sys
sys.path.insert(0, sys.argv.pop(1)); sys.dont_write_bytecode = True
import trigger_eval as t
def copytree(source, *_, **__):
    skill = pathlib.Path(source, "SKILL.md"); skill.write_text(skill.read_text() + "mine")
    raise OSError("disk full")
t.shutil.copytree = copytree
t.main()
P
env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=demo-skill python3 "$T/early.py" "$HERE" \
  --skill demo-skill --eval-set "$T/set.json" --runs 1 --as-name new-demo >/dev/null 2>&1
grep -q mine "$SKILL" && ok "a skill that was not swapped yet is left alone" || { bad "a skill was moved before the swap"; mkdir -p "$T/cfg/skills/demo-skill"; }; cp "$T/original" "$SKILL"; rm -rf "$T"/cfg/.trigger-eval-*
for name in "" new-demo; do
  DURING='rm -rf .trigger-eval-*'; ROUTED="${name:-demo-skill}"; out="$(ev --description SWEPT ${name:+--as-name "$name"} 2>&1 >/dev/null)"; code=$?; DURING=""; ROUTED=demo-skill
  [ "$code" = 0 ] && cmp -s "$SKILL" "$T/original" && [ ! -e "$T/cfg/skills/new-demo" ] && ok "the skill survives the loss of the whole holding folder (${name:-same name})" \
    || { bad "the skill was lost with the holding folder ($code): $out"; mkdir -p "$T/cfg/skills/demo-skill"; cp "$T/original" "$SKILL"; rm -rf "$T/cfg/skills/new-demo"; }; rm -rf "$T"/cfg/.trigger-eval-*
done
cat > "$T/late.py" <<'P'
import os, shutil, signal, sys
sys.path.insert(0, sys.argv.pop(1)); sys.dont_write_bytecode = True
import trigger_eval as t
real = shutil.rmtree
def rmtree(folder, **options):
    if "/.trigger-eval-" in str(folder) and signal.getsignal(signal.SIGTERM) != signal.SIG_IGN:
        for root, _, files in os.walk(folder):
            for name in files:
                os.remove(os.path.join(root, name))
                os.kill(os.getpid(), signal.SIGTERM)
    return real(folder, **options)
t.shutil.rmtree = rmtree
t.main()
P
out="$(env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=demo-skill python3 "$T/late.py" "$HERE" \
  --skill demo-skill --eval-set "$T/set.json" --runs 1 --description LATE 2>&1 >/dev/null)"; code=$?
[ "$code" = 143 ] && [ -z "$out" ] && cmp -s "$SKILL" "$T/original" && ok "a signal during the last delete reports no edit" || bad "a half-deleted copy was called an edit ($code): $out"; rm -rf "$T"/cfg/.trigger-eval-*
DURING='cp -R .trigger-eval-*/original skills/demo-skill'; ROUTED=new-demo; out="$(ev --as-name new-demo 2>&1 >/dev/null)"; code=$?; DURING=""; ROUTED=demo-skill
[ "$code" = 0 ] && cmp -s "$SKILL" "$T/original" && [ -d "$(ls -d "$T"/cfg/.trigger-eval-*)/stray" ] && [ ! -e "$T/cfg/skills/new-demo" ] \
  && ok "neither does the same skill put back there" || bad "a copy at the old name blocked the restore ($code): $out"; rm -rf "$T"/cfg/.trigger-eval-*
DURING='mkdir -p skills/demo-skill; echo mine > skills/demo-skill/new'; ROUTED=new-demo; out="$(ev --as-name new-demo 2>&1 >/dev/null)"; code=$?; DURING=""; ROUTED=demo-skill
[ "$code" = 0 ] && cmp -s "$SKILL" "$T/original" && [ "$(cat "$T"/cfg/.trigger-eval-*/stray/new)" = mine ] && [ ! -e "$T/cfg/skills/new-demo" ] \
  && ok "a folder made at the old name does not block the restore, and is kept" || bad "a new folder blocked the restore: $out"; rm -rf "$T"/cfg/.trigger-eval-*
DURING='chmod 555 skills'; out="$(ev --description STUCK 2>&1 >/dev/null)"; code=$?; DURING=""; chmod 755 "$T/cfg/skills"
[ "$code" = 1 ] && case "$out" in *"RESTORE FAILED"*) true;; *) false;; esac && ok "a restore that fails is an error, and says so" || bad "a failed restore exited $code: $out"
rm -rf "$T/cfg/skills/demo-skill"; mv "$T"/cfg/.trigger-eval-*/original "$T/cfg/skills/demo-skill"; rm -rf "$T"/cfg/.trigger-eval-*
mkdir "$T/cfg/skills/taken"; echo mine > "$T/cfg/skills/taken/f"; rm -f "$SNAP"; ev --as-name taken >/dev/null 2>&1
[ ! -e "$SNAP" ] && [ -e "$T/cfg/skills/taken/f" ] && ok "a candidate name that is in use is refused" || bad "a used name was taken over"; rm -r "$T/cfg/skills/taken"
rm -f "$SNAP"; ev --description ">-" >/dev/null 2>&1; [ ! -e "$SNAP" ] && ok "the mark of a folded description is refused" || bad ">- was scored as a description"
printf -- '---\nname: demo-skill\n---\nbody\n' > "$SKILL"; ev --description ADDED >/dev/null; has "$SNAP" 'description: "ADDED"' && ok "a skill without a description gets the candidate" || bad "the candidate was never installed"
printf -- '---\r\nname: demo-skill\r\ndescription: old\r\n---\r\nbody\r\n' > "$SKILL"; cp "$SKILL" "$T/crlf"; ev --description CRLF >/dev/null
has "$SNAP" 'description: "CRLF"' && ! has "$SNAP" old && cmp -s "$SKILL" "$T/crlf" && ok "a file with Windows line ends is tested and restored" || bad "Windows line ends broke the swap"
cp "$T/original" "$SKILL"
mkdir -p "$T/src"; mv "$T/cfg/skills/demo-skill" "$T/src/demo-skill"; ln -s "$T/src/demo-skill" "$T/cfg/skills/demo-skill"
python3 -c 'import fcntl,os,sys,time; fcntl.flock(os.open(sys.argv[1],os.O_RDONLY),fcntl.LOCK_EX); print("held",flush=True); time.sleep(30)' "$T/src" > "$T/held2" & pid=$!
for _ in $(seq 50); do [ -s "$T/held2" ] && break; sleep 0.1; done; rm -f "$SNAP"; out="$(ev --description SECOND 2>&1)"; kill "$pid"; wait "$pid" 2>/dev/null
[ ! -e "$SNAP" ] && case "$out" in *"another run"*) true;; *) false;; esac && ok "so is one on the folder that a linked skill points into" || bad "two runs overlapped through a link: $out"
rm "$T/cfg/skills/demo-skill"; mv "$T/src/demo-skill" "$T/cfg/skills/demo-skill"
printf '[{"detector_control":true,"should_trigger":true,"task":"t","fixture":{"a":"b"}},{"should_trigger":true,"task":"u"}]' > "$T/mid.json"
mid() { env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=demo-skill TOOLS="${TOOLS:-}" EMPTY="${EMPTY:-}" HANG="${HANG:-}" \
        python3 "$HERE/trigger_eval.py" --skill demo-skill --mid-task-set "$T/mid.json" --runs 1; }
TOOLS=""; out="$(mid)"
case "$out" in *'"passed": 1'*) ok "a mid-task run is scored";; *) bad "mid-task run: $out";; esac
grep -q -- "--strict-mcp-config" "$SNAP.args" && grep -qE -- "--tools Bash,Grep,Glob,Read,Skill,Edit,Write( |$)" "$SNAP.args" && ok "a mid-task session gets no connectors and a fixed list of tools" || bad "mid-task sessions are open: $(cat "$SNAP.args")"
EMPTY=1; out="$(mid)"; EMPTY=""
case "$out" in *'"routed-early"'*'"empty_at": 1'*) ok "a skill called before an empty result counts as routed early";; *) bad "routed-early was not reported: $out";; esac
rm -f "$SNAP"; HANG=1; ( exec env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=x HANG=1 \
  python3 "$HERE/trigger_eval.py" --skill demo-skill --mid-task-set "$T/mid.json" --runs 1 ) >/dev/null 2>&1 & pid=$!
for _ in $(seq 50); do [ -s "$SNAP" ] && break; sleep 0.1; done; kill -TERM "$pid"; wait "$pid" 2>/dev/null; HANG=""
[ -z "$(ls -A "$T/tmp")" ] && ok "a killed mid-task run leaves no fixture behind" || bad "left in TMPDIR: $(ls "$T/tmp" | tr '\n' ' ')"
LIMITED=LIMIT; printf '[{"detector_control":true,"should_trigger":true,"task":"LIMIT","fixture":{"a":"b"}}]' > "$T/midall.json"
out="$(env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=x python3 "$HERE/trigger_eval.py" --skill demo-skill --mid-task-set "$T/midall.json" --runs 1)"; LIMITED=""
case "$out" in *"every control session failed"*) ok "a limit during the mid-task control is named as one";; *) bad "a mid-task limit was blamed on the harness: $out";; esac
LOOK=1; for name in "" new-demo; do
  env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED="${name:-demo-skill}" python3 "$HERE/trigger_eval.py" --skill demo-skill \
    --mid-task-set "$T/mid.json" --runs 1 --description LOOKED ${name:+--as-name "$name"} >/dev/null 2>&1
  [ -s "$SNAP.beside" ] && ! grep -qE "original|candidate|trigger-eval-[^w]" "$SNAP.beside" || bad "a session can see the installed skill beside its folder"
  [ -s "$SNAP.skills" ] && ! grep -q "trigger-eval" "$SNAP.skills" || bad "the installed skill is kept where it would be loaded"
  [ ! -L "$T/cfg/skills/demo-skill" ] && has "$SNAP" LOOKED || bad "(the candidate was not tested on a real folder)"
  cmp -s "$SKILL" "$T/original" && [ ! -e "$T/cfg/skills/new-demo" ] && ok "the skill survives a session that removes the original (${name:-same name})" || { bad "the skill was lost with the original"; mkdir -p "$T/cfg/skills/demo-skill"; cp "$T/original" "$SKILL"; rm -rf "$T/cfg/skills/new-demo"; }
done; LOOK=""; rm -rf "$T/tmp"/*
ORPHAN=1; SECONDS=0; EMPTY="" ; env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=x python3 "$HERE/trigger_eval.py" --skill demo-skill \
  --mid-task-set "$T/mid.json" --runs 1 --timeout 1 >/dev/null; ORPHAN=""
[ "$SECONDS" -lt 6 ] && ok "the time limit holds when a command keeps the output open" || bad "a left-over command held the run for $SECONDS s"
NOINIT=1; out="$(mid)"; NOINIT=""
case "$out" in *'"instrument": "FAILURE"'*"did not list"*) ok "a mid-task session that does not list its tools stops the run";; *) bad "an unlisted mid-task session was scored: $out";; esac
printf '[{"detector_control":true,"should_trigger":true,"task":"t","fixture":{"a":"b"}},{"should_trigger":true,"task":"BADEND"}]' > "$T/midlimit.json"
out="$(env PATH="$T/bin:$PATH" CLAUDE_CONFIG_DIR="$T/cfg" TMPDIR="$T/tmp" SNAP="$SNAP" ROUTED=demo-skill python3 "$HERE/trigger_eval.py" --skill demo-skill --mid-task-set "$T/midlimit.json" --runs 1)"
case "$out" in *'"unscorable": 1'*) ok "a mid-task session that ends in an error is not a score";; *) bad "a mid-task error was scored: $out";; esac
TOOLS='"Bash","mcp__chat__send"'; out="$(mid)"; TOOLS=""
case "$out" in *'"instrument": "FAILURE"'*mcp__chat__send*) ok "a connector in a mid-task session stops the run";; *) bad "an unsafe mid-task session was scored: $out";; esac

echo "rename_sweep.py"
for d in repo repo/.worktrees/other; do
  mkdir -p "$T/$d/bin"; ln -s ../skills/old-one/scripts/f.sh "$T/$d/bin/f"; echo 'See `old-one`.' > "$T/$d/note.md"
done
printf '[{"plugin":"p","old":"old-one","new":"new-one"}]' > "$T/map.json"
python3 "$HERE/rename_sweep.py" --map "$T/map.json" --root "$T/repo" --apply >/dev/null
[ "$(readlink "$T/repo/bin/f")" = ../skills/new-one/scripts/f.sh ] && has "$T/repo/note.md" '`new-one`' && ok "text and symlinks are rewritten" || bad "the sweep missed a reference"
[ "$(readlink "$T/repo/.worktrees/other/bin/f")" = ../skills/old-one/scripts/f.sh ] && has "$T/repo/.worktrees/other/note.md" '`old-one`' \
  && ok "another worktree under the root is left alone" || bad "the sweep rewrote a symlink in another worktree"
python3 "$HERE/rename_sweep.py" --map "$T/map.json" --root "$T/repo" >/dev/null && ok "a swept tree reports nothing left" || bad "exact hits remain after --apply"
[ "$fail" = 0 ] && echo "all passed" || { echo "FAILED"; exit 1; }
