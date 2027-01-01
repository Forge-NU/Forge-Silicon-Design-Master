#!/usr/bin/env bash
# Test the Virtuoso Forge menu (forge/share/skill/forge-menu.il) in a real,
# headless Virtuoso: a workspace made by pdk.py (PDK "none") whose .cdsinit
# loads the menu, a private Xvfb, and a stub instead of the forge command.
# Checks the menus in the CIW and in schematic/layout windows, each item's
# command line, exit-status handling (0, 1, 3) and the edit/read mode switches.
#
# Usage: bash forge/tests/test-virtuoso-menu.sh   (about a minute)
# Prints SKIP and exits 0 when Virtuoso, Motif, Xvfb or the license server
# is not available. FORGE_TEST_DISPLAY=:N uses that display instead of
# starting Xvfb. FORGE_TEST_KEEP=1 keeps the sandbox.
set -uo pipefail
FORGE_HOME=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
# Settings as forge reads them: defaults, the user's config, then FORGE_*
# variables from the environment.
saved_env=$(for v in $(compgen -e); do [[ $v == FORGE_* ]] && declare -p "$v"; done)
source "$FORGE_HOME/lib/defaults.sh"
if [[ -f ${XDG_CONFIG_HOME:-$HOME/.config}/forge-silicon/config.sh ]]; then
    source "${XDG_CONFIG_HOME:-$HOME/.config}/forge-silicon/config.sh"
fi
eval "$saved_env"
source "$FORGE_HOME/lib/xvfb.sh"

skip() { failed=0; echo "SKIP test-virtuoso-menu: $*"; exit 0; }
vhome=$FORGE_CADENCE_ROOT/$FORGE_VIRTUOSO_RELEASE
virtuoso=$vhome/tools/dfII/bin/virtuoso
[[ -x $virtuoso ]] || skip "no Virtuoso at $virtuoso"
[[ -r $FORGE_MOTIF_ROOT/usr/lib64/libXm.so.4 ]] || skip "no Motif at $FORGE_MOTIF_ROOT (forge setup installs it)"
lic_host=${FORGE_CADENCE_LICENSE#*@} lic_port=${FORGE_CADENCE_LICENSE%@*}
timeout 4 bash -c "exec 3<>/dev/tcp/$lic_host/$lic_port" 2>/dev/null ||
    skip "license server $FORGE_CADENCE_LICENSE does not answer"

mkdir -p "$HOME/.cache"
T=$(mktemp -d "$HOME/.cache/forge-test-vmenu-XXXXXX")
vpid=''
cleanup() {
    [[ -n $vpid ]] && kill "$vpid" 2>/dev/null
    forge_xvfb_stop
    if [[ ${FORGE_TEST_KEEP:-} == 1 || ${failed:-1} != 0 ]]; then echo "Sandbox kept: $T"
    else rm -rf -- "$T"; fi
}
trap cleanup EXIT
forge_xvfb_start || skip 'no Xvfb to run Virtuoso on (set FORGE_TEST_DISPLAY=:N to use a display)'

repo=$T/repo ws=$T/ws
mkdir -p "$repo/analog/libs" "$T/home"
printf -- '-- test\n' > "$repo/analog/cds.lib"
python3 "$FORGE_HOME/libexec/pdk.py" setup --pdk none --state "$T/state" --workspace "$ws" \
    --repo "$repo" --project vmenu --analog >/dev/null || { failed=1; echo 'FAIL pdk.py setup'; exit 1; }
grep -q 'forge-menu.il' "$ws/.forge/forge.il" || { failed=1; echo 'FAIL .forge/forge.il does not load the menu'; exit 1; }
# The workspace .cdsinit must also load the user's own ~/.cdsinit.
echo 'ForgeTestHomeLoaded = t' > "$T/home/.cdsinit"
# The campus license has no Schematic/Layout L features; without these
# Virtuoso stops at a modal "Next License" question when a window opens.
for v in VSEL VLSL; do echo "license ${v}_UseNextLicense string \"always\""; done > "$T/home/.cdsenv"

# Stub for "bash forge": records its arguments, answers like forge would.
cat > "$T/stub.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s|' "$@" >> "$FORGE_TEST_STUB_LOG"; echo >> "$FORGE_TEST_STUB_LOG"
case "$3 ${4:-}" in
  'cell edit') echo "You now hold $5.";;
  'cell done') echo "$5 has changes from someone else; get the latest first." >&2; exit 3;;
  'sync share') echo 'Shared 1 change.';;
  'sync pull') echo 'Your change to MenuLib/inv conflicts with the team version.' >&2; exit 1;;
  'analog share-lib'|'analog export-netlist') echo "ok $*";;
  'gui '*) ;;
  *) echo "stub: unexpected $*" >&2; exit 9;;
