"""Generator for the residents of Ignition.

Builds people from smooth shapes (signed distance functions), turns them into meshes,
binds them to a skeleton and writes glTF files with walk, run, fall, idle and wave animations.

    uv run --with numpy --with fast-simplification tools/residents/generate_residents.py OUTPUT_FOLDER [NAME ...]

Colours are stored per vertex. The game fits moving lids over the eyes using eyes.gd. Women have long hair with its own bones
when they wear clothes, and short hair or buns inside the helmet.
"""
import json
import multiprocessing
import struct
from pathlib import Path

import fast_simplification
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


def surface_z(fn, x, y):
    """How far the front of a shape reaches at x, y."""
    z = np.linspace(.40, .0, 500)
    inside = np.nonzero(fn(np.stack([np.full(500, x), np.full(500, y), z], -1)) < 0)[0]
    return z[inside[0]] if len(inside) else 0.0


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


# Female figures, relative to the usual one: shoulders, bust, waist, hips, thighs.
SHAPES = {
    "slim": dict(shoulder=.96, bust=.88, waist=.95, hip=.92, thigh=.90, bow=.012, chest_out=.012, seat_out=.011),
    "hourglass": dict(shoulder=1.0, bust=1.05, waist=.98, hip=.98, thigh=.95, bow=.015, chest_out=.016, seat_out=.014),
    "curvy": dict(shoulder=1.02, bust=1.02, waist=1.08, hip=1.03, thigh=1.02, bow=.017, chest_out=.018, seat_out=.016),
}

# Long hair hangs down the back on a chain of bones. Height of its end above the ground, m: the waist is at 0.61, the
# knee at 0.28. The shortest ends just below the waist, the longest in the middle of the lower leg.
HAIR_ENDS = {"mane": .55, "waves": .50, "ponytail": .40, "waist": .33, "braid": .18}
HELMET_STYLES = {"waves": "two_buns", "waist": "bob", "braid": "bun", "ponytail": "bun", "mane": "curls"}
# Its distance from the middle of the body at each height: over the back and the hips, or over a wide skirt.
HAIR_BACK = [(1.10, -.190), (.96, -.170), (.82, -.156), (.69, -.152), (.58, -.172), (.50, -.182), (.40, -.170), (.28, -.150), (.16, -.140)]
HAIR_SKIRT = [(1.10, -.190), (.96, -.170), (.82, -.156), (.69, -.155), (.58, -.182), (.50, -.232), (.40, -.270), (.30, -.308), (.16, -.308)]
HAIR_COAT = [(1.10, -.285), (1.05, -.362), (.96, -.380), (.86, -.362), (.76, -.336), (.69, -.324), (.58, -.332), (.50, -.348), (.40, -.362), (.28, -.366), (.16, -.366)]
HAIR_LONG_COAT = [(1.10, -.270), (1.05, -.338), (.96, -.340), (.86, -.300), (.76, -.248), (.69, -.222), (.58, -.228), (.50, -.240), (.40, -.300), (.28, -.420), (.16, -.420)]
HAIR_TAIL = [(1.34, -.300), (1.22, -.355), (1.08, -.346), (.95, -.318), (.82, -.275), (.69, -.242), (.40, -.200)]


def loose_width(style, t):
    """Half-span of the wavy or curly outer locks, from nape to hem."""
    if style == "waves":
        return .165 + .052*np.sin(np.pi*t) + .011*t
    return .180 + .036*np.sin(np.pi*t) + .010*t


def straight_landmarks():
    """Heights of maximum spread and the single tip, from the shared standing rig."""
    hip, knee, ankle = (BONES[name][1][1] for name in ('thighL', 'shinL', 'footL'))
    return (hip + knee)/2, (knee + ankle)/2


def straight_locks(x, y, path):
    """Shared flow for the relief, uneven lower edge and painted highlights."""
    nape, tip = path[0][1], path[-1][1]
    widest, calf = straight_landmarks()
    # Scale the taper to the available length for deliberately shorter cuts.
    if tip != calf:
        widest = tip + (widest - calf)*(nape - tip)/(nape - calf)
    spread = np.clip((nape - y)/(nape - widest), 0, 1)
    span = .183 + .060*spread**2*(3 - 2*spread)
    # Follow the widening back but let each lock end separately on the taper.
    u = x/span
    u += .032*np.sin(6*spread + 3*u) + .018*np.sin(9*u - 3*spread)
    seams = [-1.06, -.81, -.59, -.32, -.12, .13, .31, .61, .84, 1.04]
    phase = np.interp(u, seams, np.arange(len(seams)))
    groove = .5 + .5*np.cos(2*np.pi*phase)
    fade = np.clip((nape + .07 - y)/.24, 0, 1)*np.clip((y - tip)/.04, 0, 1)
    return phase, groove, fade, spread, widest


def loose_back_x(x, y, drape, sweep=0):
    """Draw some of the original volume forward, retaining the full crown."""
    if not drape:
        return x
    weight = np.clip((1.16 - y)/.32, 0, 1)
    if sweep:
        # Collect the hair towards the chosen shoulder, then let the smaller
        # back section hang closer to the centre as it tapers.
        x = sweep*x - .060*weight*np.clip((y - .25)/.53, .25, 1)
    if drape == 'waves':
        x = x - .018*weight*np.sin(19*y + 3*x)
    return x/(1 - (.51 if sweep else .19)*weight)


def straight_colour(base, path, drape=None, sweep=0):
    def colour(v, normal):
        x, y, z = v.T
        x = loose_back_x(x, y, drape, sweep)
        phase, groove, fade, _, _ = straight_locks(x, y, path)
        shine = np.sin(2*np.pi*(phase - .18))*.24 + np.sin(phase*2.6)*.12
        back = np.clip((-z - .06)/.08, 0, 1)
        return np.clip(base*(1 + back*fade*(shine - .22*groove))[:, None], 0, 1)
    return colour


def straight_fall(p, path, drape=None, sweep=0):
    """One curved cross-section, not a row of tubes. Its width follows the leg landmarks."""
    x, y, z = np.moveaxis(p, -1, 0)
    x = loose_back_x(x, y, drape, sweep)
    nape, tip = path[0][1], path[-1][1]
    phase, groove, fade, spread, widest = straight_locks(x, y, path)
    taper = np.clip((y - tip)/(widest - tip), 0, 1)
    # Draw the gaps up from the hem, leaving the centre lock longest.
    lift = groove*(.041 + .018*np.sin(phase*2.3)) + .011*np.sin(phase*3.9)
    taper = np.clip(taper - fade*lift/(widest - tip), 0, 1)
    fullness = np.sin(taper*np.pi/2)**1.28
    width = (.183 + .060*spread**2*(3 - 2*spread))*(.036 + .964*fullness)
    thickness = (.048 + .007*spread)*(.17 + .83*fullness)

    # Round the back across the shoulders, with faint variations that fade into the tip.
    # Smooth slopes across evenly spaced joints avoid horizontal ridges on the sheet.
    depths = np.array([joint[2] for joint in path] + [path[-1][2]])
    depths = np.r_[depths[0] + .013, depths]
    at = np.clip((nape - y)*(len(path) - 1)/(nape - tip) + 1, 0, len(path))
    index = at.astype(int)
    t = at - index
    slopes = np.gradient(depths)
    centre = depths[index] + (depths[index+1] - depths[index])*t*t*(3 - 2*t)
    centre += t*(1 - t)*((1 - t)*slopes[index] - t*slopes[index+1])
    across = np.clip(x/width, -1, 1)
    curve = (.055 - .029*spread)*across**2
    grain = .0014*np.cos(12*across + 2*spread) + .0008*np.sin(21*across - spread)
    thickness *= 1 + fade*(.036 - .079*groove)
    grain += fade*(.003*np.sin(phase*2.3) + .001*groove)
    if drape:
        thickness *= 1 - (.37 if sweep else .23)*fade
        if drape == 'waves':
            grain += .016*fade*np.sin(21*y + .95*phase)
    depth = z - centre - fullness*(curve + grain)
    section = (np.hypot(x/width, depth/thickness) - 1)*thickness
    return smax(section, np.maximum(tip - y, y - 1.265), k=.012)


# The tied layer arches away from the crown and falls over the loose back.
HALF_UP_PATH = [(0, 1.365, -.230), (0, 1.337, -.355), (0, 1.226, -.412),
                (0, 1.104, -.413), (0, .980, -.397), (0, .858, -.370),
                (0, .736, -.350), (0, .614, -.365)]
HALF_UP_LONG = HALF_UP_PATH + [(0, .508, -.372), (0, .402, -.367),
                              (0, .295, -.354), (0, straight_landmarks()[1] + .011, -.348)]


def half_up_section(p, waves, path):
    x, y, z = np.moveaxis(p, -1, 0)
    long = path is HALF_UP_LONG
    t = np.clip((1.29 - y)/(1.29 - path[-1][1] if long else .68), 0, 1)
    centre = .016*t*np.sin(17*y) if waves else 0
    # Slightly flattened across the back, with shallow longitudinal grooves.
    q = np.stack([x - centre, y, z + .22*(z + .39)*t*(1 - t)], axis=-1)
    radii = [.042, .067, .082, .091, .082]
    radii += [.077, .071, .065, .058, .048, .034, .011] if long else [.068, .048, .011]
    d = smin(*[cap(q, a, b, radii[i], radii[i+1])
               for i, (a, b) in enumerate(zip(path, path[1:]))], k=.019)
    return d + .003*np.sin(143*(x - centre) + 3*t)*np.sin(t*np.pi)


def twin_buns(person, hair, band):
    """Coiled hair above each temple; the elastic and bun stay rigid on the head."""
    axis = V(.70, .71, -.08)
    axis /= np.linalg.norm(axis)
    base = V(.168, 1.398, -.043)
    across = V(-axis[1], axis[0], 0)
    across /= np.linalg.norm(across)
    depth = np.cross(axis, across)

    def offset(p):
        q = p.copy()
        q[..., 0] = np.abs(q[..., 0])
        return q - base

    def bun(p):
        q = offset(p)
        side = np.sign(p[..., 0])
        u, v, h = q @ across, q @ depth, q @ axis
        # A soft ball of hair, pulled in at the elastic. Vary the lay of the
        # wraps on each side without shifting either attachment point.
        rise = np.clip(h/.13, 0, 1)
        u -= (.003 + .005*side)*rise
        v += .005*side*rise
        ball = np.sqrt(u*u + v*v + (h - .074 - .002*side)**2) - .101
        fold = h + .32*side*u + .014*np.sin(24*v + 13*u + side)
        waves = .0036*np.sin(37*u + 18*v + side)*np.cos(29*v - 12*h)
        wraps = .0026*np.sin(90*fold + side) + .0016*np.cos(61*v + 24*h)
        softness = np.clip((.19 - h)/.07, 0, 1)
        return ball - np.clip(h/.042, 0, 1)*(waves + softness*wraps)

    def elastic(p):
        q = offset(p)
        h = q @ axis
        radial = np.linalg.norm(q - h[..., None]*axis, axis=-1)
        return np.hypot(radial - .074, h) - .013

    person.add(bun, (-.35, 1.28, -.18), (.35, 1.59, .10), .0048, hair*1.10, ['head'], .64)
    person.add(elastic, (-.28, 1.29, -.15), (.28, 1.50, .06), .0055, band, ['head'], .4)


# The lower part of each shoulder section hangs freely from the chest.
SHOULDER_TIPS = [(.126, .852, .145), (.112, .731, .152),
                 (.113, .610, .145), (.119, .489, .170),
                 (.126, .382, .192), (.133, .275, .201),
                 (.138, straight_landmarks()[1], .205)]


SWEEP_TIPS = [(.105, .852, .165), (.068, .731, .178), (.087, .610, .178),
              (.104, .489, .192), (.119, .382, .214), (.125, .275, .225),
              (.132, straight_landmarks()[1], .229)]


def above_winter_trim(path, long_coat):
    """Move the front hair and its spring anchors together, over the fur."""
    profile = [(.15, .41), (.26, .36), (.42, .24)] if long_coat else [(.15, .26), (.45, .28), (.56, .31)]
    profile += [(.68, .252), (.84, .328), (.97, .300), (1.07, .09)]
    heights, depths = zip(*profile)
    return [(x, y, max(z, float(np.interp(y, heights, depths))) if y < 1.04 and z > 0 else z)
            for x, y, z in path]


def shoulder_locks(p, drape, sweep=0, winter=False, long_coat=False):
    """One broad sweep or two smaller sections, ending level with the back."""
    x, y, z = np.moveaxis(p, -1, 0)
    if sweep:
        x = sweep*x
        route = [(.177, 1.305, .070), (.220, 1.205, .032), (.216, 1.100, .037),
                 (.188, 1.005, .075), (.153, .940, .130)] + SWEEP_TIPS
    else:
        route = [(.185, 1.305, .065), (.212, 1.205, .061), (.204, 1.100, .068),
                 (.171, 1.005, .085), (.144, .940, .112)] + SHOULDER_TIPS
    if winter:
        route = above_winter_trim(route, long_coat)
    lateral, heights, depth = np.array(route[::-1]).T
    dx = (x if sweep else np.abs(x)) - np.interp(y, heights, lateral)
    dz = z - np.interp(y, heights, depth)
    tip, top = heights[0], heights[-1]
    t = np.clip((top - y)/(top - tip), 0, 1)
    if drape == 'waves':
        wave = 19.6*(top - y)
        dx -= .025*np.sin(wave + (.38 if sweep else .38*np.sign(x)))*np.clip(t*5.5, 0, 1)
        dz -= .012*np.cos(wave + 9*dx)
    fullness = np.interp(t, [0, .145, .35, .51, .77, .93, 1], [.34, .72, 1, .98, .84, .62, .18])
    # Pinch the outer edge in slightly at the passing forearm, not at the tips.
    width = .114 - .015*np.exp(-((y - .735)/.112)**2) if sweep else .073
    u = dx/(width*fullness)
    phase = (5 if sweep else 3)*np.pi*u + .54*np.sin(t*7)
    groove = .5 - .5*np.cos(phase)
    thickness = (.060 if sweep else .039)*fullness*(1 - .16*groove)
    section = (np.hypot(u, dz/thickness) - 1)*thickness
    hem = tip + .054*np.minimum(u*u, 1) + .031*groove + .009*np.sin(phase*.5)
    return smax(section, np.maximum(hem - y, y - top), k=.012)


FRONT_BRAIDS = ('front_braids', 'front_braids_long')
SHOULDER_SPANS = 4


def twin_path(height):
    """One side, mirrored at the centre of the head. First point is the tie."""
    if height == 'high':
        tip = BONES['shinL'][1][1] - .035  # Just below the knee.
        return [(.196, 1.342, -.100), (.300, 1.246, -.155), (.331, 1.126, -.195),
                (.322, 1.008, -.222), (.297, .890, -.237), (.266, .772, -.247),
                (.246, .654, -.265), (.237, .536, -.289), (.234, .436, -.319),
                (.240, .340, -.344), (.254, tip, -.354)]
    if height == 'low':
        tip = BONES['footL'][1][1] + .048  # Just above the shoe in the standing pose.
        return [(.148, 1.116, -.156), (.206, 1.005, -.220), (.223, .895, -.242),
                (.215, .785, -.250), (.189, .675, -.263), (.166, .565, -.292),
                (.158, .455, -.326), (.161, .345, -.350), (.166, .232, -.360),
                (.176, tip, -.358)]
    if height == 'rear_braids':
        # Gather behind each ear, fan over the shoulders, then clear the skirt.
        return [(.139, 1.112, -.158), (.173, .997, -.207), (.189, .882, -.219),
                (.182, .767, -.218), (.168, .652, -.239), (.156, .537, -.282),
                (.146, .422, -.339), (.144, .307, -.362), (.153, .192, -.368)]
    if height in FRONT_BRAIDS:
        # Both cuts follow the same shoulder and chest before the weave hangs free.
        top = [(.152, 1.119, -.144), (.194, 1.063, -.053), (.177, 1.016, .052),
               (.133, .951, .126), (.107, .852, .161), (.095, .731, .160)]
        if height == 'front_braids':
            return top + [(.084, .608, .148)]
        # Sweep over the flared skirt and descend just above the shoes.
        tip = BONES['footL'][1][1] + .053
        return top + [(.087, .608, .185), (.094, .487, .238), (.108, .366, .288),
                      (.119, .245, .307), (.126, tip, .310)]
    raise ValueError(height)


def hair_path(o):
    """The joints from top to bottom, or nothing for short hair."""
    style = o["style"]
    if style not in HAIR_ENDS:
        return []
    if o.get('braid_side'):
        # From the nape behind one ear, round the shoulder and over the skirt.
        # The first four spans follow the head/chest, like the front pair.
        route = [(.115, 1.103, -.185), (.189, 1.056, -.077), (.181, 1.014, .045),
                 (.135, .944, .128), (.110, .850, .193), (.098, .731, .209),
                 (.086, .613, .221), (.095, .495, .261), (.121, .377, .310)]
        if o.get('long_braid'):
            # Continue past the skirt, with the loose tuft just above the shoe.
            tip = BONES['footL'][1][1] + .053
            route.extend([(.131, .250, .329), (.135, tip, .332)])
        return [(o['braid_side']*x, y, z) for x, y, z in route]
    if o.get('twins'):
        return twin_path(o['twins'])
    end = HAIR_ENDS[style] + o.get("hair_length", (sum(map(ord, o["name"])) % 5 - 2)*.012)
    if style == 'waist' and 'hair_length' not in o:
        _, end = straight_landmarks()
    top = {"braid": 1.09, "ponytail": 1.34}.get(style, 1.10)
    count = max(4, round((top - end)/.125))

    def depth(line, y):
        heights, depths = zip(*reversed(line))
        return np.interp(y, heights, depths)
    out = []
    for y in np.linspace(top, end, count + 1):
        z = depth(HAIR_SKIRT if o.get("skirt") and not o.get("winter") else HAIR_BACK, y)
        if o.get("winter") and not (o.get('animal') == 'fox' and not o.get('fur', True)):
            fitted = o.get("long") or o.get("fitted_jacket")
            # Short jackets have the same collar as long coats, but no flared skirt below.
            if o.get('fitted_jacket') and style == 'waist' and not o.get('animal'):
                # Clear the fur roll at the waist and fall straight below it.
                z = min(z, depth(HAIR_LONG_COAT, max(y, .58)), -.275)
            elif fitted and o.get('animal') == 'fox':
                over_collar = np.clip((y - .57)/.24, 0, 1)
                z += over_collar*(min(z, depth(HAIR_LONG_COAT, y)) - z)
            else:
                z = min(z, depth(HAIR_LONG_COAT if fitted else HAIR_COAT, y))  # Outside of the fur.
        if style == "braid":
            z -= .024 + .012*np.clip((1.09 - y)/.2, 0, 1)
        elif style == "ponytail":
            z -= .035*np.clip((y - .4)/.3, 0, 1)
        out.append((0, float(y), float(min(z, depth(HAIR_TAIL, y)) if style == "ponytail" else z)))
    return out


def along(path, t):
    """The point at t, 0 to 1, of the way through these points."""
    path = np.array(path, float)
    x = np.clip(t, 0, 1)*(len(path) - 1)
    return np.array([np.interp(x, np.arange(len(path)), path[:, i]) for i in range(3)])


def woven_braid(path, scale=1.0, mirrored=False, front=False):
    """Three interleaved locks, following the same centreline and tie as the original."""
    segments = []
    handedness = -1 if path[0][0] < 0 else 1
    crossings = round(14*(len(path) - 1)/6) if front else 21
    for lock in range(3):
        points = []
        for t in np.linspace(0, 1, crossings*4 + 1):
            centre = along(path, .955*t)
            turn = t*crossings*np.pi/3 + .085*np.sin(11*t) + lock*2*np.pi/3
            width = (.061 - .018*.88*t)*1.83*(.85 - .20*t)*scale
            gather = np.clip((t - .91)/.09, 0, 1)**1.5
            width *= 1 - .47*gather
            normal = V(0, 0, 1)
            if front:
                # Rotate the weave with the path as it passes over the shoulder.
                tangent = along(path, .955*t + .04) - along(path, .955*t - .04)
                normal = V(0, tangent[2], -tangent[1])
                normal /= np.linalg.norm(normal)
            point = centre + width*(V(handedness*.56*np.sin(turn), 0, 0) + .31*np.sin(2*turn)*normal)
            radius = width*(.44 + .014*np.cos(2*turn + lock))
            points.append((point, radius))
        for (a, r), (b, s) in zip(points, points[1:]):
            segments.append((a, b, r, s, lock))
    knot = along(path, .955)
    for lock, (side, length, depth) in enumerate([(-.026, .065, .004), (.004, .081, -.008), (.025, .055, .003)]):
        side *= handedness
        mid = knot + V(side*.56, -.029, depth)*scale
        segments.append((knot, mid, .019*scale, .016*scale, lock))
        segments.append((mid, knot + V(side, -length, depth)*scale, .016*scale, .004*scale, lock))

    reach_x = max(abs(point[0]) for point in path) + .15

    def strands(p):
        # Evaluate only in each segment's neighbourhood; keep separate distances for shading.
        flat = p.reshape(-1, 3)
        bounds = (np.abs(flat[:, 0]) < reach_x) & (flat[:, 1] < 1.19)
        if not front:
            bounds &= flat[:, 2] < -.06
        near = np.flatnonzero(bounds)
        vertices = flat[near]
        if mirrored:
            vertices[:, 0] = np.abs(vertices[:, 0])
        # Flatten the plait along its curved back without flattening the loose tuft.
        y = vertices[:, 1]
        centre = np.interp(-y, -np.array(path)[:, 1], np.array(path)[:, 2])
        flatten = np.clip((y - knot[1])/.06, 0, 1)
        if front:
            flatten *= np.clip((.965 - y)/.12, 0, 1)
        vertices[:, 2] += .50*(vertices[:, 2] - centre)*flatten
        fields = np.full((3, len(flat)), .04)
        for a, b, r, s, lock in segments:
            reach = max(r, s) + .018
            band = np.abs(vertices[:, 1] - (a[1] + b[1])*.5) < reach + abs(a[1] - b[1])*.5
            indices = near[band]
            if len(indices):
                fields[lock, indices] = np.minimum(fields[lock, indices], cap(vertices[band], a, b, r, s))
        return fields.reshape((3,) + p.shape[:-1])
    return strands


def lumps(p, fine=1.0):
    """-1 to 1: soft waves in the fur."""
    x, y, z = p[..., 0]*fine, p[..., 1]*fine, p[..., 2]*fine
    return np.sin(23*x + 1.4*np.sin(15*y + 1))*np.sin(19*y + 1.3*np.sin(17*z))*np.sin(21*z + 1.5*np.sin(13*x + 2))

def fur_colour(colour):
    return lambda p, n: np.clip(colour*(.96 + .10*lumps(p)[:, None]), 0, 1)

