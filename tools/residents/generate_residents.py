"""Prototype generator for the residents of Ignition.

Builds people from smooth shapes (signed distance functions), turns them into meshes,
binds them to a skeleton and writes glTF files with walk, run, fall, idle and wave animations.

    uv run --with numpy tools/residents/generate_residents.py OUTPUT_FOLDER

Prototype quality: colours are stored per vertex, and there are no facial animations yet.
"""
import json
import struct
import sys
from pathlib import Path

import numpy as np


def V(*a):
    return np.array(a, float)


def ell(p, c, r):
    q_ = (p - V(*c))/V(*r)
    k0 = np.linalg.norm(q_, axis=-1)
    k1 = np.linalg.norm(q_/V(*r), axis=-1)
    return k0*(k0 - 1)/np.maximum(k1, 1e-9)


def cap(p, a_, b_, r1, r2=None):
    a_, b_ = V(*a_), V(*b_)
    r2 = r1 if r2 is None else r2
    ab = b_ - a_
    h = np.clip(((p - a_) @ ab)/max(ab @ ab, 1e-12), 0, 1)
    return np.linalg.norm(p - a_ - h[..., None]*ab, axis=-1) - (r1 + (r2 - r1)*h)


def box(p, c, half, r=0.01, turn_z=0.0):
    q_ = p - V(*c)
    if turn_z:
        cs, sn = np.cos(turn_z), np.sin(turn_z)
        q_ = np.stack([cs*q_[..., 0] + sn*q_[..., 1], -sn*q_[..., 0] + cs*q_[..., 1], q_[..., 2]], -1)
    d = np.abs(q_) - V(*half) + r
    return np.linalg.norm(np.maximum(d, 0), axis=-1) + np.minimum(d.max(-1), 0) - r


def smin(*ds, k=0.03):
    out = ds[0]
    for d in ds[1:]:
        h = np.clip(0.5 + 0.5*(d - out)/k, 0, 1)
        out = d*(1 - h) + out*h - k*h*(1 - h)
    return out


def smax(a_, b_, k=0.02):
    return -smin(-a_, -b_, k=k)


def union(*ds):
    return np.minimum.reduce(ds)


def tube(p, points, r):
    return union(*[cap(p, points[i], points[i+1], r) for i in range(len(points) - 1)])


