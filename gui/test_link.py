"""Tests for board_link.py. Run:  python test_link.py"""
import time
import board_link as bl

# status lines exactly as the VHDL simulation printed them
f = bl.parse_frame("$505 FF8000 D4FF00 9E2 553 99B 554 4D2 000 FFF 123 456 789 1 68 68 0123 00001230 0010\r\n")
g = bl.parse_frame("$A05 FF8000 D4FF00 9E2 553 99B 554 4D2 000 FFF 123 456 789 1 68 68 0123 00001476 0012")
assert f["gyro"] == 0x123 and bl.gyro_delta(f, g) == (2 * 0x123, 2)
# negative readings and wrap-around of sum and count
p = dict(gsum=0x00000005, gcnt=0xFFFF); q = dict(gsum=0xFFFFFFF1, gcnt=0x0001)
assert bl.gyro_delta(p, q) == (-20, 2)
assert bl.parse_frame("$000 000000 000000 000 000 000 000 000 000 000 000 000 000 1 68 68 FFFE 00000000 0000")["gyro"] == -2
assert f["sw"] == 5 and f["btn"] == 0 and f["led"] == 5
assert f["rgb"] == ("FF8000", "D4FF00")
assert abs(f["temp_c"] - 38.2) < 0.2 and abs(f["volts"]["vccint"] - 0.998) < 0.002
assert abs(f["volts"]["a0"] - 0x4D2 / 4096 * bl.AUX_DIVIDER) < 1e-9
assert (f["i2c"], f["addr"], f["who"]) == (bl.I2C_OK, 0x68, 0x68)
assert bl.parse_frame("$A05 FF8000 D4FF00 9E2 553 99B 554 4D2 000 FFF 123 456 789 0 00 00 0000 00000000 0000")["i2c"] == bl.I2C_NONE
assert bl.parse_frame("$A05 FF8000 D4FF00 9E2 553 99B 554 4D2 000 FFF 123 456 789 2 00 00 0000 00000000 0000")["i2c"] == bl.I2C_FAULT
# a status line of the previous format is rejected
assert bl.parse_frame("$505 FF8000 D4FF00 9E2 553 99B 554 4D2 000 FFF 123 456 789 1 68 68") is None
# damaged or partial lines are rejected
assert bl.parse_frame("") is None
assert bl.parse_frame("$505 FF8000 D4FF00 9E2 553") is None
assert bl.parse_frame("505 FF8000 D4FF00 9E2 553 99B 554 4D2 000 FFF 123 456 789 1 68 68") is None
assert bl.cmd_led(5) == b"L5" and bl.cmd_rgb(1, "ff8000") == b"BFF8000"

# board answers, commands arrive
link = bl.Link(bl.SIM_PORT)
link.start()
time.sleep(0.3)
assert link.state == "ok", link.state
link.send(bl.cmd_rgb(0, "FF0000")); link.send(bl.cmd_led(9))
time.sleep(0.3)
assert link.frame["rgb"][0] == "FF0000" and link.frame["led"] == 9
a = link.frame; time.sleep(0.5); total, count = bl.gyro_delta(a, link.frame)
assert 40 <= count <= 60 and abs(total / count - 37) < 1, (total, count)   # at rest: the offset
link.stop(); link.join(1)

# board present but silent: timeout after about 200 ms, link keeps polling
link = bl.Link("X", opener=lambda: bl.SimBoard(silent=True))
link.start()
t0 = time.monotonic()
while link.state != "timeout" and time.monotonic() - t0 < 2:
    time.sleep(0.01)
dt = time.monotonic() - t0
assert link.state == "timeout" and 0.15 < dt < 0.4, (link.state, dt)
time.sleep(0.5)
assert link.timeouts >= 2
link.stop(); link.join(1)

# port does not exist: reported, no exception, retried
link = bl.Link("COM_DOES_NOT_EXIST")
link.start()
time.sleep(0.3)
assert link.state == "no port", link.state
link.stop(); link.join(2)

# sensor missing is a normal state
sim = bl.SimBoard(mpu=False)
sim.write(b"?")
assert bl.parse_frame(sim.readline().decode())["i2c"] == bl.I2C_NONE
print("all tests passed, timeout after %.0f ms" % (dt * 1000))
