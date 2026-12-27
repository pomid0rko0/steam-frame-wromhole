"""Stereo where light is bent (tests/curved_check.gd): each eye's picture against rays this script
traces itself, independently of the shaders' method: the eye moved from the head along a geodesic
and its frame carried along (RK4), each pixel's ray integrated as a geodesic of the space in 3D
(RK4 in the curved zone, steps of STEP, the equations of docs/geometry.md, «Движение наблюдателя и
предметов»; out in the flat universes a straight line, one chord), however many times it goes round
the throat, up to RAY_MAX. In the throat's cylinder the space is a line times a sphere of radius
rho0, and a geodesic is uniform along l and along a great circle of the sphere: there a ray goes by
that closed form, in steps of STEP_CYL where it may meet a body (within the body's slab of l, and of
the angle round the throat the body spans) and in one jump to the next such place or the cylinder's
end elsewhere, so a ray goes round the throat thousands of times (the images converging next to the
line across it, seen from inside the cylinder); the balls and cubes as BallWorld defines them (chord
distance in R^4; the 4D box cut by the space), met by each step's chord of R^4; the floor where the
height r(l) n_z + lift goes through 0, on the cylinder by the closed form (cyl_floor).
Checks per eye:
  background: every pixel no body's colour is in or next to, against the colour its ray brings: the
    floor's lines and cells after the haze, or the sky and its sun, of the universe it ends in
    (Backdrop). At most MAX_WRONG of them may be more than MAX_COLOUR off. An eye with less than
    MIN_JUDGED of its background judged, or with background on less than MIN_BACKGROUND of the
    picture, fails: nobody looked at it;
  the check itself: the picture's background spoiled each way a wrong eye may look (spoiled: black,
    the other eye's, moved by a pixel, whole or a view of it) must fail that very check, every way,
    or the eye fails. An eye at a new place, a new look or a looser limit the check would be blind
    with shows here, not in the headset;
  bodies: in a band round each body's outline in the picture and inside it, the pixels whose ray
    meets a red ball or a green cube against the picture's red and green: at most MAX_FAR
    mismatches beyond MAX_EDGE px of the traced outline, and each body's image's centre within
    MAX_OFFSET px (where it is MIN_THICK samples across, and MIN_IMAGE of them in all: the slivers near the throat's
    photon sphere, a pixel or two thick, move by a pixel with the last digits of the eye's place,
    and the outline's check takes them; one such image at least); rays still going at RAY_MAX are
    left out, at most MAX_GOING of the picture, and so is a pixel whose ray a quarter of a pixel off
    its centre is;
  every image: on a grid of every GRID-th pixel, a traced body where the picture shows none within
    MAX_EDGE px counts as a mismatch too (an image the picture lacks);
  repeats: each pixel of that grid whose ray winds past half a turn to a body in the curved zone shows it
    in its share (Backdrop.mix), but MAX_THIN of them;
  a mismatch counts where the pixel is what the trace says at its centre all across (rays a quarter
    of a pixel off each way agree): where they don't, a body's edge crosses the pixel, and near the
    photon sphere images a pixel across or less come and go with a hair of the ray's direction;
    a ball's pixel where the trace has a cube in front (or a cube's where a ball) is the front
    body's pixel its image lacks, judged by that body's outline, when a ray a quarter of a pixel off
    its centre meets this kind next with the other kind taken out (near the photon sphere both kinds' images, thinner than a pixel,
    lie in one band, and a hair off the front one shows the one behind);
  and a body's pixel whose rays pass it by counts only if no ray within MAX_EDGE px meets that
    kind (thin: an image thinner than a pixel, a hundredth of one at a cube's corner on the eye's
    axis, which the rays near the pixel's centre miss and the rasterizer draws where a triangle
    covers its centre; the ray is sought by Newton's steps on how near rays come to that kind).
   python3 tools/compare/curved.py prefix [left|right]   (prefix.json, prefix_app_left.png, prefix_app_right.png;
                                                          an eye named: that eye alone)
Rendered with foveation (the json's fovea: each eye's g x, y, r0 and m, foveation.gd's warp), the
background, what is seen through the lens and the bodies in the curved zone come from a texture whose texel at r pixels
from g spans sqrt(1 + (m (r - r0))^2) pixels along r beyond r0 (fewer across), one within. The
background is worked out by the same texels. For the bodies MAX_EDGE, MAX_OFFSET and the grid's reach
are that many times the larger, and a body's pixel is right if the ray of a texel it mixes, or one a
quarter of a pixel off, meets that kind.
A texel of a body's image drawn by rays (docs/geometry.md) is the mean of the light its rays bring, so at
the body's edge, and all across an image thinner than the texel, it is part body, part background. A pixel
one of the checks above finds wrong is right if it is such a mix (Backdrop.mix): its colour what is behind
and the bodies' own colours, and nothing else, in the shares in which rays across the texels it takes meet
them (Backdrop.covered), within MAX_SHARE. A share those rays may miss, no more than FAINT, is right if
one of four times as many meets that kind.
With CURVED_DIFF=1 in the environment it continues after a wrong background or a missing image on
the grid to write prefix_diff_left.png, _right.png: the picture
dimmed, the traced bodies' pixels the picture lacks bright, the picture's the trace lacks dark, those
beyond MAX_EDGE yellow, the grid's lacking rays white, the background of another colour magenta."""
import json, os, re, sys
import numpy as np
from PIL import Image
from scipy import ndimage

MAX_EDGE = 2.0
MAX_FAR = 10
MAX_OFFSET = 0.5
BAND = 4
MIN_IMAGE = 30          # samples (pixels, under foveation texels): an image's centre is checked if it has this many
MIN_THICK = 2.0         # and where it is at least this many of them across
STEP = 0.05             # m: RK4 steps on the fillets (a chord strays 0.3 mm from the path), and
STEP_CYL = 0.1          # steps on the cylinder (0.4 mm); out in a flat universe a chord is exact
BLOCK = 16384           # rays traced at once: more than fit the core's cache take longer each
FAR = 1e7               # m: where a ray that passes the curved zone by ends if it meets nothing
RAY_MAX = 30000.0       # m along a ray at most (the cylinder's jumps make a long one cheap)
ALONG, SIDE = 16, 5     # rays across a texel, for the share of it a body takes, and lines of them side by side
FAINT = 0.1             # of a texel: an image they may all miss takes no more
DARK = 0.2              # of white: the light of a cube's dark edge with no sun on it
MAX_SHARE = 0.2         # a body's share of a texel off those rays': a ring's edge a fifth of a texel off
HALF = 0.35             # of a body's colour: a cube's dark edge is about half its own
MAX_MIXED = 0.3         # of the picture: no bodies are so many or so thin as to colour more pixels in part
MAX_THIN = 0.05         # of the grid's pixels in the repeats: one ray a texel leaves over half of them wrong
MAX_COLOUR = 3          # of 255, any channel: the GPU's float32 and the picture's 8 bits
MAX_WRONG = 0.002       # of the background: where a hair of the ray's direction decides (the photon
                        # sphere's rings, the sun's rim) a right eye has up to half of this, and the
                        # background moved by one pixel ten times this