def surface_nets(fn, low, high, cell):
    low, high = V(*low), V(*high)
    n = np.ceil((high - low)/cell).astype(int) + 1
    axes3 = [low[i] + np.arange(n[i])*cell for i in range(3)]
    grid = np.stack(np.meshgrid(*axes3, indexing="ij"), -1)
    f_ = np.concatenate([fn(s) for s in np.array_split(grid, max(1, n[0]//12))])
    inside = f_ < 0
    corners = [(i, j, k) for i in (0, 1) for j in (0, 1) for k in (0, 1)]
    count = sum(inside[i:n[0]-1+i, j:n[1]-1+j, k:n[2]-1+k].astype(int) for i, j, k in corners)
    active = (count > 0) & (count < 8)
    ids = np.full(active.shape, -1)
    cells = np.argwhere(active)
    ids[active] = np.arange(len(cells))
    total, weight = np.zeros((len(cells), 3)), np.zeros(len(cells))
    for a_ in corners:
        for ax_ in range(3):
            if a_[ax_] == 0:
                b_ = list(a_)
                b_[ax_] = 1
                fa = f_[tuple((cells + a_).T)]
                fb = f_[tuple((cells + b_).T)]
                cross = (fa < 0) != (fb < 0)
                t = np.where(cross, fa/np.where(cross, fa - fb, 1), 0)
                pt = cells + np.array(a_) + t[:, None]*np.eye(3)[ax_]
                total += pt*cross[:, None]
                weight += cross
    verts = low + total/weight[:, None]*cell
    faces = []
    for ax_ in range(3):
        u, v_ = (ax_ + 1) % 3, (ax_ + 2) % 3
        sl_a, sl_b = [slice(1, -1)]*3, [slice(1, -1)]*3
        sl_a[ax_], sl_b[ax_] = slice(0, -1), slice(1, None)
        a_, b_ = inside[tuple(sl_a)], inside[tuple(sl_b)]
        for flip in (False, True):
            e = np.argwhere((a_ & ~b_) if not flip else (~a_ & b_))
            if not len(e):
                continue
            offset = np.ones(3, int)
            offset[ax_] = 0
            e = e + offset
            du, dv = np.eye(3, dtype=int)[u], np.eye(3, dtype=int)[v_]
            quad = [ids[tuple((e - du - dv).T)], ids[tuple((e - dv).T)], ids[tuple(e.T)], ids[tuple((e - du).T)]]
            if flip:
                quad = quad[::-1]
            faces += [np.stack([quad[0], quad[1], quad[2]], -1), np.stack([quad[0], quad[2], quad[3]], -1)]
    faces = np.concatenate(faces)
    return verts, faces[(faces >= 0).all(1)]


def gradient(fn, p, h=1e-3):
    g = np.stack([fn(p + h*e) - fn(p - h*e) for e in np.eye(3)], -1)
    return g/np.maximum(np.linalg.norm(g, axis=-1, keepdims=True), 1e-9)


def srgb(h):
    h = h.lstrip("#")
    c = np.array([int(h[i:i+2], 16) for i in (0, 2, 4)])/255
    return c**2.2


# name: (parent, joint, end)
BONES = {
    'hips': (None, (0.0, 0.5, 0.0), (0.0, 0.62, 0.0)),
    'spine': ('hips', (0.0, 0.62, 0.0), (0.0, 0.8, 0.0)),
    'chest': ('spine', (0.0, 0.8, 0.0), (0.0, 0.95, 0.0)),
    'head': ('chest', (0.0, 0.97, 0.0), (0.0, 1.4, 0.0)),
    'upperarmL': ('chest', (0.15, 0.895, 0.0), (0.265, 0.755, 0.0)),
    'forearmL': ('upperarmL', (0.265, 0.755, 0.0), (0.36, 0.625, 0.01)),
    'handL': ('forearmL', (0.36, 0.625, 0.01), (0.41, 0.56, 0.015)),
    'thighL': ('hips', (0.085, 0.5, 0.0), (0.09, 0.28, 0.0)),
    'shinL': ('thighL', (0.09, 0.28, 0.0), (0.09, 0.07, 0.0)),
    'footL': ('shinL', (0.09, 0.07, 0.0), (0.09, 0.03, 0.12)),
    'upperarmR': ('chest', (-0.15, 0.895, 0.0), (-0.265, 0.755, 0.0)),
    'forearmR': ('upperarmR', (-0.265, 0.755, 0.0), (-0.36, 0.625, 0.01)),
    'handR': ('forearmR', (-0.36, 0.625, 0.01), (-0.41, 0.56, 0.015)),
    'thighR': ('hips', (-0.085, 0.5, 0.0), (-0.09, 0.28, 0.0)),
    'shinR': ('thighR', (-0.09, 0.28, 0.0), (-0.09, 0.07, 0.0)),
    'footR': ('shinR', (-0.09, 0.07, 0.0), (-0.09, 0.03, 0.12)),
}
NAMES = list(BONES)


LIMBS = {
    'upperarmL': ((0.165, 0.875, 0.0), (0.265, 0.755, 0.0), 0.045),
    'forearmL': ((0.265, 0.755, 0.0), (0.36, 0.625, 0.01), 0.045),
    'thighL': ((0.085, 0.47, 0.0), (0.09, 0.28, 0.0), 0.065),
    'shinL': ((0.09, 0.28, 0.0), (0.09, 0.07, 0.0), 0.06),
    'upperarmR': ((-0.165, 0.875, 0.0), (-0.265, 0.755, 0.0), 0.045),
    'forearmR': ((-0.265, 0.755, 0.0), (-0.36, 0.625, 0.01), 0.045),
    'thighR': ((-0.085, 0.47, 0.0), (-0.09, 0.28, 0.0), 0.065),
    'shinR': ((-0.09, 0.28, 0.0), (-0.09, 0.07, 0.0), 0.06),
}


class Person:
    def __init__(self, **o):
        self.o = o
        self.pieces = []
        self.build()

    def add(self, fn, low, high, cell, colour, bones, rough=0.6):
        self.pieces.append(dict(fn=fn, low=low, high=high, cell=cell, colour=colour, bones=bones, rough=rough))

    def build(self):
        o = self.o
        fem = o["sex"] == "f"
        skin, hair = srgb(o["skin"]), srgb(o["hair"])
        jaw = 0.0 if fem else 1.0
        wide = o.get("wide", 1.0)
        hc = 1.205

        def head(p):
            skull = ell(p, (0, hc + .025, -.005), (.208, .205, .200))
            chin = ell(p, (0, hc - .095, .022), (.150 + .025*jaw, .120 + .012*jaw, .150 + .012*jaw))
            d = smin(skull, chin, k=.09)
            n = o.get("nose", 1.0)
            d = smin(d, ell(p, (0, hc - .035, .205), (.022*n, .026*n, .034*n)), k=.022)
            for s in (1, -1):
                d = smin(d, ell(p, (s*.208, hc - .02, -.015), (.024, .045, .034)), k=.015)
                if fem:
                    d = smin(d, ell(p, (s*.095, hc - .075, .125), (.055, .045, .055)), k=.05)
            return smin(d, cap(p, (0, .93, -.01), (0, 1.06, -.005), .056 if fem else .064), k=.03)

        self.head_fn = head

        def face_z(x, y):
            z = np.linspace(.32, .05, 400)
            d = head(np.stack([np.full(400, x), np.full(400, y), z], -1))
            hit = np.nonzero(d < 0)[0]
            return z[hit[0]] if len(hit) else .1

        def skin_colour(p, n):
            c = np.tile(skin, (len(p), 1))
            blush = sum(np.exp(-(((p[:, 0] - s*.115)/.045)**2 + ((p[:, 1] - hc + .085)/.032)**2)) for s in (1, -1))*(p[:, 2] > 0)
            tip = np.exp(-((p[:, 0]/.03)**2 + ((p[:, 1] - hc + .04)/.03)**2))*(p[:, 2] > .19)
            red = np.minimum(blush*(.45 if fem else .22) + tip*.25, 1)[:, None]
            return c*(1 - red) + c*V(1.0, .42, .40)*red

        self.add(head, (-.27, .90, -.26), (.27, 1.46, .27), .0085, skin_colour, ["head"], .55)

        # Eyes
        er = .060 if fem else .052
        ex, ey = .080, hc + .012
        look = V(*o.get("look", (0, 0, 1)))
        look /= np.linalg.norm(look)
        iris = srgb(o.get("iris", "#5a3a22"))
        lid = o.get("lid", .55)
        for s in (1, -1):
            c0 = V(s*ex, ey, face_z(ex, ey) - .030)

            def eye(p, c0=c0):
                return ell(p, c0, (er, er*1.06, er*.72))

            def eye_colour(p, n, c0=c0):
                q_ = (p - c0)/V(er, er*1.06, er*.72)
                q_ /= np.linalg.norm(q_, axis=-1, keepdims=True)
                a_ = np.degrees(np.arccos(np.clip(q_ @ look, -1, 1)))
                out = np.tile(V(.93, .93, .92), (len(p), 1))
                out[a_ < 33] = iris
                out[a_ < 20] = V(.01, .01, .012)
                shine = V(-.30, .36, .88)
                out[np.degrees(np.arccos(np.clip(q_ @ (shine/np.linalg.norm(shine)), -1, 1))) < 9] = V(1, 1, 1)
                out[q_[:, 1] > lid] = skin*.80
                return out

            self.add(eye, c0 - .08, c0 + .08, .0042, eye_colour, ["head"], .15)
            if fem:
                def lashes(p, s=s, c0=c0):
                    pts = [(c0[0] + s*er*1.05*np.sin(t), c0[1] + er*1.05*np.cos(t)*.95, c0[2] + er*.62*np.cos((t - .1)*.75)) for t in np.linspace(-.9, 1.25, 9)]
                    d = tube(p, pts, .0055)
                    e_ = V(*pts[-1])
                    return union(d, cap(p, pts[-1], e_ + V(s*.020, .016, -.004), .0055, .002), cap(p, pts[-2], V(*pts[-2]) + V(s*.017, .021, -.002), .005, .002))
                self.add(lashes, c0 - .11, c0 + .11, .0042, V(.02, .015, .015), ["head"], .5)

        # Brows
        by = hc + .098
        thick = .0085 if fem else .0145*o.get("brow", 1.0)
        def brows(p):
            out = []
            for s in (1, -1):
                lift = o.get("raise", 0)*.022*(s > 0)
                pts = [(s*x, by + lift + (-.004 if x < .05 else .012 - 2.2*(x - .085)**2/.01*.01), face_z(x, by + lift) + .006) for x in np.linspace(.035, .125, 5)]
                out.append(tube(p, pts, thick))
            return union(*out)
        self.add(brows, (-.17, hc + .04, .05), (.17, hc + .18, .26), .005, hair*.75, ["head"], .8)

        # Mouth
        smile = o.get("smile", 1.0)
        mw = .046 if fem else .056
        my = hc - .125
        def mouth(p):
            pts = [(x, my + smile*.018*(x/mw)**2 + o.get("smirk", 0)*.012*(x/mw), face_z(x, my) + .001) for x in np.linspace(-mw, mw, 9)]
            d = tube(p, pts, .0062)
            if fem:
                d = smin(d, ell(p, (0, my - .005, face_z(0, my) + .001), (.026, .010, .009)), k=.012)
            return d
        self.add(mouth, (-.09, hc - .18, .08), (.09, hc - .06, .26), .0042, srgb("#b5404a") if fem else srgb("#7c3a34"), ["head"], .35)

        # Glasses
        kind = o.get("glasses")
        if kind:
            gz = max(face_z(ex, ey), .165) + .030
            gx, gy = .088, ey - .002
            def glasses(p):
                out = []
                for s in (1, -1):
                    x, y = (p[..., 0] - s*gx), (p[..., 1] - gy)
                    if kind == "round":
                        ring = np.hypot(x, y) - .073
                    elif kind == "square":
                        qx, qy = np.abs(x) - .055, np.abs(y) - .040
                        ring = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - .017
                    else:
                        lift = np.clip(s*x/.07, -1, 1)
                        ring = np.hypot(x/1.12, y - .016*lift*(y > -.01)) - .066
                    bend = p[..., 2] - gz + .55*np.maximum(np.abs(p[..., 0]) - .05, 0)**2/.12
                    out.append(np.hypot(ring, bend) - (.0082 if kind == "round" else .0098))
                    if kind == "cat":
                        out.append(cap(p, (s*(gx + .055), gy + .052, gz - .020), (s*(gx + .092), gy + .078, gz - .040), .011, .004))
                    edge = gz - .55*(gx + .073 - .05)**2/.12
                    out.append(cap(p, (s*(gx + .074), gy + .012, edge), (s*.212, gy + .012, -.02), .0065))
                out.append(tube(p, [(-.017, gy + .012, gz), (0, gy + .020, gz + .004), (.017, gy + .012, gz)], .0075))
                return union(*out)
            self.add(glasses, (-.25, hc - .11, -.06), (.25, hc + .14, .27), .0050, srgb(o.get("frame", "#1c1c22")), ["head"], .25)

        # Hair
        style = o["style"]
        rnd = np.random.default_rng(o.get("seed", 1))
        def shell(p, grow=.020, line=.075, dip=.0):
            outer = ell(p, (0, hc + .035, -.018), (.208 + grow, .208 + grow, .205 + grow))
            front = (p[..., 2] - .055)*.80 - (p[..., 1] - hc - line - dip*np.abs(p[..., 0])/.2)*.60
            side = -(p[..., 1] - hc + .035 + 1.0*np.maximum(-p[..., 2] - .03, 0))
            return smax(smax(outer, front, k=.02), side, k=.02)
        def hair_fn(p):
            if style == "sidepart":
                d = shell(p)
                for t in np.linspace(0, 1, 6):
                    a_ = V(-.105 + .03*t, hc + .195 - .02*t, .11 - .16*t)
                    d = smin(d, cap(p, a_, a_ + V(.20, .035 - .05*t, .045 - .03*t), .045, .020), k=.018)
                return d
            if style == "curls":
                d = shell(p, .012, .085)
                for _ in range(1):
                    pts = curls
                return smin(d, *[np.linalg.norm(p - c, axis=-1) - r for c, r in pts], k=.012)
            if style == "professor":
                d = 9.0
                for s in (1, -1):
                    for c, r in ((V(.215, .045, -.04), .052), (V(.225, -.01, -.055), .050), (V(.20, .085, -.08), .048), (V(.18, .02, -.13), .055), (V(.12, .0, -.18), .055), (V(.245, .045, -.065), .040)):
                        d = np.minimum(d, 9) if np.isscalar(d) else d
                        q_ = np.linalg.norm(p - (c*V(s, 1, 1) + V(0, hc, 0)), axis=-1) - r
                        d = q_ if np.isscalar(d) else smin(d, q_, k=.018)
                z = face_z(.02, hc - .085)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.012, hc - .080, z + .010), (s*.062, hc - .098, z - .006), .017, .008), k=.008)
                return d
            if style == "bob":
                d = shell(p, .026, .105, -.02)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.205, hc + .06, -.02), (s*.198, hc - .125, .030), .042, .046), k=.04)
                    d = smin(d, cap(p, (s*.13, hc + .02, -.17), (s*.13, hc - .115, -.13), .075, .072), k=.05)
                d = smin(d, cap(p, (0, hc + .02, -.18), (0, hc - .11, -.15), .075), k=.05)
                for x in np.linspace(-.13, .13, 6):
                    d = smin(d, cap(p, (x*.7, hc + .215, .09), (x, hc + .125 - abs(x)*.12, .200 - x*x*2.2), .034, .020), k=.012)
                return d
            if style == "bun":
                d = shell(p, .018, .100, -.05)
                d = smin(d, np.linalg.norm(p - V(0, hc + .270, -.075), axis=-1) - .080, k=.025)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.03, hc + .205, .110), (s*.170, hc + .085, .105), .035, .022), k=.02)
                    d = smin(d, tube(p, [(s*.195, hc + .05, .075), (s*.212, hc - .02, .070), (s*.200, hc - .085, .080)], .011), k=.012)
                return d
            if style == "ponytail":
                d = shell(p, .020, .100, -.03)
                path_ = [(0, hc + .16, -.20), (.03, hc + .17, -.29), (.07, hc + .06, -.345), (.10, hc - .09, -.32), (.15, hc - .20, -.27)]
                for i, r in enumerate((.050, .066, .068, .050)):
                    d = smin(d, cap(p, path_[i], path_[i+1], r, (.066, .068, .050, .012)[i]), k=.02)
                for i, x in enumerate(np.linspace(-.12, .10, 5)):
                    d = smin(d, cap(p, (.10, hc + .205, .080), (x, hc + .135 - .04*i*0 - abs(x)*.25, .188 - x*x*2.5), .036, .016), k=.015)
                return d
            if style == "long":
                d = shell(p, .028, .110, -.05)
                for s in (1, -1):
                    d = smin(d, *[np.linalg.norm(p - V(s*(.205 + .022*np.sin(i*2.1 + s)), hc + .07 - i*.062, -.020 + .018*np.cos(i*1.7)), axis=-1) - (.056 - .002*i) for i in range(6)], k=.03)
                    d = smin(d, *[np.linalg.norm(p - V(s*.105, hc + .02 - i*.07, -.165 + .015*np.sin(i*2)), axis=-1) - .083 for i in range(5)], k=.04)
                    d = smin(d, cap(p, (s*.01, hc + .225, .085), (s*.155, hc + .095, .125), .038, .026), k=.02)
                return d
            return shell(p)
        curls = []
        for _ in range(170):
            u = rnd.normal(size=3)
            u /= np.linalg.norm(u)
            c = V(0, hc + .035, -.018) + u*V(.222, .232, .222)
            if (c[2] - .03)*.8 - (c[1] - hc - .10)*.6 < 0 and c[1] > hc - .01:
                curls.append((c, rnd.uniform(.030, .047)))
        self.add(hair_fn, (-.33, hc - .36, -.44), (.33, hc + .37, .30), .0095, hair, ["head"] , .75)
        if style == "bun":
            self.add(lambda p: cap(p, (-.13, hc + .235, -.060), (.115, hc + .315, -.090), .0075), (-.16, hc + .2, -.12), (.15, hc + .35, -.03), .0045,
                     lambda p, n: np.where((p[:, :1] > .092), srgb("#e58a8a"), np.where(p[:, :1] < -.115, srgb("#e8cfa0"), srgb("#f0b323"))), ["head"])
        if style == "ponytail":
            self.add(lambda p: np.hypot(np.hypot(p[..., 0], p[..., 1] - hc - .165) - .046, p[..., 2] + .222) - .014, (-.08, hc + .08, -.26), (.08, hc + .25, -.18), .0055, srgb(o.get("accent", "#d04a6a")), ["head"])

        self.suit(o, fem, wide) if o.get("suit") else self.clothes(o, fem, wide, skin)

    def limbs(self, p, arm, leg, wide=1.0):
        out_a, out_l = [], []
        for s in (1, -1):
            a0, a1, a2 = (s*.140, .895, 0), (s*.265, .755, 0), (s*.355, .632, .01)
            out_a.append(smin(cap(p, a0, a1, arm*1.12, arm), cap(p, a1, a2, arm, arm*.92), k=.02))
            out_l.append(smin(cap(p, (s*.080, .50, 0), (s*.09, .28, 0), leg*1.22, leg), cap(p, (s*.09, .28, 0), (s*.09, .085, 0), leg, leg*.92), k=.02))
        return union(*out_a), union(*out_l)

    def torso(self, p, fem, wide, grow=0.0):
        if fem:
            d = smin(ell(p, (0, .845, 0), (.128*wide + grow, .125 + grow, .092*wide + grow)),
                     ell(p, (0, .700, 0), (.098*wide + grow, .130 + grow, .078*wide + grow)),
                     ell(p, (0, .555, 0), (.142*wide + grow, .098 + grow, .108*wide + grow)), k=.05)
            for s in (1, -1):
                d = smin(d, ell(p, (s*.050, .838, .058), (.052 + grow, .050 + grow, .045 + grow)), k=.04)
            return d
        return smin(ell(p, (0, .850, 0), (.150*wide + grow, .118 + grow, .100*wide + grow)),
                    ell(p, (0, .690, .008*wide), (.128*wide + grow, .150 + grow, .100*wide + grow)),
                    ell(p, (0, .550, 0), (.122*wide + grow, .090 + grow, .096*wide + grow)), k=.05)

    def hands_shoes(self, skin, shoe, fem, glove=None):
        def hands(p):
            out = []
            for s in (1, -1):
                h = ell(p, (s*.388, .590, .013), (.040, .046, .032))
                out.append(smin(h, cap(p, (s*.372, .600, .030), (s*.372, .570, .058), .015, .012), k=.015))
            return union(*out)
        self.add(hands, (-.46, .51, -.05), (.46, .67, .09), .0075, glove if glove is not None else skin, ["handL", "handR"], .55)
        def shoes(p):
            out = []
            for s in (1, -1):
                d = smin(ell(p, (s*.092, .042, .045), (.054, .042, .098)), cap(p, (s*.09, .06, -.012), (s*.09, .115, -.008), .044, .038), k=.025)
                out.append(smax(d, -p[..., 1], k=.006))
            return union(*out)
        self.add(shoes, (-.17, -.01, -.08), (.17, .17, .17), .0085, shoe, ["footL", "footR", "shinL", "shinR"], .35)

    def clothes(self, o, fem, wide, skin):
        body = [b for b in NAMES if not b.startswith(("head", "hand", "foot"))]
        upper = ["hips", "spine", "chest", "upperarmL", "upperarmR", "forearmL", "forearmR"]
        lower = ["hips", "thighL", "thighR", "shinL", "shinR"]
        shirt, bottom, accent = srgb(o["shirt"]), srgb(o["bottom"]), srgb(o["accent"])
        coat = o.get("coat")
        arm = .034 if fem else .039
        def top(p):
            a_, _ = self.limbs(p, arm, .05)
            d = smin(self.torso(p, fem, wide, .004), a_, k=.028)
            return smin(d, cap(p, (0, .93, -.005), (0, .972, -.003), .068 if fem else .074), k=.02)
        def top_colour(p, n):
            c = np.tile(shirt, (len(p), 1))
            pattern = o.get("pattern")
            if pattern == "check":
                line = (np.abs((p[:, 0]*22) % 1 - .5) < .13) | (np.abs((p[:, 1]*22) % 1 - .5) < .13)
                c[line] = accent*.9 + .05
            if pattern == "stripes":
                c[(p[:, 1]*17) % 1 < .42] = accent
            if pattern == "vest":
                inner = (np.abs(p[:, 0]) < .155*wide) & ~((p[:, 2] > 0) & (np.abs(p[:, 0]) < (p[:, 1] - .79)*.55))
                c[inner & (p[:, 1] < .93)] = accent
            c[p[:, 1] < .545] = bottom
            return c
        self.add(top, (-.46, .44, -.19), (.46, 1.03, .20), .0095, top_colour, upper, .8)
        if o.get("skirt"):
            def skirt(p):
                y = p[..., 1]
                t = np.clip((.615 - y)/.30, 0, 1)
                fold = 1 + .035*t*np.cos(np.arctan2(p[..., 2], p[..., 0])*12)
                r = (.118*wide + .135*t**.9)*fold
                d = (np.hypot(p[..., 0], p[..., 2]*1.18) - r)*.80
                return smax(smax(d, y - .628, k=.02), .315 - y, k=.02)
            self.add(skirt, (-.30, .29, -.27), (.30, .65, .27), .0095, bottom, ["hips", "thighL", "thighR"], .8)
            tights = srgb(o.get("tights", "#2a2733"))
            self.add(lambda p: self.limbs(p, .03, .043)[1], (-.17, .05, -.09), (.17, .58, .09), .0085, tights, lower, .7)
        else:
            self.add(lambda p: smin(self.limbs(p, .03, .052 if fem else .058)[1], ell(p, (0, .535, 0), (.128*wide if not fem else .140*wide, .075, .100*wide)), k=.04),
                     (-.21, .05, -.15), (.21, .63, .16), .0095, bottom, lower, .85)
        if coat:
            def lab(p):
                a_, _ = self.limbs(p, arm + .012, .05)
                y = p[..., 1]
                t = np.clip((.66 - y)/.36, 0, 1)
                flare = (np.hypot(p[..., 0], p[..., 2]*1.12) - (.128*wide + (.075 if not fem else .098)*t))*.85
                low_ = smax(smax(flare, y - .69, k=.03), .325 - y, k=.012)
                d = smin(smin(self.torso(p, fem, wide, .020), a_, k=.03), low_, k=.05)
                gap = .030 + np.maximum(y - .74, 0)*.42 + np.maximum(.62 - y, 0)*.18
                opening = np.maximum(np.abs(p[..., 0]) - gap, -(p[..., 2] - .01))
                d = smax(d, -opening, k=.008)
                neck = np.linalg.norm((p - V(0, .985, 0))/V(1, .9, 1), axis=-1) - .088
                return smax(d, -neck, k=.012)
            self.add(lab, (-.46, .30, -.24), (.46, 1.0, .25), .0095, srgb(coat), upper + ["thighL", "thighR"], .8)
            def pens(p):
                return union(*[cap(p, (x, .800, .118*max(wide, .97) + (.010 if fem else .003)), (x, .862, .112*max(wide, .97) + (.010 if fem else .003)), .0065) for x in (.082, .100)])
            self.add(pens, (.06, .77, .05), (.13, .89, .18), .0045, lambda p, n: np.where(p[:, :1] < .091, srgb("#2456b8"), srgb("#c33232")), ["chest"])
        chest_z = .108*wide + (.004 if not fem else .0)
        if o.get("tie") == "bow":
            def bow(p):
                return union(ell(p, (0, .945, .083), (.013, .014, .013)), *[smin(ell(p, (s*.030, .945, .080), (.022, .021, .012)), ell(p, (s*.042, .945, .078), (.013, .028, .011)), k=.01) for s in (1, -1)])
            self.add(bow, (-.08, .90, .04), (.08, .99, .12), .0048, accent, ["chest"], .5)
        if o.get("tie") == "tie":
            def tie(p):
                pts = [(0, .940, .083), (0, .87, .103*wide + .004), (0, .77, .110*wide + .004), (0, .69, .112*wide + .004)]
                d = union(ell(p, pts[0], (.018, .016, .013)), *[cap(p, pts[i], pts[i+1], .012 + .005*i, .016 + .005*i) for i in range(3)])
                return smax(d, np.abs(p[..., 2] - np.interp(p[..., 1], [.69, .77, .87, .94], [pts[3][2], pts[2][2], pts[1][2], pts[0][2]])) - .010, k=.006)
            self.add(tie, (-.05, .64, .04), (.05, .98, .16), .0055, accent, ["chest", "spine"], .5)
        self.hands_shoes(skin, srgb(o.get("shoe", "#3a2a20")), fem)

    def suit(self, o, fem, wide):
        body = ["hips", "spine", "chest", "upperarmL", "upperarmR", "forearmL", "forearmR", "thighL", "thighR", "shinL", "shinR"]
        main, accent = srgb("#e8772e"), srgb(o["accent"])
        def suit(p):
            a_, l_ = self.limbs(p, .049 if fem else .054, .064 if fem else .070)
            return smin(self.torso(p, fem, wide, .024), a_, l_, k=.035)
        def colour(p, n):
            c = np.tile(main, (len(p), 1))
            c[(np.abs(p[:, 1] - .625) < .017) & (np.abs(p[:, 0]) < .19)] = V(.05, .05, .06)
            out = np.abs(p[:, 0])
            c[(out > .285) & (out < .305)] = V(.75, .75, .78)
            c[(np.abs(p[:, 1] - .20) < .014)] = V(.75, .75, .78)
            badge = (p[:, 2] > .05) & (np.hypot(p[:, 0] - .068, p[:, 1] - .860) < .026)
            c[badge] = accent
            return c
        self.add(suit, (-.47, .06, -.20), (.47, 1.0, .22), .0098, colour, body, .7)
        self.add(lambda p: np.hypot(np.hypot(p[..., 0], p[..., 2]) - .118, (p[..., 1] - .958)*1.0) - .024, (-.16, .92, -.16), (.16, 1.0, .16), .0075, V(.68, .70, .74), ["chest"], .25)
        self.add(lambda p: box(p, (0, .775, -.170), (.115, .150, .060), .035), (-.14, .60, -.26), (.14, .95, -.09), .0095, V(.78, .79, .82), ["chest"], .4)
        self.add(lambda p: union(box(p, (0, .755, .132*wide + (.012 if fem else 0)), (.050, .030, .022), .010)), (-.07, .71, .08), (.07, .80, .19), .0065,
                 lambda p, n: np.where((np.abs(p[:, :1]) < .030) & (np.abs(p[:, 1:2] - .757) < .014), srgb("#37c2c9"), V(.16, .17, .20)), ["chest"], .3)
        self.hands_shoes(None, V(.22, .23, .26), fem, glove=V(.72, .73, .76))

    def mesh(self, scale=1.0):
        verts, faces, normals, colours, joints, weights, rough = [], [], [], [], [], [], []
        base = 0
        seg = {n: (V(*BONES[n][1]), V(*BONES[n][2])) for n in NAMES}
        for piece in self.pieces:
            v, f_ = surface_nets(piece["fn"], piece["low"], piece["high"], piece["cell"]*scale)
            for _ in range(2):
                v = v - np.clip(piece["fn"](v), -.005, .005)[:, None]*gradient(piece["fn"], v)
            n = gradient(piece["fn"], v)
            c = piece["colour"](v, n) if callable(piece["colour"]) else np.tile(piece["colour"], (len(v), 1))
            dist = np.stack([cap(v, *seg[b], 0.0) for b in piece["bones"]], -1)
            for i, b in enumerate(piece["bones"]):       # left must not follow right
                if b[-1] in "LR" and len(piece["bones"]) > 1:
                    dist[:, i] += np.where(v[:, 0]*(1 if b[-1] == "L" else -1) < -.004, .5, 0)
            w_ = 1/np.maximum(dist, .004)**5
            order_ = np.argsort(-w_, 1)[:, :4]
            w4 = np.take_along_axis(w_, order_, 1)
            w4 = w4/w4.sum(1, keepdims=True)
            j4 = np.array([NAMES.index(b) for b in piece["bones"]])[order_]
            pad = 4 - w4.shape[1]
            verts.append(v)
            normals.append(n)
            colours.append(np.broadcast_to(c, (len(v), 3)))
            joints.append(np.pad(j4, ((0, 0), (0, pad))))
            weights.append(np.pad(w4, ((0, 0), (0, pad))))
            rough.append(np.full(len(v), piece["rough"]))
            faces.append(f_ + base)
            base += len(v)
        m = dict(v=np.concatenate(verts), n=np.concatenate(normals), c=np.concatenate(colours), f=np.concatenate(faces),
                 j=np.concatenate(joints), w=np.concatenate(weights), rough=np.concatenate(rough))
        ao = np.ones(len(m["v"]))
        for h in (.02, .05, .10):
            q_ = m["v"] + m["n"]*h
            d = np.full(len(q_), 9.0)
            for piece in self.pieces:
                near = ((q_ > V(*piece["low"]) - .02) & (q_ < V(*piece["high"]) + .02)).all(1)
                if near.any():
                    d[near] = np.minimum(d[near], piece["fn"](q_[near]))
            ao -= np.clip((h - d)/h, 0, 1)*(.30, .24, .20)[(.02, .05, .10).index(h)]
        m["ao"] = np.clip(ao, .25, 1)
        return m


