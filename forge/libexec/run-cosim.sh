#!/usr/bin/env bash
# Run an AMS co-simulation bench from integration/cosim (Xcelium + Spectre),
# in a fresh run folder under your workspace's build/.
#
# Usage: forge cosim BENCH [extra xrun arguments, e.g. -gui]
# The bench's bench.f lists everything xrun reads (digital filelists, the
# testbench, amscf.scs and -top). Passes when the log has FORGE_TB_PASS.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
repo=$forge_repo
[[ $# -ge 1 ]] || { sed -n '5,7p' "$0" | sed 's/^# //' >&2; exit 2; }
forge_need_area analog
forge_need_area digital
bench=$1
shift
dir="$repo/integration/cosim/$bench"
[[ -f $dir/bench.f ]] || forge_die "No integration/cosim/$bench/bench.f; see integration/README.md."
# The device models come from the workspace PDK profile (forge setup).
[[ -f ${FORGE_PDK_ENV:-} ]] || forge_die 'no workspace PDK profile; run: forge setup'
source "$FORGE_PDK_ENV"
[[ -r ${FORGE_SKY130_MODEL:-} ]] || forge_die 'FORGE_SKY130_MODEL is unset or unreadable; rerun forge setup.'
run=$(forge_run_dir "cosim-$bench")
# amscf.scs includes "models.scs"; Spectre looks for it in the run directory.
printf 'simulator lang=spectre\ninclude "%s" section=%s\n' \
  "$FORGE_SKY130_MODEL" "${FORGE_SKY130_CORNER:-tt}" >"$run/models.scs"
cd "$run"
set +e
timeout --kill-after=10s 1200s bash "$FORGE_HOME/bin/forge-eda" xrun -64bit \
  -F "$dir/bench.f" -timescale 1ns/1ps -access +r -iereport \
  -input "$FORGE_HOME/share/probe.tcl" "$@" >run.log 2>&1
rc=$?
set -e
echo "Log: $run/run.log"
echo "Connect modules: $run/ams_ieinfo.log"
echo "Waveforms: $run/waves.shm (view: cd $run && forge eda simvision waves.shm)"
if [[ $rc -ne 0 ]] || ! grep -q FORGE_TB_PASS run.log; then
  echo "cosim $bench FAIL (exit $rc); inspect run.log" >&2
  exit 1
fi
# Spectre's progress dots can share the line.
grep -o 'FORGE_TB_PASS.*' run.log | head -1
echo "cosim $bench PASS"
