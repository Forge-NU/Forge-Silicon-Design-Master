#!/usr/bin/env bash
# Headless tests for "forge sync" and "forge cell" (forge/libexec/gitsync.py)
# and the git hooks in forge/share/git-hooks. No Virtuoso and no GitHub: a
# local bare repository plays GitHub, two clones play two members (alice and
# bob), and a fake OpenAccess library tree stands in for real cells. Fake
# .cdslck files that name this host and a live "sleep" stand in for open
# cellviews.
#
# Usage: bash forge/tests/test-sync.sh        (exit 0 when every check passes)
#
# The sandbox comes from forge/tests/lib.sh (removed at exit, kept with
# FORGE_TEST_KEEP=1); Git's global and system config are replaced by a
# sandbox file, so the user's ~/.gitconfig, registry, shim and workspaces are
# never touched. Most checks run gitsync.py directly, as "forge" does; one
# section goes through the dispatcher (forge --repo DIR sync ...).
source "$(dirname -- "$0")/lib.sh"
set -e

FORGE_HOME=$MASTER/forge
GS=$FORGE_HOME/libexec/gitsync.py
HOOKS=$FORGE_HOME/share/git-hooks
HOST=$(hostname -s)

sleepers=()
_sync_cleanup() {
    local p
    for p in ${sleepers[@]+"${sleepers[@]}"}; do kill "$p" 2>/dev/null || true; done
    _t_cleanup
}
trap _sync_cleanup EXIT

export FORGE_LOCK_BACKEND=claims FORGE_KEEP_REMOTE_LOCKS=0
unset FORGE_DEBUG FORGE_SYNC_ACTIVE

ok() { _t_result 0 "$1"; }
bad() {
    _t_result 1 "$1"
    if [[ -n ${2:-} ]]; then printf '%s\n' "$2" | sed 's/^/        | /'; fi
}
# expect NAME RC CMD...: run CMD, keep stdout/stderr in $T/out, $T/err.
expect() {
    local name=$1 want=$2 rc; shift 2
    set +e; "$@" >"$T/out" 2>"$T/err"; rc=$?; set -e
    if [[ $rc == "$want" ]]; then ok "$name"; else bad "$name (exit $rc, wanted $want)" "$(cat "$T/err" "$T/out")"; fi
}
check() {  # NAME CMD...: passes when CMD succeeds
    local name=$1; shift
    if "$@"; then ok "$name"; else bad "$name"; fi
}
jcheck() {  # NAME PYTHON-EXPR over d = the last command's JSON stdout
    if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if eval(sys.argv[2]) else 1)' \
        "$T/out" "$2" 2>"$T/jerr"; then ok "$1"; else bad "$1" "$(cat "$T/out" "$T/jerr")"; fi
}
errhas() {  # NAME TEXT: the last stderr mentions TEXT
    if grep -qF -- "$2" "$T/err"; then ok "$1"; else bad "$1" "stderr was: $(cat "$T/err")"; fi
}

# The two members. Each runs gitsync.py the way "forge" does.
fa() { (cd "$T/alice" && USER=alice FORGE_REPO=$T/alice python3 "$GS" "$@"); }
fb() { (cd "$T/bob" && USER=bob FORGE_REPO=$T/bob python3 "$GS" "$@"); }
ga() { git -C "$T/alice" "$@"; }
gb() { git -C "$T/bob" "$@"; }
put() {  # FILE CONTENT: write like Virtuoso would (after chmod u+w if needed)
    mkdir -p -- "$(dirname -- "$1")"
    if [[ -e $1 ]]; then chmod u+w -- "$1"; fi
    printf 'OA\0%s\0' "$2" > "$1"
}
content() { tr -d '\0' < "$1" | sed 's/^OA//'; }
writable() { [[ -w $1 ]]; }
readonly_() { [[ ! -w $1 ]]; }
fake_lock() {  # FILE LOGIN HOST PID
    mkdir -p -- "$(dirname -- "$1")"
    printf 'LockStatus\t\tLocked\nLoginName\t\t%s\nHostName\t\t%s\nProcessIdentifier\t%s\nProcessCreationTime_UTC\t%s\n' \
        "$2" "$3" "$4" "$(date +%s)" > "$1"
}
live_pid() { sleep 600 & sleepers+=("$!"); LIVE=$!; }