# Ear proportions and outward lean, pile lengths, tail section radii and sway at each joint.
ANIMAL_SHAPES = {
    'fox': dict(scale=np.array([.77, .74, .80])/1.5, tilt=18, ear_fur=.056,
                radii=[.038, .062, .095, .110, .084, .014], tail_fur=.078, swing=(14, 9, 7, 5, 4)),
    'cat': dict(scale=(.56, .46, .49), tilt=-11, ear_fur=.016,
                radii=[.031, .033, .032, .030, .028, .024], tail_fur=.012, swing=(10, 8, 10, 15, 18)),
    'wolf': dict(scale=(.65, .56, .66), tilt=6, ear_fur=.038,
                 radii=[.045, .076, .086, .077, .059, .018], tail_fur=.062, swing=(12, 9, 6, 4, 3)),
}
EAR_BASE = V(.153, 1.362, .018)


def animal_tail_path(species):
    """Five segments: an upright hook, a low plume or the white-tipped fox brush."""
    if species == 'cat':
        return np.array([(0, .555, -.085), (0, .51, -.29), (0, .58, -.48),
                         (0, .825, -.535), (0, 1.01, -.49), (0, 1.045, -.365)])
    if species == 'wolf':
        return np.array([(0, .555, -.085), (0, .495, -.255), (0, .38, -.39),
                         (0, .287, -.525), (0, .240, -.675), (0, .213, -.818)])
    lengths = np.hypot([.055, .045, .015, .090, .155], [.155, .155, .155, .130, .090])
    pitch = np.radians([31, 30, 24, 16, 2])
    offsets = np.column_stack([np.zeros(5), -lengths*np.sin(pitch), -lengths*np.cos(pitch)])
    return V(0, .555, -.085) + np.vstack([np.zeros(3), offsets.cumsum(axis=0)])


