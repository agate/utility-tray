"""Generate the website's isometric line drawings into site/art/.

Run: python3 scripts/gen_site_art.py
The drawing rules are those of honghao.me (agate/agate.github.io, scripts/gen_icons.py): true isometric, ink
lines, three face tones, few accent colours, no text inside a drawing.
"""
import math, pathlib

C30, S30 = math.cos(math.pi / 6), 0.5
INK, GROUND, TOP, LEFT, RIGHT, MUTED = "#171717", "#fafafa", "#ffffff", "#f1f1f1", "#e6e6e6", "#8f8f8f"
# One colour per kind of permission, the same three everywhere on the page.
VERMILLION, AMBER, GREEN = "#d55e00", "#e69f00", "#009e73"
DASH = 'stroke-dasharray="3 3"'


class Iso:
    """x runs to the lower right, y to the lower left, z straight up."""

    def __init__(self, s=12):
        self.s, self.out, self.seen = s, [], []

    def p(self, x, y, z):
        q = ((x - y) * C30 * self.s, (x + y) * S30 * self.s - z * self.s)
        self.seen.append(q)
        return q

    def poly(self, pts, fill=GROUND, stroke=INK, sw=1, extra=""):
        d = " ".join(f"{a:.1f},{b:.1f}" for a, b in (self.p(*q) for q in pts))
        self.out.append(f'<polygon points="{d}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}" {extra}/>')

    def line(self, a, b, stroke=INK, sw=1, extra=""):
        (x1, y1), (x2, y2) = self.p(*a), self.p(*b)
        self.out.append(f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}" stroke="{stroke}" stroke-width="{sw}" {extra}/>')

    def box(self, x, y, z, w, d, h, top=TOP, left=LEFT, right=RIGHT, extra=""):
        self.poly([(x, y + d, z), (x + w, y + d, z), (x + w, y + d, z + h), (x, y + d, z + h)], left, extra=extra)
        self.poly([(x + w, y, z), (x + w, y + d, z), (x + w, y + d, z + h), (x + w, y, z + h)], right, extra=extra)
        self.poly([(x, y, z + h), (x + w, y, z + h), (x + w, y + d, z + h), (x, y + d, z + h)], top, extra=extra)

    def circle(self, c, r, plane, fill=GROUND, n=36):
        cx, cy, cz = c
        pts = []
        for i in range(n):
            t = 2 * math.pi * i / n
            u, v = r * math.cos(t), r * math.sin(t)
            pts.append({"xz": (cx + u, cy, cz + v), "xy": (cx + u, cy + v, cz)}[plane])
        self.poly(pts, fill)

    def pill(self, cx, y, cz, w, h, fill):
        # a rounded switch body lying on a face that looks toward the lower left
        r, pts = h / 2, []
        for k, side in ((-math.pi / 2, 1), (math.pi / 2, -1)):
            for i in range(13):
                t = k + math.pi * i / 12
                pts.append((cx + side * (w / 2 - r) + r * math.cos(t), y, cz + r * math.sin(t)))
        self.poly(pts, fill)

    def svg(self, w, h, label):
        xs, ys = [q[0] for q in self.seen], [q[1] for q in self.seen]
        pad = 6
        bw, bh = max(xs) - min(xs) + 2 * pad, max(ys) - min(ys) + 2 * pad
        k = max(bw / w, bh / h)
        vx, vy = (min(xs) + max(xs) - w * k) / 2, (min(ys) + max(ys) - h * k) / 2
        body = "\n  ".join(self.out)
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vx:.1f} {vy:.1f} {w*k:.1f} {h*k:.1f}" width="{w}" height="{h}" '
                f'role="img" aria-label="{label}" stroke-linejoin="round" stroke-linecap="round">\n  {body}\n</svg>\n')


