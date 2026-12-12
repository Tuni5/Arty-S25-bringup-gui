"""Minimal GUI for the Arty S7 GUI test design.

Start:  python arty_gui.py            (choose the COM port in the window)
        python arty_gui.py COM7       (connect at once)
        python arty_gui.py SIM        (built-in board model, no hardware)
Needs:  pip install pyserial
"""
import math
import sys
import time
import tkinter as tk

import board_link as bl

BG, CARD, EDGE = "#15171a", "#1d2024", "#2c3036"
TEXT, MUTED = "#e6e8eb", "#9aa1a9"
BTN, BTN_EDGE = "#23272c", "#3a3f46"
GREEN, RED, BLUE, AMBER = "#4cc38a", "#f0706a", "#5aa9f5", "#e0a84a"
MONO = ("Consolas", 11)
MONO_BIG = ("Consolas", 22)
SANS = ("Segoe UI", 10)

COLOURS = (("Off", "000000"), ("Red", "FF0000"), ("Green", "00FF00"), ("Blue", "0000FF"))
CALIBRATE_S = 5.0
CAL_TEXT = "Calibrate (5 s)"


def wheel_hex(h):
    """Position on the colour wheel, 0..1535 -> 'RRGGBB' (same as in the VHDL)."""
    x = h % 256
    r, g, b = ((255, x, 0), (255 - x, 255, 0), (0, 255, x),
               (0, 255 - x, 255), (x, 0, 255), (255, 0, 255 - x))[h // 256 % 6]
    return "%02X%02X%02X" % (r, g, b)


def hue_of(rgb_hex):
    """Inverse of wheel_hex; None if the colour is not on the wheel (e.g. off)."""
    r, g, b = (int(rgb_hex[i:i + 2], 16) for i in (0, 2, 4))
    if max(r, g, b) != 255 or min(r, g, b) != 0:
        return None
    if r == 255 and b == 0:
        return g
    if g == 255 and b == 0:
        return 256 + 255 - r
    if g == 255 and r == 0:
        return 512 + b
    if b == 255 and r == 0:
        return 768 + 255 - g
    if b == 255 and g == 0:
        return 1024 + r
    return 1280 + 255 - b


# cube: corners, faces (corner numbers, colour)
CORNERS = [(x, y, z) for x in (-1, 1) for y in (-1, 1) for z in (-1, 1)]
FACES = (((0, 1, 3, 2), "#f0706a"), ((4, 5, 7, 6), "#e0a84a"),     # -x, +x
         ((0, 1, 5, 4), "#5aa9f5"), ((2, 3, 7, 6), "#4cc38a"),     # -y, +y
         ((0, 2, 6, 4), "#b58df0"), ((1, 3, 7, 5), "#e6e8eb"))     # -z, +z
TILT = math.radians(-24)


def draw_cube(canvas, angle_deg, w, h):
    """Cube turned by angle_deg about its vertical axis, seen slightly from above."""
    a = math.radians(angle_deg)
    pts = []
    for x, y, z in CORNERS:
        x, z = x * math.cos(a) + z * math.sin(a), -x * math.sin(a) + z * math.cos(a)
        y, z = y * math.cos(TILT) - z * math.sin(TILT), y * math.sin(TILT) + z * math.cos(TILT)
        s = 5.0 / (5.0 + z) * min(w, h) * 0.27
        pts.append((w / 2 + x * s, h / 2 - y * s, z))
    canvas.delete("all")
    for idx, colour in sorted(FACES, key=lambda f: -sum(pts[i][2] for i in f[0])):
        canvas.create_polygon([c for i in idx for c in pts[i][:2]], fill=colour, outline=BG, width=2)


def card(parent, title):
    outer = tk.Frame(parent, bg=EDGE)
    inner = tk.Frame(outer, bg=CARD, padx=14, pady=12)
    inner.pack(fill="both", expand=True, padx=1, pady=1)
    tk.Label(inner, text=title, bg=CARD, fg=MUTED, font=SANS, anchor="w").pack(fill="x")
    return outer, inner


def button(parent, text, command, width=7):
    return tk.Button(parent, text=text, command=command, width=width, bg=BTN, fg=TEXT,
                     activebackground=BTN_EDGE, activeforeground=TEXT, relief="flat",
                     highlightthickness=1, highlightbackground=BTN_EDGE, font=SANS, pady=5)


class App:
    def __init__(self, root, port=None):
        self.root = root
        self.link = None
        root.title("Arty S7 GUI test")
        root.configure(bg=BG)
        root.resizable(False, False)

        # --- connection bar -------------------------------------------------
        bar = tk.Frame(root, bg=BG, padx=16, pady=12)
        bar.pack(fill="x")
        tk.Label(bar, text="Arty S7 GUI test", bg=BG, fg=TEXT, font=("Segoe UI", 12, "bold")).pack(side="left")
        self.status = tk.Label(bar, text="not connected", bg=BG, fg=MUTED, font=SANS)
        self.status.pack(side="right")
        self.dot = tk.Canvas(bar, width=12, height=12, bg=BG, highlightthickness=0)
        self.dot_id = self.dot.create_oval(1, 1, 11, 11, fill=MUTED, outline="")
        self.dot.pack(side="right", padx=(12, 6))
        self.connect_btn = button(bar, "Connect", self.toggle, width=10)
        self.connect_btn.pack(side="right")
        ports = bl.list_ports()
        self.port = tk.StringVar(value=port or ports[0])
        self.port_menu = tk.OptionMenu(bar, self.port, *ports)
        self.port_menu.configure(bg=BTN, fg=TEXT, activebackground=BTN_EDGE, activeforeground=TEXT,
                                 relief="flat", highlightthickness=1, highlightbackground=BTN_EDGE,
                                 font=SANS, width=8)
        self.port_menu["menu"].configure(bg=BTN, fg=TEXT)
        self.port_menu.pack(side="right", padx=8)
        tk.Label(bar, text="Port", bg=BG, fg=MUTED, font=SANS).pack(side="right")

        body = tk.Frame(root, bg=BG, padx=16)
        body.pack(fill="both")
        body.columnconfigure(0, weight=1, uniform="c")
        body.columnconfigure(1, weight=1, uniform="c")

        # --- RGB LEDs -------------------------------------------------------
        self.swatch, self.swatch_id, self.rgb_text, self.slider = [], [], [], []
        self.want_rgb = [None, None]          # colour chosen in the GUI, not yet sent
        for i in (0, 1):
            outer, c = card(body, "RGB LED %d  (hold BTN%d for the colour wheel)" % (i, i))
            outer.grid(row=0, column=i, sticky="nsew", padx=(0, 8) if i == 0 else (8, 0), pady=(0, 16))
            row = tk.Frame(c, bg=CARD)
            row.pack(fill="x", pady=(10, 10))
            sw = tk.Canvas(row, width=56, height=56, bg=CARD, highlightthickness=0)
            self.swatch_id.append(sw.create_oval(3, 3, 53, 53, fill="#000000", outline=BTN_EDGE))
            sw.pack(side="left")
            self.swatch.append(sw)
            t = tk.Label(row, text="#------", bg=CARD, fg=TEXT, font=MONO_BIG)
            t.pack(side="left", padx=14)
            self.rgb_text.append(t)
            btns = tk.Frame(c, bg=CARD)
            btns.pack(fill="x")
            for name, hexv in COLOURS:
                button(btns, name, lambda i=i, h=hexv: self.pick(i, h)).pack(
                    side="left", expand=True, fill="x", padx=2)
            # rainbow slider: click or drag to choose a colour
            s = tk.Canvas(c, height=26, bg=CARD, highlightthickness=0, cursor="hand2")
            s.pack(fill="x", padx=2, pady=(10, 0))
            s.bind("<Configure>", lambda e, i=i: self.draw_slider(i))
            s.bind("<Button-1>", lambda e, i=i: self.slide(i, e.x))
            s.bind("<B1-Motion>", lambda e, i=i: self.slide(i, e.x))
            self.slider.append(s)

        # --- LEDs, switches, buttons ---------------------------------------
        outer, c = card(body, "LEDs, switches, buttons")
        outer.grid(row=1, column=0, sticky="nsew", padx=(0, 8), pady=(0, 16))
        self.led_mask = 0
        self.led_btn, self.sw_lbl, self.btn_lbl = [], [], []
        for title, store, names in (("LEDs (click)", self.led_btn, ("LD2", "LD3", "LD4", "LD5")),
                                    ("Switches", self.sw_lbl, ("SW0", "SW1", "SW2", "SW3")),
                                    ("Buttons", self.btn_lbl, ("BTN0", "BTN1", "BTN2", "BTN3"))):
            row = tk.Frame(c, bg=CARD)
            row.pack(fill="x", pady=(8, 0))
            tk.Label(row, text=title, bg=CARD, fg=MUTED, font=SANS, width=11, anchor="w").pack(side="left")
            for n, name in enumerate(names):
                if store is self.led_btn:
                    w = button(row, name, lambda n=n: self.toggle_led(n), width=5)
                else:
                    w = tk.Label(row, text=name, bg=BTN, fg=MUTED, font=SANS, width=6, pady=6)
                w.pack(side="left", expand=True, fill="x", padx=2)
                store.append(w)

        # --- MPU6050 --------------------------------------------------------
        outer, c = card(body, "MPU6050 over I2C  (WHO_AM_I 0x75, gyro Y 0x45)")
        outer.grid(row=1, column=1, sticky="nsew", padx=(8, 0), pady=(0, 16))
        top = tk.Frame(c, bg=CARD)
        top.pack(fill="x", pady=(6, 0))
        left = tk.Frame(top, bg=CARD)
        left.pack(side="left", fill="y")
        self.who = tk.Label(left, text="--", bg=CARD, fg=MUTED, font=("Consolas", 24))
        self.who.pack(anchor="w")
        self.who_text = tk.Label(left, text="", bg=CARD, fg=MUTED, font=SANS, anchor="w", justify="left")
        self.who_text.pack(anchor="w")
        self.gyro_text = tk.Label(left, text="", bg=CARD, fg=TEXT, font=MONO, anchor="w", justify="left")
        self.gyro_text.pack(anchor="w", pady=(6, 0))
        self.cube = tk.Canvas(top, width=140, height=120, bg=CARD, highlightthickness=0)
        self.cube.pack(side="right")
        row = tk.Frame(c, bg=CARD)
        row.pack(fill="x", pady=(8, 0))
        self.cal_btn = button(row, CAL_TEXT, self.calibrate, width=16)
        self.cal_btn.pack(side="left", expand=True, fill="x", padx=2)
        button(row, "Reset cube", self.reset_cube, width=10).pack(side="left", expand=True, fill="x", padx=2)
        self.prev = None          # status line the last gyro difference was taken from
        self.angle = 0.0          # degrees
        self.offset = 0.0         # gyro reading at rest, in sensor steps
        self.cal = None           # (status line, time) while calibrating
        draw_cube(self.cube, 0.0, 140, 120)

        # --- analog ---------------------------------------------------------
        outer, c = card(body, "Voltages and temperature (XADC)")
        outer.grid(row=2, column=0, columnspan=2, sticky="nsew", pady=(0, 12))
        grid = tk.Frame(c, bg=CARD)
        grid.pack(fill="x", pady=(8, 0))
        self.val = {}
        rows = (("FPGA temperature", "temp"), ("VCCINT", "vccint"), ("VCCAUX", "vccaux"),
                ("VCCBRAM", "vccbram"), ("A0", "a0"), ("A1", "a1"), ("A2", "a2"),
                ("A3", "a3"), ("A4", "a4"), ("A5", "a5"))
        for n, (label, key) in enumerate(rows):
            col = 0 if n < 4 else (1 if n < 7 else 2)
            r = n if n < 4 else (n - 4 if n < 7 else n - 7)
            cell = tk.Frame(grid, bg=CARD)
            cell.grid(row=r, column=col, sticky="ew", padx=(0, 28), pady=2)
            tk.Label(cell, text=label, bg=CARD, fg=MUTED, font=SANS, width=16 if col == 0 else 4,
                     anchor="w").pack(side="left")
            v = tk.Label(cell, text="--", bg=CARD, fg=TEXT, font=MONO, width=10, anchor="e")
            v.pack(side="left")
            self.val[key] = v
        for col in range(3):
            grid.columnconfigure(col, weight=1)

        self.foot = tk.Label(root, text="", bg=BG, fg=MUTED, font=("Consolas", 9), anchor="w", padx=16)
        self.foot.pack(fill="x", pady=(0, 10))

        root.protocol("WM_DELETE_WINDOW", self.close)
        if port:
            self.toggle()
        self.refresh()

    # --- actions -----------------------------------------------------------
    def toggle(self):
        if self.link:
            self.link.stop()
            self.link = None
            self.connect_btn.configure(text="Connect")
        else:
            self.link = bl.Link(self.port.get())
            self.link.start()
            self.connect_btn.configure(text="Disconnect")
        self.prev = None
        self.end_calibration()

    def send(self, data):
        if self.link:
            self.link.send(data)

    def pick(self, i, rgb_hex):
        self.want_rgb[i] = rgb_hex

    def slide(self, i, x):
        w = max(self.slider[i].winfo_width(), 2)
        self.want_rgb[i] = wheel_hex(min(max(int(x * 1535 / (w - 1)), 0), 1535))

    def draw_slider(self, i, marker=None):
        s = self.slider[i]
        w = s.winfo_width()
        s.delete("all")
        for x in range(w):
            s.create_line(x, 7, x, 19, fill="#" + wheel_hex(int(x * 1535 / max(w - 1, 1))))
        if marker is not None:
            x = marker * (w - 1) / 1535
            s.create_rectangle(x - 3, 2, x + 3, 24, outline=TEXT, width=2)
        s.marker = marker

    def toggle_led(self, n):
        self.led_mask ^= 1 << n
        self.send(bl.cmd_led(self.led_mask))

    def calibrate(self):
        f = self.link.frame if self.link else None
        if f and self.link.state == "ok" and f["i2c"] == bl.I2C_OK:
            self.cal = (f, time.monotonic())

    def end_calibration(self):
        self.cal = None
        self.cal_btn.configure(text=CAL_TEXT)

    def reset_cube(self):
        self.angle = 0.0

    def close(self):
        if self.link:
            self.link.stop()
        self.root.destroy()

    # --- display -----------------------------------------------------------
    def set_status(self, text, colour):
        self.status.configure(text=text, fg=colour)
        self.dot.itemconfigure(self.dot_id, fill=colour)

    def refresh(self):
        link = self.link
        if link is None:
            self.set_status("not connected", MUTED)
        elif link.state == "ok":
            self.set_status("connected", GREEN)
        elif link.state == "timeout":
            self.set_status("no answer from the board (%d x timeout)" % link.timeouts, RED)
        elif link.state == "no port":
            self.set_status("port %s not available, retrying" % link.port, RED)
        else:
            self.set_status("connecting", AMBER)

        # colours chosen with buttons or sliders: send the latest one only
        for i in (0, 1):
            if self.want_rgb[i] is not None:
                self.send(bl.cmd_rgb(i, self.want_rgb[i]))
                self.want_rgb[i] = None

        live = link is not None and link.state == "ok"
        f = link.frame if link else None
        if f:
            self.turn(f, live)
            self.show(f, live)
            self.foot.configure(text="%s   (%.0f ms)" % (link.line, link.answer_ms or 0))
        self.root.after(40, self.refresh)

    def turn(self, f, live):
        """Integrate gyro Y into the cube angle; run the calibration."""
        if not live or f["i2c"] != bl.I2C_OK:
            self.prev = None
            self.end_calibration()
            return
        if self.prev is not None:
            total, count = bl.gyro_delta(self.prev, f)
            if 0 < count < 2000:
                self.angle += (total - self.offset * count) / bl.GYRO_LSB_PER_DPS * bl.GYRO_SAMPLE_S
        self.prev = f

        if self.cal:
            start, t0 = self.cal
            left = CALIBRATE_S - (time.monotonic() - t0)
            if left > 0:
                self.cal_btn.configure(text="keep still ... %.0f s" % math.ceil(left))
            else:
                total, count = bl.gyro_delta(start, f)
                if count:
                    self.offset = total / count      # mean reading at rest
                self.angle = 0.0                     # cube back to its start position
                self.end_calibration()
        draw_cube(self.cube, self.angle, 140, 120)

    def show(self, f, live):
        fg = TEXT if live else MUTED            # stale values are greyed out
        for i in (0, 1):
            self.swatch[i].itemconfigure(self.swatch_id[i], fill="#" + f["rgb"][i])
            self.rgb_text[i].configure(text="#" + f["rgb"][i], fg=fg)
            h = hue_of(f["rgb"][i])
            if h != getattr(self.slider[i], "marker", -1):
                self.draw_slider(i, h)
        self.led_mask = f["led"]
        for n in range(4):
            on = f["led"] >> n & 1
            self.led_btn[n].configure(bg=GREEN if on else BTN, fg=BG if on else TEXT)
            on = f["sw"] >> n & 1
            self.sw_lbl[n].configure(bg=BLUE if on else BTN, fg=BG if on else MUTED)
            on = f["btn"] >> n & 1
            self.btn_lbl[n].configure(bg=AMBER if on else BTN, fg=BG if on else MUTED)

        self.val["temp"].configure(text="%.1f C" % f["temp_c"], fg=fg)
        for k, v in f["volts"].items():
            self.val[k].configure(text="%.3f V" % v, fg=fg)

        if f["i2c"] == bl.I2C_OK:
            good = f["who"] == 0x68
            self.who.configure(text="0x%02X" % f["who"], fg=(GREEN if good else AMBER) if live else MUTED)
            self.who_text.configure(text="answers at 0x%02X, %s" % (
                f["addr"], "as expected" if good else "expected 0x68"), fg=fg)
            rate = (f["gyro"] - self.offset) / bl.GYRO_LSB_PER_DPS
            self.gyro_text.configure(fg=fg, text="rate   %+7.1f deg/s\nangle  %+7.1f deg\noffset %+7.2f deg/s" % (
                rate, self.angle, self.offset / bl.GYRO_LSB_PER_DPS))
        elif f["i2c"] == bl.I2C_FAULT:
            self.who.configure(text="fault", fg=RED if live else MUTED)
            self.who_text.configure(text="bus timeout or SDA held low,\nI2C master was reset", fg=fg)
            self.gyro_text.configure(text="")
        else:
            self.who.configure(text="--", fg=MUTED)
            self.who_text.configure(text="no device at 0x68 or 0x69\n(sensor not connected)", fg=fg)
            self.gyro_text.configure(text="")


if __name__ == "__main__":
    root = tk.Tk()
    App(root, sys.argv[1] if len(sys.argv) > 1 else None)
    root.mainloop()