MIN_JUDGED = 0.8        # of the background: with foveation the texels that show a body take the rest
MIN_BACKGROUND = 0.5    # of the picture
MIN_VIEW = 0.01         # of the picture: a view of the background as large is spoiled apart too
MIN_SHARE = 1e-3        # a texel's share of a pixel's colour from which it can show in 8 bits
HAIR = 2e-7             # rad: float32's last digits of a ray's direction at the eye, and how far off it may
SWING = 1e-3            # leave the zone by them, rad, before nothing tells which way is right
MAX_GOING = 5e-4        # of the picture
GRID = 4
THIN_STEPS = 8          # Newton's steps towards an image thinner than a pixel at most
THIN_H = 0.01           # px: the rays off a pixel's centre for the gradient of their gap
THIN_OVER = 1.1         # a step goes this much past where the gap's line crosses 0 (into the body)
THIN_GRID = 17          # rays across the reach's disc round a pixel to start Newton's steps from
THIN_STARTS = 3         # its nearest rays it starts from


def radius(l):
    """The profile's r(l) and its slope dr/dl."""
    al = np.abs(l)
    th = theta(al)
    return (np.where(al <= L, rho0 + R * (1 - np.cos(th)), al - L + Rout),
            np.sign(l) * np.where(al <= L, np.sin(th), 1.0))


def theta(al):
    return th0 + (np.minimum(np.maximum(al, Lc), L) - Lc) / R


def r_of(l):
    return radius(l)[0]


def w_of(l):
    al = np.abs(l)
    inner = np.where(al <= Lc, al, h - R + R * np.sin(theta(al)))
    return np.sign(l) * np.where(al <= L, inner, h)


def embed(l, n):
    return np.concatenate([r_of(l)[..., None] * n, w_of(l)[..., None]], -1)


def dot(a, b):
    return np.einsum('ij,ij->i', a, b)


def rhs(l, n, vl, v, *vecs):
    """The geodesic equations, and parallel transport of vecs U_l, u, ..."""
    r, slope = radius(l)
    k = slope / r
    vv = dot(v, v)
    out = [vl, v / r[:, None], k * vv, -(k * vl)[:, None] * v - (vv / r)[:, None] * n]
    for Ul, u in zip(vecs[::2], vecs[1::2]):
        uv = dot(u, v)
        out += [k * uv, -(k * Ul)[:, None] * v - (uv / r)[:, None] * n]
    return out


def rk4(state, h):
    """One step h (m) of the rays state: l, n, vl, v and the vectors they carry."""
    k1 = rhs(*state)
    k2 = rhs(*[x + h / 2 * d for x, d in zip(state, k1)])
    k3 = rhs(*[x + h / 2 * d for x, d in zip(state, k2)])
    k4 = rhs(*[x + h * d for x, d in zip(state, k3)])
    new = [x + h / 6 * (a + 2 * (b + c) + d) for x, a, b, c, d in zip(state, k1, k2, k3, k4)]
    new[1] /= np.linalg.norm(new[1], axis=-1, keepdims=True)
    new[3] -= dot(new[3], new[1])[:, None] * new[1]
    return new


def eye_of(e):
    """The eye in the curved space: the head moved along the geodesic of its play-space offset, the
    head's frame carried along; then the eye's camera axes (right, up, back) in that frame."""
    hd = D['head']
    l = np.array([hd['l']])
    n = np.array([hd['n']], float)
    f = [np.array(x, float) for x in hd['frame']]
    o = np.array(e['origin']) - np.array(hd['pos'])
    T = o[0] * f[0] + o[1] * f[1] + o[2] * f[2]
    dist = np.linalg.norm(T)
    vecs = [part for x in f for part in (np.array([x[0]]), np.array([x[1:]]))]
    if dist > 0:
        steps = 64
        state = [l, n, np.array([T[0] / dist]), np.array([T[1:] / dist])] + vecs
        for _ in range(steps):
            state = rk4(state, dist / steps)
        l, n, vecs = state[0], state[1], state[4:]
    F = [np.r_[Ul[0], u[0]] for Ul, u in zip(vecs[::2], vecs[1::2])]
    B = np.array(e['basis'], float)       # columns: the eye's right, up, back in the play space
    axes = [B[k][0] * F[0] + B[k][1] * F[1] + B[k][2] * F[2] for k in range(3)]
    return float(l[0]), n[0], axes


def pixel_rays(e, px, py):
    """Pixel (px, py)'s ray in the eye's view space (x right, y up, -z forward); row 0 on top."""
    lt, rt, bt, tp = e['frustum']
    x = lt + (rt - lt) * (px + 0.5) / W
    y = tp - (tp - bt) * (py + 0.5) / H
    d = np.c_[x, y, -np.ones_like(x)]
    return d / np.linalg.norm(d, axis=-1, keepdims=True)