plain_clothes = Person.clothes


def clothes_with_jacket(self, o, fem, wide, skin):
    """Same clothes, but a short jacket when worn over a skirt."""
    if not (o.get("coat") and o.get("skirt")):
        return plain_clothes(self, o, fem, wide, skin)
    coat = o["coat"]
    plain = dict(o)
    plain.pop("coat")
    plain_clothes(self, plain, fem, wide, skin)
    upper = ["hips", "spine", "chest", "upperarmL", "upperarmR", "forearmL", "forearmR"]

    def jacket(p):
        a_, _ = self.limbs(p, .046, .05)
        y = p[..., 1]
        t = np.clip((.66 - y)/.22, 0, 1)
        flare = (np.hypot(p[..., 0], p[..., 2]*1.12) - (.132*wide + .115*t))*.80
        low_ = smax(smax(flare, y - .69, k=.03), .475 - y, k=.014)
        d = smin(smin(self.torso(p, fem, wide, .020), a_, k=.03), low_, k=.04)
        d = smax(d, .475 - y, k=.014)
        gap = .030 + np.maximum(y - .74, 0)*.42 + np.maximum(.66 - y, 0)*.35
        d = smax(d, -np.maximum(np.abs(p[..., 0]) - gap, -(p[..., 2] - .01)), k=.008)
        return smax(d, -(np.linalg.norm((p - V(0, .985, 0))/V(1, .9, 1), axis=-1) - .088), k=.012)

    self.add(jacket, (-.46, .44, -.26), (.46, 1.0, .27), .0095, srgb(coat), upper, .8)
    self.add(lambda p: union(*[cap(p, (x, .800, .128), (x, .862, .120), .0065) for x in (.082, .100)]), (.06, .77, .05), (.13, .89, .18), .0045,
             lambda p, n: np.where(p[:, :1] < .091, srgb("#2456b8"), srgb("#c33232")), ["chest"])


