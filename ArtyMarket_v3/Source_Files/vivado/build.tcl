# In-process compilation without launching separate project runs
set root [file dirname [file dirname [file normalize [info script]]]]
set out [file join $root build hw]
set rtl [file join $root rtl]
file mkdir $out
cd $out
set_param general.maxThreads 2
set_part xc7a100tcsg324-1
read_verilog -sv [lsort [glob [file join $rtl *.sv]]]
read_xdc [file join $root constraints arty_a7.xdc]
synth_design -top top -part xc7a100tcsg324-1 -include_dirs [list $rtl]
# Verify block RAM and the synthesized FIFO pointer registers
set bram36 [llength [get_cells -hier -filter {REF_NAME =~ RAMB36*}]]
set bram18 [llength [get_cells -hier -filter {REF_NAME =~ RAMB18*}]]
puts "Inferred block RAMs: RAMB36=$bram36 RAMB18=$bram18"
if {2*$bram36+$bram18 < 24} {error "Expected both large book memories in block RAM. Review the synthesis mapping report."}
foreach fifo {input_queue output_queue} {
    foreach pointer {wgray rgray wg1 rg1} {
        set regs [get_cells -hier -filter "NAME =~ */$fifo/${pointer}_reg* && REF_NAME =~ FD*"]
        if {[llength $regs] != 5} {error "Expected 5 registers for $fifo/$pointer. Check the synthesized hierarchy."}
    }
}
read_xdc [file join $root constraints fifo_skew.xdc]
write_checkpoint -force synth.dcp

# Implementation
opt_design
place_design
phys_opt_design
route_design

# Attempt post-route timing recovery without changing constraints
set setup [get_timing_paths -delay_type max -max_paths 1]
set hold [get_timing_paths -delay_type min -max_paths 1]
if {[llength $setup] && [llength $hold]} {
    if {[get_property SLACK [lindex $setup 0]] < 0 ||
        [get_property SLACK [lindex $hold 0]] < 0} {
        puts "Attempting post-route timing optimization"
        phys_opt_design -directive ExploreWithHoldFix
    }
}
write_checkpoint -force routed.dcp

# Physical verification reports
report_timing_summary -delay_type min_max -report_unconstrained -check_timing_verbose -file timing.rpt
report_timing -delay_type max -max_paths 20 -file critical_paths.rpt
report_utilization -hierarchical -file utilization.rpt
report_route_status -file routes.rpt
report_clock_interaction -file clocks.rpt
report_bus_skew -file skew.rpt
report_cdc -details -file cdc.rpt
report_drc -file drc.rpt
report_methodology -file methodology.rpt

# Timing gates for a fresh bitstream
foreach direction {max min} {
    set p [get_timing_paths -delay_type $direction -max_paths 1]
    if {![llength $p]} {error "No $direction paths. Check clocks and constraints."}
    set slack [get_property SLACK [lindex $p 0]]
    puts "Worst $direction slack = $slack ns"
    if {$slack < 0} {error "Timing failed. See build/hw/timing.rpt"}
}
set fp [open skew.rpt r]
set skew_report [read $fp]
close $fp
if {[regexp -nocase {\(VIOLATED\)} $skew_report]} {error "Bus skew failed. See build/hw/skew.rpt"}
write_bitstream -force [file join $out market.bit]
puts "Built [file join $out market.bit]. Review the reports before loading the board."
