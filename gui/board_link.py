"""Serial link to the Arty S7 GUI test design (rtl/arty_gui_test.vhd).

The PC polls: it sends '?' and expects one status line within TIMEOUT_S.
No answer is a normal, reported state ("timeout"); the link keeps polling.
A port that disappears is closed and reopened once a second.
"""
import math
import re
import threading
import time

BAUD = 115200
TIMEOUT_S = 0.2      # wait this long for the answer to one poll
PERIOD_S = 0.05      # poll interval
SIM_PORT = "SIM"     # built-in board model, needs no hardware

# Divider between the shield pins A0..A5 and the XADC inputs (0..1 V at the FPGA).
# 3.32 is the value of the Arty family (2.32 k / 1 k). Not yet checked on this
# board: apply a known voltage to A0 and correct the number if needed.
AUX_DIVIDER = 3.32

ANALOG_NAMES = ("temp", "vccint", "vccaux", "vccbram", "a0", "a1", "a2", "a3", "a4", "a5")

I2C_NONE, I2C_OK, I2C_FAULT = 0, 1, 2

# MPU6050 gyro at its power-up range of +-250 deg/s; the FPGA reads it every 10 ms
GYRO_LSB_PER_DPS = 131.0
GYRO_SAMPLE_S = 0.01

_FRAME = re.compile(
    r"^\$([0-9A-F])([0-9A-F])([0-9A-F]) ([0-9A-F]{6}) ([0-9A-F]{6})"
    r"((?: [0-9A-F]{3}){10}) ([0-9A-F]) ([0-9A-F]{2}) ([0-9A-F]{2})"
    r" ([0-9A-F]{4}) ([0-9A-F]{8}) ([0-9A-F]{4})$"
)


def _signed(value, bits):
    return value - (1 << bits) if value >> (bits - 1) else value


def gyro_delta(prev, now):
    """(sum of readings, number of readings) between two status lines."""
    count = (now["gcnt"] - prev["gcnt"]) & 0xFFFF
    total = _signed((now["gsum"] - prev["gsum"]) & 0xFFFFFFFF, 32)
    return total, count


def parse_frame(line):
    """Status line -> dict, or None if the line is not a complete status line."""
    m = _FRAME.match(line.strip())
    if not m:
        return None
    raw = [int(x, 16) for x in m.group(6).split()]
    f = {
        "sw": int(m.group(1), 16),
        "btn": int(m.group(2), 16),
        "led": int(m.group(3), 16),
        "rgb": (m.group(4), m.group(5)),
        "raw": dict(zip(ANALOG_NAMES, raw)),
        "i2c": int(m.group(7), 16),
        "addr": int(m.group(8), 16),
        "who": int(m.group(9), 16),
        "gyro": _signed(int(m.group(10), 16), 16),    # last gyro Y reading
        "gsum": int(m.group(11), 16),                 # running sum, 32 bit, wraps
        "gcnt": int(m.group(12), 16),                 # running count, 16 bit, wraps
    }
    r = f["raw"]
    f["temp_c"] = r["temp"] * 503.975 / 4096 - 273.15
    f["volts"] = {k: r[k] * 3.0 / 4096 for k in ("vccint", "vccaux", "vccbram")}
    for k in ("a0", "a1", "a2", "a3", "a4", "a5"):
        f["volts"][k] = r[k] / 4096 * AUX_DIVIDER
    return f


def cmd_led(mask):
    return b"L%X" % (mask & 0xF)


def cmd_rgb(index, rgb_hex):
    """index 0 or 1, rgb_hex like 'FF8000'."""
    return (b"A" if index == 0 else b"B") + rgb_hex.upper().encode("ascii")


