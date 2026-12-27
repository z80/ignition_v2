"""The Saturn V in front of the hangar, carved in stone.

    uv run --with numpy --with scipy --with pillow --with fast-simplification tools/monument/make_monument.py OUTPUT_FILE

Smooth shapes like those of the residents, but with the marks of a chisel and broken edges. Not to scale: thicker than
the real rocket, as stone has to be. The front looks to +Z; the origin is the middle of the ground below the base.
"""
import json
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.ndimage import distance_transform_edt

sys.path.insert(0, str(Path(__file__).parents[1] / "residents"))
from generate_residents import V, cap, ell, gradient, smax, smin, srgb, surface_nets, union  # noqa: E402

import fast_simplification  # noqa: E402

STONE = srgb("#aaa08f")
WIDE = V(1.75, 0, 1.30)  # Half of the base.
TOP = 1.62  # Of the base; here the smoke begins.
TRIANGLES = 44000


def rough(p, size, seed):
    """Random hills and valleys between -1 and 1."""
    q = p/size + seed*7.13
    cell = np.floor(q).astype(np.int64)
    f = q - cell
    f = f*f*(3 - 2*f)
    out = 0.0
    for i in (0, 1):
        for j in (0, 1):
            for k in (0, 1):
                c = cell + V(i, j, k).astype(np.int64)
                h = (c[..., 0]*73856093 ^ c[..., 1]*19349663 ^ c[..., 2]*83492791 ^ seed*2654435) & 0xffff
                w = (f[..., 0] if i else 1 - f[..., 0])*(f[..., 1] if j else 1 - f[..., 1])*(f[..., 2] if k else 1 - f[..., 2])
                out = out + w*(h/32767.5 - 1)
    return out


# The black fields of the real one, m above the smoke: from, to, and which quarters.
FIELDS = ((1.18, 1.56, 0), (2.12, 2.94, 1), (4.05, 4.62, 0), (6.00, 6.50, 1))


def is_field(p):
    q = p - V(0, TOP + SMOKE, 0)
    y, turns = q[..., 1], np.sin(2*np.arctan2(q[..., 2], q[..., 0]))
    return sum(((y > low) & (y < high) & (turns*(-1)**which > 0)).astype(float) for low, high, which in FIELDS) > 0


def carved(p, d, strong=1.0):
    """Not quite straight, and with small pieces broken off."""
    d = d + strong*(.007*rough(p, .19, 3) + .0035*rough(p, .06, 5))
    chips = rough(p, .34, 11) - .62
    return np.where(d > -.12, d + strong*.09*np.maximum(chips, 0), d)


def block(p, low, high, half, r=.03):
    c = V(0, (low + high)/2, 0)
    d = np.abs(p - c) - V(half[0], (high - low)/2, half[2]) + r
    return np.linalg.norm(np.maximum(d, 0), axis=-1) + np.minimum(d.max(-1), 0) - r


def turned(p, outline, k=.012):
    """A body of revolution: heights and radii from below."""
    r = np.hypot(p[..., 0], p[..., 2])
    y = p[..., 1]
    heights, radii = np.array(outline, float).T
    wide = np.interp(y, heights, radii)
    slope = np.interp(y, (heights[1:] + heights[:-1])/2, np.diff(radii)/np.maximum(np.diff(heights), 1e-6))
    side = (r - wide)/np.sqrt(1 + np.minimum(np.abs(slope), 3)**2)
    return smax(smax(side, heights[0] - y, k=k), y - heights[-1], k=k)


# Heights above the smoke, m.
S1, S2, S3 = (.42, 3.35), (3.72, 5.30), (5.72, 6.86)
R1, R3 = .60, .41
SMOKE = .74


