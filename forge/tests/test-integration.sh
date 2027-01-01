#!/usr/bin/env bash
# End-to-end test of the pieces together, through the real dispatcher only:
# install -> new-project -> publish -> two members join from the catalog ->
# git hooks -> cell claims and read-only cells -> share/pull -> pre-push hook
# -> JSON shapes -> conflicts on a digital text file and on a cell, resolved
# with "forge sync resolve". No Cadence, GitHub or network: a bare repository
# under the sandbox plays GitHub.
#
# The project lead uses lib.sh's sandbox as is. alice and bob each get their
# own USER, Git identity (GIT_CONFIG_GLOBAL), registry, projects and
# workspace folders inside the sandbox (claims match on $USER).
#
# Optional: FORGE_TEST_NETWORK=1 also downloads git-lfs from GitHub into the
# sandbox (forge install with FORGE_LOCK_BACKEND=lfs).
# Optional: FORGE_TEST_HUB=1 also runs the Hub selftest against the real
# dispatcher and alice's real project on a private Xvfb (screenshots in
# FORGE_TEST_HUB_SHOTS, default $T/hub-shots).
want_hub=${FORGE_TEST_HUB:-0} hub_shots=${FORGE_TEST_HUB_SHOTS:-}   # lib.sh clears FORGE_*
want_net=${FORGE_TEST_NETWORK:-0}
source "$(dirname -- "$0")/lib.sh"

HOOKS=$MASTER/forge/share/git-hooks
L=analog/libs/MyLib

# ------------------------------------------------------------ the members
member_env() {  # NAME: per-member environment, as "export" lines
    local who=$1 d=$T/members/$1
    mkdir -p -- "$d/config" "$d/share" "$d/bin"
    if [[ ! -f $d/gitconfig ]]; then
        GIT_CONFIG_GLOBAL=$d/gitconfig git config --global user.name "${who^} Example"
        GIT_CONFIG_GLOBAL=$d/gitconfig git config --global user.email "$who@example.com"
        GIT_CONFIG_GLOBAL=$d/gitconfig git config --global init.defaultBranch main
        GIT_CONFIG_GLOBAL=$d/gitconfig git config --global advice.detachedHead false
    fi
}
as() {  # NAME CMD...: run CMD as member NAME (in a subshell)
    local who=$1 d=$T/members/$1; shift
    member_env "$who"
    ( export USER=$who LOGNAME=$who GIT_CONFIG_GLOBAL=$d/gitconfig \
             FORGE_CONFIG_DIR=$d/config FORGE_WORK_ROOT=$d/forge-work FORGE_SHIM_DIR=$d/bin \
             FORGE_PROJECTS_ROOT=$d/projects FORGE_DESKTOP_DIR=$d/Desktop XDG_DATA_HOME=$d/share
      "$@" )
}
fa() { as alice forge --repo "$A" "$@"; }
fb() { as bob forge --repo "$B" "$@"; }
put() {  # FILE CONTENT: write like Virtuoso would (after chmod u+w if needed)
    mkdir -p -- "$(dirname -- "$1")"
    if [[ -e $1 ]]; then chmod u+w -- "$1"; fi
    printf 'OA\0%s\0' "$2" > "$1"
}
content() { tr -d '\0' < "$1" | sed 's/^OA//'; }
jq_() {  # PYTHON-EXPR: test the JSON in $T/last.out (d)
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if eval(sys.argv[2]) else 1)' \
        "$T/last.out" "$1"
}
t_json() {  # DESC PYTHON-EXPR
    if jq_ "$2" 2>"$T/jq.err"; then _t_result 0 "$1"; else _t_result 1 "$1"; _t_show; sed 's/^/        | /' "$T/jq.err"; fi
}
t_stdout_json() {  # DESC CMD...: CMD succeeds and its stdout alone is JSON
    local desc=$1 rc=0; shift
    "$@" >"$T/last.out" 2>"$T/last.err" || rc=$?
    if [[ $rc == 0 ]] && python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$T/last.out" 2>/dev/null; then
        _t_result 0 "$desc"
    else
        _t_result 1 "$desc (exit $rc)"; _t_show; sed -n '1,20p' "$T/last.err" | sed 's/^/        ! /'
    fi
}
writable() { [[ -w $1 ]]; }
readonly_() { [[ ! -w $1 ]]; }