class SimBoard:
    """Stands in for the serial port; behaves like the VHDL design."""

    def __init__(self, mpu=True, silent=False):
        self.mpu = mpu          # MPU6050 connected?
        self.silent = silent    # True: board does not answer (timeout test)
        self.led = 0
        self.rgb = ["000000", "000000"]
        self._cmd = None
        self._need = 0
        self._arg = ""
        self._out = b""
        self.gyro_offset = 37       # readings at rest, as a real sensor drifts
        self._gsum = 0
        self._gcnt = 0
        self._t = time.time()
        self._t0 = self._t

    def _gyro(self, t):
        """Rest for 6 s, then turn back and forth."""
        ph = (t - self._t0) % 16
        rate = 0.0 if ph < 6 else 120.0 * math.sin((ph - 6) / 10 * 2 * math.pi)
        return int(rate * GYRO_LSB_PER_DPS) + self.gyro_offset

    def _advance(self):
        now = time.time()
        while self._t + GYRO_SAMPLE_S <= now:
            self._t += GYRO_SAMPLE_S
            self._gsum = (self._gsum + self._gyro(self._t)) & 0xFFFFFFFF
            self._gcnt = (self._gcnt + 1) & 0xFFFF

    def write(self, data):
        for ch in data.decode("ascii"):
            if self._need and ch in "0123456789abcdefABCDEF":
                self._arg += ch.upper()
                self._need -= 1
                if self._need == 0:
                    if self._cmd == "L":
                        self.led = int(self._arg, 16)
                    else:
                        self.rgb[0 if self._cmd == "A" else 1] = self._arg
                continue
            self._need, self._arg, self._cmd = 0, "", ch
            if ch == "?" and not self.silent:
                self._out += self._status()
            elif ch == "L":
                self._need = 1
            elif ch in "AB":
                self._need = 6

    def _status(self):
        t = time.time()
        a0 = int(2048 + 600 * ((t % 4) / 4))          # slow ramp so something moves
        vals = [0x9E2, 0x553, 0x99B, 0x554, a0, 0x000, 0xFFF, 0x123, 0x456, 0x789]
        if self.mpu:
            self._advance()
            i2c = "1 68 68 %04X %08X %04X" % (self._gyro(t) & 0xFFFF, self._gsum, self._gcnt)
        else:
            i2c = "0 00 00 0000 00000000 0000"
        line = "$%X%X%X %s %s %s %s\r\n" % (
            0x5, 0x0, self.led, self.rgb[0], self.rgb[1],
            " ".join("%03X" % v for v in vals), i2c)
        return line.encode("ascii")

    def readline(self):
        if not self._out:
            time.sleep(TIMEOUT_S)
            return b""
        line, _, self._out = self._out.partition(b"\n")
        return line + b"\n"

    def reset_input_buffer(self):
        self._out = b""

    def close(self):
        pass


class Link(threading.Thread):
    """Polls the board in the background. Read `state`, `frame`, `answer_ms`."""

    def __init__(self, port, opener=None):
        super().__init__(daemon=True)
        self.port = port
        self._opener = opener or self._open
        self._ser = None
        self._halt = threading.Event()
        self._lock = threading.Lock()
        self._pending = []
        self.state = "connecting"   # connecting | ok | timeout | no port
        self.frame = None           # last good status line, parsed
        self.line = ""              # last good status line, raw
        self.answer_ms = None
        self.timeouts = 0           # polls without an answer, in a row

    def _open(self):
        if self.port == SIM_PORT:
            return SimBoard()
        import serial
        return serial.Serial(self.port, BAUD, timeout=TIMEOUT_S, write_timeout=TIMEOUT_S)

    def send(self, data):
        with self._lock:
            self._pending.append(data)

    def stop(self):
        self._halt.set()

    def run(self):
        while not self._halt.is_set():
            if self._ser is None:
                try:
                    self._ser = self._opener()
                except Exception:
                    self.state = "no port"
                    self._halt.wait(1.0)
                    continue
            t0 = time.monotonic()
            try:
                with self._lock:
                    out, self._pending = b"".join(self._pending), []
                self._ser.reset_input_buffer()      # drop a late or partial answer
                self._ser.write(out + b"?")
                raw = self._ser.readline()          # returns at newline or after TIMEOUT_S
            except Exception:
                self._close()
                self.state = "no port"
                self._halt.wait(1.0)
                continue
            frame = parse_frame(raw.decode("ascii", "replace"))
            if frame:
                self.frame = frame
                self.line = raw.decode("ascii", "replace").strip()
                self.answer_ms = (time.monotonic() - t0) * 1000
                self.timeouts = 0
                self.state = "ok"
            else:
                self.timeouts += 1
                self.state = "timeout"
            self._halt.wait(max(0.0, PERIOD_S - (time.monotonic() - t0)))
        self._close()

    def _close(self):
        try:
            if self._ser is not None:
                self._ser.close()
        except Exception:
            pass
        self._ser = None


def list_ports():
    try:
        from serial.tools import list_ports as lp
        ports = [p.device for p in lp.comports()]
    except Exception:
        ports = []
    return ports + [SIM_PORT]
