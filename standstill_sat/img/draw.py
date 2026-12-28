#!/usr/bin/env python3
"""Draws the images of the README as SVG.

draw.py          writes the images. It needs the qml program of Qt 6, in the path or with its path in QML
draw.py --data   prints the data of the plots instead

The plots are of the example motor in example.py and use the functions in ui.qml, so draw them again when those change.
VESC Tool shows the images with Qt SVG, which has no style sheets, markers or clipping.
"""
import math, os, random, re, sys
import example

HERE = os.path.dirname(os.path.abspath(__file__))
W = 560
BACK, PANEL, EDGE, GRID, TEXT, MUTED = "#26282c", "#34373d", "#70757f", "#43474f", "#e4e4e4", "#a8adb5"
# The colors of the plots in VESC Tool
COLOR = {"blue": "#81d4fa", "green": "#7fc87f", "orange": "#e0943d", "red": "#e5605a", "violet": "#b08fe8", "yellow": "#d2d27f", "text": TEXT}
BLUE, GREEN, ORANGE, RED, VIOLET, YELLOW = (COLOR[c] for c in ("blue", "green", "orange", "red", "violet", "yellow"))
COPPER, IRON, IRON_IN = "#c87941", "#7d8590", "#4b5059"
NORTH, SOUTH = "#d9544f", "#4d7fd0"


def num(v):
    return ("%.1f" % v).rstrip("0").rstrip(".") if abs(v) >= 0.05 else "0"


class Fig:
    def __init__(self, height):
        self.h, self.out = height, []

    def add(self, s, *a):
        self.out.append(s % a)

    def text(self, x, y, s, anchor="start", color=TEXT, size=13, bold=False, italic=False, turn=0):
        place = 'transform="translate(%s %s) rotate(%g)"' % (num(x), num(y), turn) if turn else 'x="%s" y="%s"' % (num(x), num(y))
        self.add('<text %s%s fill="%s" font-size="%g"%s%s>%s</text>', place, "" if anchor == "start" else ' text-anchor="%s"' % anchor,
                 color, size, ' font-weight="bold"' if bold else "", ' font-style="italic"' if italic else "",
                 s.replace("&", "&amp;").replace("<", "&lt;"))

    def line(self, color, pts, width=2.0, dash="", opacity=1.0, fill="none"):
        self.add('<polyline points="%s" fill="%s" stroke="%s" stroke-width="%g" stroke-linejoin="round"%s%s/>',
                 " ".join(num(x) + "," + num(y) for x, y in pts), fill, color, width,
                 ' stroke-dasharray="%s"' % dash if dash else ' stroke-linecap="round"', ' opacity="%g"' % opacity if opacity < 1 else "")

    def poly(self, color, pts, opacity=1.0):
        self.add('<polygon points="%s" fill="%s"%s/>', " ".join(num(x) + "," + num(y) for x, y in pts), color,
                 ' opacity="%g"' % opacity if opacity < 1 else "")

    def path(self, d, stroke="none", width=2.0, fill="none", opacity=1.0):
        self.add('<path d="%s" fill="%s" stroke="%s" stroke-width="%g"%s/>', re.sub(r"-?\d+\.\d+", lambda m: num(float(m.group())), d),
                 fill, stroke, width, ' opacity="%g"' % opacity if opacity < 1 else "")

    def rect(self, x, y, w, h, fill, stroke="none", r=0, opacity=1.0, turn=None):
        self.add('<rect x="%s" y="%s" width="%s" height="%s" rx="%g" fill="%s" stroke="%s"%s%s/>', num(x), num(y), num(w), num(h), r, fill, stroke,
                 ' opacity="%g"' % opacity if opacity < 1 else "", ' transform="rotate(%g %s %s)"' % (turn[0], num(turn[1]), num(turn[2])) if turn else "")

    def circle(self, x, y, r, fill, stroke="none", width=1.0, opacity=1.0):
        self.add('<circle cx="%s" cy="%s" r="%s" fill="%s" stroke="%s" stroke-width="%g"%s/>', num(x), num(y), num(r), fill, stroke, width,
                 ' opacity="%g"' % opacity if opacity < 1 else "")

    def ellipse(self, x, y, rx, ry, stroke, width=1.5, fill="none", opacity=1.0):
        self.add('<ellipse cx="%s" cy="%s" rx="%s" ry="%s" fill="%s" stroke="%s" stroke-width="%g"%s/>', num(x), num(y), num(rx), num(ry), fill,
                 stroke, width, ' opacity="%g"' % opacity if opacity < 1 else "")

    def head(self, x, y, a, color, size=9):
        """The head of an arrow with its tip at x, y that points along a, in radians with y down"""
        c, s = math.cos(a), math.sin(a)
        self.poly(color, [(x, y), (x - size * c + size * 0.42 * s, y - size * s - size * 0.42 * c), (x - size * c - size * 0.42 * s, y - size * s + size * 0.42 * c)])

    def arrow(self, color, x0, y0, x1, y1, width=2.0, size=9, dash=""):
        a = math.atan2(y1 - y0, x1 - x0)
        self.line(color, [(x0, y0), (x1 - size * 0.8 * math.cos(a), y1 - size * 0.8 * math.sin(a))], width, dash)
        self.head(x1, y1, a, color, size)

    def arc(self, color, x, y, r, a0, a1, width=1.5, dash=""):
        """Angles in degrees, counterclockwise from the right"""
        self.line(color, [(x + r * math.cos(math.radians(a0 + (a1 - a0) * k / 24)), y - r * math.sin(math.radians(a0 + (a1 - a0) * k / 24)))
                          for k in range(25)], width, dash)

    def mark(self, n, x, y, at=None):
        """A numbered mark, with a line to the point that it is about"""
        if at:
            self.line(TEXT, [(x, y), at], 1)
            self.circle(at[0], at[1], 2.5, TEXT)
        self.circle(x, y, 10, "#f2e6b8", BACK, 1.5)
        self.text(x, y + 4.5, str(n), "middle", BACK, 12, True)

    def save(self, name):
        s = ('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" font-family="Roboto, Arial, sans-serif">\n'
             '<rect width="%d" height="%d" rx="8" fill="%s"/>\n%s\n</svg>\n' % (W, self.h, W, self.h, W, self.h, BACK, "\n".join(self.out)))
        open(os.path.join(HERE, name + ".svg"), "w", encoding="utf-8").write(s)


def nice(span, steps=5):
    s = 10 ** math.floor(math.log10(span / steps))
    r = span / steps / s
    return s * (1 if r < 1.5 else 2 if r < 3.5 else 5)