# ------------------------------------------------- lead: install, create
echo '# install and new project (project lead)'
t_ok 'forge install --no-bootstrap --no-desktop' forge install --no-bootstrap --no-desktop
t_ok 'the shim is installed' test -x "$FORGE_SHIM_DIR/forge"
t_eq 'the master is recorded' "$MASTER" "$(head -n 1 "$FORGE_CONFIG_DIR/master" 2>/dev/null)"
LEAD=$(t_new_project chip --title 'Test chip' --analog --digital) || { echo 'cannot continue'; t_done; }
t_ok 'new project has analog, digital, integration' test -d "$LEAD/analog/claims" -a -d "$LEAD/digital" -a -d "$LEAD/integration"
t_ok 'new project has no forge/ folder' test ! -e "$LEAD/forge"
t_eq 'setup pointed the lead checkout at the master hooks' "$HOOKS" "$(git -C "$LEAD" config core.hooksPath)"
URL=$(t_publish "$LEAD") || { echo 'cannot continue'; t_done; }
t_ok 'published to the fake GitHub' git -C "$T/remotes/chip.git" rev-parse --verify -q main

export FORGE_CATALOG=$T/catalog.tsv
printf '# test catalog\nchip\tTest chip\t%s\tanalog,digital,integration\tactive\n' "$URL" > "$FORGE_CATALOG"

# ------------------------------------------------------- members join
echo '# alice and bob join from the catalog'
as alice forge catalog --json >"$T/last.out" 2>&1
t_json 'catalog --json lists chip, not joined yet' \
  'd==[{"name":"chip","title":"Test chip","url":"'"$URL"'","areas":["analog","digital","integration"],"status":"active","joined":False}]'
as alice forge join chip --no-bootstrap --no-desktop >"$T/alice-join.out" 2>"$T/alice-join.err"
t_eq 'alice: join prints only the checkout path on stdout' "$T/members/alice/projects/chip" "$(cat "$T/alice-join.out")"
as bob forge join chip --no-bootstrap --no-desktop >"$T/bob-join.out" 2>"$T/bob-join.err"
t_eq 'bob: join prints only the checkout path on stdout' "$T/members/bob/projects/chip" "$(cat "$T/bob-join.out")"
A=$T/members/alice/projects/chip B=$T/members/bob/projects/chip
[[ -d $A && -d $B ]] || { cat "$T/alice-join.err" "$T/bob-join.err"; echo 'cannot continue'; t_done; }
t_eq 'alice: setup installed core.hooksPath' "$HOOKS" "$(git -C "$A" config core.hooksPath)"
t_eq 'bob: setup installed core.hooksPath' "$HOOKS" "$(git -C "$B" config core.hooksPath)"
as alice forge catalog --json >"$T/last.out" 2>&1
t_json 'catalog --json now says joined' 'd[0]["joined"] is True'
t_stdout_json 'alice: list --json' as alice forge list --json
t_json 'list --json shape' \
  'len(d)==1 and set(d[0])>=set(["project","title","checkout","workspace","areas","exists"]) and d[0]["project"]=="chip" and d[0]["checkout"]=="'"$A"'" and d[0]["areas"]==["analog","digital","integration"] and d[0]["exists"] is True'
WA=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[0]["workspace"])' "$T/last.out")
t_ok "alice's workspace exists, separate from the lead's" test -d "$WA" -a "$WA" != "$FORGE_WORK_ROOT/chip"
t_ok "alice's workspace points at her checkout" grep -qx "$A" "$WA/.forge/repo"
t_ok 'the only project is selected without --repo' as alice forge info
t_has 'info names alice checkout' "$(cat "$T/last.out")" "$A"

# ---------------------------------------------- analog data, shared once
echo '# a library of cells, shared by alice'
mkdir -p "$A/$L"
printf 'CDSLIBRARY\n' > "$A/$L/cdsinfo.tag"
put "$A/$L/data.dm" lib
for c in BGR OTA FREE; do
    put "$A/$L/$c/schematic/sch.oa" "$c-v1"
    printf 'OpenAccess\nsch.oa\n' > "$A/$L/$c/schematic/master.tag"
    put "$A/$L/$c/symbol/symbol.oa" "$c-sym-v1"
