#!/bin/sh
# Simulation with GHDL. Usage: sh sim/run.sh [-gG_MPU=false] [-gG_STUCK=true]
set -e
mkdir -p work && cd work
ghdl -a --std=93 ../rtl/uart_tx.vhd ../rtl/uart_rx.vhd ../rtl/i2c_xact.vhd \
     ../sim/xadc_scan_sim.vhd ../rtl/arty_gui_test.vhd \
     ../sim/i2c_slave_model.vhd ../sim/tb_arty_gui_test.vhd
ghdl -e --std=93 tb_arty_gui_test
ghdl -r --std=93 tb_arty_gui_test "$@"