def glyph(g, kind, cx, y, cz, r, sw=1.3):
    # a symbol drawn flat on a face that looks toward the lower left (the xz plane at depth y)
    def P(u, v): return (cx + u * r, y, cz + v * r)
    def path(pts):
        for a, b in zip(pts, pts[1:]): g.line(P(*a), P(*b), sw=sw)
    if kind == "bluetooth":
        path([(-0.55, 0.5), (0.55, -0.5), (0, -1), (0, 1), (0.55, 0.5), (-0.55, -0.5)])
    elif kind == "pulse":
        path([(-1.15, 0), (-0.55, 0), (-0.25, 0.85), (0.2, -0.85), (0.5, 0), (1.15, 0)])
    elif kind == "sync":
        for a0 in (20, 200):
            pts = [(0.85 * math.cos(math.radians(a0 + t)), 0.85 * math.sin(math.radians(a0 + t))) for t in range(0, 141, 10)]
            path(pts)
            (ex, ey), ang = pts[-1], math.radians(a0 + 140)
            tx, ty = -math.sin(ang), math.cos(ang)            # direction of travel at the arrow tip
            for s in (1, -1):
                bx = ex - 0.42 * tx + s * 0.3 * math.cos(ang)
                by = ey - 0.42 * ty + s * 0.3 * math.sin(ang)
                path([(ex, ey), (bx, by)])

def wrench(g, x0, x1, y, z, fill, floor):
    # an open-end wrench lying flat (xy plane), its jaw toward x1
    h = 0.2
    g.poly([(x0, y - h, z), (x1 - 0.3, y - h, z), (x1 - 0.3, y + h, z), (x0, y + h, z)], fill=fill)
    g.circle((x0, y, z), 0.42, "xy", fill=fill)
    g.circle((x0, y, z), 0.17, "xy", fill=floor)
    g.circle((x1, y, z), 0.56, "xy", fill=fill)
    g.poly([(x1 + 0.05, y - 0.22, z), (x1 + 0.7, y - 0.22, z), (x1 + 0.7, y + 0.22, z), (x1 + 0.05, y + 0.22, z)], fill=floor, stroke=floor)
    for s in (-1, 1):
        g.line((x1 + 0.05, y + s * 0.22, z), (x1 + 0.5, y + s * 0.22, z))
    g.line((x1 + 0.05, y - 0.22, z), (x1 + 0.05, y + 0.22, z))

def cabinet(w=480, h=390, out=2.7, gap=0.0):
    # Utility Tray: a small parts cabinet. Each drawer is a plugin and carries its own sign; the open drawer
    # shows what a plugin really is: a tool.
    g = Iso(11)
    W, D, H = 5.6, 3.0, 5.5
    g.box(0, 0, 0, W, D, H)
    dh = (H - 0.4) / 3
    def front(y, z, kind):
        g.poly([(0.25, y, z + 0.1), (W - 0.25, y, z + 0.1), (W - 0.25, y, z + dh - 0.1), (0.25, y, z + dh - 0.1)], fill=TOP)
        glyph(g, kind, 1.45, y, z + dh / 2, 0.5)
        g.box(W - 2.3, y, z + dh / 2 - 0.12, 1.3, 0.18, 0.24)       # the pull
    front(D, 0.2 + 2 * dh, "bluetooth")
    front(D, 0.2 + dh, "sync")
    z = 0.2
    g.poly([(0.25, D, z + 0.1), (W - 0.25, D, z + 0.1), (W - 0.25, D, z + dh - 0.1), (0.25, D, z + dh - 0.1)], fill=RIGHT)
    Y = D + gap                                                   # gap > 0: the drawer is out, on its way in
    if gap:
        for x, zz in [(0.25, z + dh - 0.1), (W - 0.25, z + dh - 0.1), (W - 0.25, z + 0.1)]:
            g.line((x, D, zz), (x, Y, zz), stroke=GREEN, extra='stroke-dasharray="2 2"')
    g.box(0.25, Y, z + 0.1, W - 0.5, out, dh - 0.2)
    zt = z + dh - 0.1
    g.poly([(0.45, Y + 0.05, zt), (W - 0.45, Y + 0.05, zt), (W - 0.45, Y + out - 0.2, zt), (0.45, Y + out - 0.2, zt)], fill=LEFT)
    wrench(g, 1.2, W - 1.6, Y + out / 2 - 0.1, zt, GREEN, LEFT)
    front(Y + out, z, "pulse")
    return g.svg(w, h, "Utility Tray: an isometric small cabinet of three drawers marked with a Bluetooth sign, sync arrows and a pulse line; the open bottom drawer holds a green wrench")