def rocket(p):
    q = p - V(0, TOP + SMOKE, 0)
    y, angle, r = q[..., 1], np.arctan2(q[..., 2], q[..., 0]), np.hypot(q[..., 0], q[..., 2])
    d = turned(q, [(S1[0] - .04, R1), (S2[1], R1), (S3[0], R3), (S3[1], R3), (7.42, .255), (8.00, .255), (8.34, .10), (8.38, .075)])
    # Escape tower.
    d = smin(d, turned(q, [(8.30, .062), (8.62, .052), (8.63, .085), (8.74, .070), (9.12, .070), (9.36, .012)]), k=.03)
    # Engines: four at the edge in their fairings, one in the middle.
    bells = [(0, 0)] + [(.43*np.cos(a), .43*np.sin(a)) for a in np.pi/4 + np.arange(4)*np.pi/2]
    for x, z in bells:
        d = union(d, turned(q - V(x, 0, z), [(-.22, .215), (-.06, .200), (.10, .165), (.24, .105), (.44, .085)]))
        d = union(d, cap(q, (x, -.12, z), (x*1.25, -.72, z*1.25), .165, .27) + .010*np.cos(np.arctan2(q[..., 2] - z, q[..., 0] - x)*7))  # Fire, which carries it.
        if x:
            d = smin(d, cap(q, (x*1.05, .56, z*1.05), (x*.86, 1.16, z*.86), .165, .03), k=.03)
    # Fins.
    for a in np.pi/4 + np.arange(4)*np.pi/2:
        way, side = V(np.cos(a), 0, np.sin(a)), V(-np.sin(a), 0, np.cos(a))
        u, w = q @ way, np.abs(q @ side)
        fin = np.maximum.reduce([w - .045, .34 - y, u - .98 + .62*np.maximum(y - .42, 0), .4 - u])
        d = smin(d, fin, k=.03)
    # Corrugated belts between the tanks and the stages.
    belts = [(1.62, 2.06, R1, 26), (3.35, 3.72, R1, 26), (2.98, 3.14, R1, 26), (4.98, 5.30, R1, 26), (6.62, 6.86, R3, 20)]
    for low, high, radius, count in belts:
        inside = np.minimum(np.clip((y - low)/.03, 0, 1), np.clip((high - y)/.03, 0, 1))
        d = d + inside*.017*(1 + np.cos(angle*count))/2*(np.abs(r - radius) < .15)
    # Joints.
    for at, radius in ((S1[0] + .02, R1), (1.60, R1), (2.08, R1), (3.35, R1), (3.72, R1), (S2[1], R1), (S3[0], R3), (S3[1], R3), (7.42, .255), (8.0, .255)):
        ring = np.hypot(r - radius - .004, y - at) - .020
        d = smax(d, -ring, k=.010)
    # The black fields lie a little deeper.
    d = np.where(is_field(p) & (np.abs(d) < .06), d + .016, d)
    # Small thrusters of the ship.
    for a in np.arange(4)*np.pi/2 + .4:
        d = smin(d, ell(q, (.262*np.cos(a), 7.78, .262*np.sin(a)), (.035, .045, .035)), k=.01)
    return carved(p, d, .75)


CLOUD = np.random.default_rng(6)
PUFFS = [(V(.50*np.cos(a)*f, .10 + .16*CLOUD.random(), .46*np.sin(a)*f), .27 + .10*CLOUD.random())
         for a, f in zip(np.arange(13)*2*np.pi/13 + .1, 1.0 + .75*CLOUD.random(13))] + \
        [(V(.95*np.cos(a)*f, .05, .62*np.sin(a)*f), .17 + .11*CLOUD.random()) for a, f in zip(np.arange(17)*2*np.pi/17, .95 + .28*CLOUD.random(17))]


def smoke(p):
    q = p - V(0, TOP, 0)
    d = np.linalg.norm(q/V(1.05, .42, .82), axis=-1)*.42 - .42
    for c, r in PUFFS:
        d = smin(d, np.linalg.norm(q - c, axis=-1) - r, k=.035)
    return carved(p, smax(d, -.05 - q[..., 1], k=.02), 1.0)


def base(p):
    d = block(p, -.60, .26, WIDE + .34, .035)
    d = union(d, block(p, .20, .44, WIDE + .17, .035))
    d = union(d, block(p, .40, 1.46, WIDE, .03))
    d = union(d, block(p, 1.42, TOP, WIDE + .13, .035))
    return carved(p, d, 1.3)