def basic_body_weights(person, piece, v):
    """Torso surfaces follow the torso, sleeves follow the arms, hems follow the hips."""
    fem, wide = person.o["sex"] == "f", person.o.get("wide", 1.0)
    bones = piece["bones"]
    dist = np.full((len(v), len(bones)), 9.0)
    torso = np.maximum(person.torso(v, fem, wide, .026), 0)
    skirt_zone = (v[:, 1] < .66) & (np.hypot(v[:, 0], v[:, 2]) < .31)
    trousers = "chest" not in bones and "shinL" in bones
    if not trousers and "shinL" not in bones:
        torso = np.where(skirt_zone, 0, torso)
    for i, b in enumerate(bones):
        if b in LIMBS:
            a_, c_, r = LIMBS[b]
            dist[:, i] = np.maximum(cap(v, a_, c_, r), 0) + np.where(v[:, 0]*(1 if b[-1] == "L" else -1) < 0, .5, 0)
            if b.startswith("thigh") and "shinL" not in bones:
                dist[:, i] = .012 + .10*np.clip((v[:, 1] - .30)/.25, 0, 1) + np.where(v[:, 0]*(1 if b[-1] == "L" else -1) < 0, .03, 0)
    w_ = 1/(dist + .010)**3
    for b, centre in (("hips", .56), ("spine", .71), ("chest", .86)):
        if b in bones:
            present = [c for n, c in (("hips", .56), ("spine", .71), ("chest", .86)) if n in bones]
            y = np.clip(v[:, 1], min(present), max(present))
            share = np.clip(1 - np.abs(y - centre)/.15, 0, 1) if len(present) > 1 else np.ones(len(v))
            w_[:, bones.index(b)] = share/(torso + .010)**3
    return w_