class Axes:
    """The axes of a plot in the box x, y, w, h, with the range lo to hi of both values"""
    def __init__(self, f, x, y, w, h, xr, yr, xlabel="", ylabel="", xs=None, ys=None, size=12, left=44):
        self.f, self.box, self.xr, self.yr = f, (x, y, w, h), xr, yr
        xs, ys = xs or nice(xr[1] - xr[0]), ys or nice(yr[1] - yr[0])
        dec = lambda s: max(0, -math.floor(math.log10(s) + 1e-9))
        for k in range(round((xr[1] - xr[0]) / xs) + 1):
            v = xr[0] + k * xs
            f.line(GRID, [(self.x(v), y), (self.x(v), y + h)], 1)
            f.text(self.x(v), y + h + size + 4, "%.*f" % (dec(xs), v + 0.0 if abs(v) > xs / 2 else 0), "middle", MUTED, size)
        for k in range(round((yr[1] - yr[0]) / ys) + 1):
            v = yr[0] + k * ys
            f.line(GRID, [(x, self.y(v)), (x + w, self.y(v))], 1)
            f.text(x - 6, self.y(v) + 4, "%.*f" % (dec(ys), v if abs(v) > ys / 2 else 0), "end", MUTED, size)
        if xlabel:
            f.text(x + w / 2, y + h + 2 * size + 10, xlabel, "middle", TEXT, size)
        if ylabel:
            f.text(x - left, y + h / 2, ylabel, "middle", TEXT, size, turn=-90)

    def x(self, v):
        return self.box[0] + (v - self.xr[0]) / (self.xr[1] - self.xr[0]) * self.box[2]

    def y(self, v):
        return self.box[1] + self.box[3] - (v - self.yr[0]) / (self.yr[1] - self.yr[0]) * self.box[3]

    def at(self, p):
        return self.x(p[0]), self.y(p[1])

    def line(self, color, pts, width=2.0, dash="", dots=False, opacity=1.0):
        """The part of the line that is inside the axes"""
        run = []
        for a, b in zip(pts, pts[1:]):
            lo, hi = 0.0, 1.0
            for (va, vb), (r0, r1) in (((a[0], b[0]), self.xr), ((a[1], b[1]), self.yr)):
                d = vb - va
                for edge, sign in ((r0, 1), (r1, -1)):
                    if sign * (va - edge) < -1e-9 and sign * (vb - edge) < -1e-9:
                        lo, hi = 1.0, 0.0
                    elif sign * (va - edge) < -1e-9:
                        lo = max(lo, (edge - va) / d)
                    elif sign * (vb - edge) < -1e-9:
                        hi = min(hi, (edge - va) / d)
            if lo > hi:
                continue
            p, q = [(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t) for t in (lo, hi)]
            if run and abs(run[-1][0] - p[0]) + abs(run[-1][1] - p[1]) > 1e-9 * (abs(p[0]) + abs(p[1]) + 1):
                self.f.line(color, [self.at(v) for v in run], width, dash, opacity)
                run = []
            run += [q] if run else [p, q]
        if len(run) > 1:
            self.f.line(color, [self.at(v) for v in run], width, dash, opacity)
        if dots:
            for p in pts:
                self.f.circle(*self.at(p), 3, color)


