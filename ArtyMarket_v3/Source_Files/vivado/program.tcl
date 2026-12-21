# Volatile JTAG configuration of one matching device
set root [file dirname [file dirname [file normalize [info script]]]]
set artifact [file join $root build hw market.bit]
if {![file exists $artifact]} {error "Source vivado/build.tcl in Vivado first"}
open_hw_manager
connect_hw_server
open_hw_target
set matches [get_hw_devices -quiet xc7a100t*]
if {[llength $matches] != 1} {error "Expected one XC7A100T on this target. Check Hardware Manager."}
set board [lindex $matches 0]
current_hw_device $board
refresh_hw_device $board
set_property PROGRAM.FILE $artifact $board
program_hw_devices $board
refresh_hw_device $board
puts "Loaded market.bit into volatile FPGA memory."