class Person:
    def __init__(self, **o):
        self.o = o
        if o.get("suit"):
            o["style"] = o.get("helmet_style", HELMET_STYLES.get(o["style"], o["style"]))
        elif o["sex"] == "f" and o["style"] == "curls":
            o["style"] = "mane"
        self.shape = SHAPES[o.get("shape", "hourglass")]
        self.bones = dict(BONES)
        path = hair_path(o)
        front = o.get('twins') in FRONT_BRAIDS or o.get('braid_side')
        if o.get('winter') and front:
            path = above_winter_trim(path, o.get('long'))
        elif o.get('winter') and o.get('twins'):
            path = [(x, y, min(z, -.32 if y < 1.13 else z)) for x, y, z in path]
        self.hair = path
        parent_bone = 'chest' if front else 'head'
        if front:
            path = path[SHOULDER_SPANS:]
        self.hair_bones = [f"hair{i}" for i in range(len(path) - 1)]
        for i, bone in enumerate(self.hair_bones):
            self.bones[bone] = (parent_bone if i == 0 else f"hair{i - 1}", path[i], path[i + 1])
        if path and o.get('twins'):
            mirrored = np.array(path)*V(-1, 1, 1)
            self.other_hair = [f'hairR{i}' for i in range(len(path) - 1)]
            for i, bone in enumerate(self.other_hair):
                parent = parent_bone if i == 0 else self.other_hair[i - 1]
                self.bones[bone] = (parent, mirrored[i], mirrored[i + 1])
        if path and o.get('drape'):
            self.shoulder_bones = []
            for side, sign in [('L', 1), ('R', -1)]:
                if o.get('sweep') and sign != o['sweep']:
                    continue
                tips = SWEEP_TIPS if o.get('sweep') else SHOULDER_TIPS
                if o.get('winter'):
                    tips = above_winter_trim(tips, o.get('long'))
                route = np.array(tips)*V(sign, 1, 1)
                chain = [f'lock{side}{i}' for i in range(len(route) - 1)]
                for i, bone in enumerate(chain):
                    self.bones[bone] = ('chest' if i == 0 else chain[i-1], route[i], route[i+1])
                self.shoulder_bones.append(chain)
        if path and o.get('half_up'):
            self.upper_path = HALF_UP_LONG if o.get('long_half') else HALF_UP_PATH
            self.upper_hair = []
            for i, (a, b) in enumerate(zip(self.upper_path, self.upper_path[1:])):
                bone = f'half{i}'
                self.bones[bone] = ('head' if i == 0 else self.upper_hair[-1], a, b)
                self.upper_hair.append(bone)
        if o.get('animal'):
            self.animal = ANIMAL_SHAPES[o['animal']]
            sx, sy, sz = self.animal['scale']
            tilt = np.radians(self.animal['tilt'])
            cs, sn = np.cos(tilt), np.sin(tilt)
            # The ears emerge above the rolled rim of the full-sized knit cap.
            self.ear_base = {
                'pompom': V(.293, 1.452, .032),
                'round': V(.325, 1.693, .127),
            }.get(o.get('cover'), EAR_BASE)
            if not o.get('winter') and (o.get('loose_buns') or o.get('twins') == 'high'):
                self.ear_base = V(.145, 1.404, .095)
            tip = self.ear_base + .308*V(.285*sx*cs + sy*sn, sy*cs - .285*sx*sn, .065*sz)
            for side in (-1, 1):
                name = 'earL' if side > 0 else 'earR'
                mirror = V(side, 1, 1)
                self.bones[name] = ('head', self.ear_base*mirror, tip*mirror)
            # Centred in the rest pose. The animation, not the mesh, chooses the side.
            self.tail = animal_tail_path(o['animal'])
            for i, (a, b) in enumerate(zip(self.tail, self.tail[1:])):
                self.bones[f'tail{i}'] = ('hips' if i == 0 else f'tail{i-1}', a, b)
        self.names = list(self.bones)
        self.pieces = []
        self.build()

    def add(self, fn, low, high, cell, colour, bones, rough=0.6, weigh=None, fur=0.0):
        """`fur`: how long the hair on it is, m; a number or a function of the place. The game grows it, see fur.gdshader."""
        self.pieces.append(dict(fn=fn, low=low, high=high, cell=cell, colour=colour, bones=bones, rough=rough, weigh=weigh, fur=fur))

    def paint(self, base, region, colour, low, high, cell, bones, rough=.7, lift=.0025):
        """A thin layer of another colour on a shape, with sharp borders."""
        def layer(p):
            d = base(p)
            return smax(smax(d - lift*(2.6 if self.o.get("coarse") else 1.0), -d - .013, k=.002), region(p), k=.002)
        self.add(layer, low, high, cell, colour, bones, rough)

    def weigh_hair(self, v):
        """The scalp follows the head, the rest hangs on its bones, and locks in front lie on the chest."""
        path = np.array(self.hair, float)
        count = len(self.hair_bones)
        out = np.zeros((len(v), count + 2))
        # Position along the chain: -1 is the head, 0 the first bone.
        at = np.interp(-v[:, 1], -path[:, 1], np.arange(count + 1)) - .5
        at = np.where(v[:, 1] > path[0, 1], np.maximum(-.5 - (v[:, 1] - path[0, 1])/.07, -1), at)
        at = np.clip(at, -1, count - 1)
        below = np.floor(at).astype(int)
        share = at - below
        rows = np.arange(len(v))
        out[rows, below + 1] += 1 - share
        out[rows, np.minimum(below + 2, count)] += share
        front = v[:, 2] > -.045
        lies = np.clip((1.04 - v[:, 1])/.12, 0, 1)
        out[front] = 0
        out[front, 0] = 1 - lies[front]
        out[front, count + 1] = lies[front]
        return out

    def build(self):
        o = self.o
        fem = o["sex"] == "f"
        skin, hair = srgb(o["skin"]), srgb(o["hair"])
        strong_jaw = o.get("jaw", False)
        jaw_width = .148*o.get("chin_width", 1.0) if fem else .184 if strong_jaw else .171
        wide = o.get("wide", 1.0)
        hc = 1.205

        def head(p):
            skull = ell(p, (0, hc + .025, -.005), (.208, .205, .200))
            # Round cranium, flatter lower face. The sloping cuts run from the
            # angle below each ear to a narrower chin, not through the eye sockets.
            x = np.abs(p[..., 0])
            down = hc - p[..., 1]
            front = p[..., 2]
            height = .218 if fem else .230
            power = 2.45 if fem else 3.2 if strong_jaw else 2.85
            section = (x/jaw_width)**power + (np.abs(down - .100)/(height - .100))**power
            lower = ((section**(2/power) + ((front - .025)/.155)**2)**.5 - 1)*.13
            d = smin(skull, lower, k=.065)
            bevel = .64 if fem else .54 if strong_jaw else .61
            d = smax(d, down - height + bevel*(x - (.046 if fem else .064)), k=.038)
            # Ease the cheek plane away from the eyes rather than ending it at a ledge.
            cheek = .56*x + .83*front - (.187 if fem else .194)
            d = smax(d, cheek - 6.5*np.maximum(.085 - down, 0)**2, k=.037)
            chin = ell(p, (0, hc - .175, .108), (.068 if fem else .082, .040, .048 if strong_jaw else .039))
            d = smin(d, chin, k=.035)
            n = o.get("nose", 1.0)
            d = smin(d, ell(p, (0, hc - .035, .205), (.022*n, .026*n, .034*n)), k=.022)
            if not o.get('animal'):
                for s in (1, -1):
                    d = smin(d, ell(p, (s*.208, hc - .02, -.015), (.024, .045, .034)), k=.015)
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
        self.iris = o.get("iris", "#5a3a22")
        self.gaze = look
        iris = srgb(self.iris)
        lid = o.get("lid", .55)
        liner = o.get("eyeliner")  # Optional sRGB colour, kept when changing clothes.
        centre = V(ex, ey, face_z(ex, ey) - .030)
        self.eye = (centre - V(*self.bones["head"][1]), V(er, er*1.06, er*.72), lid)
        for s in (1, -1):
            c0 = centre*V(s, 1, 1)

            def eye(p, c0=c0):
                return ell(p, c0, self.eye[1])

            def eye_colour(p, n, c0=c0):
                q_ = (p - c0)/self.eye[1]
                q_ /= np.linalg.norm(q_, axis=-1, keepdims=True)
                a_ = np.degrees(np.arccos(np.clip(q_ @ look, -1, 1)))
                out = np.tile(V(.93, .93, .92), (len(p), 1))
                out[a_ < 33] = iris
                out[a_ < 20] = V(.01, .01, .012)
                shine = V(-.30, .36, .88)
                out[np.degrees(np.arccos(np.clip(q_ @ (shine/np.linalg.norm(shine)), -1, 1))) < 9] = V(1, 1, 1)
                out[q_[:, 1] > lid] = skin*.80
                return out

            self.add(eye, c0 - .08, c0 + .08, .0062, eye_colour, ["head"], .15)
            if fem and liner:
                # Start on the outside edge of the eye, not above the moving lid.
                # Follow the eye round to the corner, then taper onto the temple.
                root = c0 + V(s*.052, .020, .017)
                corner = c0 + V(s*.059, .006, .009)
                tip = c0 + V(s*.079, .021, -.016)

                def flick(p, root=root, corner=corner, tip=tip):
                    return smin(cap(p, root, corner, .002, .005),
                                cap(p, corner, tip, .005, .001), k=.003)

                self.add(flick, corner - .035, corner + .035, .0032, srgb(liner), ["head"], .5)
            elif fem:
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

        self.mouth_y = hc - .125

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
        braid_side = o.get('braid_side') if style == 'braid' else None
        sweep = o.get('sweep', 0) if style == 'waist' else 0
        half_up = o.get('half_up') if style == 'waist' else None
        buns = o.get('loose_buns') if style == 'waist' else None
        loose = half_up or buns or o.get('drape')
        rnd = np.random.default_rng(o.get("seed", 1))
        bun_y = hc + .264  # Leave room between the bun and the curved glass.
        def front_locks(p):
            # Mirror a lock from the temple down over the shoulder. The lower part follows the chest.
            q = p.copy()
            q[..., 0] = -braid_side*q[..., 0] if braid_side else np.abs(q[..., 0])
            tied = style in ("braid", "ponytail")
            wave = .016 if style in ("waves", "mane") or loose == 'waves' else 0
            points = [(.182, 1.310, .088), (.205, 1.215, .077), (.195, 1.105, .089),
                      (.167 + wave, 1.003, .093), (.140, .924, .097), (.116 - wave, .854, .119),
                      (.098 + wave, .775, .130), (.099, .703, .116), (.080 - wave, .632, .091)]
            radii = [.025, .032, .035, .038, .031, .034, .028, .019, .006]
            if half_up or buns:
                points[5] = (.125 - wave, .865, .138)
                radii[5] = .006
                return smin(*[cap(q, points[i], points[i+1], radii[i]*.76, radii[i+1]*.76)
                              for i in range(5)], k=.018)
            if tied:
                radii = [r*.65 for r in radii]
                points[7] = (.078, .720, .120) if style == "braid" else (.116, .755, .135)
                radii[7] = .006
            if braid_side:
                points[5] = (.124, .860, .135)
                radii[5] = .005
                return smin(*[cap(q, points[i], points[i+1], radii[i], radii[i+1]) for i in range(5)], k=.018)
            # End inside a high fur collar, never in front of it.
            last = 3 if o.get("collar") else 7 if tied else 8
            return smin(*[cap(q, points[i], points[i+1], radii[i], radii[i+1]) for i in range(last)], k=.018)
        def shell(p, grow=.020, line=.075, dip=.0):
            outer = ell(p, (0, hc + .035, -.018), (.208 + grow, .208 + grow, .205 + grow))
            front = (p[..., 2] - .055)*.80 - (p[..., 1] - hc - line - dip*np.abs(p[..., 0])/.2)*.60
            side = -(p[..., 1] - hc + .035 + 1.0*np.maximum(-p[..., 2] - .03, 0))
            return smax(smax(outer, front, k=.02), side, k=.02)

        def ponytail_scalp(p):
            return shell(p, .020, .100, -.03)

        def weigh_ponytail(v):
            weights = self.weigh_hair(v)
            # A flat depth cutoff pins the inner arc to the head as the tail widens.
            # Only anchor the scalp itself; blend through the 20 mm smooth join.
            scalp = shell(v, .022, .100, -.05) if style == 'braid' else ponytail_scalp(v)
            free = np.clip(scalp/.020, 0, 1)
            free = free*free*(3 - 2*free)
            # Keep the existing temple attachment above the front locks.
            free[(v[:, 2] > -.045) & (v[:, 1] > 1.0)] = 0
            weights *= free[:, None]
            weights[:, 0] += 1 - free
            if o.get('twins'):
                # Both scalp and front locks retain their head/chest weights.
                # The two rear sections share no moving joints.
                other = v[:, 0] < 0
                right = weights[:, 1:-1]*other[:, None]
                weights[other, 1:-1] = 0
                weights = np.column_stack((weights, right))
            return weights

        def weigh_front_sections(v):
            # Bone order: head, left chain, chest, right chain. Interpolate along
            # each hanging section without sharing influences across the centre.
            x, y, _ = v.T
            hanging = SHOULDER_TIPS if o.get('drape') else self.hair[SHOULDER_SPANS:]
            if sweep:
                hanging = SWEEP_TIPS
            count = len(hanging) - 1
            single = braid_side or sweep
            weights = np.zeros((len(y), count + 2 if single else 2*count + 2))
            follow = np.clip((1.105 - y)/.15, 0, 1)
            swing = np.clip((.855 - y)/.105, 0, 1)
            weights[:, 0] = 1 - follow
            weights[:, count + 1] = follow - swing
            if count == 2:
                # Preserve the approved waist-length weighting.
                at = np.clip((.79 - y)/.115, 0, 1)
            else:
                heights = np.array(hanging)[:, 1]
                centres = (heights[:-1] + heights[1:])*.5
                at = np.interp(-y, -centres, np.arange(count))
            first = 1 if single else np.where(x >= 0, 1, count + 2)
            for i in range(count):
                weights[np.arange(len(y)), first + i] = swing*np.maximum(1 - np.abs(at - i), 0)
            return weights

        front_braids = o.get('twins') in FRONT_BRAIDS
        twin_braids = front_braids or o.get('twins') == 'rear_braids'
        braid_scale = .88 if braid_side else .70 if twin_braids else 1.0
        strands = woven_braid(self.hair, braid_scale, twin_braids, front_braids or braid_side) if style == 'braid' else None

        def braid_colour(vertices, normals):
            distances = strands(vertices)
            nearest = distances.min(axis=0)
            weights = np.exp((nearest - distances)/.005)
            variation = V(-.12, .045, .16) @ weights / weights.sum(axis=0)
            fade = np.clip((1.10 - vertices[:, 1])/.09, 0, 1)*np.clip((.016 - nearest)/.012, 0, 1)
            return np.clip(hair*(1 + fade*variation)[:, None], 0, 1)

        def hair_fn(p):
            if style == "sidepart":
                d = shell(p)
                for t in np.linspace(0, 1, 6):
                    a_ = V(-.105 + .03*t, hc + .195 - .02*t, .11 - .16*t)
                    d = smin(d, cap(p, a_, a_ + V(.20, .035 - .05*t, .045 - .03*t), .045, .020), k=.018)
                return d
            if style == "combed":
                # Straight back from a high forehead, in one full wave with the traces of a comb, short at the sides.
                d = shell(p, .012, .118, .03)
                lean = p[..., 0] + .22*(p[..., 2] - .10)
                comb = .0045*np.cos(lean*88) + .0035*np.cos(lean*47 + 1)
                wave = ell(p, (.006, hc + .088, -.020), (.206, .186, .208)) + comb
                front = (p[..., 2] - .118 + 1.3*(p[..., 0] - .02)**2)*.85 + (hc + .150 - p[..., 1])*.50
                d = smin(d, smax(smax(wave, front, k=.035), hc + .055 - p[..., 1] - .25*np.maximum(-p[..., 2], 0), k=.05), k=.035)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.200, hc + .070, .050), (s*.206, hc + .030, -.090), .020, .028), k=.04)
                return d
            if style == "curls":
                d = shell(p, .012, .085)
                for _ in range(1):
                    pts = curls
                return smin(d, *[np.linalg.norm(p - c, axis=-1) - r for c, r in pts], k=.012)
            if style == "swept":
                # Full hair, combed back from the forehead in broad strands.
                d = shell(p, .012, .078)
                for i, x in enumerate(np.linspace(-1, 1, 7)):
                    lift = .008*(i % 2)
                    pts = [(x*.120, hc + .165 - .045*x*x, .150 - .050*x*x), (x*.135, hc + .228 - .060*x*x + lift, .060), (x*.145, hc + .222 - .065*x*x + lift, -.070), (x*.125, hc + .110, -.185)]
                    for j in range(3):
                        d = smin(d, cap(p, pts[j], pts[j + 1], (.026, .042, .040)[j], (.042, .040, .026)[j]), k=.016)
                return d
            if style == "crop":
                # Very short and neat.
                d = shell(p, .006, .092, .02) + .0022*np.cos(p[..., 0]*95)*np.cos(p[..., 2]*80)
                for x in np.linspace(-.125, .125, 7):
                    d = smin(d, cap(p, (x*.85, hc + .205 - x*x, .075), (x, hc + .158 - .9*x*x, .158 - 2.4*x*x), .026, .014), k=.014)
                return d
            if style == "tousled":
                # Short tufts in all directions.
                d = shell(p, .012, .080)
                return smin(d, *[cap(p, a_, b_, .036, .011) for a_, b_ in tufts], k=.014)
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
                d = smin(d, np.linalg.norm(p - V(0, bun_y, -.075), axis=-1) - .080, k=.025)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.03, hc + .205, .110), (s*.170, hc + .085, .105), .035, .022), k=.02)
                    d = smin(d, tube(p, [(s*.195, hc + .05, .075), (s*.212, hc - .02, .070), (s*.200, hc - .085, .080)], .011), k=.012)
                return d
            if style == "ponytail":
                d = ponytail_scalp(p)
                if o.get('twins'):
                    q = p.copy()
                    q[..., 0] = np.abs(q[..., 0])
                    pts = [V(*self.hair[0])*.94 + V(0, .073, .028)] + self.hair
                    thick = np.interp(np.linspace(0, 1, len(pts)), [0, .11, .29, .48, .77, 1],
                                      [.040, .043, .072, .079, .055, .009])
                else:
                    q = p
                    pts = [V(0, hc + .16, -.20)] + [along(self.hair, t) for t in np.linspace(0, 1, 11)]
                    thick = [.047, .069, .087, .102, .109, .106, .099, .089, .076, .061, .040, .012]
                for i in range(len(pts) - 1):
                    d = smin(d, cap(q, pts[i], pts[i + 1], thick[i], thick[i + 1]), k=.02)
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
            if style == "two_buns":
                d = shell(p, .018, .100, -.05)
                for s in (1, -1):
                    d = smin(d, np.linalg.norm(p - V(s*.150, hc + .200, -.045), axis=-1) - .074, k=.018)
                    d = smin(d, cap(p, (s*.02, hc + .215, .100), (s*.165, hc + .090, .110), .036, .022), k=.02)
                    d = smin(d, tube(p, [(s*.195, hc + .05, .075), (s*.214, hc - .02, .070), (s*.200, hc - .080, .080)], .012), k=.012)
                return d
            if style == "waist":
                # Straight and heavy, with a fringe.
                d = shell(p, .026, .105, -.02)
                if sweep:
                    # Sweep the fringe across the forehead from an off-centre part.
                    q = p.copy()
                    q[..., 0] *= sweep
                    part = (-.102, hc + .202, .095)
                    d = smin(d, cap(q, part, (-.201, hc + .056, .077), .037, .021), k=.015)
                    for i in range(3):
                        arc = [part, (-.040, hc + .212 - .011*i, .128 + .013*i),
                               (.060, hc + .196 - .019*i, .148 + .015*i),
                               (.147, hc + .154 - .024*i, .119 + .013*i),
                               (.203, hc + .060 - .016*i, .064)]
                        d = smin(d, tube(q, arc, .032 - .003*i), k=.012)
                else:
                    for x in np.linspace(-.13, .13, 6):
                        d = smin(d, cap(p, (x*.7, hc + .215, .09), (x, hc + .125 - abs(x)*.12, .200 - x*x*2.2), .034, .020), k=.012)
                d = smin(d, straight_fall(p, self.hair, loose, sweep), k=.036)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.205, 1.265, -.02), (s*.206, 1.145, .041), .040, .036), k=.02)
                    if half_up:
                        gather = [(s*.205, 1.231, .013), (s*.201, 1.260, -.089),
                                  (s*.136, 1.314, -.173), HALF_UP_PATH[0]]
                        d = smin(d, tube(p, gather, .043), k=.026)
                    elif buns:
                        gather = [(s*.097, 1.236, -.207), (s*.158, 1.302, -.161),
                                  (s*.171, 1.352, -.104), (s*.168, 1.398, -.043)]
                        d = smin(d, tube(p, gather, .042), k=.024)
                return d
            if style == "waves":
                # A big mane that gets wider downwards.
                d = shell(p, .030, .110, -.05)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.01, hc + .225, .085), (s*.155, hc + .095, .125), .038, .026), k=.02)
                    d = smin(d, *[np.linalg.norm(p - V(s*(.208 + .024*np.sin(i*2.1 + s)), hc + .07 - i*.060, -.025 + .020*np.cos(i*1.7)), axis=-1) - (.058 - .002*i) for i in range(5)], k=.03)
                back = self.hair
                for i, x in enumerate(np.linspace(-1, 1, 7)):
                    for j in range(15):
                        t = j/14
                        c = along(back, t) + V(x*(loose_width(style, t) + .010*np.sin(j*1.9 + i*2.4)), .020*(i % 2) - .030*(1 - x*x), .030*x*x + .012*np.cos(j*1.9 + i*2.4))
                        d = smin(d, np.linalg.norm(p - c, axis=-1) - (.056 - .012*t*t), k=.028)
                d = smin(d, ell(p, (0, hc - .06, -.130), (.185, .150, .085)), k=.05)
                return d
            if style == "braid":
                d = shell(p, .022, .100, -.05)
                for s in (1, -1):
                    d = smin(d, cap(p, (s*.03, hc + .205, .110), (s*.170, hc + .085, .105), .036, .022), k=.02)
                    if braid_side:
                        # Gather both sides towards one root rather than leaving a central stub.
                        gather = (s*.105, 1.155, -.177)
                        d = smin(d, cap(p, (s*.16, hc + .02, -.10), gather, .055, .049), k=.035)
                        d = smin(d, cap(p, gather, self.hair[0], .049, .050), k=.025)
                    elif twin_braids:
                        root = V(*self.hair[0])*V(s, 1, 1)
                        d = smin(d, cap(p, (s*.16, hc + .02, -.10), root, .055, .046), k=.04)
                    else:
                        d = smin(d, cap(p, (s*.16, hc + .02, -.10), (0, hc - .10, -.205), .055, .046), k=.04)
                return smin(d, smin(*strands(p), k=.006), k=.014)
            if style == "mane":
                # Curls all the way down, wide at the shoulders.
                d = shell(p, .014, .085)
                for x in np.linspace(-1, 1, 6): # So that nothing shines through between the curls.
                    pts = [V(x*.17, hc - .02, -.120)] + [along(self.hair, t) + V(x*loose_width(style, t), 0, .038*x*x) for t in np.linspace(0, .93, 6)]
                    for j in range(6):
                        d = smin(d, cap(p, pts[j], pts[j + 1], .043), k=.02)
                return smin(d, *[np.linalg.norm(p - c, axis=-1) - r for c, r in curls], k=.012)
            return shell(p)
        curls = []
        for _ in range(170):
            u = rnd.normal(size=3)
            u /= np.linalg.norm(u)
            c = V(0, hc + .035, -.018) + u*V(.222, .232, .222)
            if (c[2] - .03)*.8 - (c[1] - hc - .10)*.6 < 0 and c[1] > hc - .01:
                curls.append((c, rnd.uniform(.030, .047)))
        tufts = []
        if style == "tousled":
            for _ in range(400):
                u = rnd.normal(size=3)
                u /= np.linalg.norm(u)
                c = V(0, hc + .035, -.018) + u*.205
                on_scalp = (c[2] - .045)*.8 - (c[1] - hc - .085)*.6 < 0 and c[1] > hc + .045
                if on_scalp and all(np.linalg.norm(c - a_) > .055 for a_, _ in tufts):
                    way = u + V(.35, .25, .30) + rnd.normal(size=3)*.45
                    tufts.append((c, c + way/np.linalg.norm(way)*rnd.uniform(.045, .070)))
        if style == "mane":
            for i, x in enumerate(np.linspace(-1, 1, 7)):
                for j in range(13):
                    t = j/12
                    c = along(self.hair, t) + V(x*loose_width(style, t), .022*(i % 2), .038*x*x) + rnd.normal(size=3)*V(.012, .010, .012)
                    curls.append((c, rnd.uniform(.039, .053) - .005*t))
            for s in (1, -1):
                for j in range(7):
                    curls.append((V(s*(.205 - .012*j), hc + .02 - .050*j, -.03 + .012*j) + rnd.normal(size=3)*.008, rnd.uniform(.036, .046)))
        if self.hair_bones:
            lowest = self.hair[-1][1] - .10
            def long_hair(p):
                if front_braids or o.get('drape'):
                    return hair_fn(p)
                return smin(hair_fn(p), front_locks(p), k=.018)
            colour = straight_colour(hair, self.hair, loose, sweep) if style == 'waist' else hair
            if strands:
                colour = braid_colour
            weigh = weigh_ponytail if style == 'ponytail' or twin_braids else self.weigh_hair
            if front_braids or braid_side:
                weigh = weigh_front_sections
            span = .445 if style == 'ponytail' and o.get('twins') else .33
            bones = ['head'] + self.hair_bones + ['chest']
            if o.get('twins'):
                bones += self.other_hair
            front_limit = .41 if braid_side or o.get('twins') == 'front_braids_long' else .30
            if o.get('winter') and (front_braids or braid_side):
                front_limit = .49
            self.add(long_hair, (-span, lowest, -.56), (span, hc + .37, front_limit), .0095, colour, bones, .6, weigh)
            if buns:
                twin_buns(self, hair, srgb(o['accent']))
            if half_up:
                def upper_weights(v):
                    # The short arch starts almost horizontally. Keep the tie on the head.
                    heights = np.array(self.upper_path)[:, 1]
                    centres = (heights[1:] + heights[:-1])*.5
                    at = np.interp(-v[:, 1], -centres, np.arange(len(centres)))
                    weights = np.maximum(1 - np.abs(at[:, None] - np.arange(len(centres))), 0)
                    free = np.clip((-v[:, 2] - .232)/.062, 0, 1)
                    if o.get('long_half'):
                        # Only the arch can touch the tie. The inner curve farther
                        # down the ponytail must not pick up any head influence.
                        free = np.maximum(free, np.clip((1.33 - v[:, 1])/.10, 0, 1))
                    return np.column_stack((1 - free, weights*free[:, None]))

                upper_floor = lowest if o.get('long_half') else .56
                self.add(lambda p: half_up_section(p, half_up == 'waves', self.upper_path),
                         (-.14, upper_floor, -.55), (.14, 1.46, -.15), .007, hair*1.14,
                         ['head'] + self.upper_hair, .55, upper_weights)

                def band(p):
                    x, y, z = np.moveaxis(p - V(*HALF_UP_PATH[0]), -1, 0)
                    return np.hypot(np.hypot(x, y) - .053, z + .023) - .016

                self.add(band, (-.09, 1.28, -.30), (.09, 1.46, -.20), .0055,
                         srgb(o['accent']), ['head'], .4)
                if o.get('ribbon'):
                    def bow(p):
                        q = p.copy()
                        q[..., 0] = np.abs(q[..., 0])
                        loop = cap(q, (.012, 1.382, -.394), (.100, 1.402, -.372), .021, .045)
                        tail = cap(q, (.029, 1.367, -.390), (.128, 1.245, -.388), .025, .015)
                        return smin(loop, tail, k=.012)

                    self.add(bow, (-.17, 1.20, -.47), (.17, 1.47, -.30), .005,
                             srgb(o['accent']), ['head'], .5)
                    self.add(lambda p: ell(p, (0, 1.38, -.401), (.032, .033, .030)),
                             (-.05, 1.33, -.46), (.05, 1.43, -.34), .005,
                             srgb(o['frame']), ['head'], .45)
            if o.get('drape'):
                anchors = ['head'] + self.shoulder_bones[0] + ['chest']
                if not sweep:
                    anchors += self.shoulder_bones[1]
                low, high = ((-.32, lowest, -.02), (.32, 1.34, .29))
                if sweep:
                    low, high = ((-.37, lowest, -.06), (.37, 1.34, .31))
                if o.get('winter'):
                    high = (high[0], high[1], .515)
                self.add(lambda p: shoulder_locks(p, o['drape'], sweep, o.get('winter'), o.get('long')), low, high,
                         .0065, hair, anchors, .6, weigh_front_sections)
        else:
            self.add(hair_fn, (-.33, hc - .36, -.44), (.33, hc + .37, .30), .0095, hair, ["head"], .75)
        if style == "braid":
            knot = along(self.hair, .955)
            tie = V(.034, .015, .029)*braid_scale
            ties = [(knot, self.hair_bones[-1])]
            if twin_braids:
                ties.append((knot*V(-1, 1, 1), self.other_hair[-1]))
            for centre, bone in ties:
                self.add(lambda p, c=centre: ell(p, c, tie), centre - .06, centre + .06,
                         .0055*braid_scale, srgb(o['accent']), [bone], .4)
        if style == "two_buns":
            def bands(p):
                out = []
                for s in (1, -1):
                    q_ = p - V(s*.122, hc + .165, -.035)
                    way = V(s*.60, .78, -.15)/np.linalg.norm(V(s*.60, .78, -.15))
                    h = q_ @ way
                    out.append(np.hypot(np.linalg.norm(q_ - h[..., None]*way, axis=-1) - .052, h) - .014)
                return union(*out)
            self.add(bands, (-.24, hc + .06, -.14), (.24, hc + .28, .08), .0055, srgb(o.get("band", "#e0527c")), ["head"], .4)
        if style == "bun":
            self.add(lambda p: cap(p, (-.13, bun_y - .035, -.060), (.115, bun_y + .045, -.090), .0075), (-.16, hc + .2, -.12), (.15, hc + .35, -.03), .0045,
                     lambda p, n: np.where((p[:, :1] > .092), srgb("#e58a8a"), np.where(p[:, :1] < -.115, srgb("#e8cfa0"), srgb("#f0b323"))), ["head"], .15)
        if style == 'ponytail' and o.get('twins'):
            centre = V(*self.hair[0])
            axis = V(*self.hair[1]) - centre
            axis /= np.linalg.norm(axis)

            def ties(p):
                q = p.copy()
                q[..., 0] = np.abs(q[..., 0])
                q -= centre
                along_tie = q @ axis
                radial = np.linalg.norm(q - along_tie[..., None]*axis, axis=-1)
                return np.hypot(radial - .049, along_tie) - .015

            self.add(ties, (-.29, centre[1] - .08, centre[2] - .08),
                     (.29, centre[1] + .08, centre[2] + .08), .0055, srgb(o['accent']), ['head'], .4)
        elif style == "ponytail":
            self.add(lambda p: np.hypot(np.hypot(p[..., 0], p[..., 1] - hc - .165) - .046, p[..., 2] + .222) - .014, (-.08, hc + .08, -.26), (.08, hc + .25, -.18), .0055, srgb(o.get("accent", "#d04a6a")), ["head"])

        if o.get("hat") and not o.get("suit"):
            band = srgb(o.get("band", o["accent"]))
            cap_colour = srgb(o.get("hat_colour", "#e3c178"))
            # Lift the front of the brim and settle the crown towards the nape.
            middle = V(0, hc + .125, -.068)
            tilt = .36

            def in_hat(p):
                q_ = p - middle
                y, z = q_[..., 1]*np.cos(tilt) - q_[..., 2]*np.sin(tilt), q_[..., 1]*np.sin(tilt) + q_[..., 2]*np.cos(tilt)
                return np.stack([q_[..., 0], y, z], -1)

            def hat(p):
                q_ = in_hat(p)
                crown = ell(q_, (0, .035, 0), (.236, .185, .240)) if o["hat"] == "straw" else ell(q_, (0, .02, 0), (.240, .170, .244))
                crown = smax(crown, -q_[..., 1] - .012, k=.01)
                if o["hat"] == "straw":
                    far = np.hypot(q_[..., 0], q_[..., 2]*.96)
                    brim = np.maximum(far - .395, np.abs(q_[..., 1] + .010 - .10*np.maximum(far - .25, 0)**1.0*.35) - .010)*.9
                else:
                    brim = np.maximum(np.hypot(q_[..., 0]*1.15, q_[..., 2] - .17) - .165, np.abs(q_[..., 1] + .004 + .35*np.maximum(q_[..., 2] - .2, 0)) - .009)*.85
                return smin(crown, brim, k=.02)

            def hat_colour(p, n):
                q_ = in_hat(p)
                c = np.tile(cap_colour, (len(p), 1))*(.93 + .07*np.sign(np.sin(q_[:, 1]*230))[:, None] if o["hat"] == "straw" else 1.0)
                if o["hat"] == "straw":
                    c[(q_[:, 1] > .012) & (q_[:, 1] < .058) & (np.hypot(q_[:, 0], q_[:, 2]) < .262)] = band
                return c
            self.add(hat, (-.43, hc - .10, -.52), (.43, hc + .37, .42), .0105, hat_colour, ["head"], .85)

        if o.get("suit"):
            self.suit(o, fem, wide)
        elif o.get("winter"):
            self.winter(o, fem, wide, skin)
        else:
            self.clothes(o, fem, wide, skin)
        if o.get('animal'):
            self.animal_features(o)

    def animal_features(self, o):
        """Preview residents only. The ears replace human ears; the tail grows from the pelvis."""
        coat = srgb(o.get('ear_colour', o['hair']))
        cream = srgb('#fff1d5')
        species = o['animal']
        dark = srgb('#42232a') if species == 'fox' else coat*.36
        if species == 'wolf':
            cream = srgb('#ebe8df')

        def ear_coordinates(p):
            sx, sy, sz = self.animal['scale']
            tilt = np.radians(self.animal['tilt'])
            cs, sn = np.cos(tilt), np.sin(tilt)
            dx = np.abs(p[..., 0]) - self.ear_base[0]
            dy = p[..., 1] - self.ear_base[1]
            y = (sn*dx + cs*dy)/sy
            x = (cs*dx - sn*dy)/sx - .285*y
            z = (p[..., 2] - self.ear_base[2])/sz - .065*y
            return x, y, z

        def ear(p):
            x, y, z = ear_coordinates(p)
            taper = .125 - .37*y
            if species == 'wolf':
                taper += .014*np.clip(y/.24, 0, 1)
            outer = smax(np.hypot(x, z*1.44) - taper, np.maximum(-y, y - .308), k=.024)
            hollow = np.hypot(x, (z - .073 + .18*y)*1.2) - (.091 - .34*y)
            return smax(outer, -hollow, k=.012)*min(self.animal['scale'])

        def ear_colour(v, normals):
            x, y, z = ear_coordinates(v)
            inner = (z > 0) & (np.abs(x) < .090 - .33*y)
            out = np.where((y > .236 + .22*x)[:, None], dark, coat)
            out[inner] = cream
            out[inner & (np.abs(x) < .061 - .25*y)] = srgb('#d98171')
            return out

        def ear_fur(v):
            # Plush edges, shorter pile inside so the pink centre stays visible.
            x, y, z = ear_coordinates(v)
            inside = (z > 0) & (np.abs(x) < .082 - .31*y)
            return np.where(inside, min(.022, self.animal['ear_fur']*.45), self.animal['ear_fur'])

        for side, bone in [(1, 'earL'), (-1, 'earR')]:
            offset = (self.ear_base - EAR_BASE)*V(side, 1, 1)
            lo, hi = sorted((side*.002, side*.31))
            self.add(ear, V(lo, 1.29, -.10) + offset, V(hi, 1.57, .15) + offset, .004,
                     ear_colour, [bone], .86, fur=ear_fur)

        radii = self.animal['radii']
        path = self.tail
        if species == 'cat':
            # Round the hook without adding joints to the animation rig.
            profile = np.column_stack([path, radii])
            for _ in range(2):
                a, b = profile[:-1], profile[1:]
                corners = np.stack([.75*a + .25*b, .25*a + .75*b], axis=1)
                profile = np.vstack([profile[0], corners.reshape(-1, 4), profile[-1]])
            path, radii = profile[:, :3], profile[:, 3]

        def brush(p):
            segments = [cap(p, a, b, r, end) for a, b, r, end in
                        zip(path, path[1:], radii, radii[1:])]
            return smin(*segments, k=.005 if species == 'cat' else .052)

        tail = srgb(o.get('tail_colour', o['hair']))
        tip = srgb(o.get('tail_tip', '#fff1d5'))

        def tail_colour(v, normals):
            if species == 'cat':
                # Tabby rings around the upright part and a dark hook at the tip.
                stripe = (v[:, 1] > .62) & (np.cos(43*v[:, 1]) > .10)
                return np.where((stripe | (v[:, 1] > .97))[:, None], dark, coat)
            if species == 'wolf':
                under = np.clip(-normals[:, 1:2], 0, 1)**2
                grey = coat*(.65 + .35*np.clip((v[:, 2:3]+.7)/.4, 0, 1))
                return grey*(1 - under) + cream*under
            border = self.tail[4, 2] + .013*np.cos(60*v[:, 0])
            return np.where((v[:, 2] < border)[:, None], tip, tail)

        def tail_weights(v):
            # Nearest point along the centre line, interpolating between neighbouring joints.
            path = np.asarray(self.tail)
            steps = np.diff(path, axis=0)
            offsets = v[:, None, :] - path[:-1]
            progress = np.clip((offsets*steps).sum(2)/(steps*steps).sum(1), 0, 1)
            distance = np.linalg.norm(offsets - progress[..., None]*steps, axis=2)
            nearest = distance.argmin(axis=1)
            at = nearest + progress[np.arange(len(v)), nearest]
            return np.maximum(1 - np.abs(np.minimum(at, 4)[:, None] - np.arange(5)), 0)

        self.add(brush, self.tail.min(axis=0) - .155, self.tail.max(axis=0) + .155, .007,
                 tail_colour, [f'tail{i}' for i in range(5)], .94, tail_weights, fur=self.animal['tail_fur'])

    def limbs(self, p, arm, leg, wide=1.0):
        out_a, out_l = [], []
        fem = self.o["sex"] == "f"
        for s in (1, -1):
            a0, a1, a2 = (s*(.122*self.shape["shoulder"] if fem else .140), .895, 0), (s*.265, .755, 0), (s*.355, .632, .01)
            out_a.append(smin(cap(p, a0, a1, arm*1.12, arm), cap(p, a1, a2, arm, arm*.92), k=.02))
            if fem:
                full = leg*1.62*self.shape["thigh"]
                thigh = smin(cap(p, (s*.083, .49, -.004), (s*.090, .285, 0), full, leg*.96), ell(p, (s*.092, .455, .004), (full, .095, full*1.05)), k=.03)
                calf = smin(cap(p, (s*.09, .28, 0), (s*.09, .085, 0), leg*.94, leg*.76), ell(p, (s*.091, .205, -.010), (leg*1.04, .070, leg*1.06)), k=.02)
                out_l.append(smin(thigh, calf, k=.02))
                continue
            out_l.append(smin(cap(p, (s*.080, .50, 0), (s*.09, .28, 0), leg*1.22, leg), cap(p, (s*.09, .28, 0), (s*.09, .085, 0), leg, leg*.92), k=.02))
        return union(*out_a), union(*out_l)

    def torso(self, p, fem, wide, grow=0.0):
        if fem:
            f = self.shape
            d = smin(ell(p, (0, .850, -.004), (.116*f["shoulder"]*wide + grow, .118 + grow, .084*wide + grow)),
                     ell(p, (0, .705, 0), (.077*f["waist"]*wide + grow, .130 + grow, .064*f["waist"]*wide + grow)),
                     ell(p, (0, .550, -.004), (.152*f["hip"]*wide + grow, .098 + grow, .106*f["hip"]*wide + grow)), k=.045)
            for s in (1, -1):
                b = .060*f["bust"]
                d = smin(d, ell(p, (s*.054, .832, .064), (b + grow, b*.98 + grow, b*.95 + grow)), k=.034)
                d = smin(d, ell(p, (s*.062, .530, -.052*f["hip"]), (.078*f["hip"] + grow, .078 + grow, .074*f["hip"] + grow)), k=.035)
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

        if self.o.get("boot") == "warmers":
            self.winter_footwear(self.o)
            return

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
            c[p[:, 1] < .605] = bottom
            return c
        self.add(top, (-.46, .44, -.19), (.46, 1.03, .20), .0095, top_colour, upper, .8)
        if o.get("pattern") == "stripes":
            self.paint(top, lambda p: np.maximum(np.abs((p[..., 1]*17) % 1 - .5)/17 - .0125, .575 - p[..., 1]), accent, (-.46, .56, -.19), (.46, .96, .20), .0062, upper, .8)
        if o.get("pattern") == "checks":
            def checks(p):
                across = np.abs((p[..., 1]*15) % 1 - .5)/15 - .0085
                along_ = np.abs((p[..., 0]*15 + .5) % 1 - .5)/15 - .0085
                return np.maximum(np.minimum(across, along_), .575 - p[..., 1])
            self.paint(top, checks, accent, (-.46, .56, -.19), (.46, .96, .20), .0062, upper, .8)
        if o.get("dungarees"):
            def bib(p):
                y, x = p[..., 1], np.abs(p[..., 0])
                front = np.maximum.reduce([x - .088 + .12*np.maximum(y - .70, 0), y - .840, -p[..., 2]])
                straps = np.maximum.reduce([np.abs(x - .066) - .015, .80 - y, np.where(p[..., 2] > 0, y - 1.0, y - 1.0)])
                behind = np.maximum.reduce([x - .10 + .35*np.maximum(y - .66, 0), y - .80, p[..., 2]])
                return np.minimum(np.minimum(front, straps), behind)*.9
            self.paint(top, bib, bottom, (-.24, .56, -.20), (.24, .98, .21), .0068, ["hips", "spine", "chest"], .85, .007)
        if o.get("pattern") == "vest":
            def vest(p):
                neck = np.maximum(-p[..., 2], np.abs(p[..., 0]) - (p[..., 1] - .79)*.55)*.87
                return np.maximum.reduce([np.abs(p[..., 0]) - .155*wide, p[..., 1] - .93, -neck])
            self.paint(top, vest, accent, (-.24, .53, -.19), (.24, .96, .20), .0078, ["hips", "spine", "chest"], .8, .005)
        if o.get("skirt"):
            def skirt(p):
                y = p[..., 1]
                t = np.clip((.615 - y)/.30, 0, 1)
                fold = 1 + .035*t*np.cos(np.arctan2(p[..., 2], p[..., 0])*12)
                r = (.090*wide + .170*t**.85)*fold
                d = (np.hypot(p[..., 0], p[..., 2]*1.12) - r)*.80
                d = smin(d, self.torso(p, fem, wide, .010), k=.03)
                return smax(smax(d, y - .672, k=.012), o.get("hem", .315) - y, k=.02)
            belt = srgb(o.get("belt", "#2b2430"))
            self.add(skirt, (-.31, .27, -.29), (.31, .69, .29), .0095, bottom, ["hips", "thighL", "thighR"], .8)
            self.paint(skirt, lambda p: .645 - p[..., 1], belt, (-.20, .63, -.20), (.20, .69, .20), .0065, ["hips"], .4, .004)
            if o.get("apron"):
                self.paint(skirt, lambda p: np.maximum.reduce([np.abs(p[..., 0]) - .085 - .16*np.maximum(.62 - p[..., 1], 0), o.get("hem", .315) + .035 - p[..., 1], -p[..., 2]]), srgb(o["apron"]),
                           (-.24, .30, .0), (.24, .69, .30), .0075, ["hips", "thighL", "thighR"], .8, .006)
            tights = srgb(o.get("tights", "#2a2733"))
            self.add(lambda p: self.limbs(p, .03, .043)[1], (-.17, .05, -.09), (.17, .58, .09), .0085, tights, lower, .7)
        else:
            self.add(lambda p: smin(self.limbs(p, .03, .052 if fem else .058)[1], self.torso(p, fem, wide, .007) if fem else ell(p, (0, .535, 0), (.128*wide, .075, .100*wide)), k=.04),
                     (-.21, .05, -.18), (.21, .60 if fem else .63, .17), .0095, bottom, lower, .85)
            at = .600 if fem else .618
            self.paint(lambda p: union(top(p) - .001, self.torso(p, fem, wide, .007 if fem else .004)), lambda p: np.abs(p[..., 1] - at) - .014, srgb(o.get("belt", "#2e2320")),
                       (-.23, at - .03, -.20), (.23, at + .03, .20), .0065, ["hips"], .4, .005)
        if coat:
            def lab(p):
                a_, _ = self.limbs(p, arm + .012, .05)
                y = p[..., 1]
                t = np.clip((.66 - y)/.36, 0, 1)
                flare = (np.hypot(p[..., 0], p[..., 2]*1.12) - (.128*wide + (.075 if not fem else .098)*t))*.85
                hem = o.get("coat_low", .325)
                low_ = smax(smax(flare, y - .69, k=.03), hem - y, k=.012)
                d = smin(smin(self.torso(p, fem, wide, .020), a_, k=.03), low_, k=.05)
                gap = .030 + np.maximum(y - .74, 0)*.42 + np.maximum(.62 - y, 0)*.18
                if o.get("buttoned"):
                    # Closed over the belly: a deep V above it, and a small one below.
                    gap = np.maximum(y - .690, -.03)*.44 + np.maximum(.575 - y, 0)*.40
                opening = np.maximum(np.abs(p[..., 0]) - gap, -(p[..., 2] - .01))
                d = smax(d, -opening, k=.008)
                neck = np.linalg.norm((p - V(0, .985, 0))/V(1, .9, 1), axis=-1) - .088
                return smax(d, -neck, k=.012)
            self.add(lab, (-.46, .30, -.24), (.46, 1.0, .25), .0095, srgb(coat), upper + ["thighL", "thighR"], .8)
            if o.get("buttoned"):
                # Lapels, two buttons, a white handkerchief, and the badge of the launch site.
                fine = srgb(coat)*1.5 + .012
                def lapels(p):
                    y = p[..., 1]
                    edge = np.maximum(y - .690, -.03)*.44
                    broad = .012 + .052*np.clip((y - .70)/.12, 0, 1) - .030*np.clip((y - .865)/.05, 0, 1)
                    return np.maximum.reduce([np.abs(np.abs(p[..., 0]) - edge - broad/2) - broad/2, .700 - y, y - .955, -p[..., 2]])*.9
                self.paint(lab, lapels, fine, (-.20, .68, .0), (.20, .98, .20), .0062, ["chest", "spine"], .8, .006)
                for y in (.665, .612):
                    self.add(lambda p, y=y: ell(p, (0, y, surface_z(lab, 0, y) + .002), (.011, .011, .007)), (-.03, y - .03, .04), (.03, y + .03, .22), .0045, V(.02, .02, .025), ["spine"], .4)
                fold = surface_z(lab, .088, .855)
                self.add(lambda p: union(cap(p, (.074, .852, fold + .004), (.086, .874, fold + .001), .011, .004), cap(p, (.090, .852, fold + .003), (.103, .870, fold - .003), .010, .004)),
                         (.05, .82, fold - .05), (.13, .90, fold + .05), .0045, V(.92, .92, .90), ["chest"], .7)
                card = surface_z(lab, -.092, .800) + .006
                def tilted(p, half, up=0.0, out=0.0):
                    return box(p, (-.092, .800 + up, card + out), (half[0], half[1], .0045), .002)
                self.add(lambda p: tilted(p, (.027, .036)), (-.14, .74, card - .03), (-.05, .86, card + .03), .0045, V(.93, .94, .95), ["chest"], .35)
                self.add(lambda p: tilted(p, (.022, .007), .024, .003), (-.13, .80, card - .03), (-.05, .85, card + .03), .0040, srgb("#1f4fa8"), ["chest"], .35)
                self.add(lambda p: tilted(p, (.013, .014), -.002, .003), (-.13, .77, card - .03), (-.05, .83, card + .03), .0040, srgb("#c99a76"), ["chest"], .35)
            def pens(p):
                return union(*[cap(p, (x, .800, .118*max(wide, .97) + (.010 if fem else .003)), (x, .862, .112*max(wide, .97) + (.010 if fem else .003)), .0065) for x in (.082, .100)])
            if not o.get("buttoned"):
                self.add(pens, (.06, .77, .05), (.13, .89, .18), .0055, lambda p, n: np.where(p[:, :1] < .091, srgb("#2456b8"), srgb("#c33232")), ["chest"], .15)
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

    def winter_footwear(self, o):
        boots = srgb(o.get("boots", "#3a2a20"))
        kind = o.get("boot", "thick")
        top_of_boot = {"thick": .215, "fur": .255, "warmers": .115, "slim": .200}[kind]

        def boot(p):
            out = []
            for s in (1, -1):
                foot = smin(ell(p, (s*.093, .050, .045), (.064, .052, .108)), cap(p, (s*(.106 if kind == "fur" else .09), .07, -.010), (s*(.106 if kind == "fur" else .09), top_of_boot, -.006), .064, {"thick": .070, "fur": .100, "warmers": .056, "slim": .056}[kind]), k=.03)
                out.append(smax(foot, -p[..., 1], k=.006))
            d = union(*out)
            return d - .004*lumps(p, 1.5) if kind == "fur" else d
        self.add(boot, (-.24, -.02, -.14), (.24, top_of_boot + .13, .19), .0085, fur_colour(boots) if kind == "fur" else boots, ["footL", "footR", "shinL", "shinR"], .9 if kind == "fur" else .5,
                 fur=(lambda v: .070*np.clip((v[:, 1] - .03)/.06, .1, 1)*np.clip(.30 + (np.abs(v[:, 0]) - .045)/.07, .22, 1)) if kind == "fur" else 0.0)
        self.add(lambda p: smax(union(*[ell(p, (s*.093, .034, .045), (.069, .050, .113)) for s in (1, -1)]), np.abs(p[..., 1] - .014) - .014, k=.004), (-.20, -.01, -.09), (.20, .05, .19), .0085, V(.10, .09, .085), ["footL", "footR"], .8)
        if kind in ("thick", "warmers"):
            low_, high_ = (.195, .235) if kind == "thick" else (.110, .262)
            animal_fit = kind == "warmers" and o.get("animal")
            fox_fit = animal_fit == 'fox'
            knee = BONES['shinL'][1][1]
            if animal_fit:
                low_, high_ = .155, .258

            def warmers(p):
                x = .09 if kind == "thick" else .116
                radius = .070 if kind == "thick" else .100
                rings = []
                for side in (1, -1):
                    for y in np.arange(low_, high_, .034):
                        r = .076 + .11*(y - low_) if animal_fit else radius
                        rings.append(cap(p, (side*x, y, -.004), (side*x, y + .012, -.004), r))
                if fox_fit:
                    # The fur drapes downwards. Lift the turn-up to keep the knee covered.
                    across = np.abs(p[..., 0]) - x
                    cuff = np.hypot(across, p[..., 2] + .004) - .099
                    roll = smax(cuff, np.abs(p[..., 1] - knee) - .050, k=.028)
                    return smax(smin(*rings, roll, k=.018), p[..., 1] - knee - .050, k=.016) - .003*lumps(p, 1.5)
                return smin(*rings, k=.02) - .004*lumps(p, 1.5)

            def warmer_fur(v):
                length = .075*np.clip(.30 + (np.abs(v[:, 0]) - .045)/.07, .22, 1)
                if animal_fit:
                    # Leave the boots visible and keep the tips above the soles.
                    length *= np.clip((v[:, 1] - .070)/.095, .10, 1)
                if fox_fit:
                    # Longer pile on the outside, short on the turned edge and above the shoes.
                    length *= 1.5*np.clip((v[:, 1] - .070)/.105, .35, 1)
                    length *= np.clip((knee + .060 - v[:, 1])/.042, .16, 1)
                return length

            colour = srgb(o.get("warmers", o.get("trim", "#e9e2d4")))
            self.add(warmers, (-.25, low_ - .14, -.16), (.25, high_ + .15, .16), .0085,
                     fur_colour(colour), ["shinL", "shinR"], .95, fur=.028 if kind == "thick" else warmer_fur)

    def winter(self, o, fem, wide, skin):
        """For villages near the poles: a parka with a hood, or a coat, hat and boots of fluffy fur."""
        upper = ["hips", "spine", "chest", "upperarmL", "upperarmR", "forearmL", "forearmR"]
        lower = ["hips", "thighL", "thighR", "shinL", "shinR"]
        bottom, main, trim = srgb(o["bottom"]), srgb(o["coat_colour"]), srgb(o.get("trim", "#e9e2d4"))
        hc = 1.205

        # Trousers or tights.
        if o.get("skirt"):
            self.add(lambda p: self.limbs(p, .03, .043)[1], (-.17, .05, -.09), (.17, .58, .09), .0085, srgb(o.get("tights", "#2a2733")), lower, .8)
        else:
            self.add(lambda p: smin(self.limbs(p, .03, .046 if fem else .056)[1], ell(p, (0, .535, 0), (.130*wide, .075, .102*wide)), k=.04),
                     (-.22, .05, -.18), (.22, .63, .17), .0095, bottom, lower, .9)

        fluffy = o.get("fur", fem)
        jacket = o.get("fitted_jacket", False)
        fitted = jacket or o.get("long", False)  # Smooth cloth with fur trim, short or ankle length.
        hem = o.get("hem_of_coat", .30 if fem else .36)
        arm = .056 if fitted else .103 if fluffy else .054
        thick = .024 if fitted else .092 if fluffy else .030
        flare = o.get("flare", .115 if fem else .040)

        def fitted_coat(p):
            y = p[..., 1]
            r = np.interp(y, [.12, .20, .28, .37, .46, .53, .59, .65], [.226, .196, .168, .164, .178, .176, .140, .095])
            below = (np.hypot(p[..., 0], p[..., 2]*1.06) - r*wide)*.88
            below = smax(smax(below, y - .65, k=.03), .13 - y, k=.02)
            d = smin(self.torso(p, fem, wide, thick) + .012*np.exp(-((y - .690)/.05)**2), below, k=.035)
            if jacket:
                d = smax(d, hem - y, k=.022)
            return smin(d, cap(p, (0, .90, -.01), (0, .985, -.008), .092), k=.03)*.95

        def coat(p):
            if fitted:
                return fitted_coat(p)
            a_, _ = self.limbs(p, arm, .05)
            y = p[..., 1]
            t = np.clip((.70 - y)/.42, 0, 1)
            below = (np.hypot(p[..., 0], p[..., 2]*(1.02 if fluffy else 1.10)) - ((.210 if fluffy else .150)*wide + flare*t))*.86
            below = smax(smax(below, y - .70, k=.03), hem - y, k=.03)
            d = self.torso(p, fem, wide, thick)
            if not fluffy:  # Thick sleeves are a piece of their own: grown together with the coat, they would pull at it.
                d = smin(d, a_, k=.035)
            d = smin(d, below, k=.05)
            d = smin(d, cap(p, (0, .90, -.01), (0, .985, -.008), .112 if fluffy else .098), k=.03)  # A high collar.
            if o.get("belt_of_coat"):
                d = d + (.030 if fluffy else .016)*np.exp(-((y - .655)/.040)**2)
            if fluffy:
                d = d - .009*lumps(p) + .026*np.exp(-((y - .665)/.065)**2)
            else:
                # Quilted: the filling bulges between the seams.
                d = d - .0085*np.abs(np.cos(y*38))*np.clip((y - hem)/.05, 0, 1)
            return d*.92

        cell = .0092
        def collar(p):
            """A thick roll around the neck, higher behind, whose ends lie on the chest."""
            angle = np.arctan2(p[..., 0], p[..., 2] + .014)
            rise = .5 - .5*np.cos(angle)  # 0 in front, 1 behind.
            around = np.hypot(p[..., 0], (p[..., 2] + .014)*1.02)
            near = .034 if fitted else 0.0  # On a thin coat it lies closer to the body.
            ring = np.hypot(around - .190 + near, (p[..., 1] - .915 - .125*rise)*.92) - (.084 + .012*rise)
            if fitted:
                ends = union(*[cap(p, (s*.080, .910, .156), (s*.052, .845, .176), .070, .058) for s in (1, -1)])
            else:
                ends = union(*[cap(p, (s*.080, .905, .188), (s*.044, .765, .244), .078, .064) for s in (1, -1)])
            return smin(ring, ends, k=.05) - .005*lumps(p, 1.3)

        def collar_fur(v):
            out = np.full(len(v), .100)
            out *= 1 - .45*np.clip((v[:, 1] - .965)/.04, 0, 1)*np.clip(v[:, 2]/.08, 0, 1)  # The mouth stays free.
            if self.hair_bones:
                out *= 1 - .70*np.clip((-v[:, 2] - .08)/.06, 0, 1)*np.clip((.21 - np.abs(v[:, 0]))/.05, 0, 1)
            return out
        if o.get("collar"):
            self.add(collar, (-.38, .62, -.40), (.38, 1.24, .42), .0092, fur_colour(srgb(o["collar"])), ["chest"], .95, fur=collar_fur)

        def coat_fur(v):
            """Shorter at the neck, under a belt, and on the back below long hair."""
            out = np.full(len(v), .094)
            if o.get("collar"):
                out *= np.clip((collar(v) - .004)/.055, .0, 1)  # None below the collar, and short beside it.
            else:
                out *= 1 - .5*np.clip((v[:, 1] - .93)/.05, 0, 1)
            if self.hair_bones:
                out *= 1 - .45*np.clip((-v[:, 2] - .05)/.06, 0, 1)*np.clip((v[:, 1] - self.hair[-1][1])/.05, 0, 1)*np.clip((.20 - np.abs(v[:, 0]))/.05, 0, 1)
            if o.get("belt_of_coat"):
                out *= np.clip(np.abs(v[:, 1] - .655)/.030 - .75, .06, 1)
            if o.get("scarf"):
                out *= np.clip((.93 - v[:, 1])/.05, .15, 1)
            return out

        def sleeves(p):
            return self.limbs(p, arm, .05)[0] - .006*lumps(p)

        def sleeve_fur(v):
            return coat_fur(v)*np.clip((.318 - np.abs(v[:, 0]))/.025, .08, 1)  # Nothing of it comes through the cuffs.
        if fitted:
            body = ["hips", "spine", "chest"]
            if not jacket:
                body += ["thighL", "thighR"]
            hem_y = hem + .016 if jacket else .172
            self.add(coat, (-.36, .10, -.34), (.36, 1.14, .34), cell, main, body, .8)
            self.add(lambda p: self.limbs(p, arm, .05)[0], (-.50, .50, -.12), (.50, 1.02, .12), cell, main, ["upperarmL", "upperarmR", "forearmL", "forearmR"], .8)
            if o.get("front_fur"):
                trim_radius = .035 if jacket else .051
                trim_length = .050 if jacket else .080
                trim_bound = trim_radius + .021

                def front_trim(p):
                    # Follow the cloth at the waist. Bury both ends in the existing rolls of fur.
                    x, y, z = np.moveaxis(p, -1, 0)
                    strip = np.hypot(x, (fitted_coat(p) - .005)*1.25) - trim_radius
                    return np.maximum.reduce([strip, hem_y + .013 - y, y - .870, .035 - z])

                self.add(front_trim, (-trim_bound, hem_y - .012, 0), (trim_bound, .90, .30), .007,
                         fur_colour(trim), body, .95, fur=trim_length)
            else:
                self.paint(coat, lambda p: np.maximum.reduce([np.abs(p[..., 0] - .030) - .005, .14 - p[..., 1], -p[..., 2]]), main*.62, (-.02, .12, .0), (.08, .90, .34), .0070, body, .8, .003)
                for y in (.735, .665, .595, .525, .455, .385, .315):  # Buttons.
                    if jacket and y < hem_y + .030:
                        continue
                    self.add(lambda p, y=y: ell(p, (-.012, y, surface_z(coat, -.012, y) + .004), (.017, .017, .009)), (-.05, y - .04, .05), (.03, y + .04, .30), .0055, srgb(o["trim"]), ["hips", "spine"], .35)

            def hem_of_fur(p):
                around = np.hypot(p[..., 0], p[..., 2]*1.02)
                radius, roll = (.162, .031) if jacket else (.222, .080)
                return np.hypot(around - radius, p[..., 1] - hem_y) - roll - .005*lumps(p, 1.3)
            self.add(hem_of_fur, (-.36, hem_y - .132, -.36), (.36, hem_y + .148, .36), .0092, fur_colour(trim), body, .95,
                     fur=.090 if jacket else (lambda v: .125 - .070*np.clip((.15 - v[:, 1])/.06, 0, 1)))
        elif fluffy:
            self.add(coat, (-.52, hem - .06, -.46), (.52, 1.18, .46), cell, fur_colour(main), ["hips", "spine", "chest", "thighL", "thighR"], .95, fur=coat_fur)
            self.add(sleeves, (-.56, .46, -.20), (.56, 1.06, .20), cell, fur_colour(main), ["upperarmL", "upperarmR", "forearmL", "forearmR"], .95, fur=sleeve_fur)
        else:
            self.add(coat, (-.52, hem - .06, -.38), (.52, 1.14, .38), cell, main, upper + ["thighL", "thighR"], .75)
        if o.get("belt_of_coat"):
            self.paint(coat, lambda p: np.maximum(np.abs(p[..., 1] - .655) - .020, np.abs(p[..., 0]) - .20*wide), srgb(o["belt_of_coat"]), (-.32, .61, -.32), (.32, .70, .32), .0070, ["hips", "spine"], .5, .014)
        if not fluffy:
            # Zip, pockets, and a stripe.
            self.paint(coat, lambda p: np.maximum.reduce([np.abs(p[..., 0]) - .011, hem + .02 - p[..., 1], -p[..., 2]]), V(.85, .86, .88)*.6, (-.05, hem, .0), (.05, 1.02, .30), .0060, ["hips", "spine", "chest"], .4, .005)
            self.paint(coat, lambda p: np.maximum(np.abs(p[..., 1] - .815) - .024, np.abs(p[..., 0]) - .19*wide), srgb(o["accent"]), (-.24, .77, -.24), (.24, .87, .24), .0070, ["spine", "chest"], .75, .005)
            self.paint(coat, lambda p: np.maximum.reduce([np.abs(np.abs(p[..., 0]) - .098) - .042, np.abs(p[..., 1] - .545) - .034, -p[..., 2]]), main*.62, (-.17, .49, .0), (.17, .60, .30), .0070, ["hips", "thighL", "thighR"], .75, .005)

        # Cuffs of fur, and mittens.
        def cuffs(p):
            out = []
            for s in (1, -1):
                if fitted:
                    out.append(cap(p, (s*.322, .684, .006), (s*.354, .640, .010), .088, .132))  # Wide towards the hand.
                    continue
                out.append(cap(p, (s*(.336 if fluffy else .352), .662 if fluffy else .640, .009), (s*(.350 if fluffy else .368), .642 if fluffy else .616, .011), .110 if fluffy else .054))
            return union(*out) - .004*lumps(p, 1.5)
        self.add(cuffs, (-.54, .46, -.18), (.54, .82, .20), .0085, fur_colour(trim), ["forearmL", "forearmR"], .95, fur=.110 if fitted else .067 if fluffy else .030)

        def mittens(p):
            out = []
            for s in (1, -1):
                far, down = (.082, -.122) if fitted else (.052, -.078) if fluffy else (0, 0)  # Out of the fur.
                h = ell(p, (s*(.390 + far), .574 + down, .014), (.058, .072, .052) if fluffy else (.050, .064, .045))
                out.append(smin(h, cap(p, (s*(.372 + far), .590 + down, .044), (s*(.370 + far), .562 + down, .072), .022, .018), k=.018))
            return union(*out)
        self.add(mittens, (-.58, .32, -.07), (.58, .66, .13), .0078, srgb(o.get("mittens", "#8c2f39")), ["handL", "handR"], .9)

        self.winter_footwear(o)

        # What is on the head.
        cover = o.get("cover", "hood")
        if cover == 'earband':
            # A low wool cap with a rolled edge, leaving both ears clear.
            wool = srgb(o['hat_colour'])

            def cap_fox(p):
                y = p[..., 1] - 1.345 - .21*p[..., 2]
                dome = ell(p, (0, 1.315, -.018), (.242, .201, .237))
                return smax(dome, -y, k=.015)

            def brim(p):
                y = p[..., 1] - 1.352 - .21*p[..., 2]
                return np.hypot(np.hypot(p[..., 0], p[..., 2]+.018) - .232, y) - .030

            self.add(cap_fox, (-.29, 1.25, -.30), (.29, 1.56, .27), .009, wool, ['head'], .85)
            self.add(brim, (-.29, 1.22, -.32), (.29, 1.46, .29), .008, trim, ['head'], .95, fur=.014)
        elif cover == "hood":
            def opening(p):
                return np.maximum((np.hypot(p[..., 0]/.168, (p[..., 1] - hc + .012)/.186) - 1)*.165, .015 - p[..., 2])
            def hood(p):
                outer = ell(p, (0, hc + .030, -.034), (.272, .272, .262))
                outer = smin(outer, cap(p, (0, hc - .13, -.045), (0, .965, -.030), .185, .130), k=.05)
                inner = ell(p, (0, hc + .025, -.010), (.232, .236, .236))
                return smax(smax(outer, -inner, k=.01), -opening(p), k=.02)
            self.add(hood, (-.33, .84, -.36), (.33, hc + .34, .27), .0100, main, ["head", "chest"], .75, self.weigh_hood)

            def rim(p):
                angle = np.arctan2((p[..., 1] - hc + .012)/.186, p[..., 0]/.168)
                x, y = .178*np.cos(angle), hc - .012 + .196*np.sin(angle)
                z = .205 - .55*np.maximum(np.abs(x) - .06, 0)**1.35 - .35*np.maximum(np.abs(y - hc) - .12, 0)
                d = np.sqrt((p[..., 0] - x)**2 + (p[..., 1] - y)**2 + (p[..., 2] - z)**2) - .040
                return d + .008
            self.add(rim, (-.29, hc - .30, .0), (.29, hc + .28, .32), .0085, fur_colour(trim), ["head"], .95, fur=.038)
        elif cover in ("round", "flaps"):
            hat_colour = srgb(o.get("hat_colour", o["coat_colour"]))
            def fur_hat(p):
                q_ = p - V(0, hc + .176, -.052)
                y = q_[..., 1]*np.cos(.40) - q_[..., 2]*np.sin(.40)
                z = q_[..., 2]*np.cos(.40) + q_[..., 1]*np.sin(.40)
                q_ = np.stack([q_[..., 0], y, z], -1)
                grip = np.clip((y + .07)/.20, 0, 1)
                r = np.hypot(q_[..., 0], z)/(.74 + .26*grip*(2 - grip))
                a_, b_ = r - .285, np.abs(y - .125) - .085
                d = np.hypot(np.maximum(a_, 0), np.maximum(b_, 0)) + np.minimum(np.maximum(a_, b_), 0) - .110
                if cover == "flaps":
                    for s in (1, -1):  # Over the ears, with long hair coming out below.
                        d = smin(d, cap(p, (s*.268, hc + .09, -.095), (s*.262, hc - .085, -.080), .088, .072), k=.06)
                return d - .006*lumps(p, 1.2)
            self.add(fur_hat, (-.48, hc - .24, -.56), (.48, hc + .62, .44), .0092, fur_colour(hat_colour), ["head"], .95,
                     fur=lambda v: .144 - .095*np.clip((v[:, 2] - .04)/.10, 0, 1)*np.clip((hc + .34 - v[:, 1])/.10, 0, 1) - .06*np.clip((hc + .02 - v[:, 1])/.05, 0, 1))
        else:
            # Knitted, with a pompom.
            wool = srgb(o.get("hat_colour", o["accent"]))
            # Hat size is independent of the coat cut.
            big, lean, out_ = (1.42, .46, 1.05) if fem else (1.0, .30, 1.0)
            middle = V(0, hc + .130, -.028) + (V(0, .004, -.046) if fem else 0)

            def cap_of_wool(p):
                q_ = (p - middle)/big
                d = smax(ell(q_, (0, .020, 0), (.243, .205, .245)), -q_[..., 1] - .020 + lean*q_[..., 2], k=.02)
                return (d - (.0 if fem else .004)*np.cos(np.arctan2(q_[..., 0], q_[..., 2] + 1e-9)*20))*big

            def turned_up(p):
                """The rim, around the outside of the hat."""
                q_ = (p - middle)/big
                return smax(ell(q_, (0, .0, 0), (.262*out_, .240, .264*out_)), np.abs(q_[..., 1] + .004 - lean*q_[..., 2]) - .036, k=.02)*big

            def rim_fur(v):
                return .080 - .040*np.clip((v[:, 2] - .10)/.10, 0, 1)*np.clip((hc + .31 - v[:, 1])/.06, 0, 1)  # Short above the eyes.
            ball = .215 if fem else .050
            axis_ = V(0, 1, -lean)/np.hypot(1, lean)  # Of the tilted hat. The pompom sits in the middle of its crown.
            crown = 1/np.hypot(axis_[1]/.205, axis_[2]/.245)
            top = middle + V(0, .020, 0)*big + axis_*(crown*big + .62*ball)
            self.add(cap_of_wool, (-.42, hc - .04, -.50), (.42, hc + .56, .36), .0095, wool, ["head"], .95)
            self.add(turned_up, (-.44, hc - .16, -.52), (.44, hc + .42, .38), .0095, fur_colour(trim), ["head"], .95, fur=rim_fur if fem else .026)
            self.add(lambda p: np.linalg.norm(p - top, axis=-1) - ball, top - ball - .05, top + ball + .05, .0095, fur_colour(trim), ["head"], .95, fur=.150 if fem else .042)
        if o.get("scarf"):
            def scarf(p):
                far, down = (.128, .095) if fluffy else (.108, 0)
                d = np.hypot(np.hypot(p[..., 0], p[..., 2] + .004) - far, (p[..., 1] - .985)*.85) - .038
                return smin(d, cap(p, (.060, .955, far), (.078, .775, .150 + down), .030, .036), k=.02)
            wool = srgb(o["scarf"])
            self.add(scarf, (-.21, .70, -.21), (.21, 1.05, .32), .0085, lambda p, n: np.where(np.sin(p[:, 1:2]*110) > .55, trim, wool), ["chest"], .9)

    def weigh_hood(self, v):
        """The hood follows the head, its foot lies on the shoulders."""
        share = np.clip((v[:, 1] - .97)/.10, 0, 1)
        return np.stack([share, 1 - share], -1)

    def suit(self, o, fem, wide):
        body = ["hips", "spine", "chest", "upperarmL", "upperarmR", "forearmL", "forearmR", "thighL", "thighR", "shinL", "shinR"]
        main, accent = srgb("#e8772e"), srgb(o["accent"])
        def suit(p):
            a_, l_ = self.limbs(p, .046 if fem else .054, .055 if fem else .070)
            return smin(self.torso(p, fem, wide, .009 if fem else .024), a_, l_, k=.030 if fem else .035)
        self.add(suit, (-.47, .06, -.20), (.47, 1.0, .22), .0098, main, body, .7)
        waist = .675 if fem else .625
        self.paint(suit, lambda p: np.maximum(np.abs(p[..., 1] - waist) - .016, np.abs(p[..., 0]) - .19), V(.05, .05, .06), (-.22, waist - .03, -.20), (.22, waist + .03, .20), .0065, ["hips", "spine", "chest"], .4, .005)
        for s, side in ((1, "L"), (-1, "R")):
            self.paint(suit, lambda p, s=s: np.abs(s*p[..., 0]*.60 - (p[..., 1] - .70)*.80 - .172) - .011, V(.75, .75, .78), (min(s*.22, s*.40), .60, -.08), (max(s*.22, s*.40), .82, .09), .0065, [f"upperarm{side}", f"forearm{side}"], .5)
            self.paint(suit, lambda p, s=s: np.maximum(np.abs(p[..., 1] - .20) - .013, -s*p[..., 0]), V(.75, .75, .78), (min(0, s*.19), .17, -.10), (max(0, s*.19), .23, .10), .0065, [f"thigh{side}", f"shin{side}"], .5)
        self.paint(suit, lambda p: np.maximum(np.hypot(p[..., 0] - .068, p[..., 1] - .860) - .025, .03 - p[..., 2]), accent, (.03, .82, .03), (.11, .90, .20), .0060, ["chest"], .5, .004)
        self.add(lambda p: np.hypot(np.hypot(p[..., 0], p[..., 2]) - .118, (p[..., 1] - .958)*1.0) - .024, (-.16, .92, -.16), (.16, 1.0, .16), .0075, V(.68, .70, .74), ["chest"], .25)
        self.add(lambda p: box(p, (0, .775, -.170), (.115, .150, .060), .035), (-.14, .60, -.26), (.14, .95, -.09), .0095, V(.78, .79, .82), ["chest"], .4)
        self.pieces[-1]['rigid_anchor'] = (0, .775, -.110)
        by = .735 if fem else .755
        bz = surface_z(suit, 0, by) + .008 if fem else .132*wide
        self.add(lambda p: union(box(p, (0, by, bz), (.050, .030, .022), .010)), (-.07, by - .045, bz - .05), (.07, by + .045, bz + .06), .0065, V(.16, .17, .20), ["chest"], .3)
        self.add(lambda p: box(p, (0, by + .002, bz + .018), (.032, .015, .008), .004), (-.05, by - .03, bz - .01), (.05, by + .03, bz + .04), .0050, srgb("#37c2c9"), ["chest"], .2)
        for panel in self.pieces[-2:]:
            panel['rigid_anchor'] = (0, by, bz)
        self.hands_shoes(None, V(.22, .23, .26), fem, glove=V(.72, .73, .76))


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
        t = np.clip((.70 - y)/.24, 0, 1)
        flare = (np.hypot(p[..., 0], p[..., 2]*1.08) - (.098*wide + .160*t**.9))*.80
        low_ = smax(smax(flare, y - .69, k=.03), .475 - y, k=.014)
        d = smin(smin(self.torso(p, fem, wide, .016), a_, k=.03), low_, k=.03)
        d = smax(d, .475 - y, k=.014)
        gap = .030 + np.maximum(y - .74, 0)*.42 + np.maximum(.66 - y, 0)*.35
        d = smax(d, -np.maximum(np.abs(p[..., 0]) - gap, -(p[..., 2] - .01)), k=.008)
        return smax(d, -(np.linalg.norm((p - V(0, .985, 0))/V(1, .9, 1), axis=-1) - .088), k=.012)

    self.add(jacket, (-.46, .44, -.26), (.46, 1.0, .27), .0095, srgb(coat), upper, .8)
    self.add(lambda p: union(*[cap(p, (x, .845, surface_z(jacket, x, .845) + .003), (x, .895, surface_z(jacket, x, .895) + .003), .0065) for x in (.078, .096)]), (.05, .81, .03), (.13, .92, .22), .0055,
             lambda p, n: np.where(p[:, :1] < .087, srgb("#2456b8"), srgb("#c33232")), ["chest"], .15)


