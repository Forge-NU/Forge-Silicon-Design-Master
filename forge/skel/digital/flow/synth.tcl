# Genus synthesis of one block in digital/blocks. forge digital synth
# starts it in a fresh build directory, with FORGE_BLOCK naming the block and
# FORGE_PDK_CONFIG pointing at the workspace's .forge/pdk.tcl and FORGE_HOME
# at the forge/ folder of the tools (for lib/filelist.py).
foreach var {FORGE_DIGITAL FORGE_BLOCK FORGE_PDK_CONFIG FORGE_HOME} {
  if {![info exists ::env($var)]} {error "Set $var first"}
}
source $::env(FORGE_PDK_CONFIG)
set block $::env(FORGE_BLOCK)
set dir [file join $::env(FORGE_DIGITAL) blocks $block]
foreach lib $liberty_slow {
  if {![file readable $lib]} {error "Missing Liberty file: $lib"}
}
read_libs $liberty_slow
# The block's filelist is the same one xrun reads, so simulation and
# synthesis always see the same sources. Genus could read it with -F, but
# write_do_lec then hands Conformal the .f file as Verilog; pass the files.
set files {}
set defines {}
set incdirs {}
foreach item [split [exec /usr/bin/python3 [file join $::env(FORGE_HOME) lib filelist.py] \
                       flatten [file join $dir $block.f]] "\n"] {
  if {[string match +incdir+* $item]} {
    lappend incdirs [string range $item 8 end]
  } elseif {[string match +define+* $item]} {
    lappend defines {*}[split [string range $item 8 end] +]
  } elseif {[string match {[-+]*} $item]} {
    error "synth.tcl does not handle filelist option $item"
  } elseif {$item ne {}} {
    lappend files $item
  }
}
set_db init_hdl_search_path $incdirs
if {[llength $defines]} {
  read_hdl -language sv -define $defines $files
} else {
  read_hdl -language sv $files
}
elaborate $block
check_design -unresolved > check_design.rpt
foreach sdc [glob -nocomplain [file join $dir constraints *.sdc]] { read_sdc $sdc }
syn_generic
syn_map
syn_opt
report_area > area.rpt
report_timing > timing.rpt
report_gates > gates.rpt
report_messages > messages.rpt
write_hdl > ${block}_mapped.v
write_sdc > ${block}_mapped.sdc
# Conformal dofile comparing the RTL to the mapped netlist; run it with
# forge eda lec -xl -nogui -dofile lec.do
write_do_lec -revised_design ${block}_mapped.v > lec.do
puts "FORGE_SYNTH_DONE $block"
# Reaching here is not acceptance: review the reports.
exit
