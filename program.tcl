# Loads out/arty_gui_test.bit into the FPGA over USB (volatile, gone after power-off).
#   vivado -mode batch -nojournal -source program.tcl
open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7s25*] 0]
current_hw_device $dev
set_property PROGRAM.FILE out/arty_gui_test.bit $dev
program_hw_devices $dev
close_hw_manager