def legend(f, x, y, entries, columns=2, width=150):
    """entries: (name, color, how), how one of line, dots, dash, dot, fill and point"""
    rows = -(-len(entries) // columns)
    for i, (name, color, how) in enumerate(entries):
        cx, cy = x + width * (i // rows), y + 18 * (i % rows)
        if how == "fill":
            f.rect(cx, cy - 5, 26, 10, color, opacity=0.3)
        elif how != "point":
            f.line(color, [(cx, cy), (cx + 26, cy)], 2, {"dash": "6 4", "dot": "2 3"}.get(how, ""))
        if how in ("dots", "point"):
            f.circle(cx + 13, cy, 3, color)
        f.text(cx + 32, cy + 4.5, name, size=12)
    return rows * 18


def wrap(s, chars):
    lines = [""]
    for w in s.split():
        if len(lines[-1]) + len(w) + 1 > chars:
            lines.append("")
        lines[-1] = (lines[-1] + " " + w).strip()
    return lines


# ---- The basics ----------------------------------------------------------------------------------------------------------

def field(f, x, y, sizes, color=BLUE, inner=26):
    """Field lines around a magnet or a coil from left to right at x, y, with its north pole to the right"""
    for k, (rx, ry) in enumerate(sizes):
        off = (len(sizes) - k) * inner / len(sizes) / 2
        for s in (-1, 1):
            f.ellipse(x, y + s * (off + ry), rx, ry, color)
            f.head(x - 5, y + s * (off + 2 * ry), math.pi, color, 9)


def coil(f, x, y, turns, step, ry, rx=7, back=True):
    """The turns of a coil seen from the side. back draws the halves behind, and otherwise those in front."""
    for k in range(turns):
        cx = x + (k - (turns - 1) / 2) * step
        side = 1 if back else 0
        f.path("M %f %f A %f %f 0 0 %d %f %f" % (cx, y - ry, rx, ry, side, cx, y + ry), COPPER, 3 if not back else 2.5, opacity=0.4 if back else 1)


def magnet_and_coil():
    f = Fig(270)
    sizes = [(60, 14), (76, 24), (94, 36), (112, 50)]
    for cx, is_coil in ((140, False), (420, True)):
        cy = 125
        f.line(BLUE, [(cx - 130, cy), (cx + 130, cy)], 1.5)
        f.head(cx - 88, cy, 0, BLUE)
        f.head(cx + 92, cy, 0, BLUE)
        if is_coil:
            coil(f, cx, cy, 8, 11, 24)
            field(f, cx, cy, sizes)
            coil(f, cx, cy, 8, 11, 24, back=False)
            f.line(COPPER, [(cx - 38, cy + 24), (cx - 38, cy + 58), (cx - 62, cy + 58)], 3)
            f.line(COPPER, [(cx + 38, cy + 24), (cx + 38, cy + 58), (cx + 62, cy + 58)], 3)
            f.rect(cx - 128, cy + 49, 62, 18, BACK)
            f.text(cx - 125, cy + 62, "current i", color=ORANGE, size=12, bold=True)
            f.arrow(ORANGE, cx - 72, cy + 67, cx - 44, cy + 67, 2, 8)
            f.text(cx - 108, cy - 8, "S", "middle", SOUTH, 15, True)
            f.text(cx + 108, cy - 8, "N", "middle", NORTH, 15, True)
        else:
            field(f, cx, cy, sizes)
            f.rect(cx - 45, cy - 15, 45, 30, SOUTH)
            f.rect(cx, cy - 15, 45, 30, NORTH)
            f.text(cx - 22, cy + 5, "S", "middle", "#ffffff", 15, True)
            f.text(cx + 22, cy + 5, "N", "middle", "#ffffff", 15, True)
        f.text(cx, 258, "A coil carrying current" if is_coil else "A permanent magnet", "middle", bold=True)
    f.save("magnet-and-coil")


def flux_linkage():
    f = Fig(150)
    for cx, n, s in ((140, 1, "One turn: flux Φ"), (420, 5, "N turns: flux linkage ψ = N · Φ")):
        coil(f, cx, 62, n, 14, 42, 11)
        for k in range(5):
            f.arrow(BLUE, cx - 105, 38 + 12 * k, cx + 105, 38 + 12 * k, 1.8, 8)
        coil(f, cx, 62, n, 14, 42, 11, False)
        f.text(cx, 134, s, "middle", bold=True)
    f.save("flux-linkage")


def iron_core():
    f = Fig(240)
    cx, cy = 85, 110
    coil(f, cx, cy, 7, 9, 24)
    field(f, cx, cy, [(46, 14), (62, 25)])
    coil(f, cx, cy, 7, 9, 24, back=False)
    f.text(cx, 226, "In air: little flux", "middle", bold=True)
    # The core, with a gap on the right
    x0, y0, x1, y1, t = 225, 25, 465, 195, 34
    f.path("M %d %d H %d V %d H %d V %d H %d V %d H %d V %d H %d V %d H %d Z" % (x0, y0, x1, 104, x1 - t, y0 + t, x0 + t, y1 - t, x1 - t, 118, x1, y1, x0),
           fill=IRON)
    for k in range(4):
        d = 6 + 7 * k
        f.add('<rect x="%d" y="%d" width="%d" height="%d" rx="%d" fill="none" stroke="%s" stroke-width="1.6"/>',
              x0 + d, y0 + d, x1 - x0 - 2 * d, y1 - y0 - 2 * d, 8, BLUE)
        f.head(350, y0 + d, 0, BLUE, 8)
        f.head(340, y1 - d, math.pi, BLUE, 8)
    for k in range(8):
        f.line(COPPER, [(x0 - 5, 67 + 12 * k), (x0 + t + 5, 67 + 12 * k)], 7)
    f.text(x0 - 14, 113, "coil", "end", COPPER, 13, True)
    f.text((x0 + x1) / 2, 113, "iron", "middle", TEXT, 13, True)
    f.text(x1 + 8, 106, "air gap", bold=True, size=12)
    f.text(x1 + 8, 121, "in a motor,", color=MUTED, size=12)
    f.text(x1 + 8, 135, "stator to rotor", color=MUTED, size=12)
    f.text((x0 + x1) / 2, 226, "On iron: far more flux, guided across the gap", "middle", bold=True)
    f.save("iron-core")


def saturation():
    f = Fig(450)
    psi = lambda i: example.flux(0, i)[1] * 1e3
    p = Axes(f, 60, 16, 480, 236, (0, 450), (0, 20), "Current (A)", "Flux linkage ψ (mWb)", 50, 5)
    p.line(MUTED, [(0, 0), (450, 27)], 1.5, "6 4")
    p.line(BLUE, [(i, psi(i)) for i in range(0, 451, 10)], 2.5)
    f.text(p.x(165), p.y(10.7), "if the iron never saturated", color=MUTED, size=12, turn=-33.7)
    f.text(p.x(330), p.y(9.9), "real iron", color=BLUE, bold=True)
    for name, i in (("A", 40), ("B", 170), ("C", 420)):
        x, y = p.at((i, psi(i)))
        f.circle(x, y, 4, TEXT)
        f.mark(name, x - 4 if name == "A" else x, y - 20)
    rnd = random.Random(3)
    for k, (title, sub, spread, color) in enumerate((("A  Little current", "domains point every way", 180, MUTED), ("B  More current", "most have turned", 45, TEXT),
                                                     ("C  Saturated", "nothing left to turn", 0, RED))):
        x = 14 + 180 * k
        f.text(x, 318, title, bold=True)
        f.text(x, 335, sub, color=MUTED, size=12)
        f.rect(x, 345, 172, 92, PANEL, EDGE, 6)
        for n in range(20):
            cx, cy, a = x + 20 + 33 * (n % 5), 359 + 21 * (n // 5), math.radians(rnd.uniform(-spread, spread))
            f.arrow(color, cx - 9 * math.cos(a), cy - 9 * math.sin(a), cx + 9 * math.cos(a), cy + 9 * math.sin(a), 1.8, 7)
    f.save("saturation")


def two_inductances():
    f = Fig(320)
    psi = lambda i: example.flux(0, i)[1] * 1e3
    inc = lambda i: (psi(i + 1) - psi(i - 1)) / 2
    at, y = 280, psi(280)
    p = Axes(f, 46, 16, 220, 230, (0, 350), (0, 14), "Current (A)", "Flux linkage ψ (mWb)", 50, 2, 11, 34)
    p.line(ORANGE, [(0, 0), (330, 330 * y / at)])
    p.line(VIOLET, [(0, y - at * inc(at)), (330, y + 50 * inc(at))])
    p.line(BLUE, [(i, psi(i)) for i in range(0, 331, 10)], 2.5)
    f.circle(*p.at((at, y)), 4.5, TEXT)
    f.text(p.x(at) - 14, p.y(y) - 9, "P", "middle", bold=True, size=14)
    q = Axes(f, 330, 16, 215, 230, (0, 350), (0, 70), "Current (A)", "Inductance (µH)", 50, 10, 11, 34)
    q.line(ORANGE, [(i, psi(i) / i * 1e3) for i in range(5, 331, 5)], 2.5)
    q.line(VIOLET, [(i, inc(i) * 1e3) for i in range(5, 331, 5)], 2.5)
    q.line(MUTED, [(at, 0), (at, 70)], 1.2, "4 3")
    f.text(q.x(at) - 5, q.y(66), "P", "end", bold=True, size=14)
    legend(f, 80, 304, [("apparent, ψ / i", ORANGE, "line"), ("incremental, dψ / di", VIOLET, "line")], 2, 200)
    f.save("two-inductances")
    return y / at * 1e3, inc(at) * 1e3


# ---- The motor -----------------------------------------------------------------------------------------------------------

def ring(f, x, y, r0, r1, a0, a1, fill, stroke="none", opacity=1.0):
    """A part of a ring, with the angles in degrees counterclockwise from the right"""
    p = lambda r, a: (x + r * math.cos(math.radians(a)), y - r * math.sin(math.radians(a)))
    big = 1 if a1 - a0 > 180 else 0
    f.path("M %f %f A %f %f 0 %d 0 %f %f L %f %f A %f %f 0 %d 1 %f %f Z" % (*p(r1, a0), r1, r1, big, *p(r1, a1), *p(r0, a1), r0, r0, big, *p(r0, a0)),
           stroke, 1, fill, opacity)


def motor():
    f = Fig(340)
    x, y = 170, 170
    f.circle(x, y, 156, IRON, EDGE, 1.5)
    phases = {"A": "#d9a62b", "B": GREEN, "C": VIOLET}
    f.circle(x, y, 88, BACK)
    for k in range(12):
        a = math.radians(90 - 30 * k)
        f.rect(x - 14, y - 128, 28, 32, BACK, turn=(30 * k, x, y))
        f.rect(x - 4, y - 98, 8, 14, BACK, turn=(30 * k, x, y))
        c = phases["ABC"[k % 3]]
        for r in (104, 119):
            cx, cy = x + r * math.cos(a), y - r * math.sin(a)
            f.circle(cx, cy, 8, c)
            if k % 2:
                f.circle(cx, cy, 2, BACK)
            else:
                f.line(BACK, [(cx - 3.5, cy - 3.5), (cx + 3.5, cy + 3.5)], 1.5)
                f.line(BACK, [(cx - 3.5, cy + 3.5), (cx + 3.5, cy - 3.5)], 1.5)
    f.circle(x, y, 80, IRON_IN, EDGE)
    for k in range(4):
        ring(f, x, y, 70, 82, 90 * k + 55 - 0, 90 * k + 125, NORTH if k % 2 == 0 else SOUTH, BACK)
        a = math.radians(90 * k + 90)
        f.text(x + 56 * math.cos(a) + (12 if k == 0 else 0), y - 56 * math.sin(a) + 5, "NS"[k % 2], "middle", (NORTH, "#7ba6ee")[k % 2], 14, True)
    f.circle(x, y, 15, EDGE)
    f.arc(TEXT, x, y, 36, 90, 135)
    f.text(x - 21, y - 40, "90° el.", "middle", size=11, bold=True)
    f.arrow(RED, x, y, x, y - 142, 3, 11)
    f.text(x + 9, y - 134, "d", color="#ffffff", size=16, bold=True, italic=True)
    q = math.radians(135)
    f.arrow(GREEN, x, y, x + 142 * math.cos(q), y - 142 * math.sin(q), 3, 11)
    f.text(x + 142 * math.cos(q) - 4, y - 142 * math.sin(q) - 6, "q", "middle", "#ffffff", 16, True, True)
    left = 352
    for k, (n, c) in enumerate(phases.items()):
        f.circle(left + 8, 40 + 24 * k, 8, c)
        f.text(left + 24, 45 + 24 * k, "phase " + n)
    f.circle(left + 98, 40, 8, EDGE)
    f.circle(left + 98, 40, 2, BACK)
    f.text(left + 112, 45, "out of the page", size=12)
    f.circle(left + 98, 64, 8, EDGE)
    f.line(BACK, [(left + 94.5, 60.5), (left + 101.5, 67.5)], 1.5)
    f.line(BACK, [(left + 94.5, 67.5), (left + 101.5, 60.5)], 1.5)
    f.text(left + 112, 69, "into the page", size=12)
    f.text(left, 136, "d axis: along the north pole", color=RED, bold=True)
    f.text(left, 156, "q axis: 90 electrical degrees", color=GREEN, bold=True)
    f.text(left, 173, "ahead of it", color=GREEN, bold=True)
    for ty, s, to in ((215, "Air gap", (x + 84, y + 14)), (250, "Rotor: iron with magnets,", (x + 38, y + 38)), (300, "Stator: iron with teeth and", (x + 105, y + 92))):
        f.line(MUTED, [(left - 6, ty - 4), to], 1)
        f.circle(*to, 2, TEXT)
        f.text(left, ty, s)
    f.text(left, 267, "here 2 pole pairs", color=MUTED)
    f.text(left, 317, "the windings in the slots", color=MUTED)
    f.save("motor")


def current_and_flux():
    f = Fig(300)
    x, y = 190, 250
    f.path("M %d %d A 32 32 0 0 1 %d %d Z" % (x, y - 32, x, y + 32), fill=NORTH, opacity=0.45)
    f.path("M %d %d A 32 32 0 0 0 %d %d Z" % (x, y - 32, x, y + 32), fill=SOUTH, opacity=0.45)
    f.arrow(RED, 60, y, 480, y, 2)
    f.text(488, y + 5, "d", color=RED, size=17, bold=True, italic=True)
    f.arrow(GREEN, x, y + 34, x, 20, 2)
    f.text(x + 9, 30, "q", color=GREEN, size=17, bold=True, italic=True)
    ix, iy, px, py = x - 72, y - 150, x + 160, y - 105
    f.line(ORANGE, [(ix, iy), (ix, y)], 1.2, "4 3")
    f.line(ORANGE, [(ix, iy), (x, iy)], 1.2, "4 3")
    f.text(x + 7, iy + 5, "iq", color=ORANGE)
    f.text(ix, y + 19, "id < 0", "middle", ORANGE)
    f.arrow(ORANGE, x, y, ix, iy, 3.5, 12)
    f.text(ix - 10, iy - 6, "i", "middle", ORANGE, 19, True, True)
    f.arc(ORANGE, x, y, 58, 90, 90 + math.degrees(math.atan2(72, 150)))
    f.text(x - 17, y - 66, "angle", "middle", ORANGE, 12)
    f.line(BLUE, [(x, py), (px, py)], 1.2, "4 3")
    f.text(x - 7, py + 5, "ψq", "end", BLUE)
    f.arrow(BLUE, x, y, x + 206, y, 3.5, 11)
    f.text(x + 90, y + 20, "λ, the magnets", "middle", BLUE, 13, True)
    f.arrow(VIOLET, x + 206, y - 9, px + 2, y - 9, 2.5, 9)
    f.text(px + 26, y - 17, "Ld · id", "middle", VIOLET, 12)
    f.arrow(VIOLET, px, y, px, py, 2.5, 9)
    f.text(px + 8, y - 60, "Lq · iq", color=VIOLET, size=12)
    f.text(px, y + 20, "ψd", "middle", BLUE)
    f.arrow(BLUE, x, y, px, py, 3.5, 12)
    f.text(px + 8, py - 5, "ψ", color=BLUE, size=19, bold=True, italic=True)
    f.rect(380, 22, 166, 118, PANEL, EDGE, 6)
    f.text(392, 43, "Without saturation", bold=True)
    f.text(392, 64, "ψd = λ + Ld · id", color=BLUE)
    f.text(392, 83, "ψq = Lq · iq", color=BLUE)
    f.text(392, 109, "Torque", bold=True)
    f.text(392, 129, "1.5 · p · (ψd·iq − ψq·id)")
    f.save("current-and-flux")


def flux_paths():
    f = Fig(240)
    for k, (title, sub) in enumerate((("d axis flux", "crosses the magnets"), ("q axis flux", "stays in the iron"), ("Both", "share the same iron"))):
        x, y, at = 96 + 184 * k, 98, lambda r, a: (x + r * math.cos(math.radians(a)), y - r * math.sin(math.radians(a)))
        f.circle(x, y, 86, IRON_IN, EDGE, 1.5)
        for n in range(12):
            f.rect(x - 5, y - 66, 10, 12, BACK, turn=(30 * n + 15, x, y))
        if k == 2:
            for a in (25, 115, 205, 295):
                ring(f, x, y, 66, 84, a, a + 40, "#c9a93a", opacity=0.75)
        f.circle(x, y, 57, BACK)
        f.circle(x, y, 53, IRON_IN, EDGE)
        if k == 2:
            f.circle(x, y, 22, "#c9a93a", opacity=0.6)
        for s, c, n in ((-1, SOUTH, "S"), (1, NORTH, "N")):
            f.rect(x + s * 32 - 5, y - 30, 10, 60, c)
            f.text(x + s * 32, y + 43, n, "middle", c if s > 0 else "#7ba6ee", 12, True)
        if k != 1:
            for s in (-1, 1):
                a0 = math.degrees(math.asin(10 / 75))
                (xa, ya), (xb, yb) = at(75, a0), at(75, 180 - a0)
                yl = y + s * 10
                f.path("M %f %f L %f %f A 75 75 0 0 %d %f %f" % (xb, yl, xa, yl, 0 if s < 0 else 1, xb, yl), BLUE, 2)
                f.head(x + 14, yl, 0, BLUE, 8)
                f.head(x - 4, y + s * 75, math.pi, BLUE, 8)
        if k != 0:
            for s in (-1, 1):
                h = math.sqrt(72 ** 2 - 100)
                xl = x + s * 10
                f.path("M %f %f L %f %f A 72 72 0 0 %d %f %f" % (xl, y + h, xl, y - h, 0 if s < 0 else 1, xl, y + h), ORANGE, 2)
                f.head(xl, y - 32, -math.pi / 2, ORANGE, 8)
                f.head(x + s * 72, y + 4, math.pi / 2, ORANGE, 8)
        f.text(x, 208, title, "middle", bold=True)
        f.text(x, 226, sub, "middle", MUTED, 12)
    f.save("flux-paths")


# ---- The measurement -----------------------------------------------------------------------------------------------------

def rotor(f, x, y, r, a, opacity=1.0):
    """A rotor with its north pole along a, in degrees"""
    p = lambda b, s=r: (x + s * math.cos(math.radians(b)), y - s * math.sin(math.radians(b)))
    for c, side, n in ((NORTH, -90, "N"), (SOUTH, 90, "S")):
        f.path("M %f %f A %f %f 0 0 0 %f %f Z" % (*p(a + side), r, r, *p(a + side + 180)), fill=c, opacity=opacity)
        tx, ty = p(a if n == "N" else a + 180, r * 0.55)
        f.text(tx + (9 if n == "N" else 0) * math.sin(math.radians(a)), ty + 5 + (9 if n == "N" else 0) * math.cos(math.radians(a)), n, "middle", "#ffffff", 14, True)
    return p


def align():
    f = Fig(200)
    y, r = 86, 42
    p = rotor(f, 95, y, r, 200)
    f.arrow(RED, 95, y, *p(200, 70), 2)
    f.arrow(TEXT, 170, y, 194, y, 2)
    p = rotor(f, 275, y, r, 25)
    f.arrow(RED, 275, y, *p(25, 70), 2)
    f.arrow(ORANGE, *p(14, 50), *p(14, 86), 3.5, 11)
    f.arrow(TEXT, 366, y, 390, y, 2)
    p = rotor(f, 465, y, r, 25, 0.6)
    f.arrow(RED, 465, y, *p(25, 70), 2)
    f.arrow(GREEN, 465, y, *p(115, 74), 2)
    f.arrow(ORANGE, 465, y, *p(145, 74), 3.5, 11)
    f.arc(ORANGE, 465, y, 30, 115, 145)
    f.text(*p(25, 80), "d", "middle", RED, 15, True, True)
    f.text(*p(115, 82), "q", "middle", GREEN, 15, True, True)
    for x, a, b in ((95, "The rotor stands", "somewhere"), (275, "Current pulls the d axis", "to a known angle"), (465, "Short triangles at", "an angle from q")):
        f.text(x, 166, a, "middle", bold=True, size=12)
        f.text(x, 183, b, "middle", bold=True, size=12)
    f.save("align")


def triangles():
    f = Fig(430)
    peak, ramp, res = 300.0, 1.0, 0.01
    knots = [(0, 0), (0.5, 0), (1.5, peak), (2.5, 0), (3.5, -peak), (4.5, 0), (5.5, -peak), (6.5, 0), (7.5, peak), (8.5, 0), (9, 0)]

    def cur(t):
        for (t0, a), (t1, b) in zip(knots, knots[1:]):
            if t <= t1:
                return a + (b - a) * (t - t0) / (t1 - t0)
        return 0.0
    psi = lambda i: math.copysign(example.flux(0, abs(i))[1] * 1e3, i)
    ts = [k * 0.05 for k in range(181)]
    p = Axes(f, 60, 14, 300, 96, (0, 9), (-300, 300), "", "Current (A)", 1, 150, 11, 42)
    p.line(ORANGE, knots)
    for t, s in ((1.5, "+"), (3.5, "−"), (5.5, "−"), (7.5, "+")):
        f.text(p.x(t), p.y(0) + (-6 if s == "+" else 15), s, "middle", TEXT, 15, True)
    q = Axes(f, 60, 140, 300, 96, (0, 9), (-20, 20), "", "Voltage (V)", 1, 10, 11, 42)
    e = 1e-4
    volt = []
    for (t0, a), (t1, b) in zip(knots, knots[1:]):
        for k in range(13):
            t = t0 + e + (t1 - t0 - 2 * e) * k / 12
            volt.append((t, res * cur(t) + (psi(cur(t + e / 2)) - psi(cur(t - e / 2))) / e))
    q.line(RED, volt)
    r = Axes(f, 60, 266, 300, 110, (0, 9), (-15, 15), "Time (ms)", "Flux (mWb)", 1, 5, 11, 42)
    r.line(BLUE, [(t, psi(cur(t))) for t in ts])
    s = Axes(f, 412, 14, 136, 362, (-300, 300), (-15, 15), "Current (A)", "Flux (mWb)", 150, 5, 11, 32)
    for k in range(-16, 16, 2):
        f.rect(s.x(k * 300 / 16), 14, 136 / 32, 362, PANEL)
    s.line(BLUE, [(i, psi(i)) for i in range(-300, 301, 10)])
    for k in range(-16, 16):
        f.circle(*s.at(((k + 0.5) * 300 / 16, psi((k + 0.5) * 300 / 16))), 2.4, TEXT)
    f.text(480, 366, "16 bins each way", "middle", MUTED, 11)
    f.save("triangles")


def current_plane():
    f = Fig(400)
    x, y, s = 200, 260, 0.62
    at = lambda i, a: (x - i * s * math.sin(math.radians(a)), y - i * s * math.cos(math.radians(a)))
    edge = math.degrees(math.asin(200 / 300))
    area = [at(300, a) for a in [edge * k / 20 for k in range(-20, 21)]] + [at(200, 90), at(200, -90)]
    f.poly(BLUE, [at(200, -90)] + area[:-1], 0.16)
    f.line(MUTED, [at(300, a) for a in range(-90, 91, 6)], 1.2, "5 4")
    for side in (-1, 1):
        f.line(MUTED, [at(200, 90 * side), at(300, edge * side)], 1.2, "5 4")
    f.arrow(TEXT, 8, y, 396, y, 1.5)
    f.arrow(TEXT, x, y + 42, x, 46, 1.5)
    f.text(396, y + 18, "id (A)", "end")
    f.text(x + 8, 54, "iq (A)")
    for v in (-200, -100, 100, 200):
        f.text(x + v * s, y + 17, str(v), "middle", MUTED, 12)
    for v in (100, 200):
        f.text(x + 5, y - v * s + 4, str(v), color=MUTED, size=12)
    for k in range(7):
        a = 15 * k
        top = min(300, 200 / math.sin(math.radians(a))) if k else 300
        if k:
            f.line(BLUE, [at(0, 0), at(top, -a)], 1.2, "4 3")
            f.line(MUTED, [at(0, 0), at(-58, a)], 1.2, "4 3")
        f.line(BLUE, [at(0, 0), at(top, a)], 2)
        for b in range(16):
            f.circle(*at((b + 1) * top / 16, a), 1.9, BLUE)
        lx, ly = at(top + 15, a)
        f.text(lx + (6 if k < 3 else 0) - (14 if k == 0 else 0), ly + (-6 if k == 6 else 4), "%d°" % a, "middle" if k < 3 else "end", BLUE, 12, True)
    f.text(x + 12, y + 62, "negative triangles", color=MUTED, size=12)
    f.path("M %d %d Q %d %d %d %d" % (x + 118, y + 57, x + 158, y + 30, x + 147, y - 26), MUTED, 1.5)
    f.head(x + 144, y - 34, math.radians(-104), MUTED)
    f.text(x + 156, y - 26, "mirrored", color=MUTED, size=12)
    rows = ("Each line is one", "angle of current"), ("Each dot is one bin", ""), ("Between the lines the", "map is interpolated"), ("Negative triangles give", "the positive id side"), ("There is no map", "outside the blue area")
    ty = 42
    for n, (a, b) in enumerate(rows):
        f.mark(n + 1, 412, ty - 4)
        f.text(428, ty, a, size=12)
        f.text(428, ty + 15, b, size=12)
        ty += 42 if b else 34
    f.text(14, 358, "Dashed: the largest current, and the largest d axis current.", color=MUTED, size=12)
    f.text(14, 376, "This one is measured to 300 A, with 200 A on the d axis and 7 angles.", color=MUTED, size=12)
    f.save("current-plane")


# ---- The plots of the package ----------------------------------------------------------------------------------------------

def small_map(f, x, y, lines, name=None):
    """Where the lines of a plot are in the map. lines: (color, dash, points as (id, iq))"""
    s, w, h = 0.31, 146, 118
    f.rect(x, y, w, h, PANEL, r=6)
    cx, cy = x + w / 2, y + h - 14
    at = lambda i_d, i_q: (cx + i_d * s, cy - i_q * s)
    edge = math.asin(200 / 300)
    f.poly(BLUE, [at(-200, 0)] + [at(300 * math.sin(edge * k / 12), 300 * math.cos(edge * k / 12)) for k in range(-12, 13)] + [at(200, 0)], 0.16)
    f.line(MUTED, [(x + 6, cy), (x + w - 6, cy)], 1)
    f.line(MUTED, [(cx, cy + 6), (cx, y + 6)], 1)
    for color, dash, pts in lines:
        f.line(color, [at(*p) for p in pts], 2, dash)
    f.text(cx + 5, y + 13, "iq", color=MUTED, size=11)
    f.text(x + w - 6, cy + 11, "id", "end", MUTED, 11)


def tab(name, data, marks, lines, height=270, columns=2, skip=()):
    """A plot as the package draws it, with its legend and the small map below it. marks: {number: (point, offset of the mark)}"""
    series = data["series"]
    named = [s for s in series if s.get("name") and s["name"] not in skip]
    rows = -(-len(named) // columns)
    note = wrap(data["note"], 80)
    under = max(rows * 18, 108) + 14
    f = Fig(14 + height + 44 + 16 * len(note) + 10 + under + 10)
    pts = [p for s in series for p in s["pts"]]
    x0, x1, y0, y1 = min(p[0] for p in pts), max(p[0] for p in pts), min(p[1] for p in pts), max(p[1] for p in pts)
    if data["fromZero"]:
        y0, y1 = min(y0, 0), max(y1, 0)
    if x0 > 0:
        x0 = 0
    xs, ys = nice(x1 - x0), nice(y1 - y0)
    grid = lambda lo, hi, s: (math.floor(lo / s + 1e-9) * s, math.ceil(hi / s - 1e-9) * s)
    milli = "(Wb)" in data["yLabel"]  # In mWb, which is easier to read
    if milli:
        series = [dict(s, pts=[(p[0], p[1] * 1e3) for p in s["pts"]]) for s in series]
        y0, y1, ys = y0 * 1e3, y1 * 1e3, ys * 1e3
    p = Axes(f, 58, 14, 488, height, grid(x0, x1, xs), grid(y0, y1, ys), data["xLabel"], data["yLabel"].replace("(Wb)", "(mWb)"), xs, ys, 12, 44)
    for s in series:
        color = COLOR[s["color"]]
        if s.get("fill"):
            f.poly(color, [p.at(q) for q in s["pts"]], 0.25)
        else:
            p.line(color, s["pts"] if s.get("line") else [], 2.2, "6 4" if s.get("dash") else "2 3" if s.get("dot") else "", s.get("dots", False))
            if s.get("dots") and not s.get("line"):
                for q in s["pts"]:
                    f.circle(*p.at(q), 3, color)
    for n, (q, (dx, dy)) in marks.items():
        x, y = p.at(q)
        f.mark(n, x + dx, y + dy, (x, y))
    y = 14 + height + 62
    for s in note:
        f.text(58, y, s, color=MUTED, size=12)
        y += 16
    how = lambda s: "fill" if s.get("fill") else "dash" if s.get("dash") else "dot" if s.get("dot") else "dots" if s.get("dots") and s.get("line") else "line" if s.get("line") else "point"
    legend(f, 22, y + 14, [(s["name"], COLOR[s["color"]], how(s)) for s in named], columns, 192)
    small_map(f, W - 160, y, lines)
    f.save(name)


def near(data, name, x):
    """The point of a line at x, and in mWb for the flux"""
    for s in data["series"]:
        if s.get("name") == name:
            for a, b in zip(s["pts"], s["pts"][1:]):
                if a[0] <= x <= b[0] and b[0] > a[0]:
                    v = a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0])
                    return x, v * (1e3 if "(Wb)" in data["yLabel"] else 1)
    raise KeyError((name, x))


def firmware_path(res):
    fw = {q[0]: q[1] for s in res["tabs"][3]["series"] if s.get("name") == "Firmware MTPA" for q in s["pts"]}
    return [(0, 0)] + [(-i * math.sin(math.radians(a)), i * math.cos(math.radians(a))) for i, a in sorted(fw.items())]


def tabs(res):
    q, d, ind, angle, error, obs, obs_err, model, inc = res["tabs"]
    top = lambda i_d: 0.97 * math.sqrt(300 ** 2 - i_d ** 2)
    up = [(c, "", [(i, 0), (i, top(i))]) for i, c in ((0, BLUE), (-50, GREEN), (-100, ORANGE), (-150, RED))]
    dotted = [(c, "2 3", [(i, 0), (i, top(i))]) for i, c in ((50, GREEN), (100, ORANGE), (150, RED))]
    tab("flux-q", q, {1: (near(q, "id = 0 A", 280), (14, 30)), 2: (near(q, "Lq·iq (config)", 240), (-34, -8)), 3: (near(q, "id = -150 A", 190), (-20, -32)),
                      4: (near(q, "id = 0 A", -170), (24, 30)), 5: (near(q, "id = 0 A", 25), (-34, -30))}, up + dotted)
    across = [(c, "", [(-min(200, math.sqrt(300 ** 2 - i ** 2)), i), (min(200, math.sqrt(300 ** 2 - i ** 2)), i)])
              for i, c in ((0, BLUE), (75, GREEN), (150, ORANGE), (225, RED))]
    tab("flux-d", d, {1: (near(d, "iq = 0 A", -150), (-20, -36)), 2: (near(d, "iq = 0 A", 165), (-10, 36)), 3: (near(d, "iq = 225 A", 0), (26, 30)),
                      4: (near(d, "Ld·id (config)", -45), (-20, -34))}, across)
    ld = [(VIOLET, "", [(-200, 0), (0, 0)]), (YELLOW, "", [(0, 0), (200, 0)])]
    tab("inductance", ind, {1: (near(ind, "Lq, id = 0 A", 270), (14, 34)), 2: (near(ind, "Lq, id = -150 A", 50), (30, -18)), 3: (near(ind, "Ld, negative id", 190), (12, -34)),
                            4: (near(ind, "Ld, positive id", 140), (0, 34)), 5: ((10, 57), (6, 40))}, up + dotted + ld)
    arcs = [(MUTED, "3 3", [(i * math.sin(math.radians(a)), i * math.cos(math.radians(a))) for a in range(-36, 37, 6)]) for i in (100, 200, 290)]
    path = firmware_path(res)
    best = [(0, 0)] + [(-i * math.sin(math.radians(a)), i * math.cos(math.radians(a))) for s in angle["series"] if s.get("name") == "From the map" for i, a in s["pts"]]
    both = arcs + [(ORANGE, "5 3", path), (BLUE, "", best)]
    tab("mtpa-angle", angle, {1: (near(angle, "From the map", 90), (-4, 44)), 2: (near(angle, "From the map", 285), (-34, 26)), 3: (near(angle, "Firmware MTPA", 285), (-30, -16)),
                              4: (next(tuple(p) for p in reversed(angle["series"][0]["pts"]) if p[0] == 150), (4, -58)), 5: (near(angle, "Fitted model", 225), (-30, 38))}, both)
    copper = [s for s in error["series"] if not s.get("name")]
    tab("mtpa-error", error, {1: (near(error, "Firmware MTPA", 285), (2, 36)), 2: (tuple(copper[0]["pts"][-1]), (-34, 8)), 3: (tuple(copper[0]["pts"][10]), (-26, -30)),
                              4: (near(error, "Fitted model", 240), (0, -26))}, both)
    along = [(ORANGE, "", path)]
    tab("observer", obs, {1: (near(obs, "Needed, ψq / iq", 285), (4, 36)), 2: (near(obs, "Firmware", 200), (0, 32)), 3: (near(obs, "Model", 165), (0, 34)),
                          4: (near(obs, "Needed, ψq / iq", 30), (10, 44))}, along, columns=1)
    tab("observer-error", obs_err, {1: (near(obs_err, "Without the model", 270), (-36, 10)), 2: (near(obs_err, "With the model", 255), (0, 34)),
                                    3: (near(obs_err, "Without the model", 75), (-10, 36))}, along, 230, 1)
    tab("model", model, {1: (near(model, "Lq, id = -150 A", 110), (22, -28)), 2: (near(model, "Lq, id = +150 A", 60), (-10, 40)),
                         3: ((187.1, [p for s in model["series"] if s.get("name") == "Ld, positive id" for p in s["pts"]][-2][1]), (10, 34))}, up + dotted + ld)
    tab("incremental", inc, {1: (near(inc, "Lqq = dψq / diq", 285), (-20, 36)), 2: (near(inc, "Ldd = dψd / did", 225), (0, -28)),
                             3: (near(inc, "Lqq = dψq / diq", 92), (22, -34)), 4: (near(inc, "Ldq = dψq / did", 150), (0, -28))}, along, columns=1)


def torque_curves(res):
    f = Fig(340)
    p = Axes(f, 58, 14, 488, 240, (-30, 40), (88, 102), "Current angle from the q axis toward negative id (°)", "Torque, % of the best", 10, 2)
    f.rect(58, p.y(100), 488, p.y(99.7) - p.y(100), BLUE, opacity=0.35)
    f.text(64, p.y(100) - 6, "within 0.3 % of the best", color=BLUE, size=12)
    for i, c in (("100", GREEN), ("200", ORANGE), (str(example.TOP), RED)):
        v = res["curves"][i]
        p.line(c, [q for q in v["line"] if q[1] is not None], 2.5)
        f.circle(*p.at((v["best"], 100)), 4.5, c)
        f.circle(*p.at((v["fw"], 100 - v["loss"])), 5, BACK, c, 2.5)
    legend(f, 58, 308, [(i + " A", c, "line") for i, c in (("100", GREEN), ("200", ORANGE), (str(example.TOP), RED))], 3, 80)
    f.circle(320, 308, 4.5, TEXT)
    f.text(332, 312, "best angle", size=12)
    f.circle(420, 308, 5, BACK, TEXT, 2.5)
    f.text(432, 312, "firmware MTPA", size=12)
    f.save("torque-angle")


def torque_current(res):
    f = Fig(330)
    t = [v for v in res["torque"] if v[0] >= 135]
    p = Axes(f, 58, 14, 488, 230, (140, 300), (10, 35), "Current (A)", "Torque (Nm)", 20, 5)
    p.line(BLUE, [(v[0], v[1]) for v in t], 2.5)
    p.line(ORANGE, [(v[0], v[2]) for v in t], 2.5, "6 4")
    i, best, fw = res["torque"][-1]
    less = next(a[0] + (b[0] - a[0]) * (fw - a[1]) / (b[1] - a[1]) for a, b in zip(res["torque"], res["torque"][1:]) if a[1] <= fw <= b[1])
    f.line(MUTED, [p.at((less, fw)), p.at((less, 10))], 1.2, "4 3")
    f.arrow(TEXT, p.x(i) - 7, p.y(fw), p.x(less) + 6, p.y(fw), 2, 9)
    f.circle(*p.at((less, fw)), 4.5, BLUE)
    f.circle(*p.at((i, best)), 4.5, BLUE)
    f.circle(*p.at((i, fw)), 5, BACK, ORANGE, 2.5)
    f.text(p.x(less) - 6, p.y(11), "%.0f A" % less, "end", bold=True)
    f.text(72, 42, "At %.0f A the firmware angle gives %.1f Nm, %.1f %% less." % (i, fw, 100 * (1 - fw / best)), size=13)
    f.text(72, 61, "The best angle gives that with %.0f A." % less, size=13)
    f.text(72, 80, "(%.0f / %.0f)² = %.2f, so %.0f %% more copper loss." % (i, less, (i / less) ** 2, 100 * ((i / less) ** 2 - 1)), size=13, bold=True)
    legend(f, 90, 308, [("at the best angle of the map", BLUE, "line"), ("at the firmware MTPA angle", ORANGE, "dash")], 2, 220)
    f.save("torque-current")
    return less


def axes_pair(f, x, y, dlen, qup, qdown=20, dleft=30):
    f.arrow(RED, x - dleft, y, x + dlen, y, 1.8)
    f.text(x + dlen + 6, y + 5, "d", color=RED, size=16, bold=True, italic=True)
    f.arrow(GREEN, x, y + qdown, x, y - qup, 1.8)
    f.text(x + 7, y - qup + 10, "q", color=GREEN, size=16, bold=True, italic=True)


def observer_vectors(res):
    """At the highest current on the firmware MTPA path, with the inductance that is needed and with that of the firmware"""
    f = Fig(300)
    a = math.radians(res["curves"][str(example.TOP)]["fw"])
    i_d, i_q = -example.TOP * math.sin(a), example.TOP * math.cos(a)
    d, q = example.flux(i_d, i_q)
    d += example.LAMBDA
    lq, ld = 57e-6, 41e-6
    out = []
    for x, l, title, sub in ((40, q / i_q, "ψq / iq, the apparent Lq", "ψ − L·i lies on the d axis"),
                             (315, ld + (lq - ld) * math.cos(a) ** 2, "as the firmware uses here", "ψ − L·i turns away from it")):
        y, s = 178, 12500
        axes_pair(f, x, y, 205, 160, 14, 14)
        at = lambda pd, pq: (x + pd * s, y - pq * s)
        px, py = at(d, q)
        ex, ey = d - l * i_d, q - l * i_q
        err = math.degrees(math.atan2(ey, ex))
        f.arrow(ORANGE, x, y, x + i_d * 0.38, y - i_q * 0.38, 2, 9)
        f.text(x + i_d * 0.38 - 3, y - i_q * 0.38 - 5, "i", "middle", ORANGE, 15, True, True)
        color = GREEN if abs(err) < 1 else RED
        if abs(err) > 1:
            f.arc(TEXT, x, y, 92, 0, err)
            f.text(x + 97, y + 17, "%.0f°" % abs(err), bold=True)
        f.arrow(color, x, y, *at(ex, ey), 3.5, 12)
        f.arrow(VIOLET, px, py, *at(ex, ey), 2.5, 10)
        f.arrow(BLUE, x, y, px, py, 3.5, 12)
        f.text(px + 2, py - 7, "ψ", "middle", BLUE, 18, True, True)
        f.text(px + 22 + (ex - d) * s * 0.25, (py + at(0, ey)[1]) / 2, "− L·i", color=VIOLET)
        f.text(at(ex, ey)[0] + (7 if color == RED else -8), at(ex, ey)[1] + (5 if color == RED else 20), "ψ − L·i", "start" if color == RED else "end", color, 13, True)
        f.text(x + 95, 264, "L = %.0f µH, %s" % (l * 1e6, title), "middle", bold=True, size=12)
        f.text(x + 95, 282, sub, "middle", MUTED, 12)
        out.append((l * 1e6, err))
    f.save("observer-vectors")
    return out


def observer_axes():
    f = Fig(272)
    for x, sign, title, sub, part in ((130, 1, "Below zero: the observer lags", "L too large: some positive id", "+id"),
                                      (410, -1, "Above zero: the observer leads", "L too small: some negative id", "−id")):
        y, e = 160, math.radians(20) * sign
        f.path("M %d %d A 28 28 0 0 1 %d %d Z" % (x, y - 28, x, y + 28), fill=NORTH, opacity=0.4)
        f.path("M %d %d A 28 28 0 0 0 %d %d Z" % (x, y - 28, x, y + 28), fill=SOUTH, opacity=0.4)
        axes_pair(f, x, y, 110, 135, 34, 50)
        turn = lambda r, a: (x + r * math.cos(a), y + r * math.sin(a))
        ox, oy = turn(112, e)
        f.arrow(RED, x, y, ox, oy, 1.5, 8, "5 3")
        f.text(ox - 4, oy + (17 if sign > 0 else -9), "observer d", "middle", RED, 12)
        ix, iy = turn(108, e - math.pi / 2)
        hx, hy = turn(136, e - math.pi / 2)
        f.arrow(GREEN, x, y, hx, hy, 1.5, 8, "5 3")
        f.text(hx + 6 * sign, hy + 10, "observer q", "start" if sign > 0 else "end", GREEN, 12)
        f.arrow(ORANGE, x, y, ix, iy, 3.5, 11)
        f.text(ix + 12 * sign, iy + 16, "i", "middle", ORANGE, 16, True, True)
        f.line(ORANGE, [(ix, iy), (ix, y)], 1.2, "4 3")
        f.arrow(ORANGE, x, y + 3, ix, y + 3, 3, 8)
        f.text((x + ix) / 2, y + 21, part, "middle", ORANGE, 13, True)
        f.arc(TEXT, x, y, 62, 90, 90 - 20 * sign)
        f.text(x - 9 * sign, y - 62, "error", "end" if sign > 0 else "start", size=12)
        f.text(x, 240, title, "middle", bold=True)
        f.text(x, 258, sub, "middle", MUTED, 12)
    f.save("observer-axes")


def step_response():
    f = Fig(320)
    p = Axes(f, 58, 14, 488, 230, (0, 1), (0, 160), "Time (ms)", "Current (A)", 0.2, 20)
    dt, tau, l, r = 40e-6, 200e-6, 50e-6, 10e-3
    peaks = []
    for ratio, c in ((1, BLUE), (2, ORANGE), (3, RED)):
        i, v, integ, pts = 0.0, 0.0, 0.0, []
        for k in range(26):
            pts.append((k * dt * 1e3, i))
            err = 100 - i
            new = l / tau * err + integ
            integ += r / tau * err * dt
            i += (v - r * i) * dt * ratio / l
            v = new
        peaks.append(max(q[1] for q in pts))
        p.line(c, pts, 2.5)
    legend(f, 58, 302, [("as tuned", BLUE, "line"), ("half the inductance", ORANGE, "line"), ("a third of it", RED, "line")], 3, 160)
    f.save("step-response")
    return peaks


def hfi():
    f = Fig(230)
    for x, tilt, title, sub in ((140, 0, "Without cross coupling", "the long axis is on d"), (420, 17, "With cross coupling", "it tilts, and so does the angle")):
        y = 95
        f.path("M %d %d A 26 26 0 0 1 %d %d Z" % (x, y - 26, x, y + 26), fill=NORTH, opacity=0.45)
        f.path("M %d %d A 26 26 0 0 0 %d %d Z" % (x, y - 26, x, y + 26), fill=SOUTH, opacity=0.45)
        axes_pair(f, x, y, 100, 80, 70, 95)
        f.add('<ellipse cx="%d" cy="%d" rx="78" ry="48" fill="%s" fill-opacity="0.12" stroke="%s" stroke-width="2.5" transform="rotate(%d %d %d)"/>',
              x, y, BLUE, BLUE, -tilt, x, y)
        if tilt:
            t = math.radians(tilt)
            f.line(BLUE, [(x - 92 * math.cos(t), y + 92 * math.sin(t)), (x + 96 * math.cos(t), y - 96 * math.sin(t))], 1.5, "5 3")
            f.arc(TEXT, x, y, 62, 0, tilt)
            f.text(x + 72, y - 34, "where HFI", color=BLUE, size=12)
            f.text(x + 98, y - 20, "finds d", color=BLUE, size=12)
        f.text(x, 194, title, "middle", bold=True)
        f.text(x, 212, sub, "middle", MUTED, 12)
    f.save("hfi")


if __name__ == "__main__":
    res = example.calculate()
    if "--data" in sys.argv:
        example.show(res)
        raise SystemExit
    for draw in (magnet_and_coil, flux_linkage, iron_core, saturation, motor, current_and_flux, flux_paths, align, triangles, current_plane, observer_axes, hfi):
        draw()
    tabs(res)
    torque_curves(res)
    print("apparent and incremental at 280 A: %.0f and %.0f µH" % two_inductances())
    print("the best angle needs %.0f A" % torque_current(res))
    print("L and observer error at %d A:" % example.TOP, ["%.1f µH %.1f°" % v for v in observer_vectors(res)])
    print("peaks of the steps:", ["%.0f" % v for v in step_response()])