# ---------------------------------------------------------------- setup
git init -q --bare "$T/github.git"
git clone -q "file://$T/github.git" "$T/seed" 2>/dev/null
S=$T/seed
cp -- "$FORGE_HOME/skel/gitignore" "$S/.gitignore"
cp -- "$FORGE_HOME/skel/gitattributes" "$S/.gitattributes"
printf 'FORGE_PROJECT=demo\nFORGE_TITLE="Demo chip"\n' > "$S/forge.conf"
L=analog/libs/MyLib
mkdir -p "$S/$L"
printf 'DEFINE MyLib libs/MyLib\n' > "$S/analog/cds.lib"
printf 'CDSLIBRARY\n' > "$S/$L/cdsinfo.tag"
put "$S/$L/data.dm" lib
for c in BGR OTA INV FREE; do
    put "$S/$L/$c/schematic/sch.oa" "$c-sch-v1"
    printf 'OpenAccess\nsch.oa\n' > "$S/$L/$c/schematic/master.tag"
    put "$S/$L/$c/data.dm" "$c-dm"
done
put "$S/$L/FREE/layout/layout.oa" FREE-lay-v1
mkdir -p "$S/docs"; echo notes > "$S/docs/notes.md"
git -C "$S" add -A
git -C "$S" -c user.name=Seed -c user.email=seed@example.com commit -qm 'Start demo'
git -C "$S" push -q origin main 2>/dev/null

for who in alice bob; do
    git clone -q "file://$T/github.git" "$T/$who" 2>/dev/null
    git -C "$T/$who" config user.name "${who^} Example"
    git -C "$T/$who" config user.email "$who@example.com"
    git -C "$T/$who" config core.hooksPath "$HOOKS"
done
A=$T/alice B=$T/bob

# ---------------------------------------------------------------- status
echo '# status'
expect 'status --json on a clean checkout' 0 fa sync status --json
jcheck 'status has every contract key' \
  'set(["branch","upstream","ahead","behind","dirty","changes","open_cells","in_progress","last_fetch"]) <= set(d)'
jcheck 'status values when clean' \
  'd["branch"]=="main" and d["upstream"]=="origin/main" and d["ahead"]==0 and d["behind"]==0 and d["dirty"] is False and d["changes"]==[] and d["open_cells"]==[] and d["in_progress"] is None'
put "$A/$L/FREE/schematic/sch.oa" scratch
echo idea > "$A/docs/idea.md"
expect 'status --json with changes' 0 fa sync status --json
jcheck 'a changed .oa is reported as its cell' \
  '{"kind":"cell","path":"analog/libs/MyLib/FREE","lib":"MyLib","cell":"FREE","status":"modified"} in d["changes"] and d["dirty"]'
jcheck 'other files are reported as files' \
  '{"kind":"file","path":"docs/idea.md","lib":None,"cell":None,"status":"untracked"} in d["changes"]'
expect 'status (text) works' 0 fa sync status
expect 'discard needs --yes' 2 fa sync discard MyLib/FREE
expect 'discard MyLib/FREE --yes' 0 fa sync discard MyLib/FREE --yes
check 'discard restored the cell from HEAD' [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-sch-v1 ]
expect 'discard an untracked file' 0 fa sync discard docs/idea.md --yes
check 'the untracked file is gone' [ ! -e "$A/docs/idea.md" ]
expect 'status --fetch --json' 0 fa sync status --fetch --json
jcheck 'last_fetch is set after --fetch' 'isinstance(d["last_fetch"], int) and not d["dirty"]'