def basic_body_weights(person, piece, v):
    """Torso surfaces follow the torso, sleeves follow the arms, hems follow the hips."""
    fem, wide = person.o["sex"] == "f", person.o.get("wide", 1.0)
    bones = piece["bones"]
    dist = np.full((len(v), len(bones)), 9.0)
    torso = np.maximum(person.torso(v, fem, wide, .060 if person.o.get("winter") else .026), 0)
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
            sleeve = (np.maximum(cap(v, a_, c_, r), 0) < (.042 if person.o.get("winter") else .022)) & (v[:, 0]*s_ > .20) & (v[:, 1] < .74)
            for b in ("hips", "spine", "chest", "thighL", "thighR"):
                if b in bones:
                    w_[sleeve, bones.index(b)] = 0
    return w_


def soft_colour(piece, v, n, cell):
    """Colours with borders that are blurred over one triangle instead of ragged."""
    if not callable(piece["colour"]):
        return np.tile(piece["colour"], (len(v), 1))
    side = np.cross(n, V(.31, .52, .79))
    side /= np.maximum(np.linalg.norm(side, axis=1, keepdims=True), 1e-9)
    other = np.cross(n, side)
    return sum(piece["colour"](v + (side*a + other*b)*cell*.45, n) for a, b in ((1, 0), (-1, 0), (0, 1), (0, -1), (0, 0)))/5