esac
EOF

cat > "$T/test.il" <<'EOF'
ForgeTestFails = 0
procedure(ForgeTestCheck(name ok @optional detail)
  if(ok then printf("FORGE_MENU_OK %s\n" name)
  else ForgeTestFails = ForgeTestFails + 1 printf("FORGE_MENU_FAIL %s %L\n" name detail)))
procedure(ForgeTestJob(child)
  ;; Wait for a menu command; its result is ForgeMenuLast.
  ForgeMenuLast = nil
  when(child ipcWait(child))
  ForgeMenuLast)
procedure(ForgeTestMode(w) deGetCellView(w)~>mode)
procedure(ForgeTestNewCell(lib cell view type)
  let((cv) cv = dbOpenCellViewByType(lib cell view type "w") dbSave(cv) dbClose(cv)))

let((repo ws ciw w wl w2 job)
  repo = getShellEnvVar("FORGE_TEST_REPO") ws = getShellEnvVar("FORGE_TEST_WS")
  ciw = hiGetCIWindow()
  ForgeTestCheck("home-cdsinit-loaded" boundp('ForgeTestHomeLoaded) && ForgeTestHomeLoaded)
  ForgeTestCheck("menu-loaded" boundp('ForgeMenuInstalled) && ForgeMenuInstalled && ForgeMenuRepo == repo)
  ForgeTestCheck("ciw-menu" member('ForgeMenuCiwMenu hiGetBannerMenus(ciw)) hiGetBannerMenus(ciw))
  ForgeTestCheck("shell-quote" ForgeMenuShQuote("a'b c") == "'a'\\''b c'" ForgeMenuShQuote("a'b c"))

  ddCreateLib("MenuLib" strcat(repo "/analog/libs/MenuLib"))
  ddCreateLib("PrivLib" strcat(ws "/PrivLib"))
  ForgeTestNewCell("MenuLib" "inv" "schematic" "schematic")
  ForgeTestNewCell("MenuLib" "inv" "symbol" "schematicSymbol")
  ForgeTestNewCell("PrivLib" "scratch" "schematic" "schematic")
  ForgeTestCheck("shared-lib" ForgeMenuIsShared("MenuLib") && !ForgeMenuIsMine("MenuLib"))
  ForgeTestCheck("private-lib" ForgeMenuIsMine("PrivLib") && !ForgeMenuIsShared("PrivLib"))

  w = geOpen(?lib "MenuLib" ?cell "inv" ?view "schematic" ?mode "r")
  ForgeTestCheck("schematic-menu" member('ForgeMenuWinMenu hiGetBannerMenus(w)) hiGetBannerMenus(w))
  ;; Layout windows use the same trigger (maskLayout); opening one here
  ;; stops at a modal Layout XL question, since the test library has no tech.
  wl = geOpen(?lib "MenuLib" ?cell "inv" ?view "symbol" ?mode "r")
  ForgeTestCheck("symbol-menu" member('ForgeMenuWinMenu hiGetBannerMenus(wl)) hiGetBannerMenus(wl))
  ForgeTestCheck("starts-read-only" ForgeTestMode(w) == "r" ForgeTestMode(w))

  job = ForgeTestJob(ForgeMenuEditCell(w))
  ForgeTestCheck("edit-status-0" job && job->status == 0 job)
  ForgeTestCheck("edit-reopens-for-editing" ForgeTestMode(w) == "a" && ForgeTestMode(wl) == "a"
                 list(ForgeTestMode(w) ForgeTestMode(wl)))
  ForgeTestCheck("edit-message" job && rexMatchp("open for editing" job->message) job && job->message)

  job = ForgeTestJob(ForgeMenuDoneEditing(w))
  ForgeTestCheck("done-refused-status-3" job && job->status == 3 job)
  ForgeTestCheck("done-refused-message" job && rexMatchp("refused" job->message)
                 && rexMatchp("someone else" job->message) job && job->message)
  ForgeTestCheck("done-refused-back-to-edit" ForgeTestMode(w) == "a" ForgeTestMode(w))

  job = ForgeTestJob(ForgeMenuShareWork(w))
  ForgeTestCheck("share-status-0" job && job->status == 0 job)
  ForgeTestCheck("share-keeps-edit-mode" ForgeTestMode(w) == "a" ForgeTestMode(w))

  job = ForgeTestJob(ForgeMenuGetLatest(w))
  ForgeTestCheck("pull-error-status-1" job && job->status == 1 job)
  ForgeTestCheck("pull-error-message" job && rexMatchp("conflicts with the team" job->message)
                 && rexMatchp("did not work" job->message) job && job->message)
  ForgeTestCheck("pull-conflict-points-to-hub" job && rexMatchp("Sync tab" job->message) job && job->message)

  job = ForgeTestJob(ForgeMenuExportNetlist(w))
  ForgeTestCheck("export-status-0" job && job->status == 0 job)

  job = ForgeTestJob(ForgeMenuShareLib(ciw))
  ForgeTestCheck("share-lib-status-0" job && job->status == 0 job)

  job = ForgeTestJob(ForgeMenuOpenHub(w))
  ForgeTestCheck("hub-status-0" job && job->status == 0 && job->quiet job)

  ;; A private library needs no claim: nothing runs.
  w2 = geOpen(?lib "PrivLib" ?cell "scratch" ?view "schematic" ?mode "r")
  ForgeTestCheck("private-edit-runs-nothing" null(ForgeMenuEditCell(w2)))
  ;; A cell with unsaved edits is not released.
  ForgeMenuSetMode(deGetCellView(w) "a")
  dbReplaceProp(deGetCellView(w) "forgeTest" "string" "unsaved")
  ForgeTestCheck("done-needs-save" deGetCellView(w)~>modifiedButNotSaved && null(ForgeMenuDoneEditing(w)))
  dbSave(deGetCellView(w))
  printf("FORGE_MENU_DONE %d\n" ForgeTestFails))
exit()
EOF

cat > "$T/expected.log" <<EOF
--repo|$repo|cell|edit|MenuLib/inv|
--repo|$repo|cell|done|MenuLib/inv|--share|-m|Update MenuLib/inv|
--repo|$repo|sync|share|-m|Update MenuLib/inv|
--repo|$repo|sync|pull|
--repo|$repo|analog|export-netlist|MenuLib|inv|schematic|
--repo|$repo|analog|share-lib|$ws/PrivLib|
--repo|$repo|gui|
EOF

# Virtuoso the way forge-eda starts it, minus the project: the fake home
# keeps the user's own ~/.cdsinit, ~/.cdsenv and ~/.cadence out of the test.
(cd "$ws" && exec env HOME="$T/home" \
    CDS_LIC_FILE="$FORGE_CADENCE_LICENSE" LM_LICENSE_FILE="$FORGE_CADENCE_LICENSE" \
    CDS_SKIP_OS_CHECK_ON_STARTUP=1 CDSHOME="$vhome" CDS_HOME="$vhome" \
    LD_LIBRARY_PATH="$FORGE_MOTIF_ROOT/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    FORGE_MENU_CMD="bash $T/stub.sh" FORGE_MENU_ASSUME_DEFAULTS=1 FORGE_TEST_STUB_LOG="$T/stub.log" \
    FORGE_TEST_REPO="$repo" FORGE_TEST_WS="$ws" \
    timeout -k 10 300 "$virtuoso" -replay "$T/test.il" -log "$T/CDS.log" </dev/null >"$T/virtuoso.out" 2>&1) &
vpid=$!
wait "$vpid"; rc=$?; vpid=''

failed=0
grep -ao '^\\o FORGE_MENU_\(OK\|FAIL\).*' "$T/CDS.log" 2>/dev/null | cut -c4-
if ! grep -aq '^\\o FORGE_MENU_DONE 0' "$T/CDS.log" 2>/dev/null; then
    failed=1
    echo "FAIL Virtuoso checks (exit $rc); see $T/CDS.log"
    grep -a '^\\e\|\*Error\*' "$T/CDS.log" 2>/dev/null | head -10
fi
if ! diff -u "$T/expected.log" "$T/stub.log"; then
    failed=1
    echo 'FAIL forge commands run by the menu differ from the expected ones (above)'
fi
(( failed == 0 )) && echo 'PASS test-virtuoso-menu'
exit "$failed"