def layers():
    # The whole idea in one picture, read from the bottom up. macOS keeps the locks. The app is the one layer
    # that holds the keys. Each plugin on top uses only the keys its dots show; the dashed one is not added yet.
    g = Iso(13)
    W, D = 9.0, 4.4
    kinds = [(1.6, VERMILLION), (4.5, AMBER), (7.4, GREEN)]
    # macOS: a slab with three locks
    g.box(0, 0, 0, W, D, 0.5)
    for x, c in kinds:
        g.circle((x, 3.4, 0.5), 0.5, "xy", fill=c + "33")
        g.line((x, 3.4, 0.5), (x, 3.75, 0.5), sw=1.6)
    for x, y in [(0, D), (W, D), (W, 0)]:
        g.line((x, y, 0.5), (x, y, 2.9), stroke=MUTED, extra='stroke-dasharray="2 3"')
    # the app: one slab holding the three keys
    g.box(0, 0, 2.9, W, D, 0.5)
    for x, c in kinds:
        g.circle((x, 3.4, 3.4), 0.5, "xy", fill=c)
    for x, y in [(0, D), (W, D), (W, 0)]:
        g.line((x, y, 3.4), (x, y, 5.8), stroke=MUTED, extra='stroke-dasharray="2 3"')
    # plugins: each block shows which keys it uses
    z = 5.8
    g.box(0, 0, z, W, D, 0.25)                                       # the tray floor the plugins sit on
    z += 0.25
    uses = [[VERMILLION], [AMBER, GREEN], []]
    bw, bd, bh = 1.5, 1.5, 1.3
    for i, dots in enumerate(uses):
        x = 0.7 + i * 2.2
        g.box(x, 1.9, z, bw, bd, bh)
        for j, c in enumerate(dots):
            g.circle((x + 0.45 + j * 0.6, 1.9 + bd, z + 0.65), 0.22, "xz", fill=c)
    g.box(0.7 + 3 * 2.2, 1.9, z, bw, bd, bh, top="none", left="none", right="none", extra=DASH)
    return g.svg(560, 430, "Three layers from the bottom up: macOS with three locks, the app holding three keys, and plugin blocks that each show which keys they use")


def drop():
    # a drawer on its way into the cabinet: adding a plugin is sliding one folder in
    return cabinet(400, 250, gap=1.7)


def panel():
    g = Iso(11)
    W, D, H = 6.4, 0.5, 5.6
    g.box(0, 0, 0, W, D, H)
    for i in range(3):
        z, on = H - 1.2 - i * 1.6, i != 1
        g.line((0.7, D, z), (2.9, D, z), stroke=INK if on else MUTED)
        g.pill(4.6, D, z, 1.7, 0.8, GREEN if on else LEFT)
        g.circle((4.6 + (0.45 if on else -0.45), D, z), 0.27, "xz", fill=TOP)
    return g.svg(400, 250, "A switch panel with one row per plugin: two switches on in green and one off")


if __name__ == "__main__":
    out = pathlib.Path(__file__).resolve().parent.parent / "site" / "art"
    out.mkdir(parents=True, exist_ok=True)
    for name, fn in {"cabinet": cabinet, "layers": layers, "drop": drop, "panel": panel}.items():
        (out / f"{name}.svg").write_text(fn())
        print(f"wrote site/art/{name}.svg")
    # the favicon is the cabinet again, without a fixed size
    (out.parent / "favicon.svg").write_text(cabinet().replace(' width="480" height="390"', ""))