def letters(lines, wide, high, cell):
    """Distance to the letters, as a picture."""
    size = (int(wide/cell), int(high/cell))
    picture = Image.new("L", (size[0]*4, size[1]*4), 0)
    pen = ImageDraw.Draw(picture)
    for text, tall, at in lines:
        font = ImageFont.load_default(size=tall/cell*4*1.38)
        gap = tall/cell*4*.16
        widths = [pen.textlength(letter, font=font) + gap for letter in text]
        box = pen.textbbox((0, 0), "H", font=font)
        x, y = (picture.width - sum(widths) + gap)/2, picture.height*(1 - at/high) - (box[3] + box[1])/2
        for letter, width in zip(text, widths):
            pen.text((x, y), letter, font=font, fill=255, stroke_width=int(tall/cell*.10), stroke_fill=255)
            x += width
    solid = np.array(picture) > 127
    away = (distance_transform_edt(~solid) - distance_transform_edt(solid))*cell/4
    return away


WORDS_WIDE, WORDS_HIGH, WORDS_CELL = 2.9, .78, .010
WORDS = letters([("SATURN V", .31, .49), ("1967 - 1973", .125, .155)], WORDS_WIDE, WORDS_HIGH, WORDS_CELL)


def plate(side):
    """A smoother field with the name, cut into the stone. `side`: 1 for the front, -1 for the back."""
    def shape(p):
        x, y, z = p[..., 0]*side, p[..., 1] - .55, p[..., 2]*side
        d = np.maximum.reduce([np.abs(x) - WORDS_WIDE/2, np.abs(y - WORDS_HIGH/2) - WORDS_HIGH/2, z - WIDE[2] - .028, WIDE[2] - .10 - z])
        column = np.clip((x + WORDS_WIDE/2)/WORDS_WIDE*WORDS.shape[1], 0, WORDS.shape[1] - 1).astype(int)
        row = np.clip((1 - y/WORDS_HIGH)*WORDS.shape[0], 0, WORDS.shape[0] - 1).astype(int)
        cut = np.maximum(WORDS[row, column], WIDE[2] - .026 - z)
        return smax(d, -cut, k=.006) + .0015*rough(p, .05, 8)
    return shape


def moon(side):
    """The goal, on the narrow sides."""
    holes = [(V(0, .16, .10), .085), (V(0, -.09, -.13), .11), (V(0, -.17, .14), .055), (V(0, .05, -.24), .05), (V(0, .24, -.08), .045), (V(0, -.02, .20), .04)]
    def shape(p):
        q = p - V(side*(WIDE[0] - .10), .93, 0)
        d = np.linalg.norm(q/V(.45, 1, 1), axis=-1)*.8 - .37*.8
        for c, r in holes:
            far = np.hypot(q[..., 1] - c[1], q[..., 2] - c[2])
            d = d + .028*np.exp(-(far/r)**4) - .014*np.exp(-((far - r*1.15)/(r*.25))**2)
        return carved(p, np.maximum(d, -q[..., 0]*side - .05), .5)
    return shape


LETTERED = [plate(1), plate(-1)]
PIECES = [
    # shape, low, high, cell, share of the triangles
    (rocket, V(-1.15, TOP + .12, -1.15), V(1.15, TOP + SMOKE + 3.0, 1.15), .024, .34),
    (rocket, V(-.72, TOP + SMOKE + 2.9, -.72), V(.72, TOP + SMOKE + 9.45, .72), .022, .26),
    (smoke, V(-1.75, TOP - .08, -1.4), V(1.75, TOP + .95, 1.4), .030, .12),
    (base, V(-2.25, -.66, -1.80), V(2.25, TOP + .06, 1.80), .036, .09),
    (LETTERED[0], V(-1.52, .52, 1.17), V(1.52, 1.36, 1.38), .0125, .085),
    (LETTERED[1], V(-1.52, .52, -1.38), V(1.52, 1.36, -1.17), .0125, .085),
    (moon(1), V(1.55, .50, -.45), V(1.98, 1.36, .45), .020, .02),
    (moon(-1), V(-1.98, .50, -.45), V(-1.55, 1.36, .45), .020, .02),
]


