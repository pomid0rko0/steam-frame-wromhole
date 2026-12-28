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
    mismatches beyond MAX_EDGE px of the traced outline, and each body's image moved no more than
    MAX_OFFSET px (images of at least MIN_IMAGE px and MIN_THICK: the slivers near the throat's
    photon sphere, a pixel or two thick, move by a pixel with the last digits of the eye's place,
    and the outline's check takes them; one such image at least); rays still going at RAY_MAX are
    left out, at most MAX_GOING of the picture, and so is a pixel whose ray a quarter of a pixel off
    its centre is;
  every image: on a grid of every GRID-th pixel, a traced body where the picture shows none within
    MAX_EDGE px counts as a mismatch too (an image the picture lacks);
  thin images: a body's image seen through the lens thinner than foveation's texel shows by its share of the texel, told
    by OUTLINE_RAYS rays all over it (at_outlines): at most MAX_DOTS of the pixels at such bodies' outlines may be anything
    else;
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
background, what is seen through the lens and the tail come from a texture whose texel at r pixels
from g spans sqrt(1 + (m (r - r0))^2) pixels along r beyond r0 (fewer across), one within. The
background is worked out by the same texels. For the bodies MAX_EDGE, MAX_OFFSET and the grid's reach
are that many times the larger, and a body's pixel is right if the ray of a texel it mixes, or one a
quarter of a pixel off, meets that kind.
With CURVED_DIFF=1 in the environment it continues after a wrong background or a missing image on
the grid to write prefix_diff_left.png, _right.png: the picture
dimmed, the traced bodies' pixels the picture lacks bright, the picture's the trace lacks dark, those
beyond MAX_EDGE yellow, the grid's lacking rays white, the background of another colour magenta."""
import json, os, re, sys
import numpy as np
from PIL import Image
from scipy import ndimage
from scipy.spatial.distance import cdist

MAX_EDGE = 2.0
MAX_FAR = 10
MAX_OFFSET = 0.5
OUTLINE_RAYS = 32       # all over a texel, to tell how much of it a body covers
SHARE_OFF = 0.08        # by how much the picture's may be off that, less where less is covered
MAX_DOTS = 0.15         # of the pixels at bodies' outlines: a right eye has up to 0.09, one ray a texel makes 0.25 to 0.6
RAY_COLOUR = 12         # 0..255: how far such a pixel may be off, besides SHARE_OFF. Without the body it would be some 20 off
BAND = 4
MIN_IMAGE = 30          # px: an image's centre is checked if it has this many
MIN_THICK = 2.0         # and its pixels are this many times its outline's (a disc of radius 4 px: 2)
STEP = 0.05             # m: RK4 steps on the fillets (a chord strays 0.3 mm from the path), and
STEP_CYL = 0.1          # steps on the cylinder (0.4 mm); out in a flat universe a chord is exact. A throat
                        # smaller than the video's takes them in proportion (load)
BLOCK = 8192            # rays traced at once: more than fit the core's cache take longer each
SPARE = 0.99            # of the distance to a body counts for leaving it out of a ray's steps: the rest
                        # is for the steps' error and the boxes' axes, rounded to float32
FAR = 1e7               # m: where a ray that passes the curved zone by ends if it meets nothing
RAY_MAX = 30000.0       # m along a ray at most (the cylinder's jumps make a long one cheap)
MAX_COLOUR = 3          # of 255, any channel: the GPU's float32 and the picture's 8 bits
MAX_WRONG = 0.002       # of the background: where a hair of the ray's direction decides (the photon
                        # sphere's rings, the sun's rim) a right eye has up to half of this, and the
                        # background moved by one pixel ten times this
MIN_JUDGED = 0.8        # of the background: with foveation the texels that show a body take the rest
MIN_BACKGROUND = 0.5    # of the picture
MIN_VIEW = 0.01         # of the picture: a view of the background as large is spoiled apart too
MIN_SHARE = 1e-3        # a texel's share of a pixel's colour from which it can show in 8 bits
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


def embed(l, n):
    r, slope = radius(l)
    al = np.abs(l)
    w = np.where(al <= Lc, al, np.where(al <= L, h - R + R * np.abs(slope), h))     # the slope: sin(theta)
    return np.concatenate([r[..., None] * n, (np.sign(l) * w)[..., None]], -1)


def dot(a, b):
    return np.einsum('ij,ij->j', a, b)


# The state of rays: a column each, l, n (3 rows), their tangent vl, v (3) and what they carry, U_l, u
# (3) each. numpy is quick along long rows, not along the three numbers of a vector.

def rhs(S):
    """The geodesic equations, and parallel transport of the vectors carried (the tangent is one)."""
    r, slope = radius(S[0])
    k = slope / r
    n, v = S[1:4], S[5:8]
    out = np.empty_like(S)
    out[0] = S[4]
    out[1:4] = v / r
    for i in range(4, len(S), 4):
        Ul, u = S[i], S[i + 1:i + 4]
        uv = dot(u, v)
        out[i] = k * uv
        out[i + 1:i + 4] = -(k * Ul) * v - uv / r * n
    return out


def rk4(S, h):
    """One step h (m) of the rays S."""
    k1 = rhs(S)
    k2 = rhs(S + h / 2 * k1)
    k3 = rhs(S + h / 2 * k2)
    k4 = rhs(S + h * k3)
    new = S + h / 6 * (k1 + 2 * (k2 + k3) + k4)
    new[1:4] /= np.linalg.norm(new[1:4], axis=0)
    new[5:8] -= dot(new[5:8], new[1:4]) * new[1:4]
    return new


def eye_of(e):
    """The eye in the curved space: the head moved along the geodesic of its play-space offset, the
    head's frame carried along; then the eye's camera axes (right, up, back) in that frame."""
    hd = D['head']
    F = np.array(hd['frame'], float)
    o = np.array(e['origin']) - np.array(hd['pos'])
    T = o[0] * F[0] + o[1] * F[1] + o[2] * F[2]
    dist = np.linalg.norm(T)
    l, n = hd['l'], np.array(hd['n'], float)
    if dist > 0:
        steps = 64
        S = np.concatenate([[l], n, T / dist, *F])[:, None]
        for _ in range(steps):
            S = rk4(S, dist / steps)
        l, n, F = S[0, 0], S[1:4, 0], S[8:, 0].reshape(3, 4)
    B = np.array(e['basis'], float)       # columns: the eye's right, up, back in the play space
    axes = [B[k][0] * F[0] + B[k][1] * F[1] + B[k][2] * F[2] for k in range(3)]
    return float(l), n, axes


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
    """One scene per process. repeats.py shares the float64 rays across renderers."""
    global D, FOVEA, rho0, h, R, lift, Lc, th0, L, Rout, W, H, BALLS, CUBES, step, step_cyl
    D = scene
    FOVEA = D.get('fovea') or None
    rho0, h, R = D['profile']
    lift = D['lift']
    step, step_cyl = (x * min(1.0, R, rho0 / 3.0) for x in (STEP, STEP_CYL))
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
    i, j = np.triu_indices(8, 1)
    with np.errstate(divide='ignore', invalid='ignore'):
        u = (c[:, j] - c[:, i]) / (k[:, i] - k[:, j])
    u = np.concatenate([u, np.zeros((len(c), 1)), np.ones((len(c), 1))], -1)
    u = np.where(np.isfinite(u), np.clip(u, 0.0, 1.0), 0.0)
    g = np.max(np.abs(o[:, None, :] + d[:, None, :] * u[:, :, None]), -1)
    return g.min(-1) - half


def cyl_go(S, hs):
    """Rays in the throat's cylinder moved hs along their geodesics, in closed form."""
    l, n, vl, v = S[0], S[1:4], S[4], S[5:8]
    vt = np.linalg.norm(v, axis=0)
    vh = v / np.maximum(vt, 1e-300)
    a = vt / rho0 * hs
    cos, sin = np.cos(a), np.sin(a)
    n2 = cos * n + sin * vh
    v2 = vt * (cos * vh - sin * n)
    n2 /= np.linalg.norm(n2, axis=0)
    return np.vstack([l + vl * hs, n2, vl, v2 - np.sum(v2 * n2, 0) * n2])


def cyl_end(l, vl):
    """How far rays in the throat's cylinder are from its end."""
    return np.where(vl > 0, (Lc - l) / np.where(vl > 0, vl, 1.0),
                    np.where(vl < 0, (-Lc - l) / np.where(vl < 0, vl, 1.0), np.inf))


def cyl_jump(S, centres, reach, left):
    """For rays in the throat's cylinder, how far each may go before it could meet a body (centres
    [bodies, 4] and the chord distance reach its points keep within), at most left: 0 where it may
    meet one at once (in a body's slab of l and its window of angle). On the cylinder a point is
    (rho0 n, l) in R^4, and a ray's n turns round a fixed great circle at |v| / rho0 a metre: a
    point within chord c of C has |l - C_w| < c, and its angle round the circle from C's direction
    in the circle's plane (A: C's distance from the centre in that plane) has a cosine at least
    (rho0^2 + |C_xyz|^2 - c^2) / (2 rho0 A)."""
    l, vl = S[0], S[4]
    c = reach[:, None]
    dl = l - centres[:, 3:]                  # [bodies, rays]
    t = np.where(dl < -c, np.where(vl > 0, (-c - dl) / np.where(vl > 0, vl, 1.0), np.inf),
                 np.where(dl > c, np.where(vl < 0, (c - dl) / np.where(vl < 0, vl, 1.0), np.inf), 0.0))
    # the angle for the rays in a slab alone: few are
    b, i = np.nonzero(np.abs(dl) < c)
    n, v, C = S[1:4, i], S[5:8, i], centres[b, :3].T
    vt = np.linalg.norm(v, axis=0)
    om = vt / rho0
    x, y = dot(n, C), dot(v / np.maximum(vt, 1e-300), C)
    kap = (rho0 * rho0 + dot(C, C) - reach[b] * reach[b]) / np.maximum(2 * rho0 * np.hypot(x, y), 1e-300)
    phi = np.arctan2(y, x)
    to_win = np.where(om > 1e-12, np.mod(phi - np.arccos(np.clip(kap, -1.0, 1.0)), 2 * np.pi) / np.maximum(om, 1e-300), np.inf)
    to_win = np.where(np.cos(phi) >= kap, 0.0, to_win)
    t[b, i] = np.where(kap > 1.0, np.inf, to_win)      # its plane passes the body by
    return np.maximum(np.minimum(left, np.min(t, 0, initial=np.inf)), 0.0)


def cyl_floor(S):
    """How far a ray in the cylinder goes to the floor (inf: it stays over it), a single touching point
    counted: by the great circle it goes round, whose height is a sinusoid."""
    n, v = S[1:4], S[5:8]
    speed = np.linalg.norm(v, axis=0)
    vz = v[2] / np.maximum(speed, 1e-300)
    z = n[2]
    amp = np.minimum(np.hypot(z, vz), 1.0)
    c = -lift / np.maximum(rho0 * amp, 1e-300)
    angle = np.arctan2(vz, z) + np.arccos(np.clip(c, -1.0, 1.0))
    return np.where((np.abs(c) <= 1.0) & (speed > 0), rho0 * np.maximum(angle, 0.0) / np.maximum(speed, 1e-300), np.inf)


def flat_go(S):
    """Rays out in a flat universe, each along its straight line to the curved zone or, passing it
    by, FAR out: the length, the state there, whether it passes by."""
    l, n, vl, v = S[0], S[1:4], S[4], S[5:8]
    sg = np.sign(l)
    P = r_of(l) * n
    d = sg * vl * n + v
    b = np.sum(P * d, 0)
    disc = b * b - (np.sum(P * P, 0) - Rout * Rout)
    past = (b >= 0) | (disc <= 0)
    t = np.where(past, FAR, np.maximum(-b - np.sqrt(np.maximum(disc, 0)), 0.0))
    Q = P + t * d
    r = np.linalg.norm(Q, axis=0)
    n2 = Q / r
    out = np.sum(d * n2, 0)
    return t, np.vstack([sg * np.where(past, L + r - Rout, L - 1e-9), n2, sg * out, d - out * n2]), past


def trace(l0, n0, D4, smax=RAY_MAX, bodies=(1, 2), gap=0, turn=None, floor=True):
    """Rays from (l0, n0) along unit tangent vectors D4 [m, 4]: what each meets first: 1 a ball,
    2 a cube, 3 the floor, 0 the sky, -1 still going at smax; the l, n of that place (the sky's: FAR
    out, so n is the ray's direction there) and the way to it. Only the
    body kinds in bodies are there, and the floor if floor. With gap a kind (1, 2), also how near each ray's steps come to
    a body of that kind on its way (gap_ball, gap_box: the least; negative where it meets one).
    Optional output turn[m]: unwrapped angle (rad) to the hit, including whole cylinder jumps."""
    m = D4.shape[0]
    kind = np.full(m, -1); hit_l = np.zeros(m); hit_n = np.zeros((m, 3)); way = np.zeros(m)
    g = np.full(m, np.inf)
    if turn is not None:
        turn.fill(0)
    solid = [(code, body, seg, off) for code, group, seg, off in ((1, BALLS, seg_ball, gap_ball), (2, CUBES, seg_box, gap_box))
             if code in bodies for body in group]
    centres = np.array([body[0] for _, body, _, _ in solid]).reshape(-1, 4)
    reach = np.array([body[1] if code == 1 else 2.0 * body[2] for code, body, _, _ in solid])
    # the rays on their way: which, how far, how far they go for sure without meeting a body, where
    begun = 0
    idx, s, clear, now = np.zeros(0, int), np.zeros(0), np.zeros(0), np.zeros((8, 0))
    on = np.zeros(0, bool)               # those of them still going
    while begun < m or on.any():
        # the next block joins the last of those before it: a few go on for thousands of steps, and
        # a step costs much the same for one ray and for hundreds
        if begun < m and on.sum() < BLOCK // 4:
            more = D4[begun:begun + BLOCK]
            n = len(more)
            idx = np.r_[idx, begun:begun + n]
            s, clear, on = np.r_[s, np.zeros(n)], np.r_[clear, np.zeros(n)], np.r_[on, np.ones(n, bool)]
            now = np.hstack([now, np.vstack([np.full(n, l0), np.tile(n0, (n, 1)).T, more.T])])
            begun += n
        # side by side: those in the cylinder, then out in the flat universes, then on the fillets
        al = np.abs(now[0])
        cyl, flat = al < Lc - 1e-6, al >= L
        order = [np.flatnonzero(on & zone) for zone in (cyl, flat, ~(cyl | flat))]
        a, b = len(order[0]), len(order[0]) + len(order[1])
        cyl, flat = slice(0, a), slice(a, b)
        order = np.concatenate(order)
        idx, s, clear, now = idx[order], s[order], clear[order], now.take(order, 1)
        new = np.empty_like(now)
        hs = np.full(len(idx), step)
        # in the cylinder: by the closed form, a step where a body may be met, else a jump to the
        # next such place (just short of it) or the cylinder's end
        jumped, grounded = np.zeros((2, len(idx)), bool)
        if a:
            at = now[:, cyl]
            end = cyl_end(at[0], at[4])
            jmp = cyl_jump(at, centres, reach, np.minimum(smax - s[cyl], end))
            jumped[cyl] = big = jmp > step_cyl
            hc = np.where(big, jmp * (1 - 1e-9) - 1e-6, np.minimum(step_cyl, np.maximum(end, 1e-9)))
            floor_at = cyl_floor(at) if floor else np.inf
            hs[cyl] = np.minimum(np.maximum(hc, 1e-9), floor_at)
            grounded[cyl] = hs[cyl] == floor_at
            new[:, cyl] = cyl_go(at, hs[cyl])
        # out in a flat universe light goes straight: one chord, exact however long, and the bodies
        # and the floor on it are met by it as by any step's
        if b > a:
            hs[flat], new[:, flat], past = flat_go(now[:, flat])
        if len(idx) > b:
            new[:, b:] = rk4(now[:, b:], step)
        # what the step meets first, how far along it (over 1: nothing). A jump goes nowhere near a
        # body, in the cylinder a step ends on the floor, and on a fillet it may cross the floor if that
        # comes so near
        may = ~jumped & (s + hs > clear) if solid else np.zeros(len(idx), bool)
        may[flat] = True
        may[cyl] |= grounded[cyl]
        may[b:] |= floor and abs(lift) <= Rout + step
        k = np.flatnonzero(may)
        on = s + hs < smax
        if len(k):
            P0 = embed(now[0, k], now[1:4, k].T)
            P1 = embed(new[0, k], new[1:4, k].T)
            best = np.full(len(k), 2.0)
            what = np.zeros(len(k), int)
            if solid:
                # a chord is no longer than the ray's way, so from here to the nearest body there is
                # none to meet; and a body can be on the chord, or nearer it than any yet (gap: in a
                # box's measure half the distance at least), only if the chord comes so near its sphere
                far = SPARE * cdist(P0, centres) - reach            # [rays, bodies]
                far[jumped[k]] = np.inf
                least = 2 * np.maximum(g[idx[k]], 0.0) if gap else np.zeros(len(k))
                i, c = np.nonzero(far < (hs[k] + least)[:, None])
                q, d = P0[i] - centres[c], P1[i] - P0[i]
                u = np.clip(-np.sum(q * d, -1) / np.maximum(np.sum(d * d, -1), 1e-30), 0.0, 1.0)
                near = SPARE * np.linalg.norm(q + u[:, None] * d, axis=-1) - reach[c] < least[i]
                i, c = i[near], c[near]
                for one in np.flatnonzero(np.bincount(c)):
                    code, body, seg, off = solid[one]
                    j = i[c == one]
                    u = seg(P0[j], P1[j], *body)
                    first = u < best[j]
                    what[j[first]] = code
                    best[j[first]] = u[first]
                    if gap == code:
                        to = idx[k[j]]
                        g[to] = np.minimum(g[to], off(P0[j], P1[j], *body))
                clear[k] = s[k] + far.min(1) - (2 * np.maximum(g[idx[k]], 0.0) if gap else 0.0)
            h0, h1 = P0[:, 2] + lift, P1[:, 2] + lift
            u = np.where((h0 > 0) & (h1 <= 0), h0 / np.where(h0 > h1, h0 - h1, 1.0), 2.0)
            u = np.where(k < a, np.where(grounded[k], 1.0, 2.0), u) if floor else np.full(len(k), 2.0)
            first = u < best
            what[first] = 3
            best[first] = u[first]
            # past the zone with nothing on its way: the sky
            out = (k >= a) & (k < b)
            if b > a:
                best[out] = np.where(past, np.minimum(best[out], 1.0), best[out])
            met = best <= 1
            hit = k[met]
            f = best[met]
            x = P0[met, :3] + f[:, None] * (P1[met, :3] - P0[met, :3])
            r = np.linalg.norm(x, axis=-1)
            x /= r[:, None]
            to = idx[hit]
            kind[to] = what[met]
            hit_l[to] = np.where(out[met], np.sign(now[0, hit]) * (L + r - Rout), now[0, hit] + f * (new[0, hit] - now[0, hit]))
            hit_n[to] = x
            way[to] = s[hit] + f * hs[hit]
            on[hit] = False
        if turn is not None:
            # A jump can span thousands of complete turns. Only the other steps can use the angle
            # between their ends: a chord's is less than half a turn.
            end, part = new[1:4].copy(), np.ones(len(idx))
            if len(k):
                end[:, hit], part[hit] = x.T, f
            angle = np.linalg.norm(now[5:8], axis=0) * hs * part / rho0
            i, j = now[1:4, a:], end[:, a:]
            angle[a:] = np.arctan2(np.linalg.norm(np.cross(i, j, axis=0), axis=0), dot(i, j))
            turn[idx] += angle
        s, now = s + hs, new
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
        self.e = e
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
        across = np.where(F > r0, (r0 + np.sinh(t) / m) / F, 1.0) if FOVEA else np.ones_like(F)
        along = np.cosh(t)
        self.px, self.py = gx + across * qx - 0.5, gy + across * qy - 0.5      # as pixel_rays has them
        # the texture's corners lie far outside the picture: no pixel there
        rim = 4 * along
        used = (self.px > -rim) & (self.px < W + rim) & (self.py > -rim) & (self.py < H + rim)
        shape = used.shape
        self.rays = to_tangent(self.n0, pixel_rays(e, self.px.ravel(), self.py.ravel()), self.axes)
        kind = np.full(F.size, -1); l = np.ones(F.size); n = np.zeros((F.size, 3)); way = np.zeros(F.size)
        u = np.nonzero(used.ravel())[0]
        kind[u], l[u], n[u], way[u] = trace(self.l0, self.n0, self.rays[u], bodies=())
        at = embed(l, n)
        q = np.c_[at[:, :2], h - np.abs(at[:, 3]) + 0.5].reshape(shape + (3,))
        fw = (np.abs(np.repeat(q[:, 1::2] - q[:, 0::2], 2, 1)) + np.abs(np.repeat(q[1::2] - q[0::2], 2, 0))).reshape(-1, 3)
        col = np.where((kind == 3)[:, None], look_floor(l, way, q.reshape(-1, 3), fw, np.sqrt(along * across).ravel()),
                       look_sky(l, chart(l, n)))
        # each pixel's place among the texels, and its four
        X, Y = np.meshgrid(np.arange(W) + 0.5 - gx, np.arange(H) + 0.5 - gy)
        r = np.hypot(X, Y)
        k = np.where(r > r0, forth(r) / np.maximum(r, 1e-9), 1.0)
        x, y = X * k - 0.5 - axis[0][0], Y * k - 0.5 - axis[1][0]
        ix, iy = np.floor(x).astype(int), np.floor(y).astype(int)
        x -= ix; y -= iy
        self.four = [((iy + j) * shape[1] + ix + i, (x if i else 1 - x) * (y if j else 1 - y)) for j in (0, 1) for i in (0, 1)]
        # a texel is a finished pixel: what is brighter than white is white before it is mixed
        self.low = np.minimum(col, 1.0)
        with_sun = LOOK['SUN_COS']
        LOOK['SUN_COS'] = 2.0
        self.bare = np.where((kind == 3)[:, None], self.low, np.minimum(look_sky(l, chart(l, n)), 1.0))     # with no sun
        LOOK['SUN_COS'] = with_sun
        self.high = self.low.copy()
        self.across, self.along, self.q = across.ravel(), along.ravel(), np.c_[qx.ravel(), qy.ravel()]
        self.limit = MAX_COLOUR
        self.met = np.zeros((F.size, 3))    # of the texels means() was asked for: how much the bodies seen through the lens
                                            # cover of them, and other bodies; and the first and the suns
        self.mix()
        self.ends = self.share(kind < 0) == 0
        self.views = {f'{what} of {name}': self.share((kind == k) & ((l > 0) == (name == 'A'))) > 0.5
                      for name in 'AB' for what, k in (('sky', 0), ('floor', 3))}

    def mix(self):
        """The pixels' colours: the darkest and the brightest they may be."""
        self.seen, self.most = (srgb(sum(w[..., None] * c[at] for at, w in self.four)) for c in (self.low, self.high))

    def off(self, img):
        """How far each pixel's colour is from what it may be."""
        return np.maximum(self.seen - img, img - self.most).max(-1)

    def means(self, at):
        """The darkest and the brightest these texels may be where a body or a sun seen through the lens ends in them
        (foveation.gdshaderinc, LENS_PAIRS and LENS_EDGES): so much of each colour as it covers of the texel, by OUTLINE_RAYS rays
        all over it, SHARE_OFF more or less, and the rest what is behind them, by the texel's middle ray or the mean of all.
        A ball is black to red, a cube to green. One that other passes draw, in the curved zone or straight ahead,
        may as well be missing here."""
        q, n = self.q[at], OUTLINE_RAYS
        u = q / np.linalg.norm(q, axis=1, keepdims=True)
        own = np.random.default_rng(1).random((len(at), 2))

        def rays_at(fx, fy):        # so many texels from their middles
            a, b = fx * self.along[at, None], fy * self.across[at, None]
            x = self.px.ravel()[at, None] + a * u[:, :1] - b * u[:, 1:]
            y = self.py.ravel()[at, None] + a * u[:, 1:] + b * u[:, :1]
            return to_tangent(self.n0, pixel_rays(self.e, x.ravel(), y.ravel()), self.axes)

        # a ray in each of n strips of one area across the rings about the eye's line to the throat's middle
        o, half = np.zeros((len(at), 1)), np.full((len(at), 1), 0.5)
        gx, gy = (rays_at(*hi)[:, 0] - rays_at(*lo)[:, 0] for hi, lo in (((half, o), (-half, o)), ((o, half), (o, -half))))
        turned = (np.abs(gy) > np.abs(gx))[:, None]
        ga, gb = np.where(turned[:, 0], gy, gx)[:, None], np.where(turned[:, 0], gx, gy)[:, None]
        A = np.maximum(np.abs(ga), 1e-12)
        B = np.maximum(np.abs(gb), 1e-6 * A)
        part = (np.arange(n) + own[:, :1]) / n
        low = np.minimum(part, 1 - part)
        over = np.where(low < B / (2 * A), np.sqrt(2 * A * B * low) - (A + B) / 2, A * (low - 0.5)) * np.where(part < 0.5, 1, -1)
        lo, hi = np.maximum(-0.5, (over - A / 2) / B), np.minimum(0.5, (over + A / 2) / B)
        fy = lo + (hi - lo) * np.mod(own[:, 1:] + np.arange(n) * 0.6180340, 1.0)
        fx = (over - B * fy) / A
        fx, fy = np.where(ga < 0, -fx, fx), np.where(gb < 0, -fy, fy)
        rays = rays_at(np.where(turned, fy, fx), np.where(turned, fx, fy))
        kind, l, w, way = trace(self.l0, self.n0, rays)
        met, going = np.isin(kind, (1, 2)), kind < 0
        lens = met & self.behind(rays, l, w, way)
        share = lambda c: c.reshape(-1, n, 1).mean(1)
        ball, cube, other = share(lens & (kind == 1)), share(lens & (kind == 2)), share(met & ~lens | going)
        self.met[at] = np.c_[ball + cube, share(met & ~lens), ball + cube]
        kind[met], l[met], w[met], way[met] = trace(self.l0, self.n0, rays[met], bodies=())
        d = chart(l, w)
        sun = (kind == 0) & (np.sum(d * np.where((l > 0)[:, None], LOOK['SUN_A'], LOOK['SUN_B']), -1) > LOOK['SUN_COS'])
        p = embed(l, w)
        p = np.c_[p[:, :2], h - np.abs(p[:, 3]) + 0.5]
        floor, rows = (kind == 3).reshape(-1, n, 1), p.reshape(-1, n, 3)
        fw = np.where(floor.any(1), np.where(floor, rows, -np.inf).max(1) - np.where(floor, rows, np.inf).min(1), 0.0)
        many = lambda v: np.repeat(v, n, 0)
        col = np.where((kind == 3)[:, None], look_floor(l, way, p, many(fw), many(np.sqrt(self.along * self.across)[at])), look_sky(l, d))
        col = np.minimum(col, 1.0).reshape(-1, n, 3).mean(1)
        # what is behind the bodies: the middle ray's with the sun's share of the texel, or the mean
        disc, shone = np.minimum(LOOK['SUN'] * 1.2, 1.0), share(sun)
        self.met[at, 2:] += shone
        middle = shone * disc + (1 - shone) * self.bare[at]
        dark, light = np.minimum(np.minimum(col, middle), self.low[at]), np.maximum(np.maximum(col, middle), self.high[at])
        off = SHARE_OFF * np.minimum(ball + cube, 0.2) / 0.2
        low = dark * np.clip(1 - ball - cube - other - off, 0.0, 1.0)
        high = light * np.clip(1 - ball - cube + off, 0.0, 1.0) + np.c_[ball + off * (ball > 0), cube + off * (cube > 0), 0 * ball] + other
        return low, high

    def behind(self, rays, l, n, way):
        """Whether the rays that meet a body at (l, n), so far on their way, meet one the lens shows: wholly out in a flat
        universe (Renderer.out_of_zone), after the zone."""
        out = np.abs(l) >= L
        p = embed(l, n)
        for C, reach in [(c[0], c[1]) for c in BALLS] + [(c[0], 3 ** 0.5 * c[2]) for c in CUBES]:
            if np.linalg.norm(C[:3]) < Rout + reach:
                out &= np.linalg.norm(p - C, axis=1) > 1.001 * reach
        if abs(self.l0) < L:
            return out
        ones = np.ones(len(rays))
        return out & (way > flat_go(np.vstack([self.l0 * ones, np.outer(self.n0, ones), rays.T]))[0])

    def outlines(self, pixels):
        """The texels these pixels mix may as well have the mean colour of those rays."""
        at = self.texels(pixels)
        low, high = self.means(at)
        self.low[at] = np.minimum(self.low[at], low)
        self.high[at] = np.maximum(self.high[at], high)
        self.limit = np.where(self.share(self.met[:, 2] > 0) > MIN_SHARE, RAY_COLOUR, MAX_COLOUR)
        self.mix()

    def at_outlines(self, img):
        """The pixels most of whose texels are at the outline of a body seen through the lens (their rays part there), and
        those of them that have another colour than the mean of these rays: a texel all of the body or none by its middle
        ray makes a row of dots of an image thinner than itself, that run along it as the head turns."""
        shape = self.px.shape
        used = np.zeros(self.px.size, bool)
        used[self.texels(np.ones((H, W), bool))] = True
        u = np.flatnonzero(used & (self.along > 1))
        kind, l, n, way = trace(self.l0, self.n0, self.rays[u])
        body = np.zeros(self.px.size, bool)
        body[u] = np.isin(kind, (1, 2)) & self.behind(self.rays[u], l, n, way)
        body = body.reshape(shape)
        round_ = np.ones((3, 3))
        near = ndimage.binary_dilation(ndimage.binary_dilation(body, round_) & ~ndimage.binary_erosion(body, round_), round_).ravel()
        low, high = np.zeros((2, self.px.size, 3))
        at = np.flatnonzero(near & used)
        low[at], high[at] = self.means(at)
        parted = near & (self.met[:, 0] > 0) & (self.met[:, 0] < 1)
        # what no ray of theirs meets a body in may be the middle ray's too
        none = near & (self.met[:, 0] == 0)
        low[none], high[none] = np.minimum(low, self.low)[none], np.maximum(high, self.high)[none]
        where = (self.share(parted) > 0.5) & (self.share(~near | (self.met[:, 1] > 0) | (self.along <= 1)) == 0)
        low, high = (srgb(sum(w[..., None] * c[t] for t, w in self.four)) for c in (low, high))
        return where, where & (np.maximum(low - img, img - high).max(-1) > RAY_COLOUR)

    def lens_shows(self, img, x, y):
        """Whether these pixels, whose rays meet a body, show at least as much of it as it covers of their texels, seen
        through the lens: of an image thinner than a texel that is not the body's own colour. By the blue, which no body has."""
        out = np.zeros(len(x), bool)
        rays = to_tangent(self.n0, pixel_rays(self.e, x.astype(float), y.astype(float)), self.axes)
        kind, l, n, way = trace(self.l0, self.n0, rays)
        i = np.flatnonzero(np.isin(kind, (1, 2)) & self.behind(rays, l, n, way))
        if len(i) == 0:
            return out
        pixels = np.zeros((H, W), bool)
        pixels[y[i], x[i]] = True
        at = np.unique(np.concatenate([t[pixels] for t, _ in self.four]))
        full = np.zeros((2, self.px.size, 3))
        full[:, at] = self.means(at)
        _, high = (srgb(sum(w[y[i], x[i]][:, None] * c[t[y[i], x[i]]] for t, w in self.four)) for c in full)
        out[i] = (img[y[i], x[i]] - high)[:, 2] <= RAY_COLOUR
        return out

    def share(self, texels):
        """How much of each pixel's colour comes from these texels, 0..1."""
        return sum(w * texels[at] for at, w in self.four)

    def texels(self, pixels):
        """The texels these pixels mix."""
        return np.unique(np.concatenate([at[pixels & (w > MIN_SHARE)] for at, w in self.four]))

    def body(self, pixels, bodies=(1, 2), but=None):
        """The pixels that mix one of these pixels' texels whose ray meets a body of these kinds
        (but: and whose centre is not on these). Foveation's texture has bodies too
        (docs/geometry.md, the tail and what is seen through the lens), a texel's all over the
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


def body_masks(img):
    """Red balls and green cubes, including the dark edges and filtered colours."""
    red = (img[..., 0] - np.maximum(img[..., 1], img[..., 2])) > 60
    green = (img[..., 1] - np.maximum(img[..., 0], img[..., 2])) > 60
    return red, green


def open_background(img):
    """The pixels no body's colour is in or next to."""
    red, green = body_masks(img)
    return ~ndimage.binary_dilation(red | green)


def check_background(img, back, mixed):
    """Every pixel of the background against back (a Backdrop), but those that mix a body's texel
    (mixed) and those whose ray does not end: the share of another colour, whether it passes, a line
    to print, the pixels of another colour."""
    background = open_background(img)
    judged = background & ~mixed & back.ends
    off = judged & (back.off(img) > back.limit)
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
    _, ok, line, off = check_background(img, back, mixed)
    if FOVEA and off.any():
        back.outlines(off)
        _, ok, line, off = check_background(img, back, mixed)
    print(f'{eye_name}: eye l {back.l0:.3f} | {line}')
    # Nothing more to learn from this eye. With the wrong view, searching for a subpixel ring at
    # every displaced pixel can exhaust the CI timeout.
    if not ok and not os.environ.get('CURVED_DIFF'):
        return False
    # The check must notice a spoiled eye here and now, or its PASS says nothing: a limit loosened
    # too far, a view it does not look at.
    tried = {name: check_background(bad, back, mixed)[:2] for name, bad in spoiled(img, other, back)}
    blind = [name for name, (_, passes) in tried.items() if passes]
    least = min(tried, key=lambda name: tried[name][0])
    print(f'{eye_name}, its background spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed')
          + f'; the least, {least}, {100 * tried[least][0]:.1f}% of another colour')
    line, same, centres = check_bodies(pre, side_i, eye_name, img, back, off)
    print(f'{eye_name}: {line}')
    if FOVEA:
        where, dots = back.at_outlines(img)
        wrong = dots.sum() / max(where.sum(), 1)
        print(f'{eye_name}: {int(where.sum())} px at the outlines of bodies seen through the lens, {100 * wrong:.1f}% not the mean of their texels')
        same &= wrong <= MAX_DOTS
    return ok and not blind and same and centres > 0