def simplify(piece, v, f_, share):
    """Fewer triangles where the surface is flat, back on the exact surface afterwards."""
    if share >= 1 or len(f_) < 80 or piece["rough"] == .15:
        return v, f_
    v, f_ = fast_simplification.simplify(v.astype(np.float32), f_.astype(np.int32), target_reduction=1 - share, agg=4)
    v = v.astype(float)
    v = v - np.clip(piece["fn"](v), -piece["cell"]/2, piece["cell"]/2)[:, None]*gradient(piece["fn"], v)
    return v, f_.astype(int)


def lip_mesh(person):
    """A strip along the smile. Keep its crease even on the simplest crowd models."""
    look = person.o
    fem = look['sex'] == 'f'
    t = np.linspace(-1, 1, 9 if look.get('coarse') else 17)
    x = (.049 if fem else .056)*t
    smile = person.mouth_y + look.get('smile', 1.0)*.016*t*t + look.get('smirk', 0)*.012*t
    taper = 1 - .88*t*t
    bow = np.exp(-((np.abs(t) - .30)/.20)**2)
    top = (.009 + .004*bow)*taper
    bottom = .014*taper
    fullness = 1.0 if fem else .78
    offsets = np.stack([-bottom, -.56*bottom, -.16*bottom, 0*t, .18*top, .58*top, top])
    y = smile + fullness*offsets
    x = np.broadcast_to(x, y.shape)

    # Fit every row to the actual cheek, including the raised corner of a smirk.
    low = np.full_like(y, .09)
    high = np.full_like(y, .22)
    for _ in range(12):
        middle = (low + high)/2
        inside = person.head_fn(np.stack([x, y, middle], -1)) < 0
        low = np.where(inside, middle, low)
        high = np.where(inside, high, middle)
    depth = np.array([-.003, .006, .005, .003, .005, .0065, -.003])
    z = high + depth[:, None]*(.45 + .55*taper)
    grid = np.stack([x, y, z], -1)
    normals = np.cross(np.gradient(grid, axis=1), np.gradient(grid, axis=0))
    normals /= np.linalg.norm(normals, axis=-1, keepdims=True)

    skin = srgb(look['skin'])
    tint = srgb('#bc4958') if fem else skin*V(.73, .47, .48)
    seam = srgb('#4c2025')
    palette = np.array([tint, tint, tint*.6, seam, tint*.50, tint*.82, tint*.82])
    colours = np.broadcast_to(palette[:, None, :], grid.shape)
    index = np.arange(y.size).reshape(y.shape)
    a, b = index[:-1, :-1], index[1:, :-1]
    faces = np.stack([a, a+1, b, b, a+1, b+1], -1).reshape(-1, 3)
    return grid.reshape(-1, 3), normals.reshape(-1, 3), colours.reshape(-1, 3), faces


def shape_lower_belly(vertices, normals, female):
    """Flatten the lower abdomen above the leg joints without narrowing the hips."""
    hip = BONES["thighL"][1][1]
    peak, waist = .559, .654
    x, y, z = vertices.T
    front = (y > hip) & (y < waist) & (z > 0) & (np.abs(x) < .215)
    height, depth = y[front], z[front]
    # Smoothly reduce the bulge between the hip and waist. Move the layers of
    # clothing together, easing out at the sides and at both ends of the band.
    span = np.where(height < peak, peak - hip, waist - peak)
    t = (height - peak)/span
    strength = .245 if female else .135
    amount = strength*(1 - t*t)**2
    blend = depth/(depth + .025)
    z[front] -= amount*depth*blend

    # Inverse transpose of the depth change for smooth shading.
    slope_y = 4*strength*t*(1 - t*t)*depth*blend/span
    slope_z = 1 - amount*blend*(2 - blend)
    n = normals[front]
    n[:, 2] /= slope_z
    n[:, 1] -= slope_y*n[:, 2]
    normals[front] = n/np.linalg.norm(n, axis=1, keepdims=True)


def shape_side_profile(vertices, normals, shape, piece):
    """Side-view offsets in metres, shared by the clothes and the hair lying on them."""
    hip = BONES['thighL'][1][1]
    x, y, z = vertices.T
    region = (y > hip) & (y < .945) & (np.abs(x) < .210)
    if not region.any():
        return
    points = vertices[region]
    hair = 'head' in piece['bones']

    def ease(a, b, value):
        t = np.clip((value - a)/(b - a), 0, 1)
        return t*t*(3 - 2*t)

    def offset(p):
        x, y, z = p.T
        front = ease(0, .085, z)
        back = ease(0, .100, -z)
        if hair:
            # Let locks hang across the waist instead of tracing the clothing.
            forward = (shape['chest_out'] + .5*shape['bow'])*ease(.654, .790, y)*ease(.945, .835, y)
            behind = shape['seat_out']*ease(hip, .580, y)*ease(.790, .580, y)
            return forward*front - behind*back
        # Tilt the rear of the pelvis into the waist. The front stays fixed up
        # to the top of the lower belly; the shoulders return to the shared rig.
        rise = ease(.570 + .084*ease(-.070, 0, z), .738, y)
        curve = shape['bow']*rise*ease(.945, .738, y)
        chest = shape['chest_out']*front*ease(.724, .829, y)*ease(.935, .829, y)
        seat = shape['seat_out']*back*ease(hip, .566, y)*ease(.671, .566, y)
        return (curve + chest - seat)*ease(.210, .110, np.abs(x))

    if 'rigid_anchor' in piece:
        z += offset(np.array([piece['rigid_anchor']]))[0]
        return

    # Transform the shading normals by the inverse transpose of the depth warp.
    step = .0001
    gradient = np.column_stack([(offset(points + d) - offset(points - d))/(2*step)
                                for d in np.eye(3)*step])
    n = normals[region]
    n -= gradient*(n[:, 2]/(1 + gradient[:, 2]))[:, None]
    normals[region] = n/np.linalg.norm(n, axis=1, keepdims=True)
    z[region] += offset(points)


def mesh_with_weights(self, triangles=20000):
    """Built from small cells first, then reduced to about this many triangles."""
    seg = {n: (V(*b[1]), V(*b[2])) for n, b in self.bones.items()}
    rows = {k: [] for k in ("v", "n", "c", "f", "j", "w", "rough", "piece", "fur", "furry")}
    torso_layers = []
    base = 0
    if self.o.get("coarse"):
        for piece in self.pieces:
            if piece["rough"] == .15:
                piece["cell"] *= 2.0
    raw = [surface_nets(piece["fn"], piece["low"], piece["high"], piece["cell"]) for piece in self.pieces]
    # Faces and glasses keep more of their triangles than coats: they are small and looked at.
    care = [min(.0095/piece["cell"], 2.0)**.5 for piece in self.pieces]
    lips, normals, colours, faces = lip_mesh(self)
    share = (triangles - len(faces))/sum(len(f_)*c for (_, f_), c in zip(raw, care))
    for number, piece in enumerate(self.pieces):
        cell = piece["cell"]
        v, f_ = simplify(piece, *raw[number], share*care[number])
        for _ in range(2):
            v = v - np.clip(piece["fn"](v), -cell/2, cell/2)[:, None]*gradient(piece["fn"], v)
        n = gradient(piece["fn"], v)
        c = soft_colour(piece, v, n, cell)
        bones = piece["bones"]
        if piece["weigh"]:
            w_ = piece["weigh"](v)
        elif any(b in LIMBS for b in bones) and "footL" not in bones:
            w_ = body_weights(self, piece, v)
        else:
            dist = np.stack([cap(v, *seg[b], 0.0) + (np.where(v[:, 0]*(1 if b[-1] == "L" else -1) < 0, .5, 0) if b[-1] in "LR" else 0) for b in bones], -1)
            w_ = 1/np.maximum(dist, .004)**5
        order_ = np.argsort(-w_, 1)[:, :4]
        w4 = np.take_along_axis(w_, order_, 1)
        w4 = w4/w4.sum(1, keepdims=True)
        j4 = np.array([self.names.index(b) for b in bones])[order_]
        pad = 4 - w4.shape[1]
        for k, value in (("v", v), ("n", n), ("c", np.broadcast_to(c, (len(v), 3))), ("f", f_ + base),
                         ("j", np.pad(j4, ((0, 0), (0, pad)))), ("w", np.pad(w4, ((0, 0), (0, pad)))),
                         ("rough", np.full(len(v), piece["rough"])), ("piece", np.full(len(f_), number)),
                         ("fur", piece["fur"](v) if callable(piece["fur"]) else np.full(len(v), float(piece["fur"]))),
                         ("furry", np.full(len(f_), callable(piece["fur"]) or piece["fur"] > 0))):
            rows[k].append(value)
        if not self.o.get("winter") and (self.o['sex'] == 'f' or 'hips' in bones):
            torso_layers.append((slice(base, base + len(v)), piece))
        base += len(v)
    # No independent jaw bone: both lips stay attached to the head during every clip.
    count = len(lips)
    rows['v'].append(lips)
    rows['n'].append(normals)
    rows['c'].append(colours)
    rows['f'].append(faces + base)
    rows['j'].append(np.tile([self.names.index('head'), 0, 0, 0], (count, 1)))
    rows['w'].append(np.tile([1., 0., 0., 0.], (count, 1)))
    rows['rough'].append(np.full(count, .35))
    rows['piece'].append(np.full(len(faces), len(self.pieces)))
    rows['fur'].append(np.zeros(count))
    rows['furry'].append(np.zeros(len(faces), bool))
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
    # Apply after skinning and shading so the original leg weights stay intact.
    for span, piece in torso_layers:
        if 'hips' in piece['bones']:
            shape_lower_belly(m['v'][span], m['n'][span], self.o['sex'] == 'f')
        if self.o['sex'] == 'f':
            shape_side_profile(m['v'][span], m['n'][span], self.shape, piece)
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
    names, bones = person.names, person.bones
    nodes, joint_at = [], {n: V(*bones[n][1]) for n in names}
    for name in names:
        parent = bones[name][0]
        offset = joint_at[name] - (joint_at[parent] if parent else 0)
        nodes.append({"name": name, "translation": offset.tolist(), "children": [names.index(c) for c in names if bones[c][0] == name]})
    for node in nodes:
        if not node["children"]:
            del node["children"]
    inverse = np.tile(np.eye(4), (len(names), 1, 1))
    for i, name in enumerate(names):
        inverse[i, :3, 3] = -joint_at[name]
    bind = put(inverse.transpose(0, 2, 1).astype(np.float32), "MAT4", 5126)
    nodes.append({"name": "Body", "mesh": 0, "skin": 0})
    meshes = [{"name": "Body", "primitives": [{"attributes": attributes, "indices": indices, "material": 0}]}]
    if m["furry"].any():
        # What fur grows on, once more: the game draws it in many layers. UV and UV2.x: the place while standing, colour.a: length of the hair in parts of 0.2 m.
        used, faces_ = np.unique(m["f"][m["furry"]], return_inverse=True)
        fur = {
            "POSITION": put(m["v"][used].astype(np.float32), "VEC3", 5126, 34962, True),
            "NORMAL": put(m["n"][used].astype(np.float32), "VEC3", 5126, 34962),
            "COLOR_0": put(np.concatenate([m["c"][used]*(.75 + .25*m["ao"][used][:, None]), np.clip(m["fur"][used][:, None]/.2, 0, 1)], 1).astype(np.float32), "VEC4", 5126, 34962),
            "TEXCOORD_0": put(m["v"][used][:, :2].astype(np.float32), "VEC2", 5126, 34962),
            "TEXCOORD_1": put(np.stack([m["v"][used][:, 2], np.zeros(len(used))], 1).astype(np.float32), "VEC2", 5126, 34962),
            "JOINTS_0": put(m["j"][used].astype(np.uint16), "VEC4", 5123, 34962),
            "WEIGHTS_0": put(m["w"][used].astype(np.float32), "VEC4", 5126, 34962),
        }
        nodes.append({"name": "Fur", "mesh": 1, "skin": 0})
        meshes.append({"name": "Fur", "primitives": [{"attributes": fur, "indices": put(faces_.reshape(-1).astype(np.uint32), "SCALAR", 5125, 34963), "material": 0}]})
    nodes.append({"name": person.o["name"], "children": [0, *range(len(names), len(nodes))]})
    clips = []
    for title, (duration, keys) in animations.items():
        times_ = put(np.linspace(0, duration, len(keys)).astype(np.float32), "SCALAR", 5126, None, True)
        samplers, channels = [], []
        for i, name in enumerate(names):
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
        "scenes": [{"nodes": [len(nodes) - 1]}], "nodes": nodes,
        "meshes": meshes,
        "materials": [{"name": "Resident", "pbrMetallicRoughness": {"metallicFactor": 0, "roughnessFactor": .65}}],
        "skins": [{"joints": list(range(len(names))), "inverseBindMatrices": bind, "skeleton": 0}],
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


def run(phase, style, drape=False, braid_side=None, long_braid=False, half_up=False, buns=False):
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
    if drape or half_up or buns:
        # Keep the broad back clear of the returning heels. The springs still
        # add secondary motion around these running-only target rotations.
        pose['hair0'] = [(X, 19)]
        pose['hair2'] = [(X, -5)]
    if half_up:
        pose['half0'] = [(X, 18)]
    if drape:
        for side, sign in [('L', 1), ('R', -1)]:
            # Lead the rising knee slightly to allow for the springs' lag.
            rise = .5 + .5*sign*np.sin(2*np.pi*phase + .5)
            # Keep the upper lock inside the passing forearm. Fan out below it,
            # with room near the tip for the toe as the shin swings forward.
            pose[f'lock{side}0'] = [(X, -10 - 6*rise), (Z, -sign*8*(1 - rise))]
            pose[f'lock{side}1'] = [(X, -5 - 5*rise), (Z, sign*8)]
            pose[f'lock{side}2'] = [(X, -5)]
    if braid_side:
        # Keep the single braid in front of the flaring coat as the torso leans.
        pose['hair0'] = [(X, -12), (Z, -braid_side*4)]
        pose['hair1'] = [(X, -4), (Z, braid_side*5)]
        if long_braid:
            pose['hair3'] = [(X, -6)]  # Clear the forward shoe below the skirt.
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