# ------------------------------------------------------- claims, perms
echo '# cell edit / list / permissions'
expect 'pull applies read-only permissions' 0 fa sync pull
check 'unclaimed cell files are read-only' readonly_ "$A/$L/BGR/schematic/sch.oa"
check 'library-level files stay writable' writable "$A/$L/data.dm"
expect 'alice: cell edit MyLib/BGR' 0 fa cell edit MyLib/BGR
check 'claimed cell is writable' writable "$A/$L/BGR/schematic/sch.oa"
check 'other cells stay read-only' readonly_ "$A/$L/OTA/schematic/sch.oa"
check 'claim file is on GitHub' git -C "$T/github.git" cat-file -e main:analog/claims/MyLib/BGR
check 'claim file records user and name' bash -c "git -C '$T/github.git' show main:analog/claims/MyLib/BGR | grep -qx 'user=alice' && git -C '$T/github.git' show main:analog/claims/MyLib/BGR | grep -qx 'name=Alice Example'"
expect 'alice: cell edit again is fine' 0 fa cell edit MyLib/BGR
expect 'bob: sync status --fetch --json' 0 fb sync status --fetch --json
jcheck 'a claim alone is behind but not work' 'd["behind"]>=1 and d["behind_work"]==0'
expect 'bob: cell edit MyLib/BGR is refused' 3 fb cell edit MyLib/BGR
errhas 'refusal names the holder' 'Alice Example'
expect 'bob: cell list --json' 0 fb cell list --json
jcheck 'cell list shows alice holding BGR' \
  'd==[{"lib":"MyLib","cell":"BGR","holder":"alice","name":"Alice Example","since":d[0]["since"],"mine":False}] and d[0]["since"]>0'
expect 'alice: cell list --json' 0 fa cell list --json
jcheck 'cell list marks it mine for alice' 'd[0]["mine"] is True'
check 'bob sees BGR read-only' readonly_ "$B/$L/BGR/schematic/sch.oa"
# git reset/stash run no hook and leave the file writable; status heals it.
chmod u+w "$B/$L/BGR/schematic/sch.oa"
expect 'bob: sync status' 0 fb sync status
check 'status makes BGR read-only again' readonly_ "$B/$L/BGR/schematic/sch.oa"
expect 'cell edit of a missing library fails' 1 fa cell edit NoLib/X
expect 'cell edit needs LIB/CELL' 2 fa cell edit docs/notes.md

# ------------------------------------------------------------- races
echo '# claim races'
# Deterministic race: bob's pre-push hook lets alice claim OTA and push first,
# so bob's claim push is no longer a fast-forward. First push wins.
mkdir -p "$T/racehooks"
cat > "$T/racehooks/pre-push" <<EOF
#!/bin/sh
if [ ! -e "$T/race-done" ]; then
    touch "$T/race-done"
    ( unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX FORGE_SYNC_ACTIVE
      cd "$A" && USER=alice FORGE_REPO="$A" python3 "$GS" cell edit MyLib/OTA ) > "$T/race-alice.log" 2>&1
    echo \$? > "$T/race-alice.rc"
fi
exec "$HOOKS/pre-push" "\$@"
EOF
chmod +x "$T/racehooks/pre-push"
gb config core.hooksPath "$T/racehooks"
expect 'bob loses the claim race for OTA (exit 3)' 3 fb cell edit MyLib/OTA
gb config core.hooksPath "$HOOKS"
check 'alice won the race' [ "$(cat "$T/race-alice.rc" 2>/dev/null)" = 0 ]
errhas 'bob is told alice has it' 'Alice Example'
check 'bob has no leftover claim commit' [ "$(gb rev-list --count origin/main..HEAD)" = 0 ]
check "bob's checkout has alice's claim, not his" grep -qx user=alice "$B/analog/claims/MyLib/OTA"
check 'GitHub says alice holds OTA' bash -c "git -C '$T/github.git' show main:analog/claims/MyLib/OTA | grep -qx user=alice"
# Real concurrency: both claim INV at once; exactly one wins.
set +e
( fa cell edit MyLib/INV >"$T/ra.out" 2>&1; echo $? >"$T/ra.rc" ) &
( fb cell edit MyLib/INV >"$T/rb.out" 2>&1; echo $? >"$T/rb.rc" ) &
wait
set -e
rcs="$(cat "$T/ra.rc") $(cat "$T/rb.rc")"
check "concurrent claims: exactly one wins (exit codes: $rcs)" bash -c "[[ '$rcs' == '0 3' || '$rcs' == '3 0' ]]"
if [[ $(cat "$T/ra.rc") == 0 ]]; then inv_holder=alice; else inv_holder=bob; fi
check 'GitHub agrees on the INV winner' bash -c "git -C '$T/github.git' show main:analog/claims/MyLib/INV | grep -qx user=$inv_holder"

