#!/usr/bin/env bash
# forge eda / forge-eda with a mock Cadence tree: argument quoting, the
# scoped OpenAccess/Motif environment, the installed-LEC fallback, home
# guards and tool validation. Ported from Silicon-Design-FL26 tests/launcher.sh.
source "$(dirname -- "$0")/lib.sh"
t_mock_cadence
export PATH=/usr/bin:/bin
export FORGE_COURSE_SETUP=$T/course.sh
printf 'export OA_HOME=/incompatible/course/oa\nexport LD_LIBRARY_PATH=/course/lib\n' > "$FORGE_COURSE_SETUP"
cat > "$FORGE_CADENCE_ROOT/DDI261/bin/innovus" <<'MOCK'
#!/usr/bin/env bash
[[ ! ${OA_HOME+x} ]] || exit 21
[[ $LD_LIBRARY_PATH == "$FORGE_MOTIF_ROOT/usr/lib64:/course/lib" ]] || exit 22
[[ $# == 2 && $1 == '-files' && $2 == 'file with spaces.tcl' ]] || exit 23
echo MOCK_PASS
MOCK
cat > "$FORGE_CADENCE_ROOT/CONFRML261/bin/lec" <<'MOCK'
#!/usr/bin/env bash
[[ ! ${OA_HOME+x} ]] || exit 31
[[ $# == 2 && $1 == '-dofile' && $2 == 'my lec.do' ]] || exit 32
echo MOCK_LEC_PASS
MOCK
mkdir -p "$T/design"
cd "$T/design"
export OA_HOME=parent-value
t_ok 'innovus: quoting, no OA_HOME, Motif first on LD_LIBRARY_PATH' forge eda innovus -files 'file with spaces.tcl'
t_has '... ran the mock' "$(cat "$T/last.out")" MOCK_PASS
t_eq 'the parent environment is untouched' parent-value "$OA_HOME"
t_ok 'lec falls back to the installed Conformal' forge eda lec -dofile 'my lec.do'
t_has '... ran the mock' "$(cat "$T/last.out")" MOCK_LEC_PASS
outside=$(mktemp -d /tmp/forge-test-outside-XXXXXX)
t_fails 'refuses to run outside your home' bash -c 'cd "$1" && bash "$2" eda innovus -files x' _ "$outside" "$FORGE_BIN"
rmdir "$outside"
t_fails 'refuses a Motif folder outside your home' env FORGE_MOTIF_ROOT=/tmp/forge-motif bash "$FORGE_BIN" eda innovus
t_fails 'refuses an unknown tool' forge eda unknown
t_done