def moved(traced, seen):
    """How far, px, the image seen is from its traced one (masks): the shift that leaves the least of
    their difference, by the slopes of the traced one's edges. Along a straight strip these do not
    tell: there by the way between the centres. That alone would not do: of a long arc a few pixels at one end, which
    come and go, take the centre as far."""
    smooth = lambda x: ndimage.gaussian_filter(x.astype(float), 1.0)
    slope = np.array(np.gradient(smooth(traced))).reshape(2, -1)
    size, ways = np.linalg.eigh(slope @ slope.T)
    by = ways.T @ (slope @ (smooth(seen) - smooth(traced)).ravel()) / np.maximum(size, 1e-9)
    centre = np.argwhere(traced).mean(0) - np.argwhere(seen).mean(0)
    return float(np.hypot(*np.where(size > 0.05 * size[1], by, ways.T @ centre)))


def check_bodies(pre, side_i, eye_name, img, back, wrong_background):
    """The bodies' images in the picture against the traced ones: a line to print, whether they
    pass, how many images' centres were measured."""
    e = D['eyes'][side_i]
    l0, n0, axes = back.l0, back.n0, back.axes
    red, green = body_masks(img)
    body = red | green
    # every image: rays on a coarse grid over the whole picture
    gy, gx = np.mgrid[0:H:GRID, 0:W:GRID]
    gy = gy.ravel(); gx = gx.ravel()
    gk, _, _, _ = trace(l0, n0, to_tangent(n0, pixel_rays(e, gx.astype(float), gy.astype(float)), axes))
    # each pixel's texel size (foveation, FOVEA: along r, the larger), 1 without
    texel = np.ones((H, W))
    if FOVEA:
        fgx, fgy, fr0, fm = FOVEA[4 * side_i:4 * side_i + 4]
        r = np.hypot(np.arange(W)[None, :] + 0.5 - fgx, np.arange(H)[:, None] + 0.5 - fgy)
        texel = np.where(r > fr0, np.sqrt(1 + (fm * (r - fr0)) ** 2), 1.0)
    reach = int(np.ceil(MAX_EDGE * texel.max())) + 1
    near_red = ndimage.binary_dilation(red, iterations=reach)
    near_green = ndimage.binary_dilation(green, iterations=reach)
    def steady(xs, ys, kind, has, bodies=(1, 2)):
        """Whether pixels (xs, ys) are what the trace says at their centres all across: rays a quarter
        of a pixel from the centre each way meet the body kind (has) or don't (not has). Where they
        don't agree the body's edge crosses the pixel (near the photon sphere an image a pixel or
        less across, where a ray a hair off goes elsewhere), and either verdict is the pixel's; so
        where one of them is still going at RAY_MAX (it may yet meet a body)."""
        dx, dy = np.array([(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)]).T[..., None]
        d = pixel_rays(e, (xs + dx).ravel(), (ys + dy).ravel())
        k = trace(l0, n0, to_tangent(n0, d, axes), bodies=bodies)[0].reshape(4, -1)
        return (((k == kind) == has) & (k >= 0)).all(0)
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
        found = newton(np.arange(len(xs)), xs.astype(float), ys.astype(float))
        # the pixels left, all at once: many short traces cost more than a long one
        left = np.flatnonzero(~found)
        u = np.linspace(-1.0, 1.0, THIN_GRID)
        gu, gv = [a.ravel() for a in np.meshgrid(u, u)]
        disc = np.hypot(gu, gv) <= 1.0
        gu, gv = gu[disc], gv[disc]
        j = np.repeat(left[:, None], len(gu), 1)
        px, py = xs[j] + reach[j] * gu, ys[j] + reach[j] * gv
        gp = trace(l0, n0, to_tangent(n0, pixel_rays(e, px.ravel(), py.ravel()), axes), bodies=(kind,), gap=kind)[4].reshape(j.shape)
        hit = gp <= 0
        found[j[hit][meets(j[hit], px[hit], py[hit])]] = True
        more = ~found[left]
        b = np.argsort(gp[more], axis=1)[:, :THIN_STARTS]
        j, px, py = (np.take_along_axis(a[more], b, 1).ravel() for a in (j, px, py))
        found[j[newton(j, px, py)]] = True
        return found
    lack = ((gk == 1) & ~near_red[gy, gx]) | ((gk == 2) & ~near_green[gy, gx])
    li = np.nonzero(lack)[0]
    lack[li] = steady(gx[li].astype(float), gy[li].astype(float), gk[li], True)
    li = np.nonzero(lack)[0]
    if FOVEA and len(li):
        lack[li] = ~back.lens_shows(img, gx[li], gy[li])
    lacking = int(lack.sum())
    ok = lacking == 0
    line = f'{lacking} grid rays meet a body the picture lacks'
    # even one missing steady hit fails this eye: no need to look on
    if not ok and not os.environ.get('CURVED_DIFF'):
        return line, False, 0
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
    for name, A, Rf, code, group in (('balls', red, ref_red, 1, BALLS), ('cubes', green, ref_green, 2, CUBES)):
        mis = (A ^ Rf) & region & known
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
        far_all |= far
        lab, nb = ndimage.label(ndimage.binary_dilation(Rf, iterations=2))
        worst, measured = 0.0, 0
        for k in range(1, nb + 1):
            reg = lab == k
            ry, rx = np.nonzero(Rf & reg); gy2, gx2 = np.nonzero(A & reg & ~spread)
            img_k = Rf & reg
            outline = img_k & ~ndimage.binary_erosion(img_k)
            if len(rx) < MIN_IMAGE or len(rx) < MIN_THICK * outline.sum():
                continue
            if len(gx2) == 0:
                # thinner than a texel, an image is its colour's share of the texels, or it is missing
                if not (FOVEA and back.lens_shows(img, rx, ry).mean() >= 1 - MAX_DOTS):
                    worst = 99.0
                continue
            touches = rx.min() == 0 or ry.min() == 0 or rx.max() == W - 1 or ry.max() == H - 1
            if not touches:
                off = moved(img_k, A & reg & ~spread) / texel[int(ry.mean()), int(rx.mean())]
                if os.environ.get('CURVED_DIFF') and off > MAX_OFFSET:
                    print(f'  {eye_name} {name}: image of {len(rx)} px at ({rx.mean():.0f}, {ry.mean():.0f}), '
                          f'{len(gx2)} in the picture, moved by {off:.2f} px')
                worst = max(worst, off)
                measured += 1
        line += f' | {name} {nb} images: {int(mis.sum())} px differ, {int(far.sum())} beyond {MAX_EDGE} px of the outline, the most moved of {measured} by {worst:.2f} px'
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