def body_weights(person, piece, v):
    w_ = basic_body_weights(person, piece, v)
    bones = piece["bones"]
    for side_, s_ in (("L", 1), ("R", -1)):
        if f"forearm{side_}" in bones:
            a_, c_, r = LIMBS[f"forearm{side_}"]
            sleeve = (np.maximum(cap(v, a_, c_, r), 0) < .022) & (v[:, 0]*s_ > .20) & (v[:, 1] < .74)
            for b in ("hips", "spine", "chest", "thighL", "thighR"):
                if b in bones:
                    w_[sleeve, bones.index(b)] = 0
    return w_


def mesh_with_weights(self, scale=1.0, big=None):
    seg = {n: (V(*BONES[n][1]), V(*BONES[n][2])) for n in NAMES}
    rows = {k: [] for k in ("v", "n", "c", "f", "j", "w", "rough", "piece")}
    base = 0
    for number, piece in enumerate(self.pieces):
        cell = piece["cell"]*(scale if (big is None or piece["cell"] < .0082) else big)
        if scale == 1.0 and "chest" in piece["bones"] and piece["cell"] > .009:
            cell = .0066
        v, f_ = surface_nets(piece["fn"], piece["low"], piece["high"], cell)
        for _ in range(2):
            v = v - np.clip(piece["fn"](v), -cell/2, cell/2)[:, None]*gradient(piece["fn"], v)
        n = gradient(piece["fn"], v)
        c = piece["colour"](v, n) if callable(piece["colour"]) else np.tile(piece["colour"], (len(v), 1))
        bones = piece["bones"]
        if any(b in LIMBS for b in bones) and "footL" not in bones:
            w_ = body_weights(self, piece, v)
        else:
            dist = np.stack([cap(v, *seg[b], 0.0) + (np.where(v[:, 0]*(1 if b[-1] == "L" else -1) < 0, .5, 0) if b[-1] in "LR" else 0) for b in bones], -1)
            w_ = 1/np.maximum(dist, .004)**5
        order_ = np.argsort(-w_, 1)[:, :4]
        w4 = np.take_along_axis(w_, order_, 1)
        w4 = w4/w4.sum(1, keepdims=True)
        j4 = np.array([NAMES.index(b) for b in bones])[order_]
        pad = 4 - w4.shape[1]
        for k, value in (("v", v), ("n", n), ("c", np.broadcast_to(c, (len(v), 3))), ("f", f_ + base),
                         ("j", np.pad(j4, ((0, 0), (0, pad)))), ("w", np.pad(w4, ((0, 0), (0, pad)))),
                         ("rough", np.full(len(v), piece["rough"])), ("piece", np.full(len(f_), number))):
            rows[k].append(value)
        base += len(v)
    m = {k: np.concatenate(x) for k, x in rows.items()}
    ao = np.ones(len(m["v"]))
    for h, strength in ((.02, .30), (.05, .24), (.10, .20)):
        q_ = m["v"] + m["n"]*h
        d = np.full(len(q_), 9.0)
        for piece in self.pieces:
            near = ((q_ > V(*piece["low"]) - .02) & (q_ < V(*piece["high"]) + .02)).all(1)
            if near.any():
                d[near] = np.minimum(d[near], piece["fn"](q_[near]))
        ao -= np.clip((h - d)/h, 0, 1)*strength
    m["ao"] = np.clip(ao, .25, 1)
    return m