def everything(p):
    out = np.full(p.shape[:-1], 9.0)
    for shape, low, high, _, _ in PIECES:
        near = ((p > low - .3) & (p < high + .3)).all(-1)
        if near.any():
            out[near] = np.minimum(out[near], shape(p[near]))
    return out


def main():
    points, normals, colours, faces, count = [], [], [], [], 0
    for shape, low, high, cell, share in PIECES:
        v, f = surface_nets(shape, low, high, cell)
        want = TRIANGLES*share
        if len(f) > want:
            v, f = fast_simplification.simplify(v.astype(np.float32), f.astype(np.int32), target_reduction=1 - want/len(f), agg=3)
            v = v.astype(float)
        n = gradient(shape, v, .006)
        # Dark where water and dust collect, light where the stone is worn.
        shade = np.ones(len(v))
        for h, strength in ((.03, .30), (.09, .28), (.26, .30)):
            shade -= np.clip((h - everything(v + n*h))/h, 0, 1)*strength
        spots = .5 + .5*rough(v, .55, 21)
        streaks = .5 + .5*rough(v*V(1, .12, 1), .16, 31)
        tone = .86 + .10*spots + .10*rough(v, .07, 41)
        c = STONE*(tone*(.22 + .78*np.clip(shade, .05, 1)))[:, None]
        if shape is rocket:
            c = np.where(is_field(v)[:, None], c*.52, c)
        if shape in LETTERED:
            deep = np.clip((WIDE[2] + .020 - np.abs(v[:, 2]))/.02, 0, 1)*(np.abs(v[:, 0]) < WORDS_WIDE/2 - .01)*(np.abs(v[:, 1] - .94) < WORDS_HIGH/2 - .01)
            c = c*(1 - .62*deep[:, None])
        c = c*(1 - (.20*streaks**2*(1 - np.clip(n[:, 1], 0, 1)))[:, None])
        green = np.clip(rough(v, .42, 51) - .25, 0, 1)*np.clip(.9 - v[:, 1]/1.8, 0, 1)
        c = c*(1 - green[:, None]*.6) + srgb("#66704a")*green[:, None]*.6*shade[:, None]
        points.append(v)
        normals.append(n)
        colours.append(c)
        faces.append(f + count)
        count += len(v)
    v, n, c, f = (np.concatenate(x) for x in (points, normals, colours, faces))
    write(Path(sys.argv[1]), v, n, np.clip(c, 0, 1), f)
    print(sys.argv[1], len(f), "triangles, from %.2f to %.2f m" % (v[:, 1].min(), v[:, 1].max()))


def write(file, v, n, c, f):
    blob, views, accessors = bytearray(), [], []
    for array, kind, component, target in (
        (v.astype(np.float32), "VEC3", 5126, 34962), (n.astype(np.float32), "VEC3", 5126, 34962),
        (np.concatenate([c, np.ones((len(c), 1))], 1).astype(np.float32), "VEC4", 5126, 34962), (f.astype(np.uint32).ravel(), "SCALAR", 5125, 34963)):
        raw = array.tobytes()
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(raw), "target": target})
        blob.extend(raw)
        entry = {"bufferView": len(views) - 1, "componentType": component, "count": len(array), "type": kind}
        if not accessors:
            entry["min"], entry["max"] = v.min(0).tolist(), v.max(0).tolist()
        accessors.append(entry)
    scene = {
        "asset": {"version": "2.0", "generator": "Ignition monument"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"name": "Monument", "mesh": 0}],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "COLOR_0": 2}, "indices": 3, "material": 0}]}],
        "materials": [{"name": "Stone", "pbrMetallicRoughness": {"metallicFactor": 0, "roughnessFactor": .95}}],
        "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}],
    }
    text = json.dumps(scene).encode()
    text += b" "*(-len(text) % 4)
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_bytes(struct.pack("<III", 0x46546C67, 2, 28 + len(text) + len(blob)) + struct.pack("<II", len(text), 0x4E4F534A) + text
                     + struct.pack("<II", len(blob), 0x004E4942) + bytes(blob))


if __name__ == "__main__":
    main()
