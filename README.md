# Arty-S25-bringup-gui

A bring-up test for the Digilent Arty S7-25: plain VHDL, no CPU, and a Python GUI on the other end of the UART.

The FPGA answers queries from the PC. The GUI shows switches, buttons, LEDs, all XADC voltages and the WHO_AM_I register of an MPU6050, and it sets the LEDs.

Status, 8 Dec 2026: the first version runs on the board (clean Vivado build, sensor answers, A0 checked). Gyro, cube and the rainbow sliders are newer: simulated in GHDL and tested against the board model, not on the board yet.

![Digilent Arty S7-25 powered over USB](docs/arty_s7.jpg)

**Built and measured by [Tony Frank](https://tonyfrank.com).** I design, bring up and measure FPGA and memory boards. Got one that doesn't behave? [Write to me](https://tonyfrank.com/#contact).

## MPU6050 wiring (optional)

| MPU6050 | Arty S7 |
|---|---|
| VCC | J8, pin "3V3" |
| GND | J8, pin "GND" |
| SCL | J3, pin "SCL" (FPGA J14) |
| SDA | J3, pin "SDA" (FPGA J13) |

Everything works without the sensor. The GUI then shows "no device".

## Build and load

```
cd <project folder>
C:\AMDDesignTools\2026.1\Vivado\bin\vivado.bat -mode batch -nojournal -source build.tcl -log out\vivado.log
C:\AMDDesignTools\2026.1\Vivado\bin\vivado.bat -mode batch -nojournal -source program.tcl
```

Have a look at `out\drc.rpt` and `out\timing.rpt` afterwards.

## GUI

```
pip install pyserial
cd gui
python arty_gui.py          pick the port in the window, Connect
python arty_gui.py SIM      no hardware, uses the built-in board model
python test_link.py         link tests (no hardware)
```

The COM port is the second of the FT2232's two ports. Don't keep a terminal open on the same port.

## Using it

- Hold BTN0: RGB LED 0 runs through the colour wheel and keeps the colour when you let go. BTN1 does the same for RGB LED 1.
- Off / Red / Green / Blue in the GUI set the colour directly. The last command wins.
- Click LD2 to LD5 to toggle them. Switches and buttons update live.
- Under each RGB LED there's a colour-wheel slider. Click or drag to set the colour. The marker also follows when the colour is changed from the board.

## Gyro and cube

- The FPGA wakes the MPU6050 and reads gyro Y (registers 0x45/0x46) every 10 ms. It sums the readings itself and the GUI only takes differences, so the rotation doesn't depend on the polling rate.
- The cube turns around its vertical axis by the integrated angle. Sensitivity is 131 counts per deg/s (±250 deg/s range after power-up).
- **Calibrate (5 s):** leave the sensor still. The GUI averages for 5 s, uses that as the offset and puts the cube back to its start position.
- **Reset cube:** only sets the angle to zero.
- If the cube turns the wrong way, flip the sign of `GYRO_LSB_PER_DPS` in `gui/board_link.py`.

## Timeouts

| Case | What happens |
|---|---|
| No MPU6050 connected | Normal, status 0, GUI shows "no device" |
| I2C bus stuck (SCL or SDA held low) | FPGA gives up after 150 ms, resets the I2C master, status 2, retries after 100 ms |
| Board doesn't answer | GUI reports a timeout after 200 ms and keeps polling |
| COM port gone (cable pulled) | GUI closes the port and retries every second |

## Protocol (115200 8N1)

PC to board: `?` send status line · `L<h>` LEDs (1 hex digit) · `A<rrggbb>` RGB LED 0 · `B<rrggbb>` RGB LED 1

Board to PC, all hex:

```
$<sw><btn><led> <rgb0> <rgb1> <temp> <vccint> <vccaux> <vccbram> <a0> <a1> <a2> <a3> <a4> <a5> <i2c> <addr> <who> <gyro> <gsum> <gcnt>
$505 FF8000 D4FF00 9E2 553 99B 554 4D2 000 FFF 123 456 789 1 68 68 0123 00001230 0010
```

`gyro` is the last gyro Y reading (16 bit signed), `gsum` the running sum of all readings (32 bit), `gcnt` the running count (16 bit).
`i2c`: 0 = no device, 1 = answers, 2 = bus error. XADC conversion lives in `rtl/xadc_scan.vhd` and `gui/board_link.py`.

## Not checked yet

- The simulation swaps `rtl/xadc_scan.vhd` for a model, so the XADC sequencer and channel settings are only proven on the board, not in simulation.
- The divider of inputs A0 to A5 (`AUX_DIVIDER = 3.32` in `board_link.py`): apply a known voltage to A0 and compare.
- Open analog inputs read whatever they like.