def cheer(k):
    """Hops with both arms in the air."""
    s, c = np.sin(2*np.pi*k), np.cos(2*np.pi*k)
    up = max(s, 0)
    bent = max(-s, 0)
    pose = {
        "chest": [(X, -6)], "head": [(X, -12), (Z, 4*c)],
        "upperarmL": [(X, -10), (Z, 88 + 14*s)], "upperarmR": [(X, -10), (Z, -88 - 14*s)],
        "forearmL": [(Z, 18 + 22*c)], "forearmR": [(Z, -18 - 22*c)],
        "thighL": [(X, -30*bent - 10*up)], "thighR": [(X, -30*bent + 6*up)], "shinL": [(X, 55*bent + 30*up)], "shinR": [(X, 55*bent + 12*up)],
        "footL": [(X, -25*bent + 25*up)], "footR": [(X, -25*bent + 25*up)],
    }
    return pose, (0, .13*up - .035*bent, 0)


def look_up(k, ponytail=False, twins=False, drape=False, half_up=False, long_half=False, buns=False):
    """Follows a rocket with the eyes, one hand above them."""
    s = np.sin(2*np.pi*k)
    pitch = -24 - 2*s
    pose = {
        **DOWN_R, "spine": [(X, -4)], "chest": [(X, -6 + s)], "head": [(X, pitch), (Y_, 4*s)],
        "upperarmL": [(X, -52), (Z, 34)], "forearmL": [(X, -30), (Z, 118)],
    }
    if ponytail or twins == 'rear_braids' or drape or half_up or buns:
        # The tie moves with the head, but the high-rooted tail should hang
        # relative to the chest instead of swinging forward through the hips.
        # The nape drops when looking up. Sweep the ankle-length pair farther
        # back in this pose so the tips clear the floor.
        lift = -pitch * (1.8 if twins == 'low' else 1.25 if buns else 1.0)
        pose['hair0'] = [(X, lift)]
        if twins:
            pose['hairR0'] = [(X, lift)]
        if half_up:
            # The high tie drops as the head tilts. Lift the longer tail clear of the ground.
            pose['half0'] = [(X, lift * (1.85 if long_half else 1.0))]
    return pose, (0, .002*s, 0)


def brace(k):
    """Against a strong wind that comes from the front; the whole body leans, which the game does."""
    s, c = np.sin(2*np.pi*k), np.cos(2*np.pi*k)
    pose = {
        "spine": [(X, 10)], "chest": [(X, 8 + 2*s)], "head": [(X, 12 + 3*c), (Y_, 14)],
        "thighL": [(X, -34)], "shinL": [(X, 40 + 3*s)], "thighR": [(X, 16)], "shinR": [(X, 14 + 3*c)],
        "upperarmL": [(X, -78 + 4*s), (Z, 26)], "forearmL": [(X, -20), (Z, 86)],
        "upperarmR": [(X, 26 + 9*c), (Z, 6)], "forearmR": [(X, -24 + 12*s)],
    }
    return pose, (0, -.035, 0)


def tumble(k):
    """Arms and legs in all directions."""
    s, c = np.sin(2*np.pi*k), np.cos(2*np.pi*k)
    pose = {
        "spine": [(X, 10*s)], "chest": [(X, 10*s), (Z, 8*c)], "head": [(X, 12*c), (Z, 10*s)],
        "upperarmL": [(X, 55*c), (Z, 35 + 45*s)], "upperarmR": [(X, -55*s), (Z, -35 - 45*c)],
        "forearmL": [(X, -35 - 25*c)], "forearmR": [(X, -35 + 25*s)],
        "thighL": [(X, -38 - 42*s), (Z, 14)], "thighR": [(X, -38 + 42*s), (Z, -14)],
        "shinL": [(X, 55 + 35*c)], "shinR": [(X, 55 - 35*c)],
    }
    return pose, (0, 0, 0)


def lie(k):
    """Flat on the back, out of breath."""
    s = np.sin(2*np.pi*k)
    pose = {
        "chest": [(X, 3*s)], "head": [(X, 8), (Y_, 18*s)],
        "upperarmL": [(Z, 38)], "upperarmR": [(Z, -30)], "forearmL": [(Z, 14)], "forearmR": [(Z, -10)],
        "thighL": [(Z, 12), (X, -4)], "thighR": [(Z, -10), (X, -14)], "shinR": [(X, 24)],
    }
    return pose, (0, 0, 0)


def get_up(k):
    """From lying over squatting to standing. The game turns the body at the same time."""
    squat = np.sin(np.pi*np.clip(k, 0, 1))**.8
    flat = np.clip(1 - 2.5*k, 0, 1)
    pose = {
        "spine": [(X, 22*squat)], "chest": [(X, 18*squat)], "head": [(X, -8*squat)],
        "thighL": [(X, -88*squat), (Z, 12*flat + 6*squat)], "thighR": [(X, -72*squat), (Z, -10*flat - 6*squat)],
        "shinL": [(X, 112*squat)], "shinR": [(X, 100*squat)], "footL": [(X, -22*squat)], "footR": [(X, -26*squat)],
        "upperarmL": [(X, -24*squat), (Z, 38*flat - 30*(1 - flat))], "upperarmR": [(X, 10*squat), (Z, -30*flat + 30*(1 - flat))],
        "forearmL": [(X, -40*squat - 14*(1 - flat))], "forearmR": [(X, -20*squat - 14*(1 - flat))],
    }
    return pose, (0, -.235*squat, -.05*squat)


def limp(phase):
    """Hurt: one arm in plaster across the belly, the other one with a crutch. Short steps, the body leans on it."""
    s, c = np.sin(2*np.pi*phase), np.cos(2*np.pi*phase)
    knee = lambda p: 6 + 30*np.clip(np.sin(2*np.pi*p + 1.15), 0, 1)**1.5
    pose = {
        "hips": [(Z, 4*c - 3), (Y_, 3*s)], "spine": [(Z, -3*c - 2), (X, 5)], "chest": [(X, 5), (Z, -2)],
        "head": [(X, -3), (Z, 3*c + 4)],
        "thighL": [(X, -17*s - 5)], "thighR": [(X, 10*s - 3)], "shinL": [(X, knee(phase))], "shinR": [(X, 7)],
        "footL": [(X, 7*s)], "footR": [(X, -4)],
        **PLASTER, "upperarmR": [(X, -17*s - 4), (Z, 26)], "forearmR": [(X, -20), (Z, 6)],
    }
    return pose, (0, .014*np.cos(4*np.pi*phase + .4) - .008, 0)


def limp_idle(k):
    s = np.sin(2*np.pi*k)
    pose = {
        "hips": [(Z, -4)], "spine": [(Z, -2), (X, 3)], "chest": [(X, 4 + 1.2*s)], "head": [(X, -2), (Z, 6), (Y_, 7*np.sin(2*np.pi*k + 1))],
        "thighL": [(X, -8)], "shinL": [(X, 14)], "footL": [(X, -5)],
        **PLASTER, "upperarmR": [(X, -4), (Z, 26)], "forearmR": [(X, -20), (Z, 6)],
    }
    return pose, (0, .003*s - .004, 0)


