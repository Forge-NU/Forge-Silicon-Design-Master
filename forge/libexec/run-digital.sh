#!/usr/bin/env bash
# Simulate or synthesize one block in digital/blocks, in a fresh run folder
# under your workspace's build/ (FORGE_RUN_HERE=1 uses ./build instead).
#
# Usage: forge digital {sim|synth} BLOCK [extra tool arguments]
#   sim    xrun -F tb/tb.f, top tb_BLOCK; passes on FORGE_TB_PASS (add -gui)
#   synth  Genus with digital/flow/synth.tcl and the workspace's PDK profile
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
repo=$forge_repo
[[ $# -ge 2 && $1 =~ ^(sim|synth)$ ]] || { sed -n '5,7p' "$0" | sed 's/^# //' >&2; exit 2; }
mode=$1 block=$2
shift 2
dir="$repo/digital/blocks/$block"
[[ -f $dir/$block.f ]] || forge_die "No digital/blocks/$block/$block.f; see digital/README.md."
if [[ $mode == synth ]]; then
    # Liberty, LEF and cell lists come from the workspace PDK profile.
    [[ -f ${FORGE_PDK_ENV:-} ]] && grep -q FORGE_PDK_CONFIG "$FORGE_PDK_ENV" ||
        forge_die 'this workspace has no PDK profile with standard cells; run: forge setup'
fi
run=$(forge_run_dir "$mode-$block")
cd "$run"
set +e
if [[ $mode == sim ]]; then
    timeout --kill-after=10s 600s bash "$FORGE_HOME/bin/forge-eda" xrun -64bit -sv \
      -F "$dir/tb/tb.f" -top "tb_$block" -access +r "$@" >run.log 2>&1
    rc=$?
    marker=FORGE_TB_PASS
else
    FORGE_BLOCK=$block FORGE_HOME=$FORGE_HOME timeout --kill-after=10s 1800s bash "$FORGE_HOME/bin/forge-eda" genus \
      -batch -no_gui -files "$repo/digital/flow/synth.tcl" "$@" >run.log 2>&1
    rc=$?
    marker=FORGE_SYNTH_DONE
fi
set -e
echo "Log: $run/run.log"
if [[ $rc -ne 0 ]] || ! grep -q "^$marker" run.log; then
    echo "$mode $block FAIL (exit $rc); inspect run.log" >&2
    exit 1
fi
grep "^$marker" run.log
if [[ $mode == synth ]]; then
    echo "Netlist: $run/${block}_mapped.v; review the *.rpt files before using it."
    echo "Equivalence: cd $run && forge eda lec -xl -nogui -dofile lec.do"
fi
echo "$mode $block PASS"
