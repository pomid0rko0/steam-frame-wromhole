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
height r(l) n_z + lift goes through 0.
Checks per eye:
  background: every pixel no body's colour is in or next to, against the colour its ray brings: the
    floor's lines and cells after the haze, or the sky and its sun, of the universe it ends in
    (Backdrop). At most MAX_WRONG of them may be more than MAX_COLOUR off. An eye with less than
    MIN_JUDGED of its background judged, or with background on less than MIN_BACKGROUND of the
    picture, fails: nobody looked at it;
  the check itself: the picture's background spoiled each way a wrong eye may look (spoiled: black,
    the other eye's, moved by a pixel, whole or a view of it) must fail that very check, every way,
    or the eye fails; and so must the bodies: the balls alone and the cubes alone moved by a pixel,
    or a pixel larger, and the kind behind drawn over the one that hides it, where at least MIN_HIDDEN px of it are
    hidden. An eye at a new place, a new look or a looser limit the check would be blind with shows
    here, not in the headset;
  bodies: in a band round each body's outline in the picture and inside it, the pixels whose ray
    meets a red ball or a green cube against the picture's red and green: at most MAX_FAR
    mismatches beyond MAX_EDGE px of the traced outline, and each body's image's centre within
    MAX_OFFSET px (images of at least MIN_IMAGE px and MIN_THICK: the slivers near the throat's
    photon sphere, a pixel or two thick, move by a pixel with the last digits of the eye's place,
    and the outline's check takes them), and an outline of MIN_OUTLINE px or longer fits the
    picture best where it is: moved by up to 2 px it may fit by MAX_GAIN of its pixels better, and
    the picture may pass it, by however little, on MAX_PAST of them (a centre
    says nothing of an image's size, or of one the picture's edge cuts, and foveation's coarse
    texels blur it); rays still going at RAY_MAX are left out, at most MAX_GOING of the picture, and so is a pixel
    whose ray a quarter of a pixel off its centre is;
  every image: on a grid of every GRID-th pixel, a traced body where the picture shows none within
    MAX_EDGE px counts as a mismatch too (an image the picture lacks);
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
from g spans sqrt(1 + (m (r - r0))^2) pixels along r beyond r0 (fewer across), one within. The same
texels are worked out here, for the background and for the bodies: a body's pixel is right if it is
what a mesh shows there or what the texture does, to the same limits as without foveation. Only for
the images' centres MAX_OFFSET is that many times the larger.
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
MAX_GAIN = 0.15         # of an outline's pixels: right ones fit by up to 0.06 better moved, and of each
                        # kind moved by a pixel each way an eye has one that fits by 0.34 or more
MAX_PAST = 0.18         # of them too: right ones are passed on up to 0.11, a pixel larger on 0.52 or more
MIN_OUTLINE = 150       # on a shorter one a few pixels say nothing
MIN_HIDDEN = 100        # px of a body behind another kind's from which their order is tried wrong
BAND = 4
MIN_IMAGE = 30          # px: an image's centre is checked if it has this many
MIN_THICK = 2.0         # and its pixels are this many times its outline's (a disc of radius 4 px: 2)
STEP = 0.05             # m: RK4 steps on the fillets (a chord strays 0.3 mm from the path), and
STEP_CYL = 0.1          # steps on the cylinder (0.4 mm); out in a flat universe a chord is exact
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
BODY_LIGHT = 5.8        # a body's one channel in foveation's texture, which keeps more than 1: the 4 of
                        # curved_check.gd in the brightest light (look_body). It shows in a pixel that
                        # takes a tenth of its texel's colour: a darker one would leave the picture's
                        # outlines wider than these on their sunny side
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
    global D, FOVEA, rho0, h, R, lift, Lc, th0, L, Rout, W, H, BALLS, CUBES
    D = scene
    FOVEA = D.get('fovea') or None
    rho0, h, R = D['profile']
    lift = D['lift']
    Lc = max(h - R, 0.0)
    th0 = float(np.arcsin(max(1.0 - h / R, 0.0)))
    L = Lc + R * (np.pi / 2 - th0)
    Rout = rho0 + R
    if lift <= Rout + STEP:     # a fillet's last step ends so far out
        raise ValueError('the floor reaches the curved zone: trace() and Backdrop look for it outside alone')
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


def trace(l0, n0, D4, smax=RAY_MAX, bodies=(1, 2), gap=0, turn=None, more=None, half_turns=0):
    """Rays from (l0, n0) along unit tangent vectors D4 [m, 4]: what each meets first: 1 a ball,
    2 a cube, 3 the floor, 0 the sky, -1 still going at smax; the l, n of that place (the sky's: FAR
    out, so n is the ray's direction there) and the way to it. Only the
    body kinds in bodies are there. With gap a kind (1, 2), also how near each ray's steps come to
    a body of that kind on its way (gap_ball, gap_box: the least; negative where it meets one).
    Optional output turn[m]: unwrapped angle (rad) to the hit, including whole cylinder jumps.
    more, a dict for more of each ray: its last straight stretch, out in a flat universe, if it ends
    on one: from where (start, R^4's xyz), which way (aim), the way there (before); straight, whether
    that is the way from the eye, not from the curved zone. And with half_turns, where the rays cross
    the surface n.x = 0 within as many half turns round the throat: cross, an array of five rows,
    a crossing a column: which ray, l, beta (n = (0, cos, sin)), the way there, the half turns made."""
    m = D4.shape[0]
    kind = np.full(m, -1); hit_l = np.zeros(m); hit_n = np.zeros((m, 3)); way = np.zeros(m)
    g = np.full(m, np.inf)
    if turn is not None:
        turn.fill(0)
    solid = [(code, body, seg, off) for code, group, seg, off in ((1, BALLS, seg_ball, gap_ball), (2, CUBES, seg_box, gap_box))
             if code in bodies for body in group]
    centres = np.array([body[0] for _, body, _, _ in solid]).reshape(-1, 4)
    reach = np.array([body[1] if code == 1 else 2.0 * body[2] for code, body, _, _ in solid])
    start, aim, before, straight = np.zeros((m, 3)), np.zeros((m, 3)), np.zeros(m), np.zeros(m, bool)
    cross, turned = [np.zeros((5, 0))], np.zeros(m)
    # the rays on their way: which, how far, how far they go for sure without meeting a body, where
    begun = 0
    idx, s, clear, now = np.zeros(0, int), np.zeros(0), np.zeros(0), np.zeros((8, 0))
    on = np.zeros(0, bool)               # those of them still going
    while begun < m or on.any():
        # the next block joins the last of those before it: a few go on for thousands of steps, and
        # a step costs much the same for one ray and for hundreds
        if begun < m and on.sum() < BLOCK // 4:
            block = D4[begun:begun + BLOCK]
            n = len(block)
            idx = np.r_[idx, begun:begun + n]
            s, clear, on = np.r_[s, np.zeros(n)], np.r_[clear, np.zeros(n)], np.r_[on, np.ones(n, bool)]
            now = np.hstack([now, np.vstack([np.full(n, l0), np.tile(n0, (n, 1)).T, block.T])])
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
        hs = np.full(len(idx), STEP)
        # in the cylinder: by the closed form, a step where a body may be met, else a jump to the
        # next such place (just short of it) or the cylinder's end
        jumped = np.zeros(len(idx), bool)
        if a:
            at = now[:, cyl]
            end = cyl_end(at[0], at[4])
            jmp = cyl_jump(at, centres, reach, np.minimum(smax - s[cyl], end))
            jumped[cyl] = big = jmp > STEP_CYL
            hc = np.where(big, jmp * (1 - 1e-9) - 1e-6, np.minimum(STEP_CYL, np.maximum(end, 1e-9)))
            if half_turns:
                # and no further than a hair past the next crossing of the surface n.x = 0
                om = np.maximum(np.linalg.norm(at[5:8], axis=0), 1e-300)
                to_surface = np.mod(np.arctan2(-at[1], at[5] / om), np.pi) * rho0 / om
                hc = np.where(turned[idx[cyl]] < half_turns, np.minimum(hc, to_surface + 1e-7), hc)
            hs[cyl] = np.maximum(hc, 1e-9)
            new[:, cyl] = cyl_go(at, hs[cyl])
        # out in a flat universe light goes straight: one chord, exact however long, and the bodies
        # and the floor on it are met by it as by any step's
        if b > a:
            hs[flat], new[:, flat], past = flat_go(now[:, flat])
        if len(idx) > b:
            new[:, b:] = rk4(now[:, b:], STEP)
        # what the step meets first, how far along it (over 1: nothing). The floor is out in the
        # flat universes, clear of the zone, and a jump goes nowhere near a body
        may = ~jumped & (s + hs > clear) if solid else np.zeros(len(idx), bool)
        may[flat] = True
        k = np.flatnonzero(may)
        on = s + hs < smax
        done = np.ones(len(idx))                  # how much of the step the ray makes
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
            done[hit] = f
            if more is not None:
                w = met & out
                to = idx[k[w]]
                start[to] = P0[w, :3]
                aim[to] = (P1[w, :3] - P0[w, :3]) / hs[k[w], None]
                before[to] = s[k[w]]
                straight[to] = s[k[w]] == 0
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
        if half_turns:
            # along a chord the place goes evenly, not its direction from the centre
            p, q = now[1:4].copy(), new[1:4].copy()
            p[:, flat] *= r_of(now[0, flat])
            q[:, flat] *= r_of(new[0, flat])
            f = np.where((p[0] > 0) != (q[0] > 0), p[0] / np.where(p[0] != q[0], p[0] - q[0], 1.0), 2.0)
            made = np.linalg.norm(now[5:8], axis=0) * hs / (np.pi * r_of(0.5 * (now[0] + new[0])))
            made[flat] = np.arccos(np.clip(dot(now[1:4, flat], new[1:4, flat]), -1.0, 1.0)) / np.pi
            soon = turned[idx] < half_turns
            if a:
                # and round the cylinder a jump may both start and end next to the surface
                f[cyl] = np.where(soon[cyl], to_surface / hs[cyl], 2.0)
            w = np.flatnonzero((f <= done) & soon)
            f = f[w]
            place = p[:, w] + f * (q[:, w] - p[:, w])
            r = np.linalg.norm(place, axis=0)
            l = now[0, w] + f * (new[0, w] - now[0, w])
            part = made[w] * f
            out = (w >= a) & (w < b)
            l[out] = np.sign(now[0, w[out]]) * (L + r[out] - Rout)
            part[out] = np.arccos(np.clip(dot(now[1:4, w[out]], place[:, out]) / r[out], -1.0, 1.0)) / np.pi
            cross.append(np.stack([idx[w], l, np.arctan2(place[2], place[1]), s[w] + f * hs[w], turned[idx[w]] + part]))
            turned[idx] += made
        s, now = s + hs, new
    if more is not None:
        more.update(start=start, aim=aim, before=before, straight=straight)
        if half_turns:
            more['cross'] = np.concatenate(cross, 1)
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


def pattern(light, dark, xy, fw, px):
    """The floor's pattern (linear) at the chart place xy: a checker of metre cells, light and dark,
    averaged over the footprint fw, white lines between them. px: how many of the picture's pixels
    across what is coloured is (a texel of foveation's), over which the cells' edges are wider and
    the lines, a pixel wide, cover less."""
    fw = np.maximum(fw, 1e-4)
    crowded = fw.max(-1, keepdims=True)
    # the mean of a square wave of period 2 over a box, along each axis: +1 on even cells
    box = fw * (1 + 0.5 * smoothstep(1.0, 2.0, px))[:, None]
    area = lambda x: np.abs(np.mod(x, 2.0) - 1.0)            # its integral, up to sign and a constant
    wave = (area(xy - box / 2) - area(xy + box / 2)) / box
    odd = 0.5 - 0.5 * np.prod(wave, -1, keepdims=True) * (1 - smoothstep(0.35, 0.8, crowded))
    col = dark * (1 - odd) + light * odd
    half = (LOOK['LINE'] / px)[:, None]
    line = np.clip(np.minimum(half + 0.5 - np.abs(xy - np.round(xy)) / fw, 2 * half), 0.0, 1.0)
    return col + (1 - col) * 0.75 * line.max(-1, keepdims=True) * (1 - smoothstep(0.15, 0.35, crowded))


def hazed(col, l, way):
    """The floor's colour through the haze: it fades to the horizon's."""
    haze = 1 - np.exp(-way / LOOK['HAZE'])[:, None]
    return col * (1 - haze) + np.where((l > 0)[:, None], LOOK['HORIZON_A'], LOOK['HORIZON_B']) * haze


def look_floor(l, way, xy, fw, px):
    """The floor's colour (linear), way metres off at the chart place xy of l's universe."""
    A = (l > 0)[:, None]
    a, b = LOOK['FLOOR_A'].reshape(2, 3), LOOK['FLOOR_B'].reshape(2, 3)
    return hazed(pattern(np.where(A, a[0], b[0]), np.where(A, a[1], b[1]), xy, fw, px), l, way)


def srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return 255 * np.where(x <= 0.0031308, 12.92 * x, 1.055 * x ** (1 / 2.4) - 0.055)


class Texels:
    """An eye's rays, whatever they show, and how its picture is mixed of them. It is coloured at the
    centres of texels, its pixels or, with foveation (fovea: g's x and y, r0, m), those of
    foveation's texture (docs/geometry.md): the place at q texels from g is r / F(r) q pixels from
    it, and a pixel takes the bilinear mix of the four texels round it. half_turns: trace's."""

    def __init__(self, side_i, fovea=None, half_turns=0):
        e = D['eyes'][side_i]
        self.l0, self.n0, self.axes = eye_of(e)
        gx, gy, r0, m = fovea or (0.0, 0.0, np.inf, 1.0)

        def forth(r):      # F
            return np.where(r > r0, r0 + np.arcsinh(m * np.maximum(r - r0, 0.0)) / m, r) if fovea else r
        # each axis: the texels from the picture's one end to the other and two more, by whole squares
        axis = []
        for g, size in ((gx, W), (gy, H)):
            first = int(np.floor(-forth(np.float64(g)))) - 2
            first -= (first + int(g)) % 2
            axis.append(np.arange(first, first + 2 * (int(np.ceil(forth(np.float64(size - g)) - first)) // 2 + 2)))
        qx, qy = np.meshgrid(axis[0] + 0.5, axis[1] + 0.5)
        F = np.hypot(qx, qy)
        t = m * np.maximum(F - r0, 0.0)
        across = np.where(F > r0, (r0 + np.sinh(t) / m) / F, 1.0) if fovea else np.ones_like(F)
        along = np.cosh(t)
        self.px, self.py = gx + across * qx - 0.5, gy + across * qy - 0.5      # as pixel_rays has them
        # the texture's corners lie far outside the picture: no pixel there
        rim = 4 * along
        used = (self.px > -rim) & (self.px < W + rim) & (self.py > -rim) & (self.py < H + rim)
        shape = used.shape
        self.rays = to_tangent(self.n0, pixel_rays(e, self.px.ravel(), self.py.ravel()), self.axes)
        kind = np.full(F.size, -1); l = np.ones(F.size); n = np.zeros((F.size, 3)); way = np.zeros(F.size)
        u = np.nonzero(used.ravel())[0]
        more = {}
        kind[u], l[u], n[u], way[u] = trace(self.l0, self.n0, self.rays[u], bodies=(), more=more, half_turns=half_turns)
        self.kind, self.l, self.n, self.way, self.used, self.more = kind, l, n, way, u, more
        self.shape, self.side, self.along, self.size = shape, side_i, along, np.sqrt(along * across).ravel()
        # each pixel's place among the texels, and its four
        X, Y = np.meshgrid(np.arange(W) + 0.5 - gx, np.arange(H) + 0.5 - gy)
        r = np.hypot(X, Y)
        k = np.where(r > r0, forth(r) / np.maximum(r, 1e-9), 1.0)
        x, y = X * k - 0.5 - axis[0][0], Y * k - 0.5 - axis[1][0]
        ix, iy = np.floor(x).astype(int), np.floor(y).astype(int)
        x -= ix; y -= iy
        self.four = [((iy + j) * shape[1] + ix + i, (x if i else 1 - x) * (y if j else 1 - y)) for j in (0, 1) for i in (0, 1)]
        self.ends = self.share(kind < 0) == 0
        self.views = {f'{what} of {name}': self.share((kind == k) & ((l > 0) == (name == 'A'))) > 0.5
                      for name in 'AB' for what, k in (('sky', 0), ('floor', 3))}

    def footprint(self, x):
        """How much x, a value a texel (or a row of them), changes to the next texel, across and down."""
        x = x.reshape(self.shape + (-1,))
        d = np.abs(np.repeat(x[:, 1::2] - x[:, 0::2], 2, 1)) + np.abs(np.repeat(x[1::2] - x[0::2], 2, 0))
        return d.reshape(-1, x.shape[-1])

    def mix(self, colour):
        """The picture (sRGB) of these texels' colours (linear)."""
        return srgb(sum(w[..., None] * colour[at] for at, w in self.four))

    def share(self, texels):
        """How much of each pixel's colour comes from these texels, 0..1."""
        return sum(w * texels[at] for at, w in self.four)

    def texels(self, pixels):
        """The texels these pixels mix."""
        return np.unique(np.concatenate([at[pixels & (w > MIN_SHARE)] for at, w in self.four]))

    def meets(self, texels, bodies=(1, 2)):
        """What the rays of these texels meet with these bodies there (trace's kinds; 0 for the other
        texels). Foveation's texture has bodies too (docs/geometry.md, the tail and what is seen
        through the lens), a texel's all over the pixels that mix it."""
        kind = np.zeros(self.px.size, int)
        if FOVEA:
            kind[texels] = trace(self.l0, self.n0, self.rays[texels], bodies=bodies)[0]
        return kind


TRACED = {}             # texels_of's: a place's pictures all have the same rays, and those cost the most


def texels_of(side_i, fovea=None, half_turns=0):
    """Texels, traced once for all pictures of a place."""
    place = json.dumps([D[k] for k in ('profile', 'lift', 'size', 'eyes', 'head')], default=np.ndarray.tolist)
    if TRACED.get('place') != place:
        TRACED.clear()
        TRACED['place'] = place
    key = side_i, tuple(fovea or ())
    if key not in TRACED or TRACED[key][0] < half_turns:
        TRACED[key] = half_turns, Texels(side_i, fovea, half_turns)
    return TRACED[key][1]


class Backdrop(Texels):
    """What an eye must see where no body is: seen [H, W, 3], sRGB 0..255; ends [H, W]: its rays end.
    Each texel's colour is that of the ray through its centre, the floor's pattern filtered over the
    texel's own footprint: its ray's place on the floor against its neighbour's in the 2 x 2 square
    the GPU differentiates in."""

    def __init__(self, side_i, half_turns=0):
        vars(self).update(vars(texels_of(side_i, FOVEA and FOVEA[4 * side_i:4 * side_i + 4], half_turns)))
        self.colour = self.colours()
        self.seen = self.mix(self.colour)

    def colours(self):
        """Each texel's colour (linear)."""
        xy = chart(self.l, r_of(self.l)[:, None] * self.n)[:, :2]
        return np.where((self.kind == 3)[:, None], look_floor(self.l, self.way, xy, self.footprint(xy), self.size),
                        look_sky(self.l, chart(self.l, self.n)))


def body_masks(img):
    """Red balls and green cubes, including the dark edges and filtered colours."""
    red = (img[..., 0] - np.maximum(img[..., 1], img[..., 2])) > 60
    green = (img[..., 1] - np.maximum(img[..., 0], img[..., 2])) > 60
    return red, green


# a pixel each way: the axis of a picture's array and the step
MOVES = (('a pixel right', 1, 1), ('a pixel left', -1, 1), ('a pixel down', 1, 0), ('a pixel up', -1, 0))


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
    for name, by, axis in MOVES:
        moved = np.roll(img, by, axis)
        yield name, np.where((here & np.roll(here, by, axis))[..., None], moved, img)


def check_eye(pre, side_i, eye_name):
    names = ('left', 'right')
    img, other = (np.asarray(Image.open(f'{pre}_app_{name}.png').convert('RGB'), int)
                  for name in (eye_name, names[1 - names.index(eye_name)]))
    back = Backdrop(side_i)
    mixed = back.share(np.isin(back.meets(back.texels(~open_background(img))), (1, 2))) > MIN_SHARE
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
    line, same, able = check_bodies(pre, side_i, eye_name, img, back, off)
    print(f'{eye_name}: {line}')
    return ok and not blind and same and able


def centres_apart(a, b):
    """How far apart the centres of two sets of pixels are."""
    if not a.any() or not b.any():
        return 99.0
    return float(np.hypot(*(np.subtract(*(np.mean(np.nonzero(x), 1) for x in (a, b))))))


def check_bodies(pre, side_i, eye_name, img, back, wrong_background):
    """The bodies' images in the picture against the traced ones: a line to print, whether they
    pass, whether bodies moved by a pixel would not have."""
    e = D['eyes'][side_i]
    l0, n0, axes = back.l0, back.n0, back.axes
    red, green = body_masks(img)
    body = red | green
    # every image: rays on a coarse grid over the whole picture
    gy, gx = np.mgrid[0:H:GRID, 0:W:GRID]
    gy = gy.ravel(); gx = gx.ravel()
    gk, _, _, _ = trace(l0, n0, to_tangent(n0, pixel_rays(e, gx.astype(float), gy.astype(float)), axes))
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
    # the bodies: a band round the picture's outlines and the grid's traced bodies, and inside
    seed = body.copy()
    seed[gy[gk == 1], gx[gk == 1]] = True
    seed[gy[gk == 2], gx[gk == 2]] = True
    region = ndimage.binary_dilation(seed, iterations=BAND + GRID)
    # With foveation an image is a mesh, drawn by the pixel, or a part of the texture, by the texel:
    # a pixel must be right one way or the other. Per kind: the pixels all of whose texels' rays
    # meet it (must); those any of whose texels may show it (lit) or all (full), if behind a body of the other kind
    # too: that one may be a mesh, drawn over the texture at its own pixels alone; those that mix a
    # texel with the other kind behind this one (behind); those that mix a texel that may show it,
    # its centre off the kind's traced images (stray, below)
    lit, must, behind = {}, {}, {}
    if FOVEA:
        at = back.texels(region)
        front = back.meets(at)
        hidden = {code: back.meets(np.nonzero(front == 3 - code)[0], (code,)) == code for code in (1, 2)}
        for code in (1, 2):
            lit[code] = (front == code) | hidden[code]
            must[code] = back.share(front == code) > 1 - MIN_SHARE
            behind[code] = back.share(hidden[3 - code]) > MIN_SHARE
        fgx, fgy, fr0, fm = FOVEA[4 * side_i:4 * side_i + 4]
        texel = np.hypot(1.0, fm * np.maximum(np.hypot(*np.ogrid[0.5 - fgy:H - fgy, 0.5 - fgx:W - fgx]) - fr0, 0.0))
        ty, tx = (np.clip(np.rint(q.ravel()), 0, size - 1).astype(int) for q, size in ((back.py, H), (back.px, W)))
    lack = np.zeros(len(gk), bool)
    for code, shown in ((1, red), (2, green)):
        near = ndimage.binary_dilation(shown, iterations=int(MAX_EDGE) + 1)
        lack |= (gk == code) & ~near[gy, gx] & (must[code][gy, gx] if FOVEA else True)
        if FOVEA:
            # must knows nothing of an image under two texels wide, nor of one a mesh draws: of any image
            # the picture has to show something within the widest texel's reach
            wide = ndimage.binary_dilation(shown, iterations=int(np.ceil(MAX_EDGE * texel.max())) + 1)
            lack |= (gk == code) & ~wide[gy, gx]
    li = np.nonzero(lack)[0]
    lack[li] = steady(gx[li].astype(float), gy[li].astype(float), gk[li], True)
    lacking = int(lack.sum())
    ok = lacking == 0
    line = f'{lacking} grid rays meet a body the picture lacks'
    # even one missing steady hit fails this eye: no need to look on
    if not ok and not os.environ.get('CURVED_DIFF'):
        return line, False, False
    ys, xs = np.nonzero(region)
    d = pixel_rays(e, xs.astype(float), ys.astype(float))
    kind, _, _, _ = trace(l0, n0, to_tangent(n0, d, axes))
    known = np.ones_like(red)
    known[ys, xs] = kind >= 0
    ref_red = np.zeros_like(red); ref_green = np.zeros_like(green)
    ref_red[ys, xs] = kind == 1; ref_green[ys, xs] = kind == 2
    # the bodies as meshes show them and, with foveation, as the texture does
    drawn = [(ref_red, ref_green)]
    if FOVEA:
        colour = back.colour.copy()
        colour[front == 1] = (BODY_LIGHT, 0.0, 0.0)
        colour[front == 2] = (0.0, BODY_LIGHT, 0.0)
        drawn.append(body_masks(back.mix(colour)))
    noticed, back_by, size_by, wrong_by = {}, [], [], []
    going = int((~known).sum())
    line += f', {going} rays still going'
    ok &= going <= MAX_GOING * W * H

    def lacked(A, Rf, code, dist):
        """The kind's traced pixels beyond its outline that the picture, having the kind at A, lacks."""
        far = Rf & ~A & known & (dist > MAX_EDGE)
        if FOVEA:
            # what is behind this kind shows where the mesh in front ends, a texel or so past its
            # edge; further inside it the wrong one is in front
            far &= must[code] & (~behind[code] | (dist > MAX_EDGE * texel))
        fy, fx = np.nonzero(far)
        far[fy, fx] = steady(fx.astype(float), fy.astype(float), np.full(len(fx), code), True)
        return far
    # The bodies are of one colour channel (curved_check.gd): a mesh's pixel has nothing of the others,
    # the texture's only where all its texels show the body
    pure = np.sort(img, -1)[..., 1] <= MAX_COLOUR
    kinds = []
    for name, A, Rf, code, group in (('balls', red, ref_red, 1, BALLS), ('cubes', green, ref_green, 2, CUBES)):
        dist = ndimage.distance_transform_edt(~(Rf ^ ndimage.binary_erosion(Rf)))   # px to the traced outline
        other = (ref_green if code == 1 else ref_red)
        # where the texture smears the kind past its images, and where no way of drawing shows it pure
        stray, none = np.zeros_like(A), ~Rf & ~other & known
        if FOVEA:
            stray = back.share(lit[code] & ~Rf[ty, tx]) > MIN_SHARE
            none &= back.share(lit[code]) <= 1 - MIN_SHARE
        lab, nb = ndimage.label(ndimage.binary_dilation(Rf, iterations=2))
        kinds.append((name, A, Rf, code, other, dist))
        nearest = lab[tuple(ndimage.distance_transform_edt(lab == 0, return_distances=False, return_indices=True))]
        # the images to measure: their pixels, whether whole, the outline's length and, of one long
        # enough, what is compared for each way it may be drawn: its corner, it, the band round its edge
        measured = []
        for k in range(1, nb + 1):
            img_k = Rf & (lab == k)
            ry, rx = np.nonzero(img_k)
            length = int((img_k & ~ndimage.binary_erosion(img_k)).sum())
            if len(rx) < MIN_IMAGE or len(rx) < MIN_THICK * length:
                continue
            ways = []
            for shown in drawn if length >= MIN_OUTLINE else ():
                want = shown[code - 1] & (nearest == k)
                if not want.any():
                    continue
                wy, wx = np.nonzero(want)
                y0, x0 = np.maximum((wy.min() - 4, wx.min() - 4), 2)
                box = np.s_[y0:min(wy.max() + 5, H - 2), x0:min(wx.max() + 5, W - 2)]
                # but where the other kind is, however drawn, or another image of its own
                band = ndimage.binary_dilation((want ^ ndimage.binary_erosion(want))[box], iterations=3) & (nearest == k)[box]
                for both in drawn:
                    band &= ~both[2 - code][box]
                ways.append((y0, x0, want[box], band))
            whole = rx.min() > 0 and ry.min() > 0 and rx.max() < W - 1 and ry.max() < H - 1
            measured.append((lab == k, img_k, whole, length, ways))

        def images(A, pure):
            """The kind's images where the picture has A, pure where of no other colour: how far off
            the worst centre is (px), None if no image is whole; how much better, in shares of its
            outline, each long enough fits moved by a pixel or two; on what share of each the picture
            passes it."""
            worst, gains, past = None, [], []
            shown = A & ~(stray & ~Rf)
            for reg, img_k, whole, length, ways in measured:
                fits = []
                for y0, x0, want, band in ways:
                    h, w = want.shape
                    off = {(dx, dy): int(((A[y0 + dy:y0 + dy + h, x0 + dx:x0 + dx + w] ^ want) & band).sum())
                           for dx in range(-2, 3) for dy in range(-2, 3)}
                    fits.append((min(off.values()), off[0, 0]))
                if fits:
                    best, here = min(fits)      # drawn that way
                    gains.append((here - best) / length)
                    past.append((A & pure & none & reg).sum() / length)
                if whole:
                    ry, rx = np.nonzero(img_k)
                    off = centres_apart(img_k, shown & reg)
                    if FOVEA:
                        off /= texel[int(ry.mean()), int(rx.mean())]
                    worst = max(worst or 0.0, off)
            return worst, max(gains, default=0.0), max(past, default=0.0), len(gains)
        worst, gain, past, outlines = images(A, pure)
        line += (f' | {name} {nb} images: ' + ('no centre' if worst is None else f'worst centre {worst:.2f} px off')
                 + f', {outlines} outlines fit up to {gain:.2f} better moved, are passed on up to {past:.2f}')
        def passes(worst, gain, past, _):
            return (worst or 0.0) <= MAX_OFFSET and gain <= MAX_GAIN and past <= MAX_PAST
        ok &= (nb >= 1 or not group) and passes(worst, gain, past, outlines)
        if not group:
            continue
        for way, by, axis in MOVES:
            got = images(np.roll(A, by, axis), np.roll(pure, by, axis))
            noticed[f'{name} {way}'] = not passes(*got)
            back_by += [got[1]] if outlines else []
        larger = ndimage.binary_dilation(A)
        got = images(larger, pure | (larger & ~A))
        noticed[f'{name} a pixel larger'] = not passes(*got)
        size_by += [got[2]] if outlines else []
    # the kind behind drawn over the one that hides it
    for name, A, Rf, code, other, dist in kinds:
        fy, fx = np.nonzero(Rf & A)
        under = trace(l0, n0, to_tangent(n0, pixel_rays(e, fx.astype(float), fy.astype(float)), axes), bodies=(3 - code,))[0] == 3 - code
        if under.sum() >= MIN_HIDDEN:
            spoilt = A.copy()
            spoilt[fy[under], fx[under]] = False
            got = lacked(spoilt, Rf, code, dist).sum()
            noticed[f'{name} behind what they hide'] = got > MAX_FAR
            wrong_by.append(got)
    blind = [way for way in noticed if not noticed[way]]
    line += f'; the bodies spoiled {len(noticed)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed')
    line += (f', the least: {min(back_by):.2f} better moved back, {min(size_by):.2f} of an outline passed' if back_by else '')
    line += (f', {min(wrong_by)} px in the wrong order' if wrong_by else '')
    able = bool(noticed) and not blind
    # with moved bodies the search below goes through every displaced pixel
    if not ok and not os.environ.get('CURVED_DIFF'):
        return line, False, able
    far_all = np.zeros_like(red)
    for name, A, Rf, code, other, dist in kinds:
        # the picture's body where the rays pass by
        far = A & ~Rf & region & known & (dist > MAX_EDGE)
        if FOVEA:
            far &= back.share(lit[code]) <= MIN_SHARE
        fy, fx = np.nonzero(far)
        far[fy, fx] = steady(fx.astype(float), fy.astype(float), np.full(len(fx), code), False)
        # where the other kind is in front: its pixel the other kind's image lacks, judged by that
        # kind's outline; this kind's own only if no ray of the pixel meets it without the other
        # kind there
        fy, fx = np.nonzero(far & other)
        far[fy, fx] = steady(fx.astype(float), fy.astype(float), np.full(len(fx), code), False, bodies=(code,))
        # its image may be thinner than a pixel
        fy, fx = np.nonzero(far)
        far[fy, fx] = ~thin(fx, fy, code, np.full(len(fx), MAX_EDGE), other[fy, fx])
        # and so may a texel's, seen all over the pixels that mix it
        if FOVEA and far.any():
            at = back.texels(far)
            met = np.zeros(back.px.size, bool)
            met[at] = thin(back.px.ravel()[at], back.py.ravel()[at], code, np.full(len(at), 0.25), np.ones(len(at), bool))
            far &= back.share(met) <= MIN_SHARE
        far |= lacked(A, Rf, code, dist)
        far_all |= far
        line += f' | {name}: {int(((A ^ Rf) & region & known).sum())} px differ, {int(far.sum())} beyond {MAX_EDGE} px of the outline'
        ok &= far.sum() <= MAX_FAR
    if os.environ.get('CURVED_DIFF'):
        out = (img * 0.4).astype(np.uint8)
        for A, Rf, c in ((red, ref_red, (255, 80, 80)), (green, ref_green, (80, 255, 80))):
            out[Rf & ~A & known] = c
            out[A & ~Rf & region & known] = (np.array(c) * 0.35).astype(np.uint8)
        out[gy[lack], gx[lack]] = (255, 255, 255)
        out[far_all] = (255, 255, 0)
        out[wrong_background] = (255, 0, 255)
        Image.fromarray(out).save(f'{pre}_diff_{eye_name}.png')
    return line, ok, able


def main(args):
    pre = args[0]
    with open(pre + '.json') as f:
        load(json.load(f))
    eyes = args[1:2] or ['left', 'right']
    results = [check_eye(pre, i, name) for i, name in enumerate(('left', 'right')) if name in eyes]
    print('PASS' if results and all(results) else 'FAIL')


if __name__ == '__main__':
    main(sys.argv[1:])