PLASTER = {"upperarmL": [(X, 6), (Z, -28)], "forearmL": [(Y_, -62), (X, -80), (Z, -36)]}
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
        'style': 'braid',
        'helmet_style': 'bun',
        'shape': 'hourglass',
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
        'eyeliner': '#36172e',
        'sex': 'f',
        'skin': '#7d4e33',
        'hair': '#1c1412',
        'style': 'waves',
        'helmet_style': 'two_buns',
        'shape': 'curvy',
        'hem': .345,
        'belt': '#c23b6b',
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
        'hair': '#a07a48',
        'style': 'swept',
        'glasses': 'round',
        'frame': '#777b85',
        'shirt': '#e9edf2',
        'bottom': '#5a4636',
        'accent': '#7a4b2c',
        'pattern': 'vest',
        'tie': 'bow',
        'wide': 1.02,
        'nose': 1.15,
        'brow': 1.05,
        'iris': '#4a6f94',
        'smile': 0.9,
    },
    {
        'name': 'Lin',
        'sex': 'f',
        'skin': '#f3d2ad',
        'hair': '#1d1b22',
        'style': 'waist',
        'helmet_style': 'bob',
        'shape': 'slim',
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


# One of the residents, and later the man at the monument. A dark suit, dark red tie, white handkerchief; in his thirties.
GUEST = dict(name="Braun", sex="m", skin="#efc3a2", hair="#96733f", style="combed", jaw=True, shirt="#f3f4f6", bottom="#1c2338", accent="#7d1626", tie="tie",
             coat="#1c2338", coat_low=.455, buttoned=True, wide=1.05, nose=1.15, brow=1.0, smile=.9, smirk=.5, iris="#4d7ea8", shoe="#17130f", seed=2)

# People who come to see a launch: seen from farther away, and many at once.
CROWD = [
    dict(name="Nina", sex="f", eyeliner="#352631", skin="#f4d0b4", hair="#e0b45c", style="waves", shape="hourglass", glasses="round", frame="#3a6ea5", shirt="#4f9d69", bottom="#34456b", accent="#ffffff", iris="#3f6f9c", shoe="#f0f0f0", smile=1.4),
    dict(name="Tess", sex="f", skin="#f0c39e", hair="#6e4023", style="braid", shape="slim", glasses="cat", frame="#1f1f24", shirt="#e36b5a", bottom="#f0e2c0", accent="#3bb5b0", skirt=True, tights="#4a3a4a", belt="#6b3a2a", iris="#5a7a3a", shoe="#6b3a2a"),
    dict(name="Priya", sex="f", eyeliner="#20141f", skin="#a8714a", hair="#15100f", style="waist", shape="curvy", shirt="#d6457d", bottom="#e39a2d", accent="#ffd35c", skirt=True, hem=.20, tights="#7a4a2d", belt="#ffd35c", iris="#2f1a10", shoe="#a3602c", smile=1.2),
    dict(name="Olga", sex="f", skin="#f7dac6", hair="#f0d58a", style="ponytail", shape="curvy", glasses="square", frame="#a03050", shirt="#f4f4f0", bottom="#a03050", accent="#e0457a", coat="#f4f6f8", skirt=True, tights="#33303c", iris="#5f8fb0", shoe="#a03050"),
    dict(name="Zoe", sex="f", skin="#6b4029", hair="#1a1210", style="curls", shape="hourglass", glasses="round", frame="#e0a92e", shirt="#7e57c2", bottom="#e8e2d2", accent="#f0c03a", pattern="stripes", iris="#2a1810", shoe="#7e57c2", smile=1.5, seed=5),
    dict(name="Ines", sex="f", eyeliner="#41212a", skin="#e8b98f", hair="#4a2c1c", style="waves", shape="slim", shirt="#f2c14e", bottom="#c0503a", accent="#c0503a", skirt=True, hem=.36, tights="#f2e6d6", belt="#3b2a22", iris="#4a3018", shoe="#c0503a", seed=3),
    dict(name="Karl", sex="m", skin="#f0c6aa", hair="#4a2f1e", style="crop", glasses="square", frame="#4a4a50", shirt="#f0ead8", bottom="#43506b", accent="#8c3b3b", pattern="vest", tie="tie", wide=1.03, nose=1.15, brow=1.05, iris="#54708a"),
    dict(name="Theo", sex="m", skin="#f3cdb0", hair="#a34a22", style="curls", glasses="round", frame="#22222a", shirt="#6fae8f", bottom="#3c4256", accent="#f0f0e8", pattern="stripes", iris="#4d7a4a", smile=1.3, seed=11),
    dict(name="Omar", sex="m", skin="#c08a5e", hair="#1b1512", style="sidepart", glasses="square", frame="#2a2a30", shirt="#e9eef5", bottom="#55432f", accent="#2f6f9f", tie="tie", nose=1.3, brow=1.3, iris="#3a2414", wide=1.05),
    dict(name="Finn", sex="m", skin="#f7d8c0", hair="#e2bd6a", style="sidepart", glasses="round", frame="#8a8f98", shirt="#bcd7ea", bottom="#3b3f4c", accent="#d98a2b", tie="bow", coat="#f6f7f5", iris="#5b8fb5", smile=1.2),
    dict(name="Sam", sex="m", skin="#5d3a26", hair="#120d0c", style="curls", glasses="square", frame="#c23b3b", shirt="#f0a33a", bottom="#2f3d52", accent="#2f3d52", iris="#24140c", smile=1.5, wide=.96, seed=8),
    dict(name="Yuki", sex="m", skin="#f1cfa6", hair="#17161a", style="sidepart", glasses="round", frame="#1c1c22", shirt="#59728f", bottom="#d8cdb8", accent="#e8e4da", pattern="vest", iris="#2b1b12", wide=.94),
]



# They live in the villages: hats against the sun, checked shirts, dungarees and aprons. Years before anybody gets grey.
VILLAGERS = [
    dict(name="Greta", sex="f", skin="#f4d0b4", hair="#c98a3a", style="braid", shape="curvy", shirt="#f4f1e6", bottom="#3d6b8f", accent="#c0392b", skirt=True, hem=.24, apron="#f5f2ea", tights="#f2e6d6", belt="#c0392b", hat="straw", iris="#4d7a4a", shoe="#6b3a2a", smile=1.4),
    dict(name="Lotte", sex="f", skin="#f7dac6", hair="#e6c27a", style="ponytail", shape="slim", glasses="round", frame="#c0503a", shirt="#d9534f", bottom="#35507a", accent="#f7ead0", pattern="checks", dungarees=True, iris="#3f6f9c", shoe="#5a3a22", smile=1.3),
    dict(name="Wilma", sex="f", skin="#efc3a2", hair="#7a3218", style="waves", shape="hourglass", shirt="#e9b949", bottom="#6d4a2f", accent="#ffffff", skirt=True, hem=.26, apron="#d7e3d0", tights="#4a3a32", belt="#3b2a22", iris="#5a3a22", shoe="#3b2a22", smile=1.2, seed=9),
    dict(name="Anouk", sex="f", skin="#d9a878", hair="#1d1816", style="waist", shape="slim", shirt="#7fa65a", bottom="#e8dcc0", accent="#e36b5a", pattern="stripes", hat="straw", band="#3a6ea5", iris="#2a1810", shoe="#a3602c", smile=1.5),
    dict(name="Freya", sex="f", eyeliner="#34232b", skin="#f6d6c0", hair="#f0d58a", style="waist", shape="curvy", shirt="#5b7fb8", bottom="#8c2f39", accent="#f0c03a", skirt=True, hem=.22, tights="#2f2a38", belt="#f0c03a", iris="#5f8fb0", shoe="#2a2a30", smile=1.1),
    dict(name="Imani", sex="f", eyeliner="#211522", skin="#6b4029", hair="#120d0c", style="curls", shape="hourglass", shirt="#f08a3c", bottom="#2f6f73", accent="#ffe08a", pattern="checks", skirt=True, hem=.28, apron="#f7ead0", tights="#3a2a24", belt="#ffe08a", iris="#24140c", shoe="#f0a33a", smile=1.6, seed=14),
    dict(name="Carmen", sex="f", skin="#c98f62", hair="#2a1c14", style="braid", shape="curvy", glasses="cat", frame="#2f7f6f", shirt="#c23b6b", bottom="#43506b", accent="#f4f4f0", dungarees=True, hat="straw", band="#c23b6b", iris="#3a2414", shoe="#7a3b3b", smile=1.3),
    dict(name="Jasper", sex="m", skin="#f3cdb0", hair="#8c5a30", style="tousled", shirt="#b8433a", bottom="#35507a", accent="#f3e6cf", pattern="checks", dungarees=True, hat="straw", band="#2f5f3f", wide=1.12, nose=1.2, iris="#4d7a4a", shoe="#4a2f1e", smile=1.4),
    dict(name="Pablo", sex="m", skin="#c08a5e", hair="#1b1512", style="sidepart", shirt="#f4f1e6", bottom="#6d4a2f", accent="#7a4a2d", pattern="vest", hat="straw", band="#8c2f39", nose=1.3, brow=1.3, iris="#3a2414", shoe="#3a2a20", smile=1.3),
    dict(name="Samir", sex="m", skin="#a8714a", hair="#15100f", style="curls", glasses="square", frame="#2a2a30", shirt="#4f8f6a", bottom="#d8cdb8", accent="#e8f0d8", pattern="checks", iris="#2a1810", shoe="#7a4a2d", smile=1.2, seed=6),
    dict(name="Gus", sex="m", skin="#f0c6aa", hair="#b5482a", style="crop", shirt="#e0a23a", bottom="#2f3d52", accent="#8c5a22", dungarees=True, hat="cap", hat_colour="#7d8a5a", wide=1.24, nose=1.35, brow=1.2, iris="#54708a", shoe="#3a2a20", smile=1.5),
    dict(name="Nils", sex="m", skin="#f7d8c0", hair="#e2bd6a", style="swept", glasses="round", frame="#5a4632", shirt="#7a99b8", bottom="#55432f", accent="#f4efe0", pattern="stripes", hat=None, wide=.95, iris="#5b8fb5", shoe="#5a3a22", smile=1.1),
    dict(name="Otis", sex="m", skin="#5d3a26", hair="#120d0c", style="crop", shirt="#d8d0c0", bottom="#3f5f4a", accent="#c0503a", pattern="checks", hat="cap", hat_colour="#5a4632", wide=1.08, nose=1.2, iris="#24140c", shoe="#2a2a30", smile=1.5),
    dict(name="Toni", sex="m", skin="#e8b98f", hair="#4a2c1c", style="tousled", shirt="#efe7d3", bottom="#7a3b3b", accent="#3d6b8f", dungarees=True, wide=1.0, nose=1.1, iris="#5a3a22", shoe="#4a2f1e", smile=1.6, seed=4),
]


# The same people where it is cold: what is different then.
WINTER = {
    # White, black, ginger, pink and light blue. Everybody has one colour, a little lighter or darker from piece to piece.
    "Greta": dict(coat_colour="#f3f0ea", cover="round", hat_colour="#fdfbf7", collar="#fdfbf7", boot="fur", boots="#fdfbf7", mittens="#e6e0d6", bottom="#d9d4cb", trim="#fdfbf7"),
    "Lotte": dict(coat_colour="#f07a24", cover="flaps", hat_colour="#ff9238", collar="#ff9238", boot="warmers", boots="#c65a12", warmers="#ff9238", mittens="#e06a18", hem_of_coat=.40, flare=.060, bottom="#c65a12", trim="#ff9238"),
    "Wilma": dict(long=True, coat_colour="#25252c", cover="round", hat_colour="#3a3a44", collar="#3a3a44", boot="slim", boots="#1c1c22", mittens="#3a3a44", skirt=True, tights="#1c1c22", trim="#3a3a44"),
    "Anouk": dict(coat_colour="#98c9ec", cover="flaps", hat_colour="#b9dcf5", collar="#b9dcf5", boot="fur", boots="#b9dcf5", mittens="#7fb4dc", hem_of_coat=.38, flare=.080, bottom="#7ba9cc", trim="#b9dcf5"),
    "Freya": dict(coat_colour="#fbdde7", cover="pompom", hat_colour="#f3aac3", collar="#fdeaf0", boot="warmers", boots="#d98aa6", warmers="#fdeaf0", mittens="#f3aac3", hem_of_coat=.40, flare=.070, skirt=True, tights="#e6a9bd", trim="#fdeaf0"),
    "Imani": dict(long=True, coat_colour="#e87aa2", cover="round", hat_colour="#f8b0c8", collar="#f8b0c8", boot="slim", boots="#c65c84", mittens="#e87aa2", skirt=True, tights="#c65c84", trim="#f8b0c8"),
    "Carmen": dict(coat_colour="#dcebf6", cover="flaps", hat_colour="#eef6fc", collar="#eef6fc", boot="warmers", boots="#9dbad0", warmers="#eef6fc", mittens="#b7d2e6", hem_of_coat=.34, bottom="#a9c4d8", trim="#eef6fc"),
    "Jasper": dict(coat_colour="#b8433a", cover="hood", boots="#4a2f1e", mittens="#2a2a30", bottom="#2f3a52", trim="#d9c7a4"),
    "Pablo": dict(coat_colour="#4c5a3a", cover="hood", boots="#3a2a20", mittens="#8c5a22", bottom="#4a3a2a", trim="#c9b08a", hem_of_coat=.31),
    "Samir": dict(coat_colour="#2f5f8f", cover="pompom", hat_colour="#e0a23a", boots="#5a3a22", mittens="#e0a23a", scarf="#e0a23a", bottom="#3b3f4c", trim="#efe9dc"),
    "Gus": dict(coat_colour="#d98a2b", cover="hood", boots="#2a2a30", mittens="#2f3d52", bottom="#2f3d52", trim="#efe6d2"),
    "Nils": dict(coat_colour="#5d6672", cover="pompom", hat_colour="#3b414a", boots="#3b414a", mittens="#7a99b8", scarf="#7a99b8", bottom="#2b3038", trim="#c9d0d8"),
    "Otis": dict(coat_colour="#3f6f6a", cover="hood", boots="#2a2a30", mittens="#c0503a", bottom="#33383f", trim="#d8d0c0", hem_of_coat=.33),
    "Toni": dict(coat_colour="#6d3f6f", cover="hood", boots="#4a2f1e", mittens="#efe7d3", bottom="#3a3440", trim="#e6dccb"),
}


def dressed_for_winter(look, clothes=None):
    if clothes is None:
        clothes = WINTER[look['name']]
    plain = {key: value for key, value in look.items() if key not in ("hat", "skirt", "apron", "dungarees", "pattern", "coat", "hem", "belt", "band", "hat_colour")}
    if clothes["cover"] == "hood":
        plain["style"] = "crop"  # So that it fits under the hood.
    return {**plain, **clothes, "winter": True}


def more_people(count):
    """Others like them, put together at random but always the same."""
    names = ["Lena", "Hugo", "Amara", "Ben", "Sofia", "Igor", "Mei", "Leo", "Ruth", "Kofi", "Elsa", "Dan", "Aisha", "Paul", "Vera", "Raj", "Judy", "Tom", "Noor", "Max", "Rosa", "Emil"]
    pick = np.random.default_rng(12)
    any_of = lambda options: options[int(pick.integers(len(options)))]
    tones = [("#f6d6c0", ["#e0b45c", "#8c5a30", "#b5482a", "#2a1d18"]), ("#efc7a2", ["#5a3820", "#1d1816", "#a8743c"]), ("#d9a878", ["#2a1c14", "#17120f"]), ("#a8714a", ["#15100f", "#2a1a12"]), ("#6b4029", ["#120d0c", "#1c1412"])]
    cloth = ["#4f9d69", "#e36b5a", "#4f7fc4", "#f2c14e", "#8e5bb5", "#3bb5b0", "#d6457d", "#f0ead8", "#59728f", "#e08a3c", "#a8c256"]
    dark = ["#34456b", "#43506b", "#55432f", "#3b3f4c", "#5b3f8c", "#2f6f73", "#7a3b3b", "#d8cdb8"]
    out = []
    for k in range(count):
        fem = k % 2 == 0
        skin, hairs = tones[int(pick.integers(len(tones)))]
        shirt = any_of(cloth)
        look = dict(name=names[k], sex="f" if fem else "m", skin=skin, hair=any_of(hairs), shirt=shirt, bottom=any_of(dark),
                    accent=any_of([c for c in cloth if c != shirt]), iris=any_of(["#3f6f9c", "#5a3a22", "#4d7a4a", "#2a1810"]),
                    shoe=any_of(["#3a2a20", "#f0f0f0", "#7a2f3a", "#2a2a30"]), smile=float(pick.uniform(.8, 1.5)), seed=20 + k)
        if pick.random() < .75:
            look.update(glasses=any_of(["round", "square"] + (["cat"] if fem else [])), frame=any_of(["#1c1c22", "#c9a13b", "#a03050", "#3a6ea5", "#777b85"]))
        if fem:
            look.update(style=any_of(["waves", "braid", "waist", "ponytail", "curls"]), shape=any_of(list(SHAPES)))
            if pick.random() < .6:
                look.update(skirt=True, hem=float(pick.uniform(.26, .36)), tights=any_of(["#2f2a38", "#f2e6d6", "#4a3a4a"]), belt=any_of(["#2b2430", "#6b3a2a", "#f0f0e8"]))
        else:
            look.update(style=any_of(["sidepart", "sidepart", "curls", "crop"]), wide=float(pick.uniform(.93, 1.22)), nose=float(pick.uniform(1.0, 1.4)), brow=float(pick.uniform(.9, 1.3)))
            if pick.random() < .4:
                look.update(tie=any_of(["tie", "bow"]))
        if pick.random() < .25:
            look.update(coat="#f5f6f4")
        elif pick.random() < .45:
            look.update(pattern=any_of(["stripes", "vest"]) if not fem else "stripes")
        look.update({"Paul": dict(style="swept"), "Leo": dict(style="tousled"), "Raj": dict(style="tousled")}.get(look["name"], {}))
        out.append(look)
    return out


def in_thick_coat(pose, title, is_long=False):
    """Keep arms clear of the fur without widening the stance. Shorten strides in tight coats."""
    out = dict(pose)
    hanging = {"walk": (39, 39), "idle": (39, 39), "run": (36, 36), "wave": (0, 39), "look_up": (10, 39), "brace": (6, 16), "limp": (0, 12), "limp_idle": (0, 12), "get_up": (20, 20)}.get(title, (0, 0))
    for side, sign, more in (("L", 1, hanging[0]), ("R", -1, hanging[1])):
        out[f"upperarm{side}"] = [(Z, sign*more)] + out.get(f"upperarm{side}", [])
        if is_long:
            short = {"tumble": .24, "get_up": .24, "lie": .5}.get(title, .52)
            for bone in (f"thigh{side}", f"shin{side}", f"foot{side}"):
                out[bone] = [(axis, short*angle if axis == X or title == "tumble" else angle) for axis, angle in out.get(bone, [])]
    return out


def stance_angle(vertices):
    """Fit the stance to the finished shoes, which vary slightly after simplification."""
    shoes = vertices[vertices[:, 1] < .09, 0]
    gap = shoes[shoes > 0].min() - shoes[shoes < 0].max()
    # Skinning closes about another millimetre at the inner edge of the shoe.
    # Leave a hairline of clearance even as the feet pass during a run.
    leg = BONES["thighL"][1][1] - BONES["footL"][1][1]
    return np.degrees(np.arcsin(max(0.0, gap - .0015) / (2 * leg)))


def close_stance(pose, angle):
    """Bring regular shoes together without tilting the soles or changing the stride."""
    out = dict(pose)
    for side, inward in (("L", -angle), ("R", angle)):
        # Apply the lean after each forward swing, then cancel it at the next joint.
        # This keeps the lateral spacing even when one knee bends past the other.
        thigh, shin, foot = (bone + side for bone in ("thigh", "shin", "foot"))
        out[thigh] = pose.get(thigh, []) + [(Z, inward)]
        out[shin] = [(Z, -inward)] + pose.get(shin, []) + [(Z, inward)]
        out[foot] = [(Z, -inward)] + pose.get(foot, [])
    return out


def animation_clips(look, style, vertices):
    clips = {
        "walk": (0.9, [walk(k / 16, style) for k in range(17)]),
        "idle": (3.0, [breathe(k / 12) for k in range(13)]),
        "run": (0.6, [run(k / 16, style, look.get('drape'), look.get('braid_side'),
                         look.get('long_braid'), look.get('half_up'), look.get('loose_buns')) for k in range(17)]),
        "fall": (1.2, [fall(k / 8) for k in range(9)]),
        "wave": (1.6, [wave_(k / 16) for k in range(17)]),
        "cheer": (0.7, [cheer(k / 14) for k in range(15)]),
        "look_up": (3.0, [look_up(k / 12, look['style'] == 'ponytail', look.get('twins'),
                                 look.get('drape'), look.get('half_up'), look.get('long_half'),
                                 look.get('loose_buns')) for k in range(13)]),
        "brace": (0.5, [brace(k / 8) for k in range(9)]),
        "tumble": (0.8, [tumble(k / 12) for k in range(13)]),
        "lie": (2.4, [lie(k / 12) for k in range(13)]),
        "get_up": (1.3, [get_up(k / 16) for k in range(17)]),
        "limp": (1.3, [limp(k / 16) for k in range(17)]),
        "limp_idle": (3.0, [limp_idle(k / 12) for k in range(13)]),
    }
    if look.get("winter") and look.get("fur", look["sex"] == "f"):
        clips = {title: (duration, [(in_thick_coat(pose, title, look.get("long", False)), tuple(.24*x for x in lift) if look.get("long") and title == "get_up" else lift) for pose, lift in keys]) for title, (duration, keys) in clips.items()}
    elif look["sex"] == "f" and not look.get("winter"):
        angle = stance_angle(vertices)
        for title in ("idle", "walk", "run", "wave", "cheer", "look_up", "brace", "limp_idle", "limp"):
            duration, keys = clips[title]
            clips[title] = duration, [(close_stance(pose, angle), lift) for pose, lift in keys]
    return clips


# Not part of CAST, CROWD or VILLAGERS. Only the private preview requests these names.
ANIMAL_PREVIEW = [
    dict(name='Pippa', sex='f', animal='fox', skin='#f2bf98', hair='#c55b25',
         style='waves',
         shape='slim', iris='#307969', shirt='#fff1d5', pattern='stripes', accent='#288b82',
         bottom='#245967', belt='#803e2b', smile=1.1,
         boot='warmers', boots='#286665', warmers='#cdeae2'),
    dict(name='Rowan', sex='m', animal='fox', skin='#c98963', hair='#a04620', style='tousled',
         iris='#735022', glasses='round', frame='#462724', shirt='#f8e8c9', accent='#356096',
         pattern='vest', bottom='#3d465b', nose=1.05, smile=1.3, seed=14,
         boot='warmers', boots='#49342d', warmers='#f2dfbc'),
    dict(name='Shiori', sex='f', animal='fox', skin='#eaba98', hair='#e1e6f1',
         tail_colour='#fffdf8', tail_tip='#ccd6ee', style='waist',
         shape='slim', iris='#49519b', eyeliner='#372b42', shirt='#b6364e',
         pattern='checks', accent='#f7bab6', bottom='#35324e', belt='#512941',
         boot='warmers', boots='#822d45', warmers='#fff5ec', smile=1.15),
    dict(name='Aoi', sex='f', animal='fox', skin='#b77a52', hair='#6db6e5',
         tail_colour='#85cffa', tail_tip='#effaff', style='ponytail',
         shape='hourglass', iris='#24486d', glasses='round', frame='#203b64',
         shirt='#ffdb70', dungarees=True, accent='#f6b83b', bottom='#285481', belt='#243858',
         boot='warmers', boots='#20456c', warmers='#bcddff', smile=1.3),
    dict(name='Sakura', sex='f', animal='fox', skin='#f5d0b6', hair='#e685a9',
         tail_colour='#f795be', tail_tip='#fff0f6', style='braid',
         shape='curvy', iris='#744367', eyeliner='#56253c', shirt='#ffecdc',
         pattern='vest', accent='#903d6e', bottom='#573858', belt='#502941',
         boot='warmers', boots='#6a3251', warmers='#ffcadb', smile=1.2),
    dict(name='Haru', sex='m', animal='fox', skin='#db9c6a', hair='#a8bbc9',
         tail_colour='#f5faff', tail_tip='#afcfeb', style='swept', iris='#2e7483',
         shirt='#367875', pattern='stripes', accent='#fcdf9b', bottom='#313955',
         boot='warmers', boots='#28364b', warmers='#dbe8ec', smile=1.15),
    dict(name='Hana', sex='f', animal='fox', skin='#e6ac83', hair='#ba5024',
         tail_colour='#e47430', tail_tip='#fff4d4', style='braid',
         shape='hourglass', iris='#517d46', glasses='round', frame='#712d29',
         shirt='#f5d665', pattern='checks', accent='#dc6729', bottom='#3c5542', belt='#754129',
         boot='warmers', boots='#773821', warmers='#ffdfa0', smile=1.3, seed=35),
    dict(name='Rin', sex='f', animal='fox', skin='#8f5639', hair='#7eafdc',
         tail_colour='#8dccfa', tail_tip='#f0faff', style='curls',
         shape='curvy', iris='#465693', eyeliner='#291635', shirt='#f0f8ff',
         pattern='stripes', accent='#5a60b8', bottom='#28324f', belt='#353359',
         boot='warmers', boots='#344482', warmers='#bed6fc', smile=1.25, seed=27),
    dict(name='Kaede', sex='f', animal='fox', skin='#f5d2b3', hair='#893718',
         tail_colour='#bb4f1d', tail_tip='#fff0d6', style='waist',
         shape='slim', iris='#9a4a23', glasses='square', frame='#263c4d',
         shirt='#e5f0d7', pattern='vest', accent='#2f7259', bottom='#3d3b47', belt='#5c3820',
         boot='warmers', boots='#3a5347', warmers='#cfebd6', smile=.85, smirk=.3, seed=11),
    dict(name='Hina', sex='f', animal='fox', skin='#f2bd98', hair='#eba4b9',
         tail_colour='#ffa3bf', tail_tip='#fff6e6', style='ponytail',
         shape='slim', iris='#58869a', shirt='#ed7557', dungarees=True,
         accent='#d03453', bottom='#485984', belt='#473053',
         boot='warmers', boots='#9b375b', warmers='#ffe0d8', smile=1.4, seed=15),
    dict(name='Nao', sex='f', animal='fox', skin='#b97852', hair='#dfebf5',
         tail_colour='#fffdfd', tail_tip='#bdcde4', style='waves',
         shape='curvy', iris='#19837d', glasses='cat', frame='#26505d',
         shirt='#295570', pattern='checks', accent='#63bdc0', bottom='#233344', belt='#1c2831',
         boot='warmers', boots='#24506c', warmers='#ecfaff', smile=.98, seed=43),
    dict(name='Saki', sex='f', animal='fox', skin='#f3c7a8', hair='#5f92c7',
         tail_colour='#88c9fe', tail_tip='#e2f0ff', style='braid',
         shape='hourglass', iris='#477e88', eyeliner='#242339',
         shirt='#fcf1cb', pattern='vest', accent='#c74647', bottom='#3d4367', belt='#622832',
         boot='warmers', boots='#383959', warmers='#d9eaff', smile=1.18, seed=19),
    dict(name='Koharu', sex='f', animal='fox', skin='#d99a6e', hair='#e88337',
         tail_colour='#f38d42', tail_tip='#fff0d2', style='ponytail',
         shape='hourglass', iris='#467657', glasses='round', frame='#633d29',
         shirt='#1e826f', pattern='stripes', accent='#f4c960', bottom='#344746', belt='#70553a',
         boot='warmers', boots='#364e40', warmers='#ffe4bf', smile=1.25, seed=24),
    dict(name='Sumire', sex='f', animal='fox', skin='#693c2b', hair='#c96590',
         tail_colour='#f493b9', tail_tip='#ffeaf9', style='curls',
         shape='slim', iris='#804a70', glasses='cat', frame='#ffd288',
         shirt='#efd8ff', dungarees=True, accent='#ef97bd', bottom='#553e75', belt='#443046',
         boot='warmers', boots='#612f55', warmers='#efd6ff', smile=1.12, seed=39),
    dict(name='Mina', sex='f', animal='cat', skin='#edb68e', hair='#392c3e', style='waist',
         shape='slim', hair_length=.32, iris='#6e9b48', eyeliner='#211628',
         shirt='#e96374', bottom='#403650', accent='#ffe0b2', belt='#793e54',
         boot='warmers', boots='#613749', warmers='#ffe5cb', smile=1.2),
    dict(name='Kit', sex='m', animal='cat', skin='#ae7453', hair='#ab7545', style='sidepart',
         iris='#4b927a', shirt='#f5b84b', accent='#803b38', pattern='checks', bottom='#324963',
         boot='warmers', boots='#643b2e', warmers='#ffdf9f', smile=1.3, seed=13),
    dict(name='Yara', sex='f', animal='wolf', skin='#8e583c', hair='#464857', style='waves',
         shape='hourglass', hair_length=.17, glasses='round', frame='#bd8847', iris='#be8437',
         shirt='#88539b', accent='#eed7fb', pattern='stripes', bottom='#363854', belt='#492851',
         boot='warmers', boots='#422c4c', warmers='#eadcf9', smile=1.25, seed=3),
    dict(name='Bram', sex='m', animal='wolf', skin='#efc6a2', hair='#353842', style='swept',
         iris='#4e7fa6', brow=1.1, nose=1.1, wide=1.04, shirt='#e7ebdf', pattern='vest',
         accent='#2a7468', bottom='#343c49', tie='bow', boot='warmers', boots='#233d42',
         warmers='#c4d3d2', smile=.85, smirk=.4),
]
ANIMAL_WINTER = {
    'Pippa': dict(coat_colour='#72b9b4', hat_colour='#47948e', trim='#cdeae2', collar='#cdeae2',
                  cover='pompom', fitted_jacket=True, hem_of_coat=.546, front_fur=True, mittens='#388681'),
    'Rowan': dict(coat_colour='#324c78', hat_colour='#324c78', trim='#f2dfbc',
                  scarf='#cf512b', mittens='#b74928'),
    'Shiori': dict(coat_colour='#b53751', hat_colour='#a92647', trim='#fff0e7', collar='#fff0e7',
                   cover='pompom', fitted_jacket=True, hem_of_coat=.52, mittens='#942a47'),
    'Aoi': dict(coat_colour='#3065a4', hat_colour='#264772', trim='#bbdeff',
                mittens='#214673'),
    'Sakura': dict(coat_colour='#ce608a', hat_colour='#a64777', trim='#ffcadb', collar='#ffcadb',
                   cover='pompom', fitted_jacket=True, hem_of_coat=.55, front_fur=True, mittens='#a64777'),
    'Haru': dict(coat_colour='#387672', hat_colour='#193e51', trim='#dbe8ec',
                 scarf='#f7b548', mittens='#205459'),
    'Hana': dict(coat_colour='#cd6725', hat_colour='#ba451f', trim='#ffdfa0', collar='#ffdfa0',
                 cover='pompom', fitted_jacket=True, hem_of_coat=.55, mittens='#963822'),
    'Rin': dict(coat_colour='#5862b4', hat_colour='#485092', trim='#bed6fc', collar='#bed6fc',
                cover='pompom', fitted_jacket=True, hem_of_coat=.535, front_fur=True, mittens='#464b91'),
    'Kaede': dict(coat_colour='#316e53', hat_colour='#29563f', trim='#cfebd6',
                  mittens='#204833'),
    'Hina': dict(coat_colour='#ca5673', hat_colour='#9b375b', trim='#ffe0d8',
                 mittens='#863653'),
    'Nao': dict(coat_colour='#527b99', hat_colour='#365a73', trim='#ecfaff', collar='#ecfaff',
                cover='pompom', fitted_jacket=True, hem_of_coat=.53, mittens='#29465c'),
    'Saki': dict(coat_colour='#bd4956', hat_colour='#9b2c47', trim='#d9eaff', collar='#d9eaff',
                 cover='pompom', fitted_jacket=True, hem_of_coat=.54, front_fur=True, mittens='#88263f'),
    'Koharu': dict(coat_colour='#d29230', hat_colour='#bc6627', trim='#ffe4bf',
                   mittens='#763521'),
    'Sumire': dict(coat_colour='#7e559d', hat_colour='#674589', trim='#efd6ff', collar='#efd6ff',
                   cover='pompom', fitted_jacket=True, hem_of_coat=.535, mittens='#462966'),
    'Mina': dict(coat_colour='#c84962', hat_colour='#aa344d', trim='#ffe5cb', collar='#ffe5cb',
                 cover='pompom', fitted_jacket=True, hem_of_coat=.546, front_fur=True, mittens='#ac3b4b'),
    'Kit': dict(coat_colour='#d58c2d', hat_colour='#964326', trim='#ffdf9f',
                scarf='#9b3a34', mittens='#753c29'),
    'Yara': dict(coat_colour='#825e9f', hat_colour='#725494', trim='#eadcf9', collar='#eadcf9',
                 cover='pompom', fitted_jacket=True, hem_of_coat=.546, front_fur=True, mittens='#684479'),
    'Bram': dict(coat_colour='#22645b', hat_colour='#25494c', trim='#c4d3d2',
                 scarf='#d68837', mittens='#334455'),
}


FOX_WINTER_CUTS = ('quilted', 'buttoned', 'trimmed')


def fox_winter_cuts(winter):
    original = ('quilted' if not winter.get('fitted_jacket') else
                'trimmed' if winter.get('front_fur') else 'buttoned')
    return [original] + [cut for cut in FOX_WINTER_CUTS if cut != original]


def fox_coats(winter):
    """Keep the legacy 'quilted' key for the full fur coat in the rotation and on disk."""
    original = fox_winter_cuts(winter)[0]
    for cut in FOX_WINTER_CUTS:
        outfit = winter.copy()
        if cut == 'quilted':
            outfit.pop('fitted_jacket', None)
            outfit.pop('front_fur', None)
            outfit.update(fur=True, hem_of_coat=.455, flare=.055, collar=winter['trim'])
            if winter['name'] in ('Pippa', 'Sakura'):
                outfit['hat_colour'] = winter['coat_colour']
            if winter['name'] == 'Sakura':
                outfit['cover'] = 'round'
        else:
            hem = winter['hem_of_coat'] if cut == original else .545
            outfit.update(cover='pompom', fitted_jacket=True, hem_of_coat=hem,
                          front_fur=cut == 'trimmed', collar=winter['trim'])
        yield '' if cut == original else '_' + cut, outfit


def animate_animal(clips, species):
    """A travelling sway down the brush, with a smaller ear flick in the same loop."""
    for title, (_, keys) in clips.items():
        for i, (pose, _) in enumerate(keys):
            phase = 2*np.pi*i/(len(keys) - 1)
            moving = title in ('walk', 'run')
            for j, swing in enumerate(ANIMAL_SHAPES[species]['swing']):
                t = phase - j*.40
                pose[f'tail{j}'] = [(Y_, swing*(1 if moving else .55)*np.sin(t)),
                                    (X, 1.6*np.cos(2*t))]
            pose['earL'] = [(Z, -7*max(0., np.sin(phase))**6)]
            pose['earR'] = [(Z, 5*max(0., np.sin(phase - .6))**6)]


def make(task):
    look, style, suffix, triangles, file = task
    person = Person(**look, coarse=triangles < 10000, **({"suit": True} if suffix else {}))
    mesh = person.mesh(triangles)
    clips = animation_clips(look, style, mesh["v"])
    if look.get('animal'):
        animate_animal(clips, look['animal'])
    write_glb(file, person, mesh, clips)
    return f"{file} {len(mesh['f'])} triangles"


def write_eyes(folder, residents):
    """One fit per person, independent of clothes, hair and mesh simplification."""
    def vector(v):
        return 'Vector3(' + ', '.join(f'{x:.6f}' for x in v) + ')'

    lines = ['# Generated by generate_residents.py: centre from head joint, radii, open lid, skin, iris, gaze.',
             'const FIT := {']
    for look in residents:
        person = Person(**look)
        centre, radii, lid = person.eye
        lines.append(f'\t"{look["name"]}": [{vector(centre)}, {vector(radii)}, {lid}, '
                     f'Color("{look["skin"]}"), Color("{person.iris}"), {vector(person.gaze)}],')
    (folder / 'eyes.gd').write_text('\n'.join(lines) + '\n}\n', encoding='utf-8')


# V1. Keys are stable, including mirrored cuts. The first five are the original
# styles. A preview's wearer is not a village resident or part of the recipe.
WOMEN_PER_STYLE = 3
MALE_TARGETS = {'village': 50, 'fox': 19}
HAIRSTYLES = {
    'straight': dict(style='waist'),
    'waves': dict(style='waves'),
    'curls': dict(style='curls'),
    'braid': dict(style='braid'),
    'ponytail': dict(style='ponytail'),
    'twins_high': dict(style='ponytail', twins='high'),
    'twins_low': dict(style='ponytail', twins='low'),
    'rear_braids': dict(style='braid', twins='rear_braids'),
    'front_braids': dict(style='braid', twins='front_braids'),
    'front_braids_long': dict(style='braid', twins='front_braids_long'),
    'drape_straight': dict(style='waist', drape='straight'),
    'drape_waves': dict(style='waist', drape='waves'),
    'braid_left': dict(style='braid', braid_side=1),
    'braid_right': dict(style='braid', braid_side=-1),
    'braid_left_long': dict(style='braid', braid_side=1, long_braid=True),
    'braid_right_long': dict(style='braid', braid_side=-1, long_braid=True),
    'sweep_straight_left': dict(style='waist', drape='straight', sweep=1),
    'sweep_straight_right': dict(style='waist', drape='straight', sweep=-1),
    'sweep_waves_left': dict(style='waist', drape='waves', sweep=1),
    'sweep_waves_right': dict(style='waist', drape='waves', sweep=-1),
    'half_straight': dict(style='waist', half_up='straight', ribbon=False),
    'half_waves': dict(style='waist', half_up='waves', ribbon=True),
    'half_waves_long': dict(style='waist', half_up='waves', ribbon=True, long_half=True),
    'buns_straight': dict(style='waist', loose_buns='straight'),
    'buns_waves': dict(style='waist', loose_buns='waves'),
}


def hair_previews(look, gait, folder, triangles):
    for key, recipe in HAIRSTYLES.items():
        if len(recipe) == 1 or recipe['style'] != look['style']:
            continue
        file = folder / (look['name'].lower() + '_' + key + '.glb')
        yield {**look, **recipe}, gait, '', triangles, file


def village_slots(women_per_style=WOMEN_PER_STYLE):
    """Plan identities, never mesh copies. Legacy model keys stay valid for eye fits.

    A slot's ID is also its relative asset stem. Display names are assigned in
    Godot. The first coat is the unsuffixed winter file. Planned slots cannot
    enter a playable roster until their seasonal assets have been generated.
    """
    if not isinstance(women_per_style, int) or women_per_style < 1:
        raise ValueError('women_per_style must be a positive integer')
    foxes = [look for look in ANIMAL_PREVIEW if look['animal'] == 'fox']
    for pool, existing in [('village', VILLAGERS), ('fox', foxes)]:
        counts = dict.fromkeys(HAIRSTYLES, 0)
        men = 0
        for look in existing:
            key = look['name']
            hair = look['style']
            female = look['sex'] == 'f'
            if female:
                hair = 'straight' if hair == 'waist' else hair
                counts[hair] += 1
            else:
                men += 1
            coats = ['']
            if pool == 'fox' and female:
                coats = fox_winter_cuts(ANIMAL_WINTER[key])
            elif key in ('Lotte', 'Anouk'):
                coats = ['fluffy', 'short']
            elif key == 'Imani':
                coats = ['buttoned', 'fur']
            yield pool, key, look['sex'], hair, coats, True
        # Existing residents count towards their style minimum and are never removed.
        for hair, used in counts.items():
            for number in range(used + 1, women_per_style + 1):
                key = f'{pool}_f_{hair}_{number:02d}'
                coats = list(FOX_WINTER_CUTS) if pool == 'fox' else ['']
                yield pool, key, 'f', hair, coats, False
        for number in range(men + 1, MALE_TARGETS[pool] + 1):
            hair = male_template(number)['style']
            yield pool, f'{pool}_m_{number:03d}', 'm', hair, [''], False


# V2. The asset key is permanent; the village supplies a local first name later.
# A row is a coordinated shirt, bottom and contrast colour, not a complete look.
SUMMER_COLOURS = [
    ('#f6e5c6', '#245a60', '#b74438'), ('#31598e', '#ece2cd', '#f6c862'),
    ('#d56c44', '#354765', '#fff1ce'), ('#22786d', '#513834', '#f9da8c'),
    ('#f6d071', '#3c596e', '#ab413b'), ('#784d85', '#363448', '#edd6f3'),
    ('#cf4c6d', '#254465', '#fff0de'), ('#f7f4ec', '#6a383f', '#428964'),
    ('#4e8fb9', '#3e3853', '#f9e3ab'), ('#b5d6bb', '#335959', '#913d55'),
    ('#bb4352', '#353a43', '#ffd4a3'), ('#644484', '#dad6c0', '#f5c598'),
    ('#f3dcc2', '#354377', '#be6341'), ('#678745', '#542e44', '#ffe7bb'),
    ('#eda075', '#48394f', '#913854'), ('#f5f5e4', '#526449', '#275b96'),
]


def ordinary_women(women_per_style=WOMEN_PER_STYLE):
    """Additional warm-weather villagers, stable even if unrelated styles are added."""
    from zlib import crc32

    skins = ['#fae0cb', '#edbf99', '#dca370', '#b97b53', '#90563a', '#603c2e']
    colours = ['#211b21', '#553322', '#8d4a25', '#c05630', '#dab065', '#edd698', '#74353b', '#42302d']
    frames = ['#2a3245', '#98465d', '#22756e', '#b37838', '#564388', '#35302a']
    iris = ['#416886', '#694126', '#4b7051', '#4b3023', '#516370', '#2e2019']
    occupied = {}
    for look in VILLAGERS:
        if look['sex'] == 'f':
            key = 'straight' if look['style'] == 'waist' else look['style']
            occupied.setdefault(key, []).append(look)
    for pool, key, sex, hair, _, existing in village_slots(women_per_style):
        if pool != 'village' or sex != 'f' or existing:
            continue
        seed = crc32(key.encode('ascii'))
        rng = np.random.default_rng(seed)
        others = occupied.setdefault(hair, [])

        def different(field, choices):
            used = {other.get(field) for other in others}
            available = [value for value in choices if value not in used] or choices
            return available[int(rng.integers(len(available)))]

        shirt = different('shirt', [row[0] for row in SUMMER_COLOURS])
        _, bottom, accent = next(row for row in SUMMER_COLOURS if row[0] == shirt)
        look = dict(HAIRSTYLES[hair], name=key, sex='f', seed=seed,
                    skin=different('skin', skins), hair=different('hair', colours),
                    iris=different('iris', iris), shape=different('shape', list(SHAPES)),
                    shirt=shirt, bottom=bottom, accent=accent, frame=different('frame', frames),
                    shoe=different('shoe', ['#603c28', '#873a4a', '#293345', '#e4d8bc']),
                    wide=float(rng.uniform(.95, 1.05)), nose=float(rng.uniform(.80, 1.16)),
                    chin_width=float(rng.uniform(.91, 1.095)), smile=float(rng.uniform(.85, 1.55)),
                    smirk=float(rng.uniform(-.28, .28)), lid=float(rng.uniform(.47, .60)))
        eyewear = different('glasses', [None, None, 'round', 'cat', 'square'])
        if eyewear:
            look['glasses'] = eyewear
        if rng.random() < .65:
            look['eyeliner'] = '#291d29'
        # Keep long front sections clear of flared skirts. Choose other cuts
        # within a style before repeating a silhouette.
        free_front = not (look.get('drape') or look.get('braid_side') or look.get('twins') in FRONT_BRAIDS)
        cuts = ['trousers', 'dungarees', 'vest']
        if free_front:
            cuts.extend(['skirt', 'apron'])
        cut = different('summer_cut', cuts)
        look['summer_cut'] = cut
        if cut in ('skirt', 'apron'):
            look.update(skirt=True, hem=float(rng.uniform(.25, .35)), belt='#623b32',
                        tights=different('tights', ['#493746', '#303854', '#f1dec5']))
            if cut == 'apron':
                look['apron'] = '#f8ead5'
        if cut == 'dungarees':
            look['dungarees'] = True
        pattern = 'vest' if cut == 'vest' else different('pattern', [None, 'checks', 'stripes'])
        if pattern:
            look['pattern'] = pattern
        if hair in ('straight', 'waves', 'braid') and not any(other.get('hat') for other in others):
            look.update(hat='straw', band=accent)
        gait = dict(sway=float(rng.uniform(3.4, 5.3)), swing=int(rng.integers(20, 31)),
                    out=int(rng.integers(4, 9)), lean=float(rng.uniform(-1, 3)), nod=float(rng.uniform(-2, 2)))
        others.append(look)
        yield look, gait


# All male templates are existing, clean-shaven villagers. The new slots reuse
# the same face/hairstyle pair and vary the existing clothing and colour options.
MALE_MODELS = [look for look in VILLAGERS if look['sex'] == 'm']


def male_template(number):
    return MALE_MODELS[(number - 1) % len(MALE_MODELS)]


def ordinary_men():
    for number in range(len(MALE_MODELS) + 1, MALE_TARGETS['village'] + 1):
        base = male_template(number)
        group = (number - 1)//len(MALE_MODELS)
        look = dict(base, name=f'village_m_{number:03d}')
        # Preserve the existing facial geometry, hair cut, skin, iris and glasses.
        # Coordinate the already available shirt, vest and trouser combinations.
        shirt, bottom, accent = SUMMER_COLOURS[(5*number + group) % len(SUMMER_COLOURS)]
        look.update(shirt=shirt, bottom=bottom, accent=accent)
        if look.get('hat') == 'straw':
            look['band'] = accent
        elif look.get('hat') == 'cap':
            look['hat_colour'] = bottom
        if look.get('glasses'):
            look['frame'] = ['#3a363a', '#284963', '#704230', '#4b414e'][group % 4]
        look.pop('pattern', None)
        look.pop('dungarees', None)
        outfit = (number + group) % 5
        if outfit < 3:
            look['pattern'] = ('checks', 'stripes', 'vest')[outfit]
        if outfit >= 3:
            look['dungarees'] = True
            if outfit == 4:
                look['pattern'] = 'checks'
        yield look, STYLES[2*(number % 3)]


# Use the established winter palettes independently of summer clothing. The
# original colour is the main cloth; the other two are trim and accessories.
WINTER_COLOURS = [
    ('#4176a0', '#b6d9f5', '#356385'), ('#b84969', '#f9baca', '#943554'),
    ('#4c837f', '#c5ece3', '#315f60'), ('#d97a38', '#ffd2a1', '#aa4e24'),
    ('#74518f', '#e0c4f5', '#58366c'), ('#434452', '#868aa3', '#2d303e'),
    ('#d5e4f2', '#fcfaf4', '#7895b9'), ('#914659', '#ee9fba', '#703449'),
    ('#4e7062', '#afdbc4', '#354f48'), ('#4260a5', '#a9befa', '#303e78'),
]


def winter_partner(look):
    """A seasonal outfit is the same identity, never a second roster slot."""
    from zlib import crc32

    key = look['name']
    number = int(key.rsplit('_', 1)[1])
    if look['sex'] == 'm':
        template = male_template(number)
        clothes = WINTER[template['name']].copy()
        colour, trim, dark = WINTER_COLOURS[(number + number//7) % len(WINTER_COLOURS)]
        clothes.update(coat_colour=colour, trim=trim, bottom=dark, mittens=dark)
        if clothes['cover'] == 'pompom':
            clothes.update(hat_colour=dark, scarf=trim)
        return dressed_for_winter(look, clothes)

    family = key.rsplit('_', 1)[0]
    seed = crc32(family.encode('ascii'))
    colour, trim, dark = WINTER_COLOURS[(seed + 3*number) % len(WINTER_COLOURS)]
    # Keep a fitted coat under the hair that falls down the front. Rotate
    # full fur, ankle-length and short cuts among the other families.
    forward = look.get('drape') or look.get('braid_side') or look.get('twins') in FRONT_BRAIDS
    cut = (seed + number) % 3
    if forward and cut == 0:
        cut = 2
    cover = ('round', 'pompom', 'flaps')[(seed//3 + number) % 3]
    clothes = dict(cover=cover, coat_colour=colour, trim=trim, collar=trim,
                   hat_colour=colour, mittens=dark, bottom=dark, boots=dark,
                   boot='warmers', warmers=trim, hem_of_coat=.40, flare=.06)
    if cut == 1:
        clothes.update(long=True, boot='slim', skirt=True, tights=dark)
    elif cut == 2:
        clothes.update(fitted_jacket=True, hem_of_coat=.54)
    if cut:
        clothes['front_fur'] = (seed + number) % 2 == 0
    return dressed_for_winter(look, clothes)


# Hair, ear/brush coat and brush tip. Mix these independently of clothing and skin.
FOX_PALETTES = [
    ('#ac4622', '#d96425', '#fff2d8'), ('#e7edf6', '#fcfdff', '#b0c9e9'),
    ('#79bdf0', '#89d4fc', '#eefaff'), ('#dc7da6', '#f693bc', '#fff2f7'),
    ('#a889d3', '#b79ce6', '#f3eaff'), ('#8995ac', '#a1acc3', '#f6f9ff'),
    ('#241e2b', '#393041', '#faf3ff'), ('#efca90', '#ffe0a3', '#fff9e5'),
    ('#65bca8', '#89dcc8', '#ecfffa'), ('#efb644', '#ffd46b', '#fff9db'),
]


def fox_residents(women_per_style=WOMEN_PER_STYLE):
    """Additional V5 identities. Use V1 hair keys and existing clean-shaven men."""
    from zlib import crc32

    skins = ['#fae0cb', '#efc3a2', '#dba36b', '#b87850', '#90563a', '#633e2c']
    eyes = ['#4b7051', '#3f6f9c', '#694126', '#4e407a', '#293847', '#835622']
    frames = ['#2a3245', '#8d3456', '#216c66', '#b37838', '#564388', '#35302a']
    for pool, key, sex, hair, _, legacy in village_slots(women_per_style):
        if pool != 'fox' or legacy:
            continue
        family, rank = key.rsplit('_', 1)
        number = int(rank)
        seed = crc32(family.encode('ascii'))
        palette = (seed + number*3) % len(FOX_PALETTES)
        hair_colour, tail, tip = FOX_PALETTES[palette]
        shirt, bottom, accent = SUMMER_COLOURS[(seed//7 + number*5) % len(SUMMER_COLOURS)]
        coat, trim, dark = WINTER_COLOURS[(seed//17 + number*3) % len(WINTER_COLOURS)]
        if sex == 'f':
            rng = np.random.default_rng(crc32(key.encode('ascii')))
            look = dict(HAIRSTYLES[hair], shape=list(SHAPES)[(seed + number) % len(SHAPES)],
                        skin=skins[(seed//5 + 5*number) % len(skins)], iris=eyes[(seed//11 + number) % len(eyes)],
                        nose=float(rng.uniform(.80, 1.15)), chin_width=float(rng.uniform(.92, 1.08)),
                        smile=float(rng.uniform(.9, 1.5)), smirk=float(rng.uniform(-.22, .22)),
                        lid=float(rng.uniform(.48, .60)), eyeliner='#291d29')
            glasses = (None, 'round', None, 'square', 'cat')[(seed//2 + number) % 5]
            if glasses:
                look['glasses'] = glasses
            gait = dict(sway=float(rng.uniform(3.4, 5.3)), swing=int(rng.integers(20, 31)),
                        out=int(rng.integers(4, 9)), lean=float(rng.uniform(-1, 3)), nod=float(rng.uniform(-2, 2)))
        else:
            look = male_template(number).copy()
            for field in ('hat', 'hat_colour', 'band', 'dungarees', 'pattern'):
                look.pop(field, None)
            gait = STYLES[2*(number % 3)]
        look.update(name=key, sex=sex, animal='fox', seed=crc32(key.encode('ascii')),
                    hair=hair_colour, tail_colour=tail, ear_colour=tail, tail_tip=tip,
                    shirt=shirt, bottom=bottom, accent=accent, frame=frames[(seed//3 + number) % len(frames)],
                    boot='warmers', boots=dark, warmers=trim)
        cut = (seed//13 + number) % 4
        if cut == 3:
            look['dungarees'] = True
        else:
            look['pattern'] = ('vest', 'stripes', 'checks')[cut]
        winter = dict(look, winter=True, coat_colour=coat, hat_colour=dark, trim=trim,
                      mittens=dark, cover='pompom' if sex == 'f' else 'earband')
        if sex == 'm':
            winter['scarf'] = accent
        yield look, winter, gait


def parade_outfit(look, suited):
    """Classify the actual cut, even when the filename only says winter."""
    if suited:
        return 'Flight suit'
    if look.get('winter'):
        if look.get('long') or look.get('fitted_jacket'):
            length = 'Long' if look.get('long') else 'Short'
            return length + (' fur front' if look.get('front_fur') else ' buttoned')
        if look.get('fur', look['sex'] == 'f'):
            return 'Full fur'
        return 'Hooded parka' if look.get('cover') == 'hood' else 'Parka and cap'
    for field in ('coat', 'apron', 'dungarees', 'skirt'):
        if look.get(field):
            return field.capitalize()
    return look.get('pattern', 'Plain shirt').capitalize()


def parade_metadata(tasks, folder):
    # One metadata row per output. No textures or meshes needed for filtering.
    for look, _, suffix, _, file in tasks:
        hair = look['style']
        if suffix:
            hair = look.get('helmet_style', HELMET_STYLES.get(hair, hair))
        elif look['sex'] == 'f':
            matches = [key for key, recipe in HAIRSTYLES.items()
                       if all(look.get(field) == value for field, value in recipe.items())]
            if matches:
                hair = max(matches, key=lambda key: len(HAIRSTYLES[key]))
        yield file.relative_to(folder).as_posix(), dict(sex=look['sex'], hair=hair,
                                                        outfit=parade_outfit(look, suffix))


def write_village_catalogue(folder, women_per_style=WOMEN_PER_STYLE, tasks=None):
    """Small Godot index for roster selection, with no mesh loads or preloads."""
    lines = ['# Generated by generate_residents.py --catalogue-only. Do not edit by hand.',
             f'const WOMEN_PER_STYLE := {women_per_style}',
             'const HAIRSTYLES := ' + json.dumps(list(HAIRSTYLES)), '',
             '# Relative asset stem -> original model key, sex, hair, ordered winter cuts, availability.',
             'const RESIDENTS := {']
    seen = set()
    for pool, key, sex, hair, coats, ready in village_slots(women_per_style):
        identity = pool + '/' + key.lower()
        if identity in seen:
            raise ValueError(f'Duplicate village ID: {identity}')
        seen.add(identity)
        entry = dict(model=key, sex=sex, hair=hair, coats=coats, ready=True, summer_ready=True)
        lines.append(f'\t"{identity}": {json.dumps(entry)},')
    lines.extend(['}', '', '# Parade filters include the unassigned previews, not just village identities.',
                  'const OUTFITS := {'])
    if tasks is None:
        tasks = resident_tasks(folder, women_per_style)
    for path, metadata in parade_metadata(tasks, folder):
        lines.append(f'\t"{path}": {json.dumps(metadata)},')
    lines.append('}')
    folder.mkdir(parents=True, exist_ok=True)
    (folder / 'village_catalogue.gd').write_text('\n'.join(lines) + '\n', encoding='utf-8', newline='\n')


def resident_tasks(folder, women_per_style=WOMEN_PER_STYLE):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "crowd").mkdir(exist_ok=True)
    tasks = []
    for look, style in zip(CAST, STYLES):
        for suffix in ("", "_suit"):
            tasks.append((look, style, suffix, 21000 if look["sex"] == "f" and not suffix else 18000, folder / f"{look['name'].lower()}{suffix}.glb"))
        if look['name'] in ('Ada', 'Lin'):
            tasks.extend(hair_previews(look, style, folder, 21000))
    tasks.append((GUEST, {"sway": 1.6, "swing": 15, "lean": 1, "nod": -2}, "", 20000, folder / "braun.glb"))
    for number, look in enumerate(CROWD + more_people(22)):
        style = STYLES[number*2 % 6 + (1 if look["sex"] == "f" else 0)]
        # The first ones can be asked to fly.
        for suffix in ("", "_suit") if number < len(CROWD) else ("",):
            tasks.append((look, style, suffix, 4300 if look["sex"] == "f" and not suffix else 3600, folder / "crowd" / f"{look['name'].lower()}{suffix}.glb"))
        if look['name'] == 'Olga':
            tasks.extend(hair_previews(look, style, folder / 'crowd', 12000))
    (folder / "village").mkdir(exist_ok=True)
    for number, look in enumerate(VILLAGERS):
        style = STYLES[number*2 % 6 + (1 if look["sex"] == "f" else 0)]
        tasks.append((look, style, "", 4600 if look["sex"] == "f" else 3900, folder / "village" / f"{look['name'].lower()}.glb"))
        winter = dressed_for_winter(look)
        triangles = 9000 if look["sex"] == "f" else 6500
        stem = look['name'].lower() + '_winter'
        tasks.append((winter, style, "", triangles, folder / "village" / f"{stem}.glb"))
        if look['name'] in ('Lotte', 'Anouk'):
            short = dict(winter, fitted_jacket=True, hem_of_coat=.54, cover='pompom',
                         front_fur=look['name'] == 'Anouk')
            tasks.append((short, style, '', triangles, folder / 'village' / f'{stem}_short.glb'))
        if look['name'] == 'Imani':
            tasks.append(({**winter, 'front_fur': True}, style, "", triangles, folder / 'village' / f'{stem}_fur.glb'))
    for look, style in [*ordinary_women(women_per_style), *ordinary_men()]:
        # Keep extra detail for the woven locks while staying at village scale.
        budget = 6400 if look['style'] == 'braid' or look.get('half_up') else 5400
        if look['sex'] == 'm':
            budget = 3900
        tasks.append((look, style, '', budget, folder / 'village' / (look['name'] + '.glb')))
        cold_budget = 10000 if look['sex'] == 'f' else 6500
        tasks.append((winter_partner(look), style, '', cold_budget, folder / 'village' / (look['name'] + '_winter.glb')))
    for look in ANIMAL_PREVIEW:
        animal_folder = folder / look['animal']
        animal_folder.mkdir(exist_ok=True)
        style = STYLES[1 if look['sex'] == 'f' else 0]
        cover = 'pompom' if look['sex'] == 'f' else 'earband'
        winter = {**look, 'winter': True, 'cover': cover, **ANIMAL_WINTER[look['name']]}
        stem = look['name'].lower()
        tasks.append((look, style, '', 16000, animal_folder / f'{stem}.glb'))
        coats = fox_coats(winter) if look['animal'] == 'fox' and look['sex'] == 'f' else [('', winter)]
        for suffix, outfit in coats:
            file = animal_folder / f'{stem}_winter{suffix}.glb'
            tasks.append((outfit, style, '', 16000, file))
    for look, winter, gait in fox_residents(women_per_style):
        stem = folder / 'fox' / look['name']
        budget = 11000 if look['sex'] == 'f' else 9000
        tasks.append((look, gait, '', budget, stem.with_suffix('.glb')))
        coats = fox_coats(winter) if look['sex'] == 'f' else [('', winter)]
        for suffix, outfit in coats:
            file = stem.with_name(stem.name + '_winter' + suffix + '.glb')
            tasks.append((outfit, gait, '', budget, file))
    return tasks


def main():
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', nargs='?', type=Path, default=Path('residents'))
    parser.add_argument('names', nargs='*')
    parser.add_argument('--catalogue-only', action='store_true', help='Write the V1 roster without generating models')
    parser.add_argument('--women-per-style', type=int, default=WOMEN_PER_STYLE)
    parser.add_argument('--summer-women', action='store_true', help='Build only the additional V2 models')
    parser.add_argument('--ordinary-pairs', action='store_true', help='Build the V3 men and V4 winter partners')
    parser.add_argument('--fox-roster', action='store_true', help='Build only additional V5 fox outfits')
    args = parser.parse_args()
    folder = args.folder
    wanted = [name.lower() for name in args.names]
    tasks = resident_tasks(folder, args.women_per_style)
    if args.catalogue_only or not wanted:
        write_village_catalogue(folder, args.women_per_style, tasks)
    if args.catalogue_only:
        return
    # Include special guests, and keep everyone's eyes even when rebuilding just one model.
    residents = {}
    for look, *_ in tasks:
        residents.setdefault(look["name"], look)
    write_eyes(folder, residents.values())
    tasks = [task for task in tasks if not wanted or task[0]["name"].lower() in wanted]
    if args.summer_women:
        tasks = [task for task in tasks if task[0]['name'].startswith('village_f_') and not task[0].get('winter')]
    if args.ordinary_pairs:
        tasks = [task for task in tasks if task[0]['name'].startswith('village_m_') or
                 (task[0]['name'].startswith('village_f_') and task[0].get('winter'))]
    if args.fox_roster:
        tasks = [task for task in tasks if task[0]['name'].startswith('fox_')]
    with multiprocessing.Pool(6) as pool:
        for line in pool.imap(make, tasks):
            print(line)


if __name__ == "__main__":
    main()
