# Integration: where analog and digital meet

Everything that needs more than one team's work lives here: co-simulation
benches now, and the chip top level and released hard blocks as the design
matures.

```
integration/
├── cosim/<bench>/     AMS benches: bench.f, amscf.scs, tb_<bench>.vams
├── top/               the chip top level (see top/README.md)
├── macros/<block>/    planned: released hard blocks
└── chip/              planned: top-level layout library, signoff decks and waivers
```

The plan from blocks to a chip, and which tool assembles the top:
[where things go](https://github.com/Forge-NU/Forge-Silicon-Design-Master/blob/main/docs/layout.md)
(also in `~/.local/share/forge-silicon/master/docs/layout.md`).

Co-simulation needs both `analog/` and `digital/` in the project; a
single-area project uses only `top/` here (add the other area with
`forge enable analog|digital`).

## How a bench finds its parts

- **Digital RTL** comes from `digital/blocks`, through the block's filelist.
- **An analog cell** comes from a shared Virtuoso library as an exported
  Spectre netlist, `analog/netlists/<lib>/<cell>.scs`:

  ```bash
  forge analog export-netlist <lib> <cell>
  ```

  (Tasks tab: **Export a netlist for co-simulation**.) The analog owner
  re-exports after every change to the cell and shares the `.scs` with the
  library. Cell names must be valid Verilog identifiers (`sample_hold`, not
  `S&H`), because the bench instantiates the subcircuit by name and
  connects its pins by name.
- **SKY130 models**: `forge cosim` writes `models.scs` into each run folder
  from your workspace's PDK profile.

## Make a bench

Create `integration/cosim/<bench>/` with three files. Replace the names in
`<...>`.

`bench.f`, everything xrun reads:

```
-F ${FORGE_DIGITAL}/blocks/<block>/<block>.f
tb_<bench>.vams
amscf.scs
-top tb_<bench>
```

`amscf.scs`, the analog side and how the domains meet:

```
simulator lang=spectre
include "models.scs"
include "$FORGE_ANALOG/netlists/<lib>/<cell>.scs"
tran1 tran stop=1u
amsd {
  portmap subckt=<cell>
  config  cell=<cell> use=spice
  ie vsup=1.8 tr=100p tf=100p vthi=1.2 vtlo=0.6
}
```

`tb_<bench>.vams`, a Verilog-AMS top that owns the supplies, instantiates
the digital block and the analog cell, checks the result, and prints
`FORGE_TB_PASS` only when every check passed:

```verilog
`include "disciplines.vams"
`timescale 1ns/1ps
module tb_<bench>;
  electrical vdd, vss;
  ground vss;
  vsource #(.type("dc"), .dc(1.8)) VDD (vdd, vss);
  // <block> dig (...);                      digital block, ports by name
  // <cell>  ana (.VDD(vdd), .VSS(vss), ...); analog cell, pins by name
  initial begin
    // drive, wait, check; on a mismatch: $display("FAIL ..."); $finish;
    $display("FORGE_TB_PASS <bench>");
    $finish;
  end
endmodule
```

## Run it

Tasks tab: **Run a co-simulation bench**, or

```bash
forge cosim <bench>          # add -gui for SimVision
```

It runs in a fresh folder under your workspace's `build/` (waveforms in
its `waves.shm`) and passes when the log contains `FORGE_TB_PASS`. It needs
a workspace with the SKY130 PDK (`forge setup`). Always read the
connect-module report it names (`ams_ieinfo.log`): every place a logic net meets an analog pin
should have a connect module with the intended supply and thresholds.
`forge digital check` also checks each bench's filelist and `amscf.scs`
includes.

Things that differ from a digital testbench:

- The top is `.vams`, so it can declare `electrical` nets and Spectre
  sources. Verilog-AMS has no `$fatal`; print `FAIL` and `$finish` instead.
- Do not add `-ams` or `-sv`: xrun picks each file's language from its
  extension (`.sv`, `.vams`, `.scs`), and `-ams` would parse SystemVerilog
  RTL as Verilog-AMS.
- A `reg` cannot drive a SPICE pin directly; drive a `wire` (block outputs
  already are).