Person.clothes = clothes_with_jacket
Person.mesh = mesh_with_weights


X, Y_, Z = (1, 0, 0), (0, 1, 0), (0, 0, 1)


def rotation(axis, degrees):
    a_ = np.radians(degrees)
    x, y, z = V(*axis)/np.linalg.norm(axis)
    c, s = np.cos(a_), np.sin(a_)
    C = 1 - c
    return np.array([[c + x*x*C, x*y*C - z*s, x*z*C + y*s], [y*x*C + z*s, c + y*y*C, y*z*C - x*s], [z*x*C - y*s, z*y*C + x*s, c + z*z*C]])


def quaternion_of(R):
    w_ = np.sqrt(max(0, 1 + R[0, 0] + R[1, 1] + R[2, 2]))/2
    x = np.copysign(np.sqrt(max(0, 1 + R[0, 0] - R[1, 1] - R[2, 2]))/2, R[2, 1] - R[1, 2])
    y = np.copysign(np.sqrt(max(0, 1 - R[0, 0] + R[1, 1] - R[2, 2]))/2, R[0, 2] - R[2, 0])
    z = np.copysign(np.sqrt(max(0, 1 - R[0, 0] - R[1, 1] + R[2, 2]))/2, R[1, 0] - R[0, 1])
    q_ = np.array([x, y, z, w_])
    return q_/np.linalg.norm(q_)


