#!/usr/bin/env bash
# Headless test suite for the Forge tools: runs every forge/tests/test-*.sh
# (each in its own sandbox, see lib.sh) and prints a PASS/FAIL summary.
# No Cadence tools, licenses, display or network are needed.
#
# Usage: bash forge/tests/run.sh [test-NAME.sh ...]
#   FORGE_TEST_KEEP=1 keeps each test's sandbox for inspection.
# Exit status: 0 when every test passed, 1 otherwise.
set -uo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
master=$(dirname -- "$(dirname -- "$here")")

# Syntax first: every shell script and Python file in the master.
syntax=0
while IFS= read -r -d '' f; do
    if ! bash -n "$f"; then echo "FAIL  bash -n $f"; syntax=1; fi
done < <(find "$master/install.sh" "$master/forge" -type f \( -name '*.sh' -o -path '*/forge/bin/*' \) -print0)
while IFS= read -r -d '' f; do
    if ! /usr/bin/python3 -c 'import sys, ast; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "$f"; then
        echo "FAIL  python3 syntax $f"; syntax=1
    fi
done < <(find "$master/forge" -type f -name '*.py' -print0)
if (( syntax )); then echo 'FAIL  syntax'; else echo 'PASS  syntax (bash -n, python3 3.6 parse)'; fi

tests=()
if [[ $# -gt 0 ]]; then
    for t in "$@"; do tests+=("$here/$(basename -- "$t")"); done
else
    for t in "$here"/test-*.sh; do [[ -f $t ]] && tests+=("$t"); done
fi
passed=() failed=()
(( syntax )) && failed+=(syntax)
for t in "${tests[@]}"; do
    name=$(basename -- "$t" .sh)
    echo
    echo "== $name =="
    start=$SECONDS
    if bash "$t"; then passed+=("$name"); status=PASS; else failed+=("$name"); status=FAIL; fi
    echo "$status  $name ($((SECONDS - start)) s)"
done

echo
echo "== Summary =="
for n in ${passed[@]+"${passed[@]}"}; do echo "PASS  $n"; done
for n in ${failed[@]+"${failed[@]}"}; do echo "FAIL  $n"; done
echo "${#passed[@]} passed, ${#failed[@]} failed"
(( ${#failed[@]} == 0 ))
