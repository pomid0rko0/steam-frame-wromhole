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
The renderer looks along one ray for each texel of a texture and mixes a pixel from the four texels
round it (docs/geometry.md): the pixels themselves, or, with foveation (the json's fovea: each eye's
g x, y, r0 and m, foveation.gd's warp), coarser ones away from g. The same texels' rays are traced
here (View). A body between the eye and the curved zone is a mesh of Godot's, drawn over the texture
by the pixel.
Checks per eye:
  bodies: every pixel, whether it shows a ball (red), a cube (green) or neither, against its rays. A
    pixel all of whose texels meet a ball must show it, and one none of whose texels does must not. No
    pixel may be wrong, but where a ray HAIR px off (of a mesh's edge: MESH) says what the picture
    does: the last digits of the ray decide there (View.stands). So an image in the wrong place, one
    too many, one too few, one behind another it should hide, however thin, all show at their first
    pixel. A texel wider than a pixel takes the mean of several rays by a body's outline (View.across):
    there either answer is right that one of them gives. Each kind must be seen on MIN_BODY px or
    more. Rays still going at RAY_MAX are left out, at most MAX_GOING of them;
  background: every pixel whose texels meet no body, on any ray across them, against the colour they
    bring: the floor's lines and cells after the haze, or the sky and its sun, of the universe each ends
    in. At most MAX_WRONG of them may be more than MAX_COLOUR off. An eye with less than
    MIN_JUDGED of its background judged, or with background on less than MIN_BACKGROUND of the
    picture, fails: nobody looked at it;
  the check itself: the picture spoiled each way a wrong eye may look (spoiled: black, the other
    eye's, moved by a pixel; its background or a view of it, its bodies) must fail that very check,
    every way, or the eye fails. An eye at a new place, a new look or a looser limit the check would
    be blind with shows here, not in the headset.
   python3 tools/compare/curved.py prefix [left|right]   (prefix.json, prefix_app_left.png, prefix_app_right.png;
                                                          an eye named: that eye alone)
With CURVED_DIFF=1 in the environment it also writes prefix_diff_left.png, _right.png: the picture
dimmed, the pixels of a wrong body or without one they need yellow (those a hair decides: brown),
the background of another colour magenta."""
import json, os, re, sys
import numpy as np
from PIL import Image
from scipy.spatial.distance import cdist

HAIR = 0.05             # px: the rays here and the GPU's float32 ones part by less
MESH = 0.5              # px: a ball's mesh (Renderer.BALL_SEGMENTS, BALL_RINGS: squares of 7.5 degrees) dips
                        # inside it by up to 0.0043 of its radius, the nearest's here (110 px)
TOUCH = 1e-5            # m: a ray this near the floor where it only touches it meets it or not
MIN_BODY = 30           # px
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
MAX_TINTED = 0.1        # of the background: past that much of another colour no thin ring's tint explains it
MIN_JUDGED = 0.8        # of the background: with foveation the texels that show a body take the rest
MIN_BACKGROUND = 0.5    # of the picture
MIN_VIEW = 0.01         # of the picture: a view of the background as large is spoiled apart too
MIN_SHARE = 1e-3        # a texel's share of a pixel's colour from which it can show in 8 bits
MAX_GOING = 5e-4        # of the texels
HAIRS = 30, 1500        # rays each way across the images near the photon sphere: a few, then many
RING = 16               # and round the pixel
CLOSE = 100             # texels looked at with many at most: more wrong ones are wrong without it
ZONE_RAYS = 8           # foveation.gdshaderinc's
SAMPLE = 50             # wrong pixels of a spoiled picture looked at, SAMPLE_CLOSE of them closely
SAMPLE_CLOSE = 3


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
    """One scene per process."""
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


def cyl_floor(S, lift):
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


def zoned(code, C, *shape):
    """Whether a body (of trace's kinds) reaches into the curved zone ('zone') or not ('flat')."""
    return 'flat' if np.linalg.norm(C[:3]) >= Rout + (shape[0] if code == 1 else 3 ** 0.5 * shape[1]) else 'zone'


def trace(l0, n0, D4, smax=RAY_MAX, bodies=(1, 2), only='', behind=False, up=0.0):
    """Rays from (l0, n0) along unit tangent vectors D4 [m, 4]: what each meets first: 1 a ball,
    2 a cube, 3 the floor, 0 the sky, -1 still going at smax; the l, n of that place (the sky's: FAR
    out, so n is the ray's direction there) and the way to it. Only the
    body kinds in bodies are there, only those in the 'zone' (or reaching into it) or 'flat', out in a
    flat universe, if asked; with behind, from an eye out in a flat universe, those are not that
    a ray meets before the curved zone or, passing it by, before it is nearest to it. up: how far the
    floor is raised, m (FAR down: none)."""
    m = D4.shape[0]
    kind = np.full(m, -1); hit_l = np.zeros(m); hit_n = np.zeros((m, 3)); way = np.zeros(m)
    solid = [(code, body, seg) for code, group, seg in ((1, BALLS, seg_ball), (2, CUBES, seg_box))
             if code in bodies for body in group if only in ('', zoned(code, *body))]
    centres = np.array([body[0] for _, body, _ in solid]).reshape(-1, 4)
    reach = np.array([body[1] if code == 1 else 2.0 * body[2] for code, body, _ in solid])
    low = lift - up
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
            floor_at = cyl_floor(at, low)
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
        may[b:] |= abs(low) <= Rout + step
        k = np.flatnonzero(may)
        on = s + hs < smax
        if len(k):
            P0 = embed(now[0, k], now[1:4, k].T)
            P1 = embed(new[0, k], new[1:4, k].T)
            best = np.full(len(k), 2.0)
            what = np.zeros(len(k), int)
            if solid:
                # a chord is no longer than the ray's way, so from here to the nearest body there is
                # none to meet; and a body can be on the chord only if that comes so near its sphere
                far = SPARE * cdist(P0, centres) - reach            # [rays, bodies]
                far[jumped[k]] = np.inf
                i, c = np.nonzero(far < hs[k][:, None])
                q, d = P0[i] - centres[c], P1[i] - P0[i]
                u = np.clip(-np.sum(q * d, -1) / np.maximum(np.sum(d * d, -1), 1e-30), 0.0, 1.0)
                near = SPARE * np.linalg.norm(q + u[:, None] * d, axis=-1) - reach[c] < 0
                i, c = i[near], c[near]
                # behind: how far along the straight way to the zone or past it, a ray's first step, it is
                # nearest to the throat
                veil = np.zeros(len(k))
                if behind:
                    first = (k >= a) & (k < b) & (s[k] == 0)
                    P, d = P0[first, :3], (P1 - P0)[first, :3]
                    veil[first] = -np.sum(P * d, -1) / np.sum(d * d, -1)
                for one in np.flatnonzero(np.bincount(c)):
                    code, body, seg = solid[one]
                    j = i[c == one]
                    u = seg(P0[j], P1[j], *body)
                    first = (u < best[j]) & (u >= veil[j])
                    what[j[first]] = code
                    best[j[first]] = u[first]
                clear[k] = s[k] + far.min(1)
            h0, h1 = P0[:, 2] + low, P1[:, 2] + low
            u = np.where((h0 > 0) & (h1 <= 0), h0 / np.where(h0 > h1, h0 - h1, 1.0), 2.0)
            u = np.where(k < a, np.where(grounded[k], 1.0, 2.0), u)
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
        s, now = s + hs, new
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


class Texture:
    """The texels an eye's picture is mixed from (docs/geometry.md): the picture's pixels or, with
    foveation, coarser ones: the place at q texels from g is r / F(r) q pixels from it, and a pixel
    takes the bilinear mix of the four texels round it."""

    def __init__(self, side_i):
        self.e = D['eyes'][side_i]
        self.l0, self.n0, self.axes = eye_of(self.e)
        self.g, self.r0, self.m = (0.0, 0.0), np.inf, 1.0
        if FOVEA:
            gx, gy, self.r0, self.m = FOVEA[4 * side_i:4 * side_i + 4]
            self.g = gx, gy
        # each axis: the texels from the picture's one end to the other and two more, by whole squares
        axis = []
        for g, size in zip(self.g, (W, H)):
            first = int(np.floor(-self.forth(g))) - 2
            first -= (first + int(g)) % 2
            axis.append(np.arange(first, first + 2 * (int(np.ceil(self.forth(size - g) - first)) // 2 + 2)))
        self.q = np.meshgrid(axis[0] + 0.5, axis[1] + 0.5)
        self.px, self.py = self.place(*self.q)
        F = np.hypot(*self.q)
        self.along = np.cosh(self.m * np.maximum(F - self.r0, 0.0)) if FOVEA else np.ones_like(F)     # its size in pixels
        # each pixel's place among the texels, and its four
        X, Y = np.meshgrid(np.arange(W) + 0.5 - self.g[0], np.arange(H) + 0.5 - self.g[1])
        r = np.hypot(X, Y)
        k = self.forth(r) / np.maximum(r, 1e-9)
        x, y = X * k - 0.5 - axis[0][0], Y * k - 0.5 - axis[1][0]
        ix, iy = np.floor(x).astype(int), np.floor(y).astype(int)
        x -= ix; y -= iy
        self.four = [((iy + j) * F.shape[1] + ix + i, (x if i else 1 - x) * (y if j else 1 - y)) for j in (0, 1) for i in (0, 1)]

    def forth(self, r):
        """F: how many texels from g its pixel r pixels from it is."""
        return np.where(r > self.r0, self.r0 + np.arcsinh(self.m * np.maximum(r - self.r0, 0.0)) / self.m, r) if FOVEA else np.asarray(r)

    def wide(self, F):
        """A texel's size across the way from g, F texels from it, in pixels."""
        return np.where(F > self.r0, (self.r0 + np.sinh(self.m * np.maximum(F - self.r0, 0.0)) / self.m) / np.maximum(F, 1e-9), 1.0) if FOVEA else np.ones_like(F)

    def place(self, qx, qy):
        """The place in the picture, as pixel_rays has it, so many texels from g."""
        k = self.wide(np.hypot(qx, qy))
        return self.g[0] + k * qx - 0.5, self.g[1] + k * qy - 0.5

    def rays(self, x, y):
        """The rays through these places of the picture (pixels)."""
        return to_tangent(self.n0, pixel_rays(self.e, x, y), self.axes)

    def straight(self, rays, kind, way):
        """Which of these rays, having met this kind this far, met a body before the curved zone."""
        if abs(self.l0) < L:
            return np.zeros(len(rays), bool)
        ones = np.ones(len(rays))
        to = flat_go(np.vstack([self.l0 * ones, np.outer(self.n0, ones), rays.T]))[0]
        return np.isin(kind, (1, 2)) & (way <= to)

    def straight_kind(self, x, y):
        """The kind of the body that the rays through these places meet before the zone, or 0."""
        if abs(self.l0) < L:
            return np.zeros(len(x), int)
        rays = self.rays(x, y)
        kind, _, _, way = trace(self.l0, self.n0, rays, smax=0.0)       # its first step alone
        return np.where(self.straight(rays, kind, way), kind, 0)

    def mix(self, colour):
        """The picture (sRGB) of these texels' colours (linear)."""
        return srgb(sum(w[..., None] * colour[at] for at, w in self.four))

    def share(self, texels):
        """How much of each pixel's colour comes from these texels, 0..1."""
        return sum(w * texels[at] for at, w in self.four)

    def texels(self):
        """The texels the picture takes."""
        return np.unique(np.concatenate([at[w > MIN_SHARE] for at, w in self.four]))

    def paint(self, kind, l, n, way):
        """The colour (linear) of texels whose middle ray meets this kind of background there (trace), the
        floor's pattern filtered over the texel's own footprint: its ray's place on the floor against its
        neighbour's in the 2 x 2 square the GPU differentiates in."""
        at = embed(l, n)
        q = np.c_[at[:, :2], h - np.abs(at[:, 3]) + 0.5].reshape(self.px.shape + (3,))
        fw = (np.abs(np.repeat(q[:, 1::2] - q[:, 0::2], 2, 1)) + np.abs(np.repeat(q[1::2] - q[0::2], 2, 0))).reshape(-1, 3)
        col = np.where((kind == 3)[:, None], look_floor(l, way, q.reshape(-1, 3), fw, np.sqrt(self.along * self.wide(np.hypot(*self.q))).ravel()),
                       look_sky(l, chart(l, n)))
        return np.minimum(col, 1.0)             # a texel is a finished pixel: brighter than white is white


class View(Texture):
    """What an eye must see. Of each texel's ray: kind, what
    it meets (trace), and under, what is behind the bodies between the eye and the zone, which are
    meshes (what is past the zone beside its rim the texture has too, lens.gdshaderinc's lens_near). Of each pixel: near, the kind of such a body its own ray meets, or 0; seen, the colour of
    the background there (sRGB 0..255), each texel's that of the ray through its centre; judged: that colour is known, no
    texel of the pixel, nor of their squares, meeting a body or going on at RAY_MAX."""

    def __init__(self, side_i):
        super().__init__(side_i)
        shape, size = self.px.shape, self.px.size
        # the texture's corners lie far outside the picture: no pixel there
        rim = 4 * self.along
        used = (self.px > -rim) & (self.px < W + rim) & (self.py > -rim) & (self.py < H + rim)
        self.kind = np.full(size, -1); l = np.ones(size); n = np.zeros((size, 3)); way = np.zeros(size)
        u = np.nonzero(used.ravel())[0]
        rays = self.rays(self.px.ravel()[u], self.py.ravel()[u])
        self.kind[u], l[u], n[u], way[u] = trace(self.l0, self.n0, rays)
        self.tint = np.full(size, -1)           # whether a texel's mean has a body in it, once known (tinted)
        self.under = self.kind.copy()
        v = self.straight(rays, self.kind[u], way[u])
        self.under[u[v]], l[u[v]], n[u[v]], way[u[v]] = trace(self.l0, self.n0, rays[v], behind=True)
        kind = self.under
        self.colour = self.paint(kind, l, n, way)
        self.seen = self.mix(self.colour)
        # the texels whose squares have their colour whole
        known = (np.isin(self.kind, (0, 3)) & np.isin(kind, (0, 3))).reshape(shape)
        known = known[0::2] & known[1::2]
        known = np.repeat(np.repeat(known[:, 0::2] & known[:, 1::2], 2, 0), 2, 1)
        self.judged = self.share(~known.ravel()) == 0
        self.views = {f'{what} of {name}': self.judged & (self.share((kind == k) & ((l > 0) == (name == 'A'))) > 0.5)
                      for name in 'AB' for what, k in (('sky', 0), ('floor', 3))}
        x, y = (q.ravel().astype(float) for q in np.meshgrid(np.arange(W), np.arange(H)))
        self.near = self.straight_kind(x, y).reshape(H, W)
        meshes = self.share(self.kind != self.under) + (self.near > 0) > MIN_SHARE
        # may, must: the pixels that may show each kind, and that must
        self.may, self.must = {}, {}
        for k in (1, 2):
            whole = self.share(self.kind == k)
            self.may[k] = (whole > MIN_SHARE) | (self.share(kind == k) > MIN_SHARE) | (self.near == k)
            self.must[k] = (whole > 1 - MIN_SHARE) & (~meshes | (self.near == k))

    def stands(self, wrong, shown, sample=False):
        """Which of these pixels (y, x), or of a sample of them, no hair explains: a ray within HAIR px of
        its texels' centres that meets what the picture shows there (thin); a body and the floor as far as
        each other, to the half float the texture keeps the way in, or a floor the ray only touches
        (level); or, within MESH px of a mesh's edge, what is on either side of it."""
        y, x = (q[::len(q) // SAMPLE + 1 if sample else 1] for q in wrong)
        want = shown[y, x]
        bare = self.near[y, x] == 0                      # no mesh over the texture there
        left = np.ones(len(x), bool)

        def texels(explains):
            """Those left that this explains of one of their texels: (texel, what is wanted, bare)."""
            at, w = (np.stack([q[i][y, x] for q in self.four]) for i in (0, 1))
            i, j = np.nonzero(left & (w > MIN_SHARE))
            cases, back = np.unique(np.c_[at[i, j], want[j], bare[j]], axis=0, return_inverse=True)
            if len(cases):
                left[j[explains(*cases.T)[back.ravel()]]] = False
        if FOVEA:
            texels(self.across)
        texels(lambda *case: self.level(*case) | self.thin(*case, HAIRS[0]))
        if abs(self.l0) >= L and left.any():
            j = np.nonzero(left)[0]
            n = 64
            a, r = 2.399963 * np.arange(n), MESH * np.sqrt((np.arange(n) + 0.5) / n)
            px, py = ((q[j][:, None] + r * f(a)).ravel() for q, f in ((x, np.cos), (y, np.sin)))
            edge = self.straight_kind(px, py).reshape(-1, n)
            seen = [shows(trace(self.l0, self.n0, self.rays(px, py), behind=behind)[0]).reshape(-1, n) for behind in (False, True)]
            left[j[(edge != edge[:, :1]).any(1) & (np.hstack(seen) == want[j][:, None]).any(1)]] = False
        if sample:
            left[np.nonzero(left)[0][SAMPLE_CLOSE:]] = False
        texels(lambda *case: self.thin(*case, HAIRS[1]) if len(case[0]) <= CLOSE else np.zeros(len(case[0]), bool))
        return left

    def thin(self, texels, want, bare, hairs):
        """Which of these texels have a ray within HAIR px of their centres that shows what is wanted,
        where bare what is behind the bodies before the zone too. The images near the photon sphere, a
        millionth of a pixel thick, are rings round the eye's axis, the thinner the nearer: the rays are
        closest along the line across them, hairs each way."""
        px, py = self.px.ravel()[texels], self.py.ravel()[texels]
        off = [np.arccos(np.clip(self.rays(px + dx, py + dy)[:, 0], -1.0, 1.0)) for dx, dy in ((0, 0), (0.5, 0), (0, 0.5))]
        gx, gy = off[1] - off[0], off[2] - off[0]
        g = np.maximum(np.hypot(gx, gy), 1e-30)
        u = HAIR * np.geomspace(1e-4, 1.0, hairs)
        u = np.r_[-u, 0.0, u]
        a = 2 * np.pi * np.arange(RING) / RING
        ox = np.c_[np.outer(gx / g, u), np.tile(HAIR * np.cos(a), (len(px), 1))]
        oy = np.c_[np.outer(gy / g, u), np.tile(HAIR * np.sin(a), (len(px), 1))]
        rays = self.rays((px[:, None] + ox).ravel(), (py[:, None] + oy).ravel())
        found = np.zeros(len(px), bool)
        for behind in (False, True) if abs(self.l0) >= L else (False,):
            k = shows(trace(self.l0, self.n0, rays, behind=behind)[0]).reshape(ox.shape)
            found |= self.explains(k, want[:, None], texels[:, None]).any(1) & (not behind or bare > 0)
        return found

    def explains(self, kind, want, texels):
        """Whether a ray of a texel that shows this kind explains what is wanted of it. Two kinds in the
        four texels of a pixel, or in the mean of one's rays, can mix to neither's colour."""
        return (kind == want) | bool(FOVEA) & (want == 0) & (kind != shows(self.kind[texels]))

    def across(self, texels, want, _bare=None):
        """Which of these texels take the mean of rays (foveation.gdshaderinc, ZONE_RAYS) one of which shows
        what is wanted (explains): as many as the texel has pixels along it, evenly. They only look for
        the bodies in the zone, before what its middle ray sees else: that is the whole texel's
        background. How many the app tells by the middle of the texel's tile: one more or fewer than by
        its own size."""
        want = np.broadcast_to(want, len(texels))
        size, px, py = (q.ravel()[texels] for q in (self.along, self.px, self.py))
        x, y = px + 0.5 - self.g[0], py + 0.5 - self.g[1]
        r = np.maximum(np.hypot(x, y), 1e-9)
        back, _, _, far = trace(self.l0, self.n0, self.rays(px, py), only='flat')
        # all at once: a step costs trace much the same for one ray and for hundreds
        n = np.clip(np.ceil(size).astype(int)[:, None] + np.array([-1, 0, 1]), 2, ZONE_RAYS)
        at = (np.arange(ZONE_RAYS) + 0.5) / n[:, :, None] - 0.5
        j, k, i = np.nonzero((size > 1.2)[:, None, None] & (np.arange(ZONE_RAYS) < n[:, :, None]))
        at = at[j, k, i] * size[j] / r[j]
        kind, _, _, way = trace(self.l0, self.n0, self.rays(px[j] + at * x[j], py[j] + at * y[j]), only='zone', up=-FAR)
        kind = shows(np.where(np.isin(kind, (1, 2)) & (way < far[j]), kind, back[j]))
        found = np.zeros(len(texels), bool)
        found[j[self.explains(kind, want[j], texels[j])]] = True
        return found

    def tinted(self, pixels):
        """Which of these pixels mix a texel one of whose rays meets a body its middle one passes by."""
        unknown = np.unique(np.concatenate([at[pixels & (w > MIN_SHARE)] for at, w in self.four]))
        unknown = unknown[self.tint[unknown] < 0]
        self.tint[unknown] = self.across(unknown, 1) | self.across(unknown, 2)
        return pixels & (self.share(self.tint > 0) > MIN_SHARE)

    def level(self, texels, want, _bare):
        """Which of these texels have a body and the floor at one way from the eye, to a half float's last
        digit, one of them wanted; or want what their rays meet with the floor TOUCH higher or lower."""
        rays = self.rays(self.px.ravel()[texels], self.py.ravel()[texels])
        kind, _, _, way = trace(self.l0, self.n0, rays, up=-FAR)
        floor, _, _, to = trace(self.l0, self.n0, rays, bodies=())
        level = (floor == 3) & np.isin(kind, (1, 2)) & (np.abs(way - to) < to * 2.0 ** -10) & ((want == kind) | (want == 0))
        for up in (-TOUCH, TOUCH):
            level |= shows(trace(self.l0, self.n0, rays, up=up)[0]) == want
        return level


def shows(kind):
    """What a pixel shows whose ray meets this kind: 1 a ball, 2 a cube, 0 neither."""
    return np.where(np.isin(kind, (1, 2)), kind, 0)


def body_masks(img):
    """Red balls and green cubes, including the dark edges and filtered colours."""
    red = (img[..., 0] - np.maximum(img[..., 1], img[..., 2])) > 60
    green = (img[..., 1] - np.maximum(img[..., 0], img[..., 2])) > 60
    return red, green


def wrong_bodies(img, view):
    """The kind each pixel shows (1 a ball, 2 a cube, 0 neither) and where its texels say otherwise."""
    red, green = body_masks(img)
    shown = np.where(red, 1, np.where(green, 2, 0))
    wrong = np.zeros_like(red)
    for k in (1, 2):
        wrong |= np.where(shown == k, ~view.may[k], view.must[k])
    return shown, wrong & (view.share(view.kind < 0) == 0)


def check_background(img, view):
    """The background's colour against its rays': the share of another colour, whether it passes, a
    line to print, the pixels of another colour."""
    judged = view.judged
    off = judged & (np.abs(img - view.seen).max(-1) > MAX_COLOUR)
    if FOVEA and MAX_WRONG < off.sum() / max(judged.sum(), 1) < MAX_TINTED:
        tinted = view.tinted(off)
        judged, off = judged & ~tinted, off & ~tinted
    n, of = int(judged.sum()), int((view.share(np.isin(view.kind, (1, 2))) + (view.near > 0) == 0).sum())
    wrong = off.sum() / max(n, 1)
    line = (f'background: {n} px checked ({100 * n / max(of, 1):.1f}% of it, {100 * n / (W * H):.0f}% of the picture), '
            f'{100 * wrong:.3f}% of another colour')
    return wrong, n >= MIN_JUDGED * of and n >= MIN_BACKGROUND * W * H and wrong <= MAX_WRONG, line, off


def spoiled(img, other, view):
    """The eye's picture spoiled each way a wrong eye may look. Its background, the bodies left as
    they are: black and the other eye's, all of it and each view apart (the sky and the
    floor of each universe, straight and through the throat), and all of it moved by a pixel. Its
    bodies, the background left: none of them, the other eye's, each moved by a pixel."""
    here = view.judged
    for name, where in {'': here, **{' ' + name: seen for name, seen in view.views.items()}}.items():
        if name and where.sum() < MIN_VIEW * W * H:
            continue
        yield 'black' + name, np.where(where[..., None], 0, img)
        yield "the other eye's" + name, np.where(where[..., None], other, img)
    moves = [('right', 1, 1), ('left', -1, 1), ('down', 1, 0), ('up', -1, 0)]
    for name, by, axis in moves:
        yield 'a pixel ' + name, np.where(here[..., None], np.roll(img, by, axis), img)
    bodies = lambda picture: np.logical_or(*body_masks(picture))[..., None]
    bare = np.where(bodies(img), view.seen, img).astype(int)
    yield 'without its bodies', bare
    for name, picture in [("the other eye's bodies", other)] + [('its bodies a pixel ' + name, np.roll(img, by, axis)) for name, by, axis in moves]:
        yield name, np.where(bodies(picture), picture, bare)


def check_eye(pre, side_i, eye_name):
    names = ('left', 'right')
    img, other = (np.asarray(Image.open(f'{pre}_app_{name}.png').convert('RGB'), int)
                  for name in (eye_name, names[1 - names.index(eye_name)]))
    view = View(side_i)
    _, ok, line, off = check_background(img, view)
    print(f'{eye_name}: eye l {view.l0:.3f} | {line}')
    shown, wrong = wrong_bodies(img, view)
    hair = np.nonzero(wrong)
    stands = view.stands(hair, shown)
    going = float(np.mean(view.kind[view.texels()] < 0))
    seen = [int((shown == k).sum()) for k in (1, 2)]
    print(f'{eye_name}: balls on {seen[0]} px, cubes on {seen[1]}; {len(stands)} px differ from their rays, '
          f'{int(stands.sum())} from any within {HAIR} px; {100 * going:.3f}% of the rays still going')
    for y, x in np.transpose(hair)[stands][:10]:
        print(f'  ({x}, {y}): the picture shows {("neither", "a ball", "a cube")[shown[y, x]]}')
    ok &= not stands.any() and going <= MAX_GOING
    ok &= all(n >= MIN_BODY for n, group in zip(seen, (BALLS, CUBES)) if group)
    # The check must notice a spoiled eye here and now, or its PASS says nothing: a limit loosened
    # too far, a view it does not look at.
    blind, least = [], (np.inf, 'none')
    for name, bad in spoiled(img, other, view):
        share, passes = check_background(bad, view)[:2]
        if passes:
            show, bad_px = wrong_bodies(bad, view)
            passes = not view.stands(np.nonzero(bad_px), show, sample=True).any()
            if passes:
                blind.append(name)
        elif 'bodies' not in name:
            least = min(least, (share, name))
    print(f'{eye_name}, spoiled: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each way noticed')
          + f'; of its background the least, {least[1]}, {100 * least[0]:.1f}% of another colour')
    if os.environ.get('CURVED_DIFF'):
        out = (img * 0.4).astype(np.uint8)
        out[hair] = np.where(stands[:, None], (255, 255, 0), (120, 80, 0))
        out[off] = (255, 0, 255)
        Image.fromarray(out).save(f'{pre}_diff_{eye_name}.png')
    return ok and not blind


def main(args):
    pre = args[0]
    with open(pre + '.json') as f:
        load(json.load(f))
    eyes = args[1:2] or ['left', 'right']
    results = [check_eye(pre, i, name) for i, name in enumerate(('left', 'right')) if name in eyes]
    print('PASS' if results and all(results) else 'FAIL')


if __name__ == '__main__':
    main(sys.argv[1:])