# ------------------------------------------------- share, hooks, guards
echo '# share and the pre-push hook'
expect 'bob: pull' 0 fb sync pull
put "$B/$L/BGR/schematic/sch.oa" bob-was-here
expect "share refused for alice's cell" 3 fb sync share -m 'my BGR'
errhas 'share refusal names the holder' 'Alice Example'
check 'nothing was committed' [ "$(gb rev-list --count origin/main..HEAD)" = 0 ]
gb add -A && gb commit -qm 'sneaky BGR edit'
expect 'pre-push hook refuses a plain git push' 1 gb push -q origin main
errhas 'hook explains why' 'Forge stopped this push'
errhas 'hook names the cell' 'MyLib/BGR'
gb reset -q --hard origin/main
check 'bob back to GitHub state' [ "$(content "$B/$L/BGR/schematic/sch.oa")" = BGR-sch-v1 ]

echo '# open-cell guard'
put "$B/$L/FREE/schematic/sch.oa" FREE-bob-v2
expect 'bob shares FREE (unclaimed cells may be shared)' 0 fb sync share -m 'FREE v2'
live_pid; pid_free=$LIVE
fake_lock "$A/$L/FREE/schematic/sch.oa.cdslck" alice "$HOST" "$pid_free"
fake_lock "$A/$L/INV/schematic/sch.oa.cdslck" alice other-host 4242
fake_lock "$A/$L/OTA/schematic/sch.oa.cdslck" somebody "$HOST" "$pid_free"
expect 'status with open cells' 0 fa sync status --json
jcheck 'open_cells lists only the live lock of this user on this host' \
  'd["open_cells"]==[{"lib":"MyLib","cell":"FREE","view":"schematic","host":d["open_cells"][0]["host"],"pid":'"$pid_free"'}]'
expect 'pull refused while FREE (changed on GitHub) is open' 3 fa sync pull
errhas 'guard says which cell to close' 'MyLib/FREE (schematic)'
check 'nothing was pulled' [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-sch-v1 ]
expect 'discard refused while open' 3 fa sync discard MyLib/FREE --yes
kill "$pid_free"; wait "$pid_free" 2>/dev/null || true
expect 'pull works once Virtuoso is gone (stale lock)' 0 fa sync pull
check 'stale lock was ignored, not deleted' [ -e "$A/$L/FREE/schematic/sch.oa.cdslck" ]
check 'pulled FREE v2' [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-bob-v2 ]
rm -f "$A/$L/FREE/schematic/sch.oa.cdslck" "$A/$L/INV/schematic/sch.oa.cdslck" "$A/$L/OTA/schematic/sch.oa.cdslck"
# An open cell that the pull does not touch does not block it.
live_pid; pid_bgr=$LIVE
fake_lock "$A/$L/BGR/schematic/sch.oa.cdslck" alice "$HOST" "$pid_bgr"
put "$B/$L/FREE/schematic/sch.oa" FREE-bob-v3
expect 'bob shares FREE v3' 0 fb sync share -m 'FREE v3'
expect 'pull is allowed when only untouched cells are open' 0 fa sync pull
kill "$pid_bgr"; wait "$pid_bgr" 2>/dev/null || true
rm -f "$A/$L/BGR/schematic/sch.oa.cdslck"