def local_rotation(steps):
    R = np.eye(3)
    for axis, deg in steps:
        R = R @ rotation(axis, deg)
    return R


def write_glb(file, person, m, animations):
    blob, views, accessors = bytearray(), [], []

    def put(array, kind, component, target=None, bounds=False):
        while len(blob) % 4:
            blob.append(0)
        raw = array.tobytes()
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(raw), **({"target": target} if target else {})})
        blob.extend(raw)
        a = {"bufferView": len(views) - 1, "componentType": component, "count": len(array), "type": kind}
        if bounds:
            flat_ = array.reshape(len(array), -1)
            a["min"], a["max"] = flat_.min(0).astype(float).tolist(), flat_.max(0).astype(float).tolist()
        accessors.append(a)
        return len(accessors) - 1

    attributes = {
        "POSITION": put(m["v"].astype(np.float32), "VEC3", 5126, 34962, True),
        "NORMAL": put(m["n"].astype(np.float32), "VEC3", 5126, 34962),
        "COLOR_0": put(np.concatenate([m["c"]*(.55 + .45*m["ao"][:, None]), np.ones((len(m["v"]), 1))], 1).astype(np.float32), "VEC4", 5126, 34962),
        "JOINTS_0": put(m["j"].astype(np.uint16), "VEC4", 5123, 34962),
        "WEIGHTS_0": put(m["w"].astype(np.float32), "VEC4", 5126, 34962),
    }
    indices = put(m["f"].astype(np.uint32).ravel(), "SCALAR", 5125, 34963)
    nodes, joint_at = [], {n: V(*BONES[n][1]) for n in NAMES}
    for name in NAMES:
        parent = BONES[name][0]
        offset = joint_at[name] - (joint_at[parent] if parent else 0)
        nodes.append({"name": name, "translation": offset.tolist(), "children": [NAMES.index(c) for c in NAMES if BONES[c][0] == name]})
    for node in nodes:
        if not node["children"]:
            del node["children"]
    inverse = np.tile(np.eye(4), (len(NAMES), 1, 1))
    for i, name in enumerate(NAMES):
        inverse[i, :3, 3] = -joint_at[name]
    bind = put(inverse.transpose(0, 2, 1).astype(np.float32), "MAT4", 5126)
    nodes.append({"name": "Body", "mesh": 0, "skin": 0})
    nodes.append({"name": person.o["name"], "children": [0, len(NAMES)]})
    clips = []
    for title, (duration, keys) in animations.items():
        times_ = put(np.linspace(0, duration, len(keys)).astype(np.float32), "SCALAR", 5126, None, True)
        samplers, channels = [], []
        for i, name in enumerate(NAMES):
            if not any(name in pose for pose, _ in keys):
                continue
            q_ = np.array([quaternion_of(local_rotation(pose.get(name, []))) for pose, _ in keys])
            for k in range(1, len(q_)):
                if q_[k] @ q_[k-1] < 0:
                    q_[k] *= -1
            samplers.append({"input": times_, "output": put(q_.astype(np.float32), "VEC4", 5126), "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": i, "path": "rotation"}})
        lifts = np.array([joint_at["hips"] + V(*lift) for _, lift in keys]).astype(np.float32)
        samplers.append({"input": times_, "output": put(lifts, "VEC3", 5126), "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": 0, "path": "translation"}})
        clips.append({"name": title, "samplers": samplers, "channels": channels})
    while len(blob) % 4:
        blob.append(0)
    scene_ = {
        "asset": {"version": "2.0", "generator": "Ignition resident prototype"}, "scene": 0,
        "scenes": [{"nodes": [len(NAMES) + 1]}], "nodes": nodes,
        "meshes": [{"primitives": [{"attributes": attributes, "indices": indices, "material": 0}]}],
        "materials": [{"name": "Resident", "pbrMetallicRoughness": {"metallicFactor": 0, "roughnessFactor": .65}}],
        "skins": [{"joints": list(range(len(NAMES))), "inverseBindMatrices": bind, "skeleton": 0}],
        "animations": clips, "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}],
    }
    text_ = json.dumps(scene_).encode()
    text_ += b" "*(-len(text_) % 4)
    Path(file).write_bytes(struct.pack("<III", 0x46546C67, 2, 28 + len(text_) + len(blob)) + struct.pack("<II", len(text_), 0x4E4F534A)
                           + text_ + struct.pack("<II", len(blob), 0x004E4942) + bytes(blob))


def walk(phase, style):
    """One walk cycle; phase runs from 0 to 1."""
    s, c = np.sin(2*np.pi*phase), np.cos(2*np.pi*phase)
    knee = lambda p: 8 + 48*np.clip(np.sin(2*np.pi*p + 1.15), 0, 1)**1.5
    sway, swing = style.get("sway", 2), style.get("swing", 26)
    pose = {
        "hips": [(Z, sway*c), (Y_, 5*s)], "spine": [(Z, -sway*.7*c)], "chest": [(Y_, -9*s), (X, style.get("lean", 2))],
        "head": [(Y_, 5*s), (Z, -sway*.35*c), (X, style.get("nod", 0) + 1.5*np.cos(4*np.pi*phase))],
        "thighL": [(X, -25*s - 3)], "thighR": [(X, 25*s - 3)],
        "shinL": [(X, knee(phase + .5 - .5))], "shinR": [(X, knee(phase + .5))],
        "footL": [(X, 9*s)], "footR": [(X, -9*s)],
        "upperarmL": [(X, swing*s), (Z, -30 + style.get("out", 0))], "upperarmR": [(X, -swing*s), (Z, 30 - style.get("out", 0))],
        "forearmL": [(X, -22 - 14*max(-s, 0)), (Z, -8)], "forearmR": [(X, -22 - 14*max(s, 0)), (Z, 8)],
    }
    return pose, (0, .012*np.cos(4*np.pi*phase + .4), 0)


