#!/usr/bin/env bash
# Write a Spectre netlist of a shared Virtuoso cell for co-simulation and
# integration: analog/netlists/LIB/CELL.scs, a "subckt CELL <pins>" that a
# Verilog testbench instantiates by pin name. Uses Virtuoso's batch netlister
# (si); no display needed.
#
# Usage: forge analog export-netlist LIB CELL [VIEW]
#   e.g. forge analog export-netlist adc_comparator comparator
# VIEW defaults to schematic. Re-run it after every change to the cell and
# commit the .scs with the library, so benches never use a stale netlist.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
repo=$forge_repo
[[ $# == 2 || $# == 3 ]] || { sed -n '7,8p' "$0" | sed 's/^# //' >&2; exit 2; }
lib=$1 cell=$2 view=${3:-schematic}
grep -qE "^DEFINE[[:space:]]+$lib[[:space:]]" "$repo/analog/cds.lib" ||
    forge_die "$lib is not a shared library in analog/cds.lib; share it first: forge analog share-lib DIR"
# Verilog instantiates the subckt by cell name, so it must be an identifier.
[[ $cell =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] ||
    forge_die "Rename $cell in Virtuoso to letters, digits and _ only; Verilog cannot instantiate it."
# The workspace cds.lib loads the PDK and the shared libraries.
forge_need_workspace
[[ -f $FORGE_WORKSPACE/cds.lib ]] || forge_die "no cds.lib in $FORGE_WORKSPACE; rerun forge setup"
mkdir -p "$HOME/.cache"
run=$(mktemp -d "$HOME/.cache/forge-netlist-XXXXXXXX")
trap 'rm -rf "$run"' EXIT
cd "$run"
echo "SOFTINCLUDE \"$FORGE_WORKSPACE/cds.lib\"" > cds.lib
cat > si.env <<EOF
simLibName = "$lib"
simCellName = "$cell"
simViewName = "$view"
simSimulator = "spectre"
simNotIncremental = 't
simReNetlistAll = 't
simViewList = '("spectre" "cmos_sch" "cmos.sch" "schematic" "veriloga")
simStopList = '("spectre")
simNetlistHier = 't
nlFormatterClass = 'spectreFormatter
nlCreateAmap = 't
nlDesignVarNameList = nil
simRunDir = "./"
EOF
# Netlist the top cell as a subckt. si reads this only from a .cdsenv in the
# run directory, which CDS_LOAD_ENV=CWD selects.
echo 'spectre.envOpts setTopLevelAsSubckt boolean t' > .cdsenv
if ! CDS_LOAD_ENV=CWD timeout 300s bash "$FORGE_HOME/bin/forge-eda" si -batch -command nl >si.log 2>&1 ||
   ! grep -q "^subckt $cell " netlist 2>/dev/null; then
    trap - EXIT
    # OSSHNL-109: saved with plain Save, so the connectivity is stale.
    stale=$(sed -n "s/.*OSSHNL-109): The cellview '\([^']*\)'.*/\1/p" si.log | sort -u | tr '\n' ' ')
    if [[ -n $stale ]]; then
        forge_die "${stale% } was saved without Check and Save, so its connections are out of date. Whoever edits it: Edit cell, open it, choose File > Check and Save, then Done editing. Then export again. (Details: $run/si.log)"
    fi
    grep -iE 'error|warning' si.log | head -20 >&2
    forge_die "Netlisting $lib/$cell/$view failed; see $run/si.log"
fi
out="$repo/analog/netlists/$lib/$cell.scs"
mkdir -p "$(dirname "$out")"
{
    echo "// $lib/$cell/$view, written by forge analog export-netlist."
    echo "// Do not edit: change the cell in Virtuoso and export it again."
    echo 'simulator lang=spectre'
    sed '/./,$!d' netlist
} > "$out"
echo "Wrote ${out#"$repo/"}: $(grep "^subckt $cell " "$out")"
grep '^subckt ' "$out" | grep -v "^subckt $cell " | sed 's/^/  also defines: /' || true