echo '# diverged histories'
put "$A/$L/BGR/schematic/sch.oa" BGR-alice-v2
ga add -A && ga commit -qm 'BGR v2 (local commit)'
put "$B/$L/FREE/schematic/sch.oa" FREE-bob-v4
expect 'bob shares FREE v4' 0 fb sync share -m 'FREE v4'
expect 'alice pulls over her local commit (rebase)' 0 fa sync pull
expect 'status after rebase' 0 fa sync status --json
jcheck 'alice is 1 ahead, 0 behind, clean' 'd["ahead"]==1 and d["behind"]==0 and not d["dirty"]'
check 'history stays linear' [ "$(ga rev-list --merges --count HEAD)" = 0 ]
check 'alice has FREE v4' [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-bob-v4 ]
put "$A/$L/BGR/schematic/sch.oa" BGR-alice-v3-unsaved-share
put "$B/$L/FREE/schematic/sch.oa" FREE-bob-v5
expect 'bob shares FREE v5' 0 fb sync share -m 'FREE v5'
expect 'alice pulls with a local commit and unshared edits (merge)' 0 fa sync pull
check 'unshared edit untouched' [ "$(content "$A/$L/BGR/schematic/sch.oa")" = BGR-alice-v3-unsaved-share ]
check 'alice has FREE v5' [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-bob-v5 ]
check 'BGR still writable for its holder' writable "$A/$L/BGR/schematic/sch.oa"
expect 'alice shares everything' 0 fa sync share -m 'BGR v3'
check 'GitHub has BGR v3' bash -c "git -C '$T/github.git' show main:$L/BGR/schematic/sch.oa | tr -d '\\0' | grep -q BGR-alice-v3"
expect 'nothing more to share' 0 fa sync share -m 'again'
errhas 'says nothing to share' 'Nothing to share'

# ------------------------------------------------------------ conflicts
echo '# conflicts and resolve'
expect 'bob: pull' 0 fb sync pull
put "$B/$L/FREE/schematic/sch.oa" FREE-bob-c1
expect 'bob shares FREE c1' 0 fb sync share -m 'FREE c1'
put "$A/$L/FREE/schematic/sch.oa" FREE-alice-c1
put "$A/$L/FREE/layout/layout.oa" FREE-alice-lay-c1
expect 'alice share hits a conflict (exit 1)' 1 fa sync share -m 'FREE alice c1'
errhas 'conflict message explains resolve' 'forge sync resolve MyLib/FREE --mine'
expect 'status after the conflict' 0 fa sync status --json
jcheck 'no merge/rebase left in progress, cell waiting for a choice' \
  'd["in_progress"] is None and d["ahead"]==1 and d["behind"]==1 and [c["path"] for c in d["pending_conflicts"]]==["analog/libs/MyLib/FREE"]'
check "alice's version is still on disk" [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-alice-c1 ]
expect 'resolve needs --mine or --theirs' 2 fa sync resolve MyLib/FREE
expect 'resolve a cell without a conflict fails' 1 fa sync resolve MyLib/INV --mine
expect 'resolve MyLib/FREE --mine' 0 fa sync resolve MyLib/FREE --mine
check 'kept alice schematic' [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-alice-c1 ]
check 'kept alice layout' [ "$(content "$A/$L/FREE/layout/layout.oa")" = FREE-alice-lay-c1 ]
expect 'alice shares the resolved cell' 0 fa sync share -m 'after resolve'
expect 'bob: pull gets alice version' 0 fb sync pull
check 'bob has alice FREE' [ "$(content "$B/$L/FREE/schematic/sch.oa")" = FREE-alice-c1 ]
# --theirs takes the whole cell, even files only you changed.
put "$B/$L/FREE/schematic/sch.oa" FREE-bob-c2
expect 'bob shares FREE c2' 0 fb sync share -m 'FREE c2'
put "$A/$L/FREE/schematic/sch.oa" FREE-alice-c2
put "$A/$L/FREE/layout/layout.oa" FREE-alice-lay-c2
expect 'alice share conflicts again' 1 fa sync share -m 'FREE alice c2'
expect 'resolve MyLib/FREE --theirs' 0 fa sync resolve MyLib/FREE --theirs
check 'took bob schematic' [ "$(content "$A/$L/FREE/schematic/sch.oa")" = FREE-bob-c2 ]
check 'whole cell: layout back to the GitHub version' [ "$(content "$A/$L/FREE/layout/layout.oa")" = FREE-alice-lay-c1 ]
expect 'status after --theirs' 0 fa sync status --json
jcheck 'nothing left to share or choose' 'd["ahead"]==0 and d["behind"]==0 and not d["dirty"] and d["pending_conflicts"]==[]'