done
printf 'DEFINE MyLib libs/MyLib\n' >> "$A/analog/cds.lib"
t_stdout_json 'alice: sync status --json sees new cells' fa sync status --json
t_json 'status has every contract key' \
  'set(["branch","upstream","ahead","behind","dirty","changes","open_cells","in_progress","last_fetch","pending_conflicts","backend","fetch_error"]) <= set(d)'
t_json 'new cells are reported as cells, cds.lib as a file' \
  '{"kind":"cell","path":"'"$L"'/BGR","lib":"MyLib","cell":"BGR","status":"untracked"} in d["changes"] and any(c["path"]=="analog/cds.lib" and c["kind"]=="file" for c in d["changes"]) and d["backend"]=="claims" and d["pending_conflicts"]==[]'
t_ok 'alice: sync share the library' fa sync share -m 'Add MyLib'
t_ok 'the library is on GitHub' git -C "$T/remotes/chip.git" cat-file -e "main:$L/BGR/schematic/sch.oa"
t_ok 'bob: sync pull gets it' fb sync pull
t_eq 'bob has BGR v1' BGR-v1 "$(content "$B/$L/BGR/schematic/sch.oa")"
t_ok "bob's copy of an unclaimed cell is read-only" readonly_ "$B/$L/BGR/schematic/sch.oa"
t_ok 'bob: choices analog-cells lists the cells' fb choices analog-cells
t_has 'choices has MyLib/BGR' "$(cat "$T/last.out")" MyLib/BGR

# ----------------------------------------------------------- claims
echo '# claims'
t_ok 'alice: cell edit MyLib/BGR' fa cell edit MyLib/BGR
t_ok 'BGR is writable for alice' writable "$A/$L/BGR/schematic/sch.oa"
t_ok 'bob: sync pull gets the claim' fb sync pull
t_ok "bob's BGR stays read-only" readonly_ "$B/$L/BGR/schematic/sch.oa"
t_status 'bob: cell edit MyLib/BGR is refused (exit 3)' 3 fb cell edit MyLib/BGR
t_has 'the refusal names alice' "$(cat "$T/last.out")" 'Alice Example'
t_stdout_json 'bob: cell list --json' fb cell list --json
t_json 'cell list shape: alice holds BGR, not mine for bob' \
  'len(d)==1 and set(d[0])>=set(["lib","cell","holder","name","since","mine"]) and d[0]["lib"]=="MyLib" and d[0]["cell"]=="BGR" and d[0]["holder"]=="alice" and d[0]["name"]=="Alice Example" and d[0]["mine"] is False and isinstance(d[0]["since"], int)'
t_stdout_json 'alice: cell list --json' fa cell list --json
t_json 'mine for alice' 'd[0]["mine"] is True'

echo '# alice edits and finishes; bob takes over'
put "$A/$L/BGR/schematic/sch.oa" BGR-alice-v2
t_ok 'alice: sync share' fa sync share -m 'BGR v2'
t_ok 'alice: cell done MyLib/BGR' fa cell done MyLib/BGR
t_ok 'BGR is read-only for alice again' readonly_ "$A/$L/BGR/schematic/sch.oa"
t_ok 'bob: sync pull' fb sync pull
t_eq 'bob has alice BGR v2' BGR-alice-v2 "$(content "$B/$L/BGR/schematic/sch.oa")"
t_ok 'still read-only before his claim' readonly_ "$B/$L/BGR/schematic/sch.oa"
t_ok 'bob: cell edit MyLib/BGR' fb cell edit MyLib/BGR
t_ok 'BGR is writable for bob after his claim' writable "$B/$L/BGR/schematic/sch.oa"

# ------------------------------------------------------- pre-push hook
echo '# a plain git push over a claimed cell'
t_ok 'alice: cell edit MyLib/OTA' fa cell edit MyLib/OTA
t_ok 'bob: sync pull' fb sync pull
put "$B/$L/OTA/schematic/sch.oa" OTA-bob-sneaky
git -C "$B" add -A && GIT_CONFIG_GLOBAL=$T/members/bob/gitconfig git -C "$B" commit -qm 'sneaky OTA edit'
t_status 'plain git push is refused by the pre-push hook' 1 \
    as bob git -C "$B" push -q origin main