def unit4(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


def normal4(C):
    """The space's normal at its point C (up to sign)."""
    x = C[:3]; rho = np.linalg.norm(x); a = abs(C[3]); sw = 1.0 if C[3] >= 0 else -1.0
    Ka = Lc - R * np.sin(th0)
    if rho >= Rout:
        return np.array([0, 0, 0, 1.0])
    if a <= Ka:
        return np.r_[x / rho, 0.0]
    q = np.array([rho - Rout, a - Ka]); q /= np.linalg.norm(q)
    return np.r_[-q[0] * x / rho, -q[1] * sw]


def load(scene):
    """One scene per process."""
    global D, FOVEA, rho0, h, R, lift, Lc, th0, L, Rout, W, H, BALLS, CUBES
    D = scene
    FOVEA = D.get('fovea') or None
    rho0, h, R = D['profile']
    lift = D['lift']
    Lc = max(h - R, 0.0)
    th0 = float(np.arcsin(max(1.0 - h / R, 0.0)))
    L = Lc + R * (np.pi / 2 - th0)
    Rout = rho0 + R
    W, H = D['size']
    BALLS = [(np.array(b['c'], float), b['r']) for b in D['balls']]
    CUBES = []
    for c in D['cubes']:
        C = np.array(c['c'], float); e1 = unit4(c['e1']); e2 = unit4(c['e2']); N = normal4(C)
        M = np.array([e1, e2, N])
        e3 = np.linalg.svd(M)[2][-1]          # orthogonal to the other three
        CUBES.append((C, np.array([e1, e2, e3, N]), c['half']))


def seg_ball(P0, P1, C, rad):
    """Where along the chord P0 -> P1 it first enters the ball (0..1), else 2."""
    d = P1 - P0
    q = P0 - C
    a = np.maximum(np.sum(d * d, -1), 1e-30)
    b = np.sum(q * d, -1)
    c = np.sum(q * q, -1) - rad * rad
    disc = b * b - a * c
    u = (-b - np.sqrt(np.maximum(disc, 0))) / a
    u = np.where(c <= 0, 0.0, u)
    return np.where((disc >= 0) & (u >= 0) & (u <= 1), u, 2.0)


def seg_box(P0, P1, C, Ax, half):
    """Where along the chord P0 -> P1 it first enters the 4D box (0..1), else 2."""
    o = (P0 - C) @ Ax.T
    d = (P1 - P0) @ Ax.T
    with np.errstate(divide='ignore', invalid='ignore'):
        t1 = (-half - o) / d
        t2 = (half - o) / d
    # along an axis it does not move: inside that slab for good, or never in it
    t1 = np.where(d == 0, np.where(np.abs(o) <= half, -np.inf, np.inf), t1)
    t2 = np.where(d == 0, np.where(np.abs(o) <= half, np.inf, np.inf), t2)
    tin = np.max(np.minimum(t1, t2), -1)
    tout = np.min(np.maximum(t1, t2), -1)
    u = np.maximum(tin, 0)
    return np.where((tin <= tout) & (u <= 1) & (tout >= 0), u, 2.0)


def gap_ball(P0, P1, C, rad):
    """How far outside the ball the chord P0 -> P1 comes nearest it (negative: in it)."""
    d = P1 - P0
    q = P0 - C
    u = np.clip(-np.sum(q * d, -1) / np.maximum(np.sum(d * d, -1), 1e-30), 0.0, 1.0)
    return np.linalg.norm(q + u[:, None] * d, axis=-1) - rad


def gap_box(P0, P1, C, Ax, half):
    """How far outside the 4D box the chord P0 -> P1 comes nearest it, in the box's own measure (the
    largest of its slabs' distances; negative: in it). Along the chord that measure is the largest
    of eight linear functions: its least on the chord is at an end or where two of them cross."""
    o = (P0 - C) @ Ax.T
    d = (P1 - P0) @ Ax.T
    c = np.concatenate([o, -o], -1)                   # [m, 8]: c + k u
    k = np.concatenate([d, -d], -1)
    with np.errstate(divide='ignore', invalid='ignore'):
        u = (c[:, None, :] - c[:, :, None]) / (k[:, :, None] - k[:, None, :])
    u = np.concatenate([u.reshape(len(c), -1), np.zeros((len(c), 1)), np.ones((len(c), 1))], -1)
    u = np.where(np.isfinite(u), np.clip(u, 0.0, 1.0), 0.0)
    g = np.max(c[:, None, :] + k[:, None, :] * u[:, :, None], -1)
    return g.min(-1) - half


def cyl_go(l, n, vl, v, hs):
    """Rays in the throat's cylinder moved hs along their geodesics, in closed form."""
    vt = np.linalg.norm(v, axis=-1)
    vh = v / np.maximum(vt, 1e-300)[:, None]
    a = (vt / rho0 * hs)[:, None]
    n2 = np.cos(a) * n + np.sin(a) * vh
    v2 = vt[:, None] * (np.cos(a) * vh - np.sin(a) * n)
    n2 /= np.linalg.norm(n2, axis=-1, keepdims=True)
    return [l + vl * hs, n2, vl, v2 - np.sum(v2 * n2, -1, keepdims=True) * n2]


def cyl_jump(l, n, vl, v, reach, left):
    """For rays in the throat's cylinder, how far each may go before it could meet a body (reach:
    [centre (R^4), chord distance its points keep within]) or leave the cylinder, at most left: 0
    where it may meet one at once (in a body's slab of l and its window of angle). On the cylinder a
    point is (rho0 n, l) in R^4, and a ray's n turns round a fixed great circle at |v| / rho0 a
    metre: a point within chord c of C has |l - C_w| < c, and its angle round the circle from C's
    direction in the circle's plane (A: C's distance from the centre in that plane) has a cosine at
    least (rho0^2 + |C_xyz|^2 - c^2) / (2 rho0 A)."""
    m = len(l)
    out = np.minimum(left, np.where(vl > 0, (Lc - l) / np.where(vl > 0, vl, 1.0),
                                    np.where(vl < 0, (-Lc - l) / np.where(vl < 0, vl, 1.0), np.inf)))
    vt = np.linalg.norm(v, axis=-1)
    vh = v / np.maximum(vt, 1e-300)[:, None]
    om = vt / rho0
    for C, c in reach:
        cx = C[:3]
        dl = l - C[3]
        inside = np.abs(dl) < c
        to_slab = np.where(dl < -c, np.where(vl > 0, (-c - dl) / np.where(vl > 0, vl, 1.0), np.inf),
                           np.where(dl > c, np.where(vl < 0, (c - dl) / np.where(vl < 0, vl, 1.0), np.inf), 0.0))
        a = n @ cx
        b = vh @ cx
        A = np.hypot(a, b)
        kap = (rho0 * rho0 + cx @ cx - c * c) / np.maximum(2 * rho0 * A, 1e-300)
        dlt = np.arccos(np.clip(kap, -1.0, 1.0))
        phi = np.arctan2(b, a)
        in_win = np.cos(phi) >= kap
        to_win = np.where(in_win, 0.0, np.where(om > 1e-12, np.mod(phi - dlt, 2 * np.pi) / np.maximum(om, 1e-300), np.inf))
        to_win = np.where(kap > 1.0, np.inf, to_win)      # its plane passes the body by
        t = np.where(inside, to_win, to_slab)
        out = np.minimum(out, t)
    return np.maximum(out, 0.0)


def cyl_floor(n, v):
    """How far a ray in the cylinder goes to the floor (inf: it stays over it), a single touching point
    counted: by the great circle it goes round, whose height is a sinusoid."""
    speed = np.linalg.norm(v, axis=1)
    vz = v[:, 2] / np.maximum(speed, 1e-300)
    z = n[:, 2]
    amp = np.minimum(np.hypot(z, vz), 1.0)
    c = -lift / np.maximum(rho0 * amp, 1e-300)
    angle = np.arctan2(vz, z) + np.arccos(np.clip(c, -1.0, 1.0))
    return np.where((np.abs(c) <= 1.0) & (speed > 0), rho0 * np.maximum(angle, 0.0) / np.maximum(speed, 1e-300), np.inf)


def flat_go(l, n, vl, v):
    """Rays out in a flat universe, each along its straight line to the curved zone or, passing it
    by, FAR out: the length, the state there, whether it passes by."""
    sg = np.sign(l)
    P = r_of(l)[:, None] * n
    d = (sg * vl)[:, None] * n + v
    b = np.sum(P * d, -1)
    disc = b * b - (np.sum(P * P, -1) - Rout * Rout)
    past = (b >= 0) | (disc <= 0)
    t = np.where(past, FAR, np.maximum(-b - np.sqrt(np.maximum(disc, 0)), 0.0))
    Q = P + t[:, None] * d
    r = np.linalg.norm(Q, axis=-1)
    n2 = Q / r[:, None]
    out = np.sum(d * n2, -1)
    return t, [sg * np.where(past, L + r - Rout, L - 1e-9), n2, sg * out, d - out[:, None] * n2], past


def trace(l0, n0, D4, smax=RAY_MAX, bodies=(1, 2), gap=0, turn=None):
    """Rays from (l0, n0) along unit tangent vectors D4 [m, 4]: what each meets first: 1 a ball,
    2 a cube, 3 the floor, 0 the sky, -1 still going at smax; the l, n of that place (the sky's: FAR
    out, so n is the ray's direction there) and the way to it. Only the
    body kinds in bodies are there. With gap a kind (1, 2), also how near each ray's steps come to
    a body of that kind on its way (gap_ball, gap_box: the least; negative where it meets one).
    Optional output turn[m]: unwrapped angle (rad) to the hit, including whole cylinder jumps."""
    m = D4.shape[0]
    if m > BLOCK:
        parts = [trace(l0, n0, D4[i:i + BLOCK], smax, bodies, gap, None if turn is None else turn[i:i + BLOCK])
                 for i in range(0, m, BLOCK)]
        return tuple(np.concatenate(x) for x in zip(*parts))
    kind = np.full(m, -1); hit_l = np.zeros(m); hit_n = np.zeros((m, 3)); way = np.zeros(m)
    g = np.full(m, np.inf)
    if turn is not None:
        turn.fill(0)
    solid = [(code, body, seg, off) for code, group, seg, off in ((1, BALLS, seg_ball, gap_ball), (2, CUBES, seg_box, gap_box))
             if code in bodies for body in group]
    reach = [(body[0], body[1] if code == 1 else 2.0 * body[2]) for code, body, _, _ in solid]
    # the rays still going: which, how far, where
    idx = np.arange(m)
    s = np.zeros(m)
    now = [np.full(m, l0), np.tile(n0, (m, 1)), D4[:, 0].copy(), D4[:, 1:].copy()]
    while len(idx):
        st = [x.copy() for x in now]
        hs = np.full(len(idx), STEP)
        al = np.abs(now[0])
        # in the cylinder: by the closed form, a step where a body may be met, else a jump to the
        # next such place (just short of it) or the cylinder's end
        cyl = al < Lc - 1e-6
        jumped, grounded = np.zeros((2, len(idx)), bool)
        if cyl.any():
            at = [x[cyl] for x in now]
            jmp = cyl_jump(*at, reach, smax - s[cyl])
            big = jmp > STEP_CYL
            hc = np.where(big, jmp * (1 - 1e-9) - 1e-6, np.minimum(STEP_CYL, np.maximum(cyl_jump(*at, [], np.inf), 1e-9)))
            floor_at = cyl_floor(at[1], at[3])
            hs[cyl] = np.minimum(np.maximum(hc, 1e-9), floor_at)
            grounded[cyl] = hs[cyl] == floor_at
            for x, y in zip(st, cyl_go(*at, hs[cyl])):
                x[cyl] = y
            jumped[cyl] = big
        # out in a flat universe light goes straight: one chord, exact however long, and the bodies
        # and the floor on it are met by it as by any step's
        flat = al >= L
        past = np.zeros(len(idx), bool)
        if flat.any():
            hs[flat], to, past[flat] = flat_go(*[x[flat] for x in now])
            for x, y in zip(st, to):
                x[flat] = y
        bent = ~(cyl | flat)
        if bent.any():
            for x, y in zip(st, rk4([x[bent] for x in now], STEP)):
                x[bent] = y
        # what the step meets first, how far along it (over 1: nothing). A jump goes nowhere near a
        # body, and in the cylinder a step ends on the floor
        best = np.full(len(idx), 2.0)
        what = np.zeros(len(idx), int)
        k = np.nonzero((~cyl | grounded) | (~jumped if solid else False))[0]
        P0 = embed(now[0][k], now[1][k])
        P1 = embed(st[0][k], st[1][k])
        for code, body, seg, off in solid if len(k) else ():
            u = seg(P0, P1, *body)
            first = u < best[k]
            what[k[first]] = code
            best[k[first]] = u[first]
            if gap == code:
                g[idx[k]] = np.minimum(g[idx[k]], off(P0, P1, *body))
        h0, h1 = P0[:, 2] + lift, P1[:, 2] + lift
        u = np.where((h0 > 0) & (h1 <= 0), h0 / np.where(h0 > h1, h0 - h1, 1.0), 2.0)
        u = np.where(cyl[k], np.where(grounded[k], 1.0, 2.0), u)
        first = u < best[k]
        what[k[first]] = 3
        best[k[first]] = u[first]
        # past the zone with nothing on its way: the sky
        best = np.where(past, np.minimum(best, 1.0), best)
        met = best[k] <= 1
        hit = k[met]
        f = best[hit]
        x = P0[met, :3] + f[:, None] * (P1[met, :3] - P0[met, :3])
        r = np.linalg.norm(x, axis=-1)
        x /= r[:, None]
        to = idx[hit]
        kind[to] = what[hit]
        hit_l[to] = np.where(flat[hit], np.sign(now[0][hit]) * (L + r - Rout), now[0][hit] + f * (st[0][hit] - now[0][hit]))
        hit_n[to] = x
        way[to] = s[hit] + f * hs[hit]
        if turn is not None:
            # A jump can span thousands of complete turns. Only the other steps can use the angle
            # between their ends: a chord's is less than half a turn.
            end = st[1].copy()
            end[hit] = x
            angle = np.linalg.norm(now[3], axis=1) * hs * np.minimum(best, 1.0) / rho0
            a, b = now[1][~cyl], end[~cyl]
            angle[~cyl] = np.arctan2(np.linalg.norm(np.cross(a, b), axis=1), dot(a, b))
            turn[idx] += angle
        s += hs
        on = (best > 1) & (s < smax)
        idx, s, now = idx[on], s[on], [x[on] for x in st]
    if gap:
        return kind, hit_l, hit_n, way, g
    return kind, hit_l, hit_n, way


def to_tangent(n0, d, axes):
    D4 = d[:, 0:1] * axes[0] + d[:, 1:2] * axes[1] + d[:, 2:3] * axes[2]
    u = D4[:, 1:] - np.sum(D4[:, 1:] * n0, -1, keepdims=True) * n0
    D4 = np.c_[D4[:, 0], u]
    return D4 / np.linalg.norm(D4, axis=-1, keepdims=True)


def look_numbers():
    """The worlds' colours (linear) and distances from look.gdshaderinc's constants: what they are
    is the picture's look, the same for both eyes. Everything done with them is worked out here."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../godot/shaders/look.gdshaderinc')
    with open(path) as f:
        text = re.sub(r'//[^\n]*', '', f.read())
    return {name: np.array([float(x) for x in re.findall(r'-?\d+\.\d*', value)])
            for name, value in re.findall(r'const\s+\w+\s+LOOK_(\w+)[^=;]*=([^;]*);', text)}


LOOK = look_numbers()


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def chart(l, x):
    """A direction or place of R^4's xyz in its universe's chart (B's mirrored in x)."""
    return np.c_[np.where(l < 0, -x[:, 0], x[:, 0]), x[:, 1:]]


def look_sky(l, d):
    """The sky's colour (linear) toward the chart direction d of l's universe."""
    A = (l > 0)[:, None]
    zenith, horizon, sun = (np.where(A, LOOK[k + '_A'], LOOK[k + '_B']) for k in ('ZENITH', 'HORIZON', 'SUN'))
    up = np.clip(d[:, 2:], 0.0, 1.0) ** 0.6
    cs = np.sum(d * sun, -1, keepdims=True)
    disc = smoothstep(LOOK['SUN_COS'] - 4e-5, LOOK['SUN_COS'] + 4e-5, cs)
    return (horizon + (zenith - horizon) * up + LOOK['SUN'] * 0.25 * np.maximum(cs, 0.0) ** 64) * (1 - disc) + LOOK['SUN'] * 1.2 * disc


def look_floor(l, way, q, fw, px):
    """The floor's colour (linear) at the place q of its pattern (R^4's x, y and h - |w| + 1/2: out in a
    flat universe the last is 1/2): a checker of metre cells averaged over the footprint fw, white
    lines between them, the haze, universe A's colours turning to B's through the throat. px: how
    many of the picture's pixels across what is coloured is (a texel of foveation's), over which the
    cells' edges are wider and the lines, a pixel wide, cover less."""
    wide = min(1.5, L)
    A = smoothstep(-wide, wide, l)[:, None]
    mix = lambda a, b: A * a + (1 - A) * b
    fw = np.maximum(fw, 1e-4)
    crowded = fw.max(-1, keepdims=True)
    # the mean of a square wave of period 2 over a box, along each axis: +1 on even cells
    box = fw * (1 + 0.5 * smoothstep(1.0, 2.0, px))[:, None]
    area = lambda x: np.abs(np.mod(x, 2.0) - 1.0)            # its integral, up to sign and a constant
    wave = (area(q - box / 2) - area(q + box / 2)) / box
    light = 0.5 - 0.5 * np.prod(wave, -1, keepdims=True) * (1 - smoothstep(0.35, 0.8, crowded))
    a, b = LOOK['FLOOR_A'].reshape(2, 3), LOOK['FLOOR_B'].reshape(2, 3)
    col = mix(a[1], b[1]) * (1 - light) + mix(a[0], b[0]) * light
    half = (LOOK['LINE'] / px)[:, None]
    line = np.clip(np.minimum(half + 0.5 - np.abs(q - np.round(q)) / fw, 2 * half), 0.0, 1.0)
    line = 0.75 * line.max(-1, keepdims=True) * (1 - smoothstep(0.15, 0.35, crowded))
    haze = 1 - np.exp(-way / LOOK['HAZE'])[:, None]
    return (col + (1 - col) * line) * (1 - haze) + mix(LOOK['HORIZON_A'], LOOK['HORIZON_B']) * haze


def srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return 255 * np.where(x <= 0.0031308, 12.92 * x, 1.055 * x ** (1 / 2.4) - 0.055)


class Backdrop:
    """What an eye must see where no body is: seen [H, W, 3], sRGB 0..255; ends [H, W]: its rays end.
    The picture is coloured at the centres of texels, its pixels or, with foveation, those of
    foveation's texture (docs/geometry.md): the place at q texels from g is r / F(r) q pixels from
    it, and a pixel takes the bilinear mix of the four texels round it. Each texel's colour is that
    of the ray through its centre, the floor's pattern filtered over the texel's own footprint: its
    ray's place on the floor against its neighbour's in the 2 x 2 square the GPU differentiates in."""

    def __init__(self, side_i):
        e = D['eyes'][side_i]
        self.l0, self.n0, self.axes = eye_of(e)
        gx, gy, r0, m = FOVEA[4 * side_i:4 * side_i + 4] if FOVEA else (0.0, 0.0, np.inf, 1.0)

        def forth(r):      # F
            return np.where(r > r0, r0 + np.arcsinh(m * np.maximum(r - r0, 0.0)) / m, r) if FOVEA else r
        # each axis: the texels from the picture's one end to the other and two more, by whole squares
        axis = []
        for g, size in ((gx, W), (gy, H)):
            first = int(np.floor(-forth(np.float64(g)))) - 2
            first -= (first + int(g)) % 2
            axis.append(np.arange(first, first + 2 * (int(np.ceil(forth(np.float64(size - g)) - first)) // 2 + 2)))
        qx, qy = np.meshgrid(axis[0] + 0.5, axis[1] + 0.5)
        F = np.hypot(qx, qy)
        t = m * np.maximum(F - r0, 0.0)
        self.along = np.cosh(t)
        across = np.where(F > r0, (r0 + np.sinh(t) / m) / F, 1.0) if FOVEA else np.ones_like(F)
        along = np.cosh(t)
        self.px, self.py = gx + across * qx - 0.5, gy + across * qy - 0.5      # as pixel_rays has them
        # the texture's corners lie far outside the picture: no pixel there
        rim = 4 * along
        used = (self.px > -rim) & (self.px < W + rim) & (self.py > -rim) & (self.py < H + rim)
        shape = used.shape
        self.rays = to_tangent(self.n0, pixel_rays(e, self.px.ravel(), self.py.ravel()), self.axes)
        # the place in the picture, as pixel_rays has it, at so many texels from g
        def place(qx, qy):
            F = np.hypot(qx, qy)
            k = np.where(F > r0, (r0 + np.sinh(m * np.maximum(F - r0, 0.0)) / m) / np.maximum(F, 1e-9), 1.0) if FOVEA else 1.0
            return gx + k * qx - 0.5, gy + k * qy - 0.5
        self.eye, self.place, self.q = e, place, (qx.ravel(), qy.ravel())
        kind = np.full(F.size, -1); l = np.ones(F.size); n = np.zeros((F.size, 3)); way = np.zeros(F.size)
        u = np.nonzero(used.ravel())[0]
        kind[u], l[u], n[u], way[u] = trace(self.l0, self.n0, self.rays[u], bodies=())
        q = np.c_[r_of(l)[:, None] * n[:, :2], h - np.abs(w_of(l)) + 0.5].reshape(shape + (3,))
        fw = (np.abs(np.repeat(q[:, 1::2] - q[:, 0::2], 2, 1)) + np.abs(np.repeat(q[1::2] - q[0::2], 2, 0))).reshape(-1, 3)
        col = np.where((kind == 3)[:, None], look_floor(l, way, q.reshape(-1, 3), fw, np.sqrt(along * across).ravel()),
                       look_sky(l, chart(l, n)))
        self.col = np.minimum(col, 1.0)
        # each pixel's place among the texels, and its four
        X, Y = np.meshgrid(np.arange(W) + 0.5 - gx, np.arange(H) + 0.5 - gy)
        r = np.hypot(X, Y)
        k = np.where(r > r0, forth(r) / np.maximum(r, 1e-9), 1.0)
        x, y = X * k - 0.5 - axis[0][0], Y * k - 0.5 - axis[1][0]
        ix, iy = np.floor(x).astype(int), np.floor(y).astype(int)
        x -= ix; y -= iy
        self.four = [((iy + j) * shape[1] + ix + i, (x if i else 1 - x) * (y if j else 1 - y)) for j in (0, 1) for i in (0, 1)]
        # a texel is a finished pixel: what is brighter than white is white before it is mixed
        self.seen = srgb(sum(w[..., None] * np.minimum(col[at], 1.0) for at, w in self.four))
        # A ray that winds round the throat for long leaves it where the last digits of its launch say: the
        # GPU's as rightly as this one. No colour is expected there
        across_ = np.linalg.norm(self.rays[u, 1:], axis=1, keepdims=True)
        turned = np.c_[-across_, self.rays[u, :1] * self.rays[u, 1:] / np.maximum(across_, 1e-12)]
        ill = np.zeros(F.size, bool)
        for hair in (-HAIR, HAIR):
            kind_, l_, n_, _ = trace(self.l0, self.n0, self.rays[u] + hair * turned, bodies=())
            ill[u] |= (kind_ != kind[u]) | (l_ * l[u] < 0) | (np.linalg.norm(n_ - n[u], axis=1) > SWING)
        self.ends = self.share((kind < 0) | ill) <= MIN_SHARE
        self.views = {f'{what} of {name}': self.share((kind == k) & ((l > 0) == (name == 'A'))) > 0.5
                      for name in 'AB' for what, k in (('sky', 0), ('floor', 3))}

    def share(self, texels):
        """How much of each pixel's colour comes from these texels, 0..1."""
        return sum(w * texels[at] for at, w in self.four)

    def texels(self, pixels):
        """The texels these pixels mix."""
        return np.unique(np.concatenate([at[pixels & (w > MIN_SHARE)] for at, w in self.four]))

    def covered(self, at, along=ALONG):
        """The least and the greatest share of texels at that balls take, and that cubes do: along SIDE lines
        side by side across a texel, each by along rays from edge to edge the way its ray's angle with the
        eye's own axis grows. The images are rings round it, or arcs of them, and foveation.gdshaderinc
        works out the share along one such line."""
        n = len(at)
        qx, qy = self.q[0][at], self.q[1][at]
        def rays(dx, dy):
            x, y = self.place(qx + dx, qy + dy)
            return to_tangent(self.n0, pixel_rays(self.eye, x.ravel(), y.ravel()), self.axes)
        angle = [np.arccos(np.clip(rays(*d)[:, 0], -1, 1)) for d in ((0.5, 0), (-0.5, 0), (0, 0.5), (0, -0.5))]
        g = np.stack([angle[0] - angle[1], angle[2] - angle[3]])
        g /= np.maximum(np.hypot(*g), 1e-12)
        u, v = [a.ravel()[:, None] for a in np.meshgrid((np.arange(along) + 0.5) / along - 0.5, np.linspace(-0.5, 0.5, SIDE))]
        # all of them at once: a trace takes as long as its longest ray
        kind = trace(self.l0, self.n0, rays(u * g[0] - v * g[1], u * g[1] + v * g[0]))[0].reshape(SIDE, along, n)
        lines = np.stack([(kind == k).mean(1) for k in (1, 2)])
        return lines.min(1), lines.max(1)

    def mix(self, img, pixels):
        """Which of these pixels are what is behind the bodies mixed with the bodies' own colours, in shares
        that covered allows each of their texels, within MAX_SHARE. The balls are red and the cubes green, of
        any light from DARK to where they are clipped."""
        out = np.zeros_like(pixels)
        ys, xs = np.nonzero(pixels)
        if len(xs) == 0:
            return out
        at = self.texels(pixels)
        lo, hi = np.zeros((2, 2, self.px.size))
        lo[:, at], hi[:, at] = self.covered(at)
        # half of a thin ring's share at least, a ray less: it may not go missing within MAX_SHARE
        lo, hi = np.maximum(np.maximum(lo - MAX_SHARE, (lo - 1 / ALONG) / 2), 0), np.where(hi > 0, np.minimum(hi + MAX_SHARE, 1), 0)
        seen = linear(img[ys, xs])
        four, weight = np.stack([i[ys, xs] for i, _ in self.four], 1), np.stack([w[ys, xs] for _, w in self.four], 1)
        def explained(j, hi):
            """Whether pixels j come out by the best shares of their four texels, and the light of the bodies there: one at a
            time to the least error, in turn; hi, the most each body may take of a texel"""
            c, w = self.col[four[j]], weight[j]
            err = seen[j] - (w[..., None] * c).sum(1)
            share, light = np.zeros((len(j), 4, 2)), np.ones((len(j), 4, 2))
            for _ in range(60):
                for t in range(4):
                    for k in (0, 1):
                        own = np.eye(3)[k]
                        a = w[:, t, None] * (light[:, t, k, None] * own - c[:, t])
                        was = share[:, t, k]
                        now = np.clip(was + dot(err, a) / np.maximum(dot(a, a), 1e-12), lo[k][four[j, t]],
                                      np.minimum(hi[k][four[j, t]], np.maximum(1 - share[:, t, 1 - k], lo[k][four[j, t]])))
                        err -= (now - was)[:, None] * a
                        share[:, t, k] = now
                        a, was = (w[:, t] * now)[:, None] * own, light[:, t, k]
                        now = np.clip(was + dot(err, a) / np.maximum(dot(a, a), 1e-12), DARK, 1)
                        err -= (now - was)[:, None] * a
                        light[:, t, k] = now
            return np.abs(srgb(seen[j] - err) - img[ys[j], xs[j]]).max(-1) <= 2 * MAX_COLOUR
        everyone = np.arange(len(xs))
        ok = explained(everyone, hi)
        # An image too thin for those rays colours a texel faintly: where that would do, some ray across the
        # texel must meet the body
        left = everyone[~ok]
        left = left[explained(left, np.where(hi == 0, FAINT, hi))]
        some = np.zeros_like(pixels)
        some[ys[left], xs[left]] = True
        more = self.texels(some)
        more = more[(hi[:, more] == 0).any(0)]
        some = self.covered(more, 4 * ALONG)[1] > 0
        for k in (0, 1):
            j = more[(hi[k, more] == 0) & some[k]]
            hi[k, j] = FAINT
        ok[left] = explained(left, hi)
        out[ys, xs] = ok
        return out

    def body(self, pixels, bodies=(1, 2), but=None):
        """The pixels that mix one of these pixels' texels whose ray meets a body of these kinds
        (but: and whose centre is not on these). Foveation's texture has bodies too
        (docs/geometry.md: those in the curved zone or seen through the lens), a texel's all over the
        pixels that mix it."""
        if not FOVEA or not pixels.any():
            return np.zeros_like(pixels)
        at = self.texels(pixels)
        met = np.zeros(self.px.size, bool)
        met[at] = np.isin(trace(self.l0, self.n0, self.rays[at], bodies=bodies)[0], bodies)
        if but is not None:
            x, y = (np.rint(q.ravel()[at]).astype(int) for q in (self.px, self.py))
            inside = (x >= 0) & (x < W) & (y >= 0) & (y < H)
            met[at[inside]] &= ~but[y[inside], x[inside]]
        return self.share(met) > MIN_SHARE


def linear(img):
    """The light of the picture's 0 to 255."""
    v = img / 255.0
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


def excess(col):
    """How much redder and greener than its other two channels."""
    return col[..., 0] - np.maximum(col[..., 1], col[..., 2]), col[..., 1] - np.maximum(col[..., 0], col[..., 2])


def body_masks(img):
    """Red balls and green cubes, including the dark edges and filtered colours."""
    red = (img[..., 0] - np.maximum(img[..., 1], img[..., 2])) > 60
    green = (img[..., 1] - np.maximum(img[..., 0], img[..., 2])) > 60
    return red, green


def open_background(img):
    """The pixels no body's colour is in or next to."""
    red, green = body_masks(img)
    return ~ndimage.binary_dilation(red | green)


def check_background(img, back, mixed, shared=None):
    """Every pixel of the background against back (a Backdrop), but those that show a body's texel
    (mixed) and those whose ray does not end: the share of another colour, whether it passes, a line
    to print, the pixels of another colour. shared: the pixels a body has a share of, which are no
    background (Backdrop.mix judged them)."""
    background = open_background(img)
    if shared is not None:
        background &= ~shared
    judged = background & ~mixed & back.ends
    off = judged & (np.abs(img - back.seen).max(-1) > MAX_COLOUR)
    n, of = int(judged.sum()), int(background.sum())
    wrong = off.sum() / max(n, 1)
    line = (f'background: {n} px checked ({100 * n / max(of, 1):.1f}% of it, {100 * n / (W * H):.0f}% of the picture), '
            f'{100 * wrong:.3f}% of another colour')
    return wrong, n >= MIN_JUDGED * of and n >= MIN_BACKGROUND * W * H and wrong <= MAX_WRONG, line, off


def spoiled(img, other, back):
    """The eye's picture with its background spoiled each way a wrong eye may look, its bodies
    left as they are: black and the other eye's, all of it and each view apart (the sky and the
    floor of each universe, straight and through the throat), and all of it moved by a pixel."""
    here = open_background(img)
    views = {'': here, **{' ' + name: here & seen for name, seen in back.views.items()}}
    for name, where in views.items():
        if name and where.sum() < MIN_VIEW * W * H:
            continue
        yield 'black' + name, np.where(where[..., None], 0, img)
        yield "the other eye's" + name, np.where((where & open_background(other))[..., None], other, img)
    for name, by, axis in (('right', 1, 1), ('left', -1, 1), ('down', 1, 0), ('up', -1, 0)):
        moved = np.roll(img, by, axis)
        yield 'a pixel ' + name, np.where((here & np.roll(here, by, axis))[..., None], moved, img)


def check_eye(pre, side_i, eye_name):
    names = ('left', 'right')
    img, other = (np.asarray(Image.open(f'{pre}_app_{name}.png').convert('RGB'), int)
                  for name in (eye_name, names[1 - names.index(eye_name)]))
    back = Backdrop(side_i)
    mixed = back.body(~open_background(img))
    shared = None
    _, ok, line, off = check_background(img, back, mixed)
    if not ok and off.sum() < MAX_MIXED * W * H:
        # a body too thin or too near its edge to colour its pixels as its own: not of the background, for
        # the spoiled eyes below either
        shared = back.mix(img, off)
        _, ok, line, off = check_background(img, back, mixed, shared)
    print(f'{eye_name}: eye l {back.l0:.3f} | {line}')
    # Nothing more to learn from this eye. With the wrong view, searching for a subpixel ring at
    # every displaced pixel can exhaust the CI timeout.
    if not ok and not os.environ.get('CURVED_DIFF'):
        return False
    # The check must notice a spoiled eye here and now, or its PASS says nothing: a limit loosened
    # too far, a view it does not look at.
    tried = {name: check_background(bad, back, mixed, shared)[:2] for name, bad in spoiled(img, other, back)}
    blind = [name for name, (_, passes) in tried.items() if passes]
    least = min(tried, key=lambda name: tried[name][0])
    print(f'{eye_name}, its background spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed')
          + f'; the least, {least}, {100 * tried[least][0]:.1f}% of another colour')
    line, same, centres = check_bodies(pre, side_i, eye_name, img, back, off)
    print(f'{eye_name}: {line}')
    return ok and not blind and same and centres > 0


def check_bodies(pre, side_i, eye_name, img, back, wrong_background):
    """The bodies' images in the picture against the traced ones: a line to print, whether they
    pass, how many images' centres were measured."""
    e = D['eyes'][side_i]
    l0, n0, axes = back.l0, back.n0, back.axes
    # the pixels with any of the bodies' colours, which only a body may give them, and those a body takes
    # half of, by their light: what its image must have, and what its outline runs round
    tint = body_masks(img)
    red, green = (now - then > HALF * (1 - then) for now, then in zip(excess(linear(img)), excess(linear(back.seen))))
    body = tint[0] | tint[1] | red | green
    # every image: rays on a coarse grid over the whole picture
    gy, gx = np.mgrid[0:H:GRID, 0:W:GRID]
    gy = gy.ravel(); gx = gx.ravel()
    turn = np.zeros(len(gx))
    gk, gl, _, _ = trace(l0, n0, to_tangent(n0, pixel_rays(e, gx.astype(float), gy.astype(float)), axes), turn=turn)
    # each pixel's texel size (foveation, FOVEA: along r, the larger), 1 without, and its share of it
    texel, share = np.ones((H, W)), np.ones((H, W))
    if FOVEA:
        fgx, fgy, fr0, fm = FOVEA[4 * side_i:4 * side_i + 4]
        r = np.hypot(np.arange(W)[None, :] + 0.5 - fgx, np.arange(H)[:, None] + 0.5 - fgy)
        t = fm * np.maximum(r - fr0, 0)
        texel = np.sqrt(1 + t ** 2)
        share = np.where(r > fr0, (fr0 + np.arcsinh(t) / fm) / np.maximum(r, 1), 1.0) / texel
    reach = int(np.ceil(MAX_EDGE * texel.max())) + 1
    near_red = ndimage.binary_dilation(red, iterations=reach)
    near_green = ndimage.binary_dilation(green, iterations=reach)
    def steady(xs, ys, kind, has, bodies=(1, 2)):
        """Whether pixels (xs, ys) are what the trace says at their centres all across: rays a quarter
        of a pixel from the centre each way meet the body kind (has) or don't (not has). Where they
        don't agree the body's edge crosses the pixel (near the photon sphere an image a pixel or
        less across, where a ray a hair off goes elsewhere), and either verdict is the pixel's; so
        where one of them is still going at RAY_MAX (it may yet meet a body)."""
        ok = np.ones(len(xs), bool)
        if len(xs) == 0:
            return ok
        for dx, dy in ((-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)):
            k, _, _, _ = trace(l0, n0, to_tangent(n0, pixel_rays(e, xs + dx, ys + dy), axes), bodies=bodies)
            ok &= ((k == kind) == has) & (k >= 0)
        return ok
    def thin(xs, ys, kind, reach, alone):
        """Whether a ray within reach px of pixels (xs, ys)'s centres meets a body of that kind
        first: an image thinner than a pixel, which the rays at the centre and a quarter off it all
        pass by. Sought by Newton's steps on how near a ray comes to the kind's bodies (trace's gap,
        its gradient across the picture by rays THIN_H px off), from the centre, then from the ray
        of a grid round it (THIN_GRID across the reach) that comes nearest (the nearest stretch of
        a ray jumps from one way round the throat to another, and with it the gap's gradient), until
        a ray meets one (and no body of the other kind in front, but where alone: there the other
        kind is in front, and its outline judges the pixel)."""
        def meets(j, x, y):
            k, _, _, _ = trace(l0, n0, to_tangent(n0, pixel_rays(e, x, y), axes))
            return (k == kind) | alone[j]

        def newton(j, x, y):
            ok = np.zeros(len(j), bool)
            x = x.copy(); y = y.copy()
            live = np.ones(len(j), bool)
            for _ in range(THIN_STEPS):
                i = np.nonzero(live)[0]
                if len(i) == 0:
                    break
                m = len(i)
                px = np.r_[x[i], x[i] + THIN_H, x[i]]; py = np.r_[y[i], y[i], y[i] + THIN_H]
                _, _, _, _, gp = trace(l0, n0, to_tangent(n0, pixel_rays(e, px, py), axes), bodies=(kind,), gap=kind)
                g0 = gp[:m]
                gx_, gy_ = (gp[m:2 * m] - g0) / THIN_H, (gp[2 * m:] - g0) / THIN_H
                met = g0 <= 0
                if met.any():
                    ok[i[met]] = meets(j[i[met]], x[i[met]], y[i[met]])
                    live[i[met]] = False
                gg = gx_ * gx_ + gy_ * gy_
                go = ~met & np.isfinite(g0) & (gg > 0)
                live[i[~met & ~go]] = False
                i = i[go]
                x[i] -= THIN_OVER * g0[go] * gx_[go] / gg[go]
                y[i] -= THIN_OVER * g0[go] * gy_[go] / gg[go]
                live[i[np.hypot(x[i] - xs[j[i]], y[i] - ys[j[i]]) > reach[j[i]]]] = False
            return ok
        everyone = np.arange(len(xs))
        found = newton(everyone, xs.astype(float), ys.astype(float))
        u = np.linspace(-1.0, 1.0, THIN_GRID)
        gu, gv = [a.ravel() for a in np.meshgrid(u, u)]
        disc = np.hypot(gu, gv) <= 1.0
        gu, gv = gu[disc], gv[disc]
        for j in np.nonzero(~found)[0]:
            px, py = xs[j] + reach[j] * gu, ys[j] + reach[j] * gv
            k, _, _, _, gp = trace(l0, n0, to_tangent(n0, pixel_rays(e, px, py), axes), bodies=(kind,), gap=kind)
            hit = np.nonzero(gp <= 0)[0]
            if len(hit) and meets(np.full(len(hit), j), px[hit], py[hit]).any():
                found[j] = True
                continue
            b = np.argsort(gp)[:THIN_STARTS]
            found[j] = newton(np.full(len(b), j), px[b], py[b]).any()
        return found
    lack = ((gk == 1) & ~near_red[gy, gx]) | ((gk == 2) & ~near_green[gy, gx])
    li = np.nonzero(lack)[0]
    lack[li] = steady(gx[li].astype(float), gy[li].astype(float), gk[li], True)
    li = np.nonzero(lack)[0]
    at_grid = np.zeros_like(red)
    at_grid[gy[li], gx[li]] = True
    lack[li] = back.ends[gy[li], gx[li]] & ~back.mix(img, at_grid)[gy[li], gx[li]]
    lacking = int(lack.sum())
    ok = lacking == 0
    line = f'{lacking} grid rays meet a body the picture lacks'
    # even one missing steady hit fails this eye: no need to look on
    if not ok and not os.environ.get('CURVED_DIFF'):
        return line, False, 0
    # The repeats, by rays that wind past half a turn, of the bodies in the zone, thin and many. However near
    # an outline, each such pixel shows them in their shares: one ray a texel shows a thin ring as dashes
    far_round = np.isin(gk, (1, 2)) & (turn > np.pi) & (np.abs(gl) < L) & back.ends[gy, gx]
    repeats = np.zeros_like(red)
    repeats[gy[far_round], gx[far_round]] = True
    wrong_share = repeats & ~back.mix(img, repeats)
    line += f', {int(wrong_share.sum())} of {int(repeats.sum())} in repeats of a wrong share'
    ok &= wrong_share.sum() <= max(MAX_THIN * repeats.sum(), 2)
    # the bodies: a band round the picture's outlines and the grid's traced bodies, and inside
    seed = body.copy()
    seed[gy[gk == 1], gx[gk == 1]] = True
    seed[gy[gk == 2], gx[gk == 2]] = True
    region = ndimage.binary_dilation(seed, iterations=BAND + GRID)
    ys, xs = np.nonzero(region)
    d = pixel_rays(e, xs.astype(float), ys.astype(float))
    kind, _, _, _ = trace(l0, n0, to_tangent(n0, d, axes))
    known = np.ones_like(red)
    known[ys, xs] = kind >= 0
    ref_red = np.zeros_like(red); ref_green = np.zeros_like(green)
    ref_red[ys, xs] = kind == 1; ref_green[ys, xs] = kind == 2
    going = int((~known).sum())
    line += f', {going} rays still going'
    ok &= going <= MAX_GOING * W * H
    far_all = np.zeros_like(red)
    centres = 0
    for name, half, A, Rf, code, group in (('balls', red, red | tint[0], ref_red, 1, BALLS),
                                           ('cubes', green, green | tint[1], ref_green, 2, CUBES)):
        mis = np.where(Rf, ~half, A) & region & known
        dist = ndimage.distance_transform_edt(~(Rf ^ ndimage.binary_erosion(Rf)))   # px to the traced outline
        # Pixels with the colour of an image thinner than a texel: foveation's texel whose ray meets
        # it shows it all over the pixels that mix it. (The other kind in front there may be a mesh,
        # drawn over the texture at its own pixels alone.) A texel on a traced image excuses nothing:
        # past that image's outline its colour is off.
        spread = mis & A & back.body(mis & A, (code,), but=Rf)
        far = mis & (dist > MAX_EDGE * texel) & ~spread
        fy, fx = np.nonzero(far)
        far[fy, fx] = steady(fx.astype(float), fy.astype(float), np.full(len(fx), code), Rf[fy, fx])
        # the picture's body where the other kind is in front: its pixel the other kind's image
        # lacks, judged by that kind's outline; this kind's own only if no ray of the pixel meets it
        # without the other kind there
        other = (ref_green if code == 1 else ref_red)
        fy, fx = np.nonzero(far & A & other)
        far[fy, fx] = steady(fx.astype(float), fy.astype(float), np.full(len(fx), code), False, bodies=(code,))
        # the picture's body where the rays pass by: its image may be thinner than a pixel
        fy, fx = np.nonzero(far & A & ~Rf)
        far[fy, fx] = ~thin(fx, fy, code, MAX_EDGE * texel[fy, fx], other[fy, fx])
        # and foveation's texel, all over the pixels that mix it, by an image a hair off its centre
        lit = far & A & ~Rf
        if FOVEA and lit.any():
            at = back.texels(lit)
            met = np.zeros(back.px.size, bool)
            met[at] = thin(back.px.ravel()[at], back.py.ravel()[at], code, np.full(len(at), 0.25), np.ones(len(at), bool))
            far &= ~(lit & (back.share(met) > MIN_SHARE))
        far &= ~back.mix(img, far)
        far_all |= far
        nb = ndimage.label(ndimage.binary_dilation(Rf, iterations=2))[1]
        # each image's thick part: rings thinner than MIN_THICK samples run into it near the photon sphere
        lab, thick = ndimage.label(ndimage.distance_transform_edt(Rf) > MIN_THICK / 2 * texel)
        worst, measured = 0.0, 0
        regions = [ndimage.binary_dilation(lab == k, iterations=int(np.ceil(MIN_THICK / 2 * texel[lab == k].max())) + 1)
                   for k in range(1, thick + 1)]
        for reg in regions:
            img_k = Rf & reg
            if share[img_k].sum() < MIN_IMAGE:
                continue
            ry, rx = np.nonzero(img_k)
            touches = rx.min() == 0 or ry.min() == 0 or rx.max() == W - 1 or ry.max() == H - 1
            size = texel[int(ry.mean()), int(rx.mean())]
            def centre_off(ours, theirs):
                (ry, rx), (gy2, gx2) = np.nonzero(ours), np.nonzero(theirs)
                return float(np.hypot(rx.mean() - gx2.mean(), ry.mean() - gy2.mean())) / size if min(len(rx), len(gx2)) else 99.0
            off = centre_off(img_k, half & reg & ~spread)
            if off > MAX_OFFSET:
                # beside it, other rings may show by their shares of a texel: no part of this image
                shared = back.mix(img, mis & reg & ~spread)
                off = centre_off(img_k & ~shared, half & reg & ~spread & ~shared)
            if off == 99.0:
                worst = off; continue
            if not touches:
                if os.environ.get('CURVED_DIFF') and off > MAX_OFFSET:
                    print(f'  {eye_name} {name}: image of {len(rx)} px at ({rx.mean():.0f}, {ry.mean():.0f}), centre {off:.2f} px off')
                worst = max(worst, off)
                measured += 1
        line += f' | {name} {nb} images: {int(mis.sum())} px differ, {int(far.sum())} beyond {MAX_EDGE} px of the outline, worst centre of {measured} {worst:.2f} px'
        centres += measured
        ok &= (nb >= 1 or not group) and far.sum() <= MAX_FAR and worst <= MAX_OFFSET
    if os.environ.get('CURVED_DIFF'):
        out = (img * 0.4).astype(np.uint8)
        for A, Rf, c in ((red, ref_red, (255, 80, 80)), (green, ref_green, (80, 255, 80))):
            out[Rf & ~A & known] = c
            out[A & ~Rf & region & known] = (np.array(c) * 0.35).astype(np.uint8)
        out[gy[lack], gx[lack]] = (255, 255, 255)
        out[far_all] = (255, 255, 0)
        out[wrong_background] = (255, 0, 255)
        Image.fromarray(out).save(f'{pre}_diff_{eye_name}.png')
    return line, ok, centres


def main(args):
    pre = args[0]
    with open(pre + '.json') as f:
        load(json.load(f))
    eyes = args[1:2] or ['left', 'right']
    results = [check_eye(pre, i, name) for i, name in enumerate(('left', 'right')) if name in eyes]
    print('PASS' if results and all(results) else 'FAIL')


if __name__ == '__main__':
    main(sys.argv[1:])
