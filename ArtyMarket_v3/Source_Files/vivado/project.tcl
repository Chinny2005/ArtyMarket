# Create an independent GUI project
set root [file dirname [file dirname [file normalize [info script]]]]
set out [file join $root build gui]
if {[llength [get_projects -quiet]]} {error "Close the current project before sourcing project.tcl"}
if {[file exists [file join $out market.xpr]]} {
    open_project [file join $out market.xpr]
    return
}
create_project market $out -part xc7a100tcsg324-1
set rtl [file join $root rtl]
set sim [file join $root sim]
add_files -norecurse [glob [file join $rtl *.sv]]
add_files -norecurse [file join $rtl crc32.svh]
set_property include_dirs [list $rtl] [get_filesets sources_1]
set_property top top [get_filesets sources_1]
add_files -fileset constrs_1 -norecurse [file join $root constraints arty_a7.xdc]
set skew_file [file join $root constraints fifo_skew.xdc]
add_files -fileset constrs_1 -norecurse $skew_file
set_property USED_IN_SYNTHESIS false [get_files $skew_file]
set_property PROCESSING_ORDER LATE [get_files $skew_file]

# Set up the behavioral simulation
add_files -fileset sim_1 -norecurse [list [file join $sim tb_market.sv] [file join $sim case_count.svh] [file join $sim frames.mem]]
set_property include_dirs [list $sim $rtl] [get_filesets sim_1]
set_property top tb_market [get_filesets sim_1]
set_property xsim.simulate.runtime 1000ns [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
puts "Project ready. Use Run Behavioral Simulation then run -all."