t_has 'the hook explains why' "$(cat "$T/last.out")" 'Forge stopped this push'
t_has 'the hook names the cell' "$(cat "$T/last.out")" 'MyLib/OTA'
t_ok 'nothing reached GitHub' bash -c "git -C '$T/remotes/chip.git' show main:$L/OTA/schematic/sch.oa | tr -d '\\0' | grep -q OTA-v1"
t_status 'bob: sync share of it is refused too (exit 3)' 3 fb sync share -m 'OTA again'
as bob git -C "$B" reset -q --hard origin/main
t_ok 'bob: sync pull after the reset' fb sync pull
t_ok 'OTA read-only again for bob' readonly_ "$B/$L/OTA/schematic/sch.oa"
t_ok 'alice: cell done MyLib/OTA' fa cell done MyLib/OTA
t_ok 'bob: cell done MyLib/BGR' fb cell done MyLib/BGR

# ---------------------------------------------------------- conflicts
echo '# conflict on a text file in digital/'
t_ok 'alice: sync pull' fa sync pull
t_ok 'bob: sync pull' fb sync pull
printf '%s\n' '// alice was here' '-F blocks/a/a.f' >> "$A/digital/digital.f"
printf '%s\n' '// bob was here' '-F blocks/b/b.f' >> "$B/digital/digital.f"
t_ok 'alice shares digital.f' fa sync share -m 'alice: digital.f'
t_status 'bob: share hits a conflict (exit 1)' 1 fb sync share -m 'bob: digital.f'
t_has 'the message says how to resolve' "$(cat "$T/last.out")" 'forge sync resolve digital/digital.f'
t_stdout_json 'bob: sync status --json after the conflict' fb sync status --json
t_json 'nothing left in progress; digital.f waits for a choice' \
  'd["in_progress"] is None and d["pending_conflicts"]==[{"kind":"file","path":"digital/digital.f","lib":None,"cell":None}]'
t_has "bob's own version is still on disk" "$(cat "$B/digital/digital.f")" 'bob was here'
t_ok 'bob: sync resolve digital/digital.f --mine' fb sync resolve digital/digital.f --mine
t_has 'kept bob digital.f' "$(cat "$B/digital/digital.f")" 'bob was here'
t_stdout_json 'bob: status after resolve' fb sync status --json
t_json 'no pending conflicts left' 'd["pending_conflicts"]==[] and d["in_progress"] is None and d["behind"]==0'
t_ok 'bob: share after resolve' fb sync share -m 'bob: digital.f'
t_ok 'alice: pull gets bob digital.f' fa sync pull
t_has 'alice has bob digital.f' "$(cat "$A/digital/digital.f")" 'bob was here'

echo '# conflict on a cell'
put "$A/$L/FREE/schematic/sch.oa" FREE-alice
put "$B/$L/FREE/schematic/sch.oa" FREE-bob
put "$B/$L/FREE/symbol/symbol.oa" FREE-sym-bob
t_ok 'alice shares FREE (unclaimed cells may be shared)' fa sync share -m 'FREE alice'
t_status 'bob: pull is refused over his unshared edits to FREE (exit 3)' 3 fb sync pull
t_status 'bob: share hits a cell conflict (exit 1)' 1 fb sync share -m 'FREE bob'
t_has 'the message names the cell' "$(cat "$T/last.out")" 'forge sync resolve MyLib/FREE'
t_stdout_json 'bob: status --json' fb sync status --json
t_json 'the cell waits for a choice' \
  'd["pending_conflicts"]==[{"kind":"cell","path":"'"$L"'/FREE","lib":"MyLib","cell":"FREE"}]'
