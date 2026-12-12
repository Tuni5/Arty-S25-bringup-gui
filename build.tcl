# Vivado build without a project file.
#   vivado -mode batch -nojournal -source build.tcl -log out/vivado.log
set part xc7s25csga324-1
file mkdir out

read_vhdl [glob rtl/*.vhd]
read_xdc  constr/arty_s7_25.xdc

synth_design -top arty_gui_test -part $part
opt_design
place_design
route_design

report_timing_summary -file out/timing.rpt
report_utilization    -file out/utilization.rpt
report_io             -file out/io.rpt
report_drc            -file out/drc.rpt

write_bitstream -force out/arty_gui_test.bit