def run(phase, style):
    """One running cycle: long steps, bent arms, both feet off the ground twice."""
    s = np.sin(2*np.pi*phase)
    knee = lambda p: 16 + 78*np.clip(np.sin(2*np.pi*p + 1.0), 0, 1)**1.3
    sway = style.get("sway", 2)*.6
    pose = {
        "hips": [(X, 6), (Y_, 9*s)], "spine": [(X, 5)], "chest": [(X, 5), (Y_, -16*s)], "head": [(X, -9), (Y_, 7*s), (Z, -sway*.4*np.cos(2*np.pi*phase))],
        "thighL": [(X, -44*s - 12)], "thighR": [(X, 44*s - 12)],
        "shinL": [(X, knee(phase))], "shinR": [(X, knee(phase + .5))],
        "footL": [(X, 14*s)], "footR": [(X, -14*s)],
        "upperarmL": [(X, 46*s), (Z, -24)], "upperarmR": [(X, -46*s), (Z, 24)],
        "forearmL": [(X, -78), (Z, -6)], "forearmR": [(X, -78), (Z, 6)],
    }
    return pose, (0, .045*np.cos(4*np.pi*phase + .4), 0)


def fall(k):
    """In the air: arms out for balance, knees bent."""
    s = np.sin(2*np.pi*k)
    pose = {
        "chest": [(X, 4)], "head": [(X, 6)],
        "thighL": [(X, -34 + 4*s)], "thighR": [(X, -8 - 4*s)], "shinL": [(X, 46)], "shinR": [(X, 30)],
        "upperarmL": [(X, 8*s), (Z, 22 + 5*s)], "upperarmR": [(X, -8*s), (Z, -22 - 5*s)],
        "forearmL": [(X, -20)], "forearmR": [(X, -20)],
    }
    return pose, (0, 0, 0)


def breathe(k):
    s = np.sin(2*np.pi*k)
    return {**DOWN_L, **DOWN_R, "chest": [(X, 1.2*s)], "head": [(X, -1.5*s), (Y_, 6*np.sin(2*np.pi*k + 1))]}, (0, .003*s, 0)


def wave_(k):
    s = np.sin(4*np.pi*k)
    return {**DOWN_R, "upperarmL": [(Z, 50)], "forearmL": [(Z, 62 + 18*s)], "head": [(Z, -6 + 2*s)]}, (0, 0, 0)


DOWN_L = {"upperarmL": [(Z, -30)], "forearmL": [(X, -14), (Z, -8)]}
DOWN_R = {"upperarmR": [(Z, 30)], "forearmR": [(X, -14), (Z, 8)]}


CAST = [
    {
        'name': 'Edwin',
        'sex': 'm',
        'skin': '#f0c8a8',
        'hair': '#6b4226',
        'style': 'sidepart',
        'glasses': 'square',
        'frame': '#17171c',
        'shirt': '#dfe9f5',
        'bottom': '#4a4f63',
        'accent': '#b03a3a',
        'tie': 'tie',
        'coat': '#f4f4f2',
        'nose': 1.15,
        'lid': 0.5,
        'raise': 1.0,
        'smirk': 0.8,
        'smile': 0.7,
        'iris': '#3d6b8c',
    },
    {
        'name': 'Ada',
        'sex': 'f',
        'skin': '#f6d3bb',
        'hair': '#b5482a',
        'style': 'bun',
        'glasses': 'round',
        'frame': '#8a4b2a',
        'shirt': '#f3e3c3',
        'bottom': '#2f6f73',
        'accent': '#c94f6d',
        'coat': '#f6f5f2',
        'skirt': True,
        'tights': '#3a3246',
        'nose': 0.8,
        'iris': '#3f7d4e',
        'shoe': '#7a2f3a',
        'seed': 4,
    },
    {
        'name': 'Ravi',
        'sex': 'm',
        'skin': '#a9714b',
        'hair': '#17120f',
        'style': 'curls',
        'glasses': 'round',
        'frame': '#c9a13b',
        'shirt': '#f2efe6',
        'bottom': '#6a5a45',
        'accent': '#3f7f6b',
        'pattern': 'vest',
        'tie': 'bow',
        'nose': 1.2,
        'smile': 1.3,
        'brow': 1.1,
        'iris': '#3a2213',
        'seed': 7,
    },
    {
        'name': 'Maya',
        'sex': 'f',
        'skin': '#7d4e33',
        'hair': '#1c1412',
        'style': 'long',
        'glasses': 'cat',
        'frame': '#c23b6b',
        'shirt': '#f0b93a',
        'bottom': '#5b3f8c',
        'accent': '#e8e4da',
        'skirt': True,
        'tights': '#271f2e',
        'nose': 0.95,
        'smile': 1.3,
        'iris': '#3a2010',
        'shoe': '#3a2a52',
        'seed': 9,
    },
    {
        'name': 'Otto',
        'sex': 'm',
        'skin': '#efc4a6',
        'hair': '#dcdcdc',
        'style': 'professor',
        'glasses': 'round',
        'frame': '#777b85',
        'shirt': '#e9edf2',
        'bottom': '#5a4636',
        'accent': '#7a4b2c',
        'pattern': 'vest',
        'tie': 'bow',
        'wide': 1.24,
        'nose': 1.45,
        'lid': 0.42,
        'brow': 1.25,
        'iris': '#4a6f94',
        'smile': 0.9,
    },
    {
        'name': 'Lin',
        'sex': 'f',
        'skin': '#f3d2ad',
        'hair': '#1d1b22',
        'style': 'bob',
        'glasses': 'square',
        'frame': '#2a5fb0',
        'shirt': '#eef3f7',
        'bottom': '#3a4a6b',
        'accent': '#4f8fc4',
        'pattern': 'stripes',
        'nose': 0.78,
        'iris': '#2c1c14',
        'shoe': '#d9d9de',
        'smile': 1.0,
    },
]


STYLES = [
    {'sway': 1.5, 'swing': 20, 'lean': 5, 'nod': 3},
    {'sway': 5, 'swing': 24, 'out': 5},
    {'sway': 2, 'swing': 34, 'lean': -2, 'nod': -3},
    {'sway': 5.5, 'swing': 26, 'out': 7},
    {'sway': 3, 'swing': 16, 'lean': 7, 'nod': 4},
    {'sway': 4, 'swing': 30, 'out': 3},
]


def main():
    folder = Path(sys.argv[1] if len(sys.argv) > 1 else "residents")
    folder.mkdir(parents=True, exist_ok=True)
    for look, style in zip(CAST, STYLES):
        clips = {
            "walk": (0.9, [walk(k / 16, style) for k in range(17)]),
            "idle": (3.0, [breathe(k / 12) for k in range(13)]),
            "run": (0.6, [run(k / 16, style) for k in range(17)]),
            "fall": (1.2, [fall(k / 8) for k in range(9)]),
            "wave": (1.6, [wave_(k / 16) for k in range(17)]),
        }
        for suffix, options in (("", {}), ("_suit", {"suit": True})):
            person = Person(**{**look, **options})
            mesh = person.mesh(1.5, 1.9)
            file = folder / f"{look['name'].lower()}{suffix}.glb"
            write_glb(file, person, mesh, clips)
            print(file, len(mesh["f"]), "triangles")


if __name__ == "__main__":
    main()