t_ok 'bob: sync resolve MyLib/FREE --theirs' fb sync resolve MyLib/FREE --theirs
t_eq "bob took alice's schematic" FREE-alice "$(content "$B/$L/FREE/schematic/sch.oa")"
t_eq 'whole cell: symbol back to the shared version' FREE-sym-v1 "$(content "$B/$L/FREE/symbol/symbol.oa")"
t_stdout_json 'bob: status after --theirs' fb sync status --json
t_json 'clean and up to date' 'd["pending_conflicts"]==[] and not d["dirty"] and d["ahead"]==0 and d["behind"]==0'
t_stdout_json 'bob: sync log --json' fb sync log -n 5 --json
t_json 'log shape and cells' \
  'all(set(["commit","short","author","date","subject","cells"]) <= set(e) for e in d) and "MyLib/FREE" in d[0]["cells"] and d[0]["author"]=="Alice Example"'

echo '# selection from the workspace, and the Hub queries'
in_ws() { (cd "$WA" && as alice forge "$@"); }
t_stdout_json 'alice: sync status --json from her workspace (no --repo)' in_ws sync status --json
t_json 'it is her checkout' 'd["branch"]=="main" and d["upstream"]=="origin/main"'
t_stdout_json 'alice: tasks --json' fa tasks --json
t_json 'tasks include analog and digital ones' \
  'any(t["area"]=="analog" for t in d) and any(t["area"]=="digital" for t in d) and all(set(["id","title","command","inputs"]) <= set(t) for t in d)'
t_stdout_json 'alice: tools --json' fa tools --json
t_json 'tools list Virtuoso and Genus' '{"virtuoso","genus"} <= set(t["id"] for t in d)'
t_stdout_json 'alice: running --json' fa running --json
t_json 'nothing running' 'd==[]'

echo '# the zenity launcher (forge gui fallback), without a display'
legacy() {  # MEMBER ARGS...: forge gui through the zenity fallback, no display
    local who=$1; shift
    as "$who" env -u DISPLAY -u WAYLAND_DISPLAY FORGE_HUB_LEGACY=1 bash "$FORGE_BIN" gui "$@"
}
t_ok 'gui.sh --actions' legacy alice --actions "$A"
t_has 'menu offers Virtuoso' "$(cat "$T/last.out")" $'virtuoso\tVirtuoso'
t_has 'menu offers Share my work' "$(cat "$T/last.out")" $'share\tShare my work'
printf '%s\n' '// shared from the launcher' >> "$B/digital/digital.f"
t_ok 'gui.sh --do share (bob)' as bob env FORGE_GUI_ANSWER='launcher share' \
    bash -c 'unset DISPLAY WAYLAND_DISPLAY; FORGE_HUB_LEGACY=1 bash "$0" gui --do share "$1"' "$FORGE_BIN" "$B"
t_ok 'the launcher share reached GitHub' bash -c "git -C '$T/remotes/chip.git' log -1 --format=%s main | grep -qx 'launcher share'"
t_ok 'gui.sh --do pull (alice)' as alice env FORGE_GUI_YES=1 \
    bash -c 'unset DISPLAY WAYLAND_DISPLAY; FORGE_HUB_LEGACY=1 bash "$0" gui --do pull "$1"' "$FORGE_BIN" "$A"
t_has 'alice got it' "$(cat "$A/digital/digital.f")" 'shared from the launcher'
t_ok 'gui.sh --do status (alice)' legacy alice --do status "$A"
t_has 'status shows forge sync status' "$(cat "$T/last.out")" 'No changes to share'
t_has 'status shows forge cell list' "$(cat "$T/last.out")" 'Nobody is editing any cell'
t_ok 'gui.sh --do pull without a yes does nothing' legacy alice --do pull "$A"

echo '# git-lfs bootstrap (per user, into the sandbox state folder)'
printf 'not a release\n' > "$T/bad-lfs.tgz"
t_status 'a tarball with the wrong SHA-256 is refused' 1 \
    env FORGE_GIT_LFS_TARBALL="$T/bad-lfs.tgz" bash "$MASTER/forge/libexec/bootstrap-git-lfs.sh"
