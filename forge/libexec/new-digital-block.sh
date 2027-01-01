#!/usr/bin/env bash
# Create a digital block under digital/blocks and register it in digital.f.
#
# Usage: forge digital new-block [--dry-run] NAME
#   e.g. forge digital new-block spi_slave
#
# It writes, for a top module named NAME:
#   digital/blocks/NAME/NAME.f                synthesizable sources
#   digital/blocks/NAME/rtl/NAME.sv           starting RTL
#   digital/blocks/NAME/tb/tb.f, tb_NAME.sv   self-checking testbench
#   digital/blocks/NAME/constraints/NAME.sdc  clock and I/O constraints
# and adds "-F blocks/NAME/NAME.f" to digital/digital.f. Nothing is committed.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"
repo=$forge_repo
dry=0
if [[ ${1:-} == --dry-run ]]; then dry=1; shift; fi
[[ $# == 1 ]] || { sed -n '4,5p' "$0" | sed 's/^# //' >&2; exit 2; }
die() { echo "new-digital-block: $*" >&2; exit 1; }
name=$1
# Module names share one namespace across the chip, so they must be unique
# and valid Verilog identifiers.
[[ $name =~ ^[a-z][a-z0-9_]*$ ]] || die "use lower_case letters, digits and _: $name"
dir="$repo/digital/blocks/$name"
[[ ! -e $dir ]] || die "digital/blocks/$name already exists"
grep -q "blocks/$name/" "$repo/digital/digital.f" && die "$name is already in digital.f"
if (( dry )); then
    echo "would create digital/blocks/$name/{$name.f,rtl/$name.sv,tb/tb.f,tb/tb_$name.sv,constraints/$name.sdc}"
    echo "would add to digital/digital.f: -F blocks/$name/$name.f"
    exit 0
fi
mkdir -p "$dir/rtl" "$dir/tb" "$dir/constraints"
cat > "$dir/$name.f" <<EOF
// Synthesizable sources of $name, relative to this file. Read by xrun -F,
// Genus read_hdl -F and the chip top. Testbench files go in tb/tb.f.
// Add +incdir+rtl for \`include files, and -F ../<other>/<other>.f to use
// another block.
rtl/$name.sv
EOF
cat > "$dir/rtl/$name.sv" <<EOF
\`timescale 1ns/1ps
// $name: replace this registered pass-through with the block's logic.
module $name (
  input  logic       clk,
  input  logic       rst_n,
  input  logic [7:0] din,
  output logic [7:0] dout
);
  always_ff @(posedge clk)
    if (!rst_n) dout <= '0;
    else        dout <= din;
endmodule
EOF
cat > "$dir/tb/tb.f" <<EOF
// Testbench for $name: the block's sources plus the bench, top tb_$name.
-F ../$name.f
tb_$name.sv
EOF
cat > "$dir/tb/tb_$name.sv" <<EOF
\`timescale 1ns/1ps
// Self-checking testbench. forge digital sim $name passes only if
// the log contains FORGE_TB_PASS.
module tb_$name;
  logic clk = 0, rst_n = 0;
  logic [7:0] din = '0, dout;
  int checks = 0;
  $name dut (.*);
  always #5 clk = ~clk;
  initial begin
    repeat (2) @(posedge clk);
    rst_n = 1;
    for (int i = 0; i < 8; i++) begin
      @(negedge clk) din = 8'(i * 37);
      @(posedge clk) #1;
      if (dout !== din) \$fatal(1, "FAIL din=%0d dout=%0d", din, dout);
      checks++;
    end
    \$display("FORGE_TB_PASS $name checks=%0d", checks);
    \$finish;
  end
  initial begin #10000; \$fatal(1, "Watchdog expired"); end
endmodule
EOF
cat > "$dir/constraints/$name.sdc" <<EOF
# Read by Genus (digital/flow/synth.tcl) for $name. Units follow the Liberty
# files: ns and pF for the sky130 9T cells.
create_clock -name clk -period 10 [get_ports clk]
set_clock_uncertainty 0.1 [get_clocks clk]
set_input_delay  -clock clk 1.0 [remove_from_collection [all_inputs] [get_ports clk]]
set_output_delay -clock clk 1.0 [all_outputs]
EOF
echo "-F blocks/$name/$name.f" >> "$repo/digital/digital.f"
echo "Created digital/blocks/$name and registered it in digital/digital.f."
echo "Next:"
echo "  forge digital sim $name"
echo "  git add digital/digital.f digital/blocks/$name && git commit -m 'Add $name'"