# ------------------------------------------------------------- done/release
echo '# cell done / release'
put "$A/$L/BGR/schematic/sch.oa" BGR-alice-v4
expect 'done refused with unshared changes' 3 fa cell done MyLib/BGR
expect 'done --share needs a message' 2 fa cell done MyLib/BGR --share
expect 'done --share -m' 0 fa cell done MyLib/BGR --share -m 'BGR v4'
check 'claim removed on GitHub' bash -c "! git -C '$T/github.git' cat-file -e main:analog/claims/MyLib/BGR 2>/dev/null"
check 'BGR v4 is on GitHub' bash -c "git -C '$T/github.git' show main:$L/BGR/schematic/sch.oa | tr -d '\\0' | grep -q BGR-alice-v4"
check 'BGR is read-only after done' readonly_ "$A/$L/BGR/schematic/sch.oa"
expect 'done again is harmless' 0 fa cell done MyLib/BGR
expect 'bob can now claim BGR' 0 fb cell edit MyLib/BGR
check 'bob has BGR v4' [ "$(content "$B/$L/BGR/schematic/sch.oa")" = BGR-alice-v4 ]
expect 'alice cannot finish bob cell' 3 fa cell done MyLib/BGR
expect 'release needs --force and --reason' 2 fb cell release MyLib/OTA --force
expect 'bob force-releases alice stale OTA claim' 0 fb cell release MyLib/OTA --force --reason 'alice left the team'
check 'OTA claim gone on GitHub' bash -c "! git -C '$T/github.git' cat-file -e main:analog/claims/MyLib/OTA 2>/dev/null"
check 'release reason is in the history' bash -c "git -C '$T/github.git' log -1 --format=%s main | grep -q 'alice left the team'"
expect 'alice: pull' 0 fa sync pull
expect 'alice: cell list' 0 fa cell list --json
jcheck 'alice no longer holds OTA' 'not any(c["cell"]=="OTA" for c in d)'
check 'OTA read-only for alice after release' readonly_ "$A/$L/OTA/schematic/sch.oa"
# A terminal user's plain "git pull" still gets read-only cells (post-merge hook).
chmod u+w "$A/$L/OTA/schematic/sch.oa"
put "$B/$L/BGR/schematic/sch.oa" BGR-bob-v5
expect 'bob shares BGR v5' 0 fb sync share -m 'BGR v5'
ga pull -q --ff-only >/dev/null 2>&1
check 'post-merge hook re-applied read-only' readonly_ "$A/$L/OTA/schematic/sch.oa"

# ---------------------------------------------------------------- log
echo '# log'
expect 'log --json' 0 fa sync log --json
jcheck 'log entries have the contract keys' \
  'd and all(set(["commit","short","author","date","subject","cells"]) <= set(e) and isinstance(e["date"], int) for e in d)'
jcheck 'log lists cells as lib/cell' '"MyLib/BGR" in d[0]["cells"] and d[0]["author"]=="Bob Example"'
expect 'log -n 2 --json MyLib/FREE' 0 fa sync log -n 2 --json MyLib/FREE
jcheck 'log for one cell' 'len(d)==2 and all("MyLib/FREE" in e["cells"] for e in d)'
expect 'log (text)' 0 fa sync log -n 3

# ---------------------------------------------------------- dispatcher
echo '# through the dispatcher'
expect 'forge --repo DIR sync status --json' 0 env USER=alice bash "$FORGE_BIN" --repo "$A" sync status --json
jcheck 'dispatcher status has the backend and no pending conflicts' 'd["backend"]=="claims" and d["pending_conflicts"]==[]'
expect 'forge --repo DIR cell list --json' 0 env USER=alice bash "$FORGE_BIN" --repo "$A" cell list --json
jcheck 'dispatcher cell list is a list' 'isinstance(d, list)'

# ---------------------------------------------------------------- misc
echo '# misc'
expect 'unknown subcommand is a usage error' 2 fa sync frobnicate
expect 'no FORGE_REPO is an error' 1 env -u FORGE_REPO python3 "$GS" sync status
if ! git lfs version >/dev/null 2>&1; then
    expect 'lfs back end without git-lfs fails clearly' 1 env FORGE_LOCK_BACKEND=lfs FORGE_REPO="$A" python3 "$GS" cell list
    errhas 'lfs message says what to do' 'forge install'
fi

set +e
t_done