t_has 'it says why' "$(cat "$T/last.out")" 'does not match the expected SHA-256'
t_ok 'nothing was installed' test ! -e "$FORGE_EDA_STATE/bin/git-lfs" -a -z "$(ls -d "$FORGE_EDA_STATE"/git-lfs-* 2>/dev/null)"
if [[ $want_net == 1 ]]; then
    t_mock_cadence
    printf '#!/bin/sh\n' > "$FORGE_XVFB_ROOT/usr/bin/Xvfb"; chmod +x "$FORGE_XVFB_ROOT/usr/bin/Xvfb"
    t_ok 'forge install with FORGE_LOCK_BACKEND=lfs installs git-lfs' \
        env FORGE_LOCK_BACKEND=lfs bash "$FORGE_BIN" install --no-desktop
    t_ok 'git-lfs is linked in the state folder' test -x "$FORGE_EDA_STATE/bin/git-lfs"
    t_ok 'forge commands find it (git lfs version)' bash -c "source '$MASTER/forge/lib/common.sh' && git lfs version"
    t_ok 'rerun is a no-op' bash "$MASTER/forge/libexec/bootstrap-git-lfs.sh"
    t_has 'it says ok' "$(cat "$T/last.out")" 'git-lfs: ok'
    as alice env FORGE_LOCK_BACKEND=lfs bash "$FORGE_BIN" --repo "$A" cell list --json >"$T/last.out" 2>&1
    if grep -q 'git-lfs is not installed' "$T/last.out"; then _t_result 1 'the lfs back end sees git-lfs'; _t_show
    else _t_result 0 'the lfs back end sees git-lfs'; fi
else
    echo '  skip  download and install git-lfs (set FORGE_TEST_NETWORK=1)'
fi

# --------------------------------------------- optional: Hub on real data
if [[ $want_hub == 1 ]]; then
    echo '# Hub selftest against the real dispatcher'
    shots=${hub_shots:-$T/hub-shots}
    # Alice's view for the Hub: editing OTA, and a conflict on FREE waiting
    # for her choice (bob shared FREE while she changed it too).
    fa cell edit MyLib/OTA >/dev/null 2>&1
    put "$B/$L/FREE/schematic/sch.oa" FREE-bob-hub
    fb sync share -m 'FREE bob hub' >/dev/null 2>&1
    put "$A/$L/FREE/schematic/sch.oa" FREE-alice-hub
    t_status 'alice: share hits a conflict for the Hub to show' 1 fa sync share -m 'FREE alice hub'
    xvfb=$(ls -d "$HOME"/.local/share/forge-silicon/xvfb-*/usr/bin/Xvfb 2>/dev/null | head -n 1)
    [[ -x /usr/bin/Xvfb ]] && xvfb=/usr/bin/Xvfb
    if [[ -z $xvfb ]]; then
        echo '  skip  no Xvfb'
    else
        xlib=$(dirname -- "$(dirname -- "$xvfb")")/lib64
        LD_LIBRARY_PATH=$xlib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} \
            "$xvfb" -displayfd 3 -screen 0 1400x1000x24 -nolisten tcp 3>"$T/display" 2>"$T/xvfb.log" &
        xvfb_pid=$!
        for _ in $(seq 50); do [[ -s $T/display ]] && break; sleep 0.2; done
        if [[ -s $T/display ]]; then
            mkdir -p -- "$shots"
            ( export DISPLAY=:$(head -n 1 "$T/display"); unset WAYLAND_DISPLAY
              cd "$A" && as alice timeout 240 bash "$FORGE_BIN" gui --selftest --shots "$shots" ) \
                >"$T/hub.log" 2>&1
            rc=$?
            if [[ $rc == 0 ]] && ! grep -q Traceback "$T/hub.log"; then _t_result 0 'hub selftest on real JSON'
            else _t_result 1 "hub selftest on real JSON (exit $rc)"; sed -n '1,60p' "$T/hub.log" | sed 's/^/        | /'; fi
            t_ok 'hub: Sync tab screenshot' test -s "$shots/05-sync.png"
            t_ok 'hub: conflict dialog screenshot' test -s "$shots/15-conflict.png"
            t_ok 'hub offered Keep mine/theirs for MyLib/FREE' grep -q '^\[conflict\] MyLib/FREE' "$T/hub.log"
            grep -q 'not available' "$T/hub.log" && { _t_result 1 'hub said "not available" for a real command'; grep 'not available' "$T/hub.log" | head; }
        else
            _t_result 1 'private Xvfb did not start'; cat "$T/xvfb.log"
        fi
        kill "$xvfb_pid" 2>/dev/null; wait "$xvfb_pid" 2>/dev/null
    fi
fi

t_done
