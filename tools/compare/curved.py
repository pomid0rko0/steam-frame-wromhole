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

MAX_EDGE = 1.5          # px a body may show past where it must,
MAX_DEEP = 2.0          # and how far inside it must not lack
MAX_FAR = 10            # px
MAX_SOUGHT = 2000       # px: of more astray none is sought an image thinner than a pixel for
REACH = 2               # px: how far a picture is moved to see whether it fits better there
FEW = 20                # px: fewer say nothing: what an image or an outline may have wrong besides
MAX_GAIN = 0.08         # of an outline's pixels, how much better it may fit moved, and
MAX_GROWN = 0.35        # how many more or fewer of its kind there may be
MIN_THERE = 0.6         # of an image's pixels that must show its kind within REACH px
MIN_CHANGED = 100       # px: a body moved or of another size is tried where that changes as many, and
MIN_ROUND = 0.6         # as much of its outline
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
BODY_LIGHT = 0.2, 1.5   # the darkest a body's channel is in foveation's texture (the 4 of curved_check.gd in the
                        # sky's light alone, at a cube's dark edge), and one that shows it
MIN_VIEW = 0.01         # of the picture: a view of the background as large is spoiled apart too
MIN_SHARE = 1e-3        # a texel's share of a pixel's colour from which it can show in 8 bits
MAX_GOING = 5e-4        # of the picture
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


def trace(l0, n0, D4, smax=RAY_MAX, bodies=(1, 2), gap=0, turn=None, more=None, half_turns=0, texture=None):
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
    a crossing a column: which ray, l, beta (n = (0, cos, sin)), the way there, the half turns made.
    And of what it meets which body it is (body: the balls first, then the cubes; -1 none).
    texture[m]: only the bodies foveation's texture has count (drawn_by): the ones out in a flat
    universe seen through the zone, or by these rays that pass it near, and of those in the zone the
    images past the meshes'."""
    m = D4.shape[0]
    kind = np.full(m, -1); hit_l = np.zeros(m); hit_n = np.zeros((m, 3)); way = np.zeros(m)
    g = np.full(m, np.inf)
    if turn is not None:
        turn.fill(0)
    solid = [(number, code, body, seg, off) for number, (code, body, seg, off) in enumerate(
                 [(1, body, seg_ball, gap_ball) for body in BALLS] + [(2, body, seg_box, gap_box) for body in CUBES]) if code in bodies]
    centres = np.array([body[0] for _, _, body, _, _ in solid]).reshape(-1, 4)
    reach = np.array([body[1] if code == 1 else 2.0 * body[2] for _, code, body, _, _ in solid])
    which = np.full(m, -1)
    if texture is not None and turn is None:
        turn = np.zeros(m)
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
            what, met_body = np.zeros(len(k), int), np.full(len(k), -1)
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
                    number, code, body, seg, off = solid[one]
                    j = i[c == one]
                    u = seg(P0[j], P1[j], *body)
                    if texture is not None:
                        ray = idx[k[j]]
                        there = turn[ray] >= (ZONE_IMAGES - 1) * np.pi if in_zone(code, body) else (s[k[j]] > 0) | (abs(l0) < L) | texture[ray]
                        u = np.where(there, u, 2.0)
                    first = u < best[j]
                    what[j[first]] = code
                    met_body[j[first]] = number
                    best[j[first]] = u[first]
                    if gap == code:
                        to = idx[k[j]]
                        g[to] = np.minimum(g[to], off(P0[j], P1[j], *body))
                clear[k] = s[k] + far.min(1) - (2 * np.maximum(g[idx[k]], 0.0) if gap else 0.0)
            h0, h1 = P0[:, 2] + lift, P1[:, 2] + lift
            u = np.where((h0 > 0) & (h1 <= 0), h0 / np.where(h0 > h1, h0 - h1, 1.0), 2.0)
            first = u < best
            what[first] = 3
            met_body[first] = -1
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
            which[to] = met_body[met]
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
        more.update(start=start, aim=aim, before=before, straight=straight, body=which)
        if half_turns:
            more['cross'] = np.concatenate(cross, 1)
    if gap:
        return kind, hit_l, hit_n, way, g
    return kind, hit_l, hit_n, way


def in_zone(code, body):
    """Whether a body reaches into the curved zone's ball: the app draws those as the zone's meshes,
    up to ZONE_IMAGES images of each (Renderer.out_of_zone)."""
    C, size = body[0], body[-1]
    reach = size if code == 1 else np.sqrt(3.0) * size
    return abs(abs(C[3]) - h) > 1e-6 or np.linalg.norm(C[:3]) < Rout + reach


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
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../godot/inputs.json')) as f:
    ZONE_IMAGES = json.load(f)['layout']['ZONE_IMAGES']      # images of a body the meshes draw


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
    bodies = Bodies(back)
    mixed = back.share(bodies.lit > 0) > MIN_SHARE
    _, ok, line, off = check_background(img, back, mixed)
    print(f'{eye_name}: eye l {back.l0:.3f} | {line}')
    # The check must notice a spoiled eye here and now, or its PASS says nothing: a limit loosened
    # too far, a view it does not look at.
    tried = {name: check_background(bad, back, mixed)[:2] for name, bad in spoiled(img, other, back)}
    blind = [name for name, (_, passes) in tried.items() if passes]
    least = min(tried, key=lambda name: tried[name][0])
    print(f'{eye_name}, its background spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed')
          + f'; the least, {least}, {100 * tried[least][0]:.1f}% of another colour')
    return check_bodies(f'{eye_name}', bodies, img, off, pre) and ok and not blind


def check_bodies(eye_name, bodies, img, off, pre):
    """Whether a picture has the bodies it must, and spoiled each way would not pass."""
    show = bodies.shows(img)
    astray = int(bodies.far(show)[0].sum())
    # with so many the search would go on for minutes and change nothing
    fine = bodies.fine(show) if astray <= MAX_SOUGHT else None
    faults, (astray, lacking, share, gain, grown) = bodies.wrong(show, fine)
    if bodies.going > MAX_GOING * W * H:
        faults.append(f'{bodies.going} rays still going')
    faults += [f'no {what} to see' for what, group, k in (('ball', BALLS, 1), ('cube', CUBES, 2)) if group and not (bodies.want == k).any()]

    print(f'{eye_name}: {len(bodies.names) - 1} images of bodies on {int((bodies.want > 0).sum())} px, {astray} px of a body far from any, '
          f'{lacking} inside one lack it, {100 * share:.0f}% of an image at least there, the worst outline {gain:.2f} '
          f'of what it may better moved, the worst size {grown:.2f} of what it may off' + (f': {"; ".join(faults[:8])}' if faults else ''))
    if os.environ.get('CURVED_DIFF'):
        out = (img * 0.4).astype(np.uint8)
        out[bodies.known & (bodies.want > 0) & (show != bodies.want)] = 255, 255, 0
        out[bodies.known & (bodies.want == 0) & (show > 0)] = 0, 255, 255
        out[off] = 255, 0, 255
        Image.fromarray(out).save(f'{pre}_diff_{eye_name}.png')
    if faults:
        # spoiling it more may mend it
        return False
    tried = [(name, bodies.wrong(bad, fine & (bad == show))[0]) for name, bad in bodies.spoiled(show)]
    blind = [name for name, found in tried if not found]
    print(f'{eye_name}, its bodies spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed'))
    return bool(tried) and not blind


class Bodies:
    """Which body an eye must see where: want [H, W], 0 none, 1 a ball, 2 a cube; known: where a ray says
    so (and it is not left out). Which body it is (body: the balls first, then the cubes; -1 none),
    which image of it (image: the half turns round the throat its light has made), how far away (way).
    A body out in the eye's own flat universe is a mesh, and so are the first ZONE_IMAGES images of one
    in the curved zone: there a pixel shows what its own ray meets. Everything else is what the
    picture's quad draws, by the pixel or, with foveation, by the texel (docs/geometry.md)."""

    def __init__(self, back, ignore=None):
        self.back, e = back, D['eyes'][back.side]
        y, x = (q.ravel().astype(float) for q in np.mgrid[:H, :W])
        turn, more = np.zeros(H * W), {}
        kind, _, _, way = trace(back.l0, back.n0, to_tangent(back.n0, pixel_rays(e, x, y), back.axes), turn=turn, more=more)
        body, image = more['body'], (turn / np.pi).astype(int)
        self.known, self.going = kind.reshape(H, W) >= 0, int((kind < 0).sum())
        if ignore is not None:
            self.known &= ~ignore
        self.want = self.kinds(body)
        self.lit = np.zeros(back.px.size, int)      # the kind each of foveation's texels shows
        self.mesh, self.steady = np.ones(H * W, bool), np.zeros((H, W), bool)
        if FOVEA:
            zone = np.array([in_zone(1, q) for q in BALLS] + [in_zone(2, q) for q in CUBES] + [False])
            self.mesh = (body >= 0) & np.where(zone[body], image < ZONE_IMAGES, more['straight'])
            self.texture(e, body, image, way)
        self.body, self.image, self.way = (np.where(self.want > 0, q, none).reshape(H, W)
                                           for q, none in ((body, -1), (image, -1), (way, np.inf)))
        self.want, self.mesh = self.want.reshape(H, W), self.mesh.reshape(H, W)
        self.dist = {k: ndimage.distance_transform_edt(self.want != k) for k in (1, 2)}
        self.deep = sum(np.where(ndimage.distance_transform_edt(self.want == k) > MAX_DEEP, k, 0) for k in (1, 2))
        # each image a number, its pixels
        named, number = np.unique(self.body * 10 ** 6 + self.image, return_inverse=True)
        self.names = [(int(q) // 10 ** 6, int(q) % 10 ** 6) for q in named]
        number = number.reshape(H, W)
        self.number = np.where(self.known & (self.want > 0), number, -1)
        self.outlines(number)
        # what each image, and each body, has to itself: the pixels with no other of the kind next to them,
        # by which it is seen to be missing
        self.lone = [(self.number[q], q) for q in [self.apart(self.number)]]
        whose = np.where(self.number >= 0, self.body, -1)
        self.lone += [(len(self.names) + whose[q], q) for q in [self.apart(whose)]]
        self.sizes = sum(np.bincount(which, minlength=len(self.long)) for which, _ in self.lone)

    def kinds(self, body):
        return np.where(body < 0, 0, np.where(body < len(BALLS), 1, 2))

    def texture(self, e, body, image, way):
        """The pixels no mesh covers, of foveation's texture."""
        back = self.back
        rays, px, py = back.rays[back.used], back.px.ravel()[back.used], back.py.ravel()[back.used]
        beside = np.zeros(len(rays), bool)
        if abs(back.l0) >= L:
            # next to the zone's disc, within two texels, the texture has what is seen straight too
            aside = np.linalg.norm(pixel_rays(e, px + 2 * back.along.ravel()[back.used], py) - pixel_rays(e, px, py), axis=1)
            r = r_of(back.l0)
            b = r * np.linalg.norm(rays[:, 1:], axis=1)
            beside = (np.sign(back.l0) * rays[:, 0] < 0) & (b > Rout) & (b < Rout + aside * np.sqrt(np.maximum(r * r - b * b, 0.0)))
        turn, more = np.zeros(len(rays)), {}
        far = trace(back.l0, back.n0, rays, texture=beside, turn=turn, more=more)[3]
        texel = [np.full(back.px.size, none) for none in (-1, -1, np.inf)]
        for to, what in zip(texel, (more['body'], (turn / np.pi).astype(int), far)):
            to[back.used] = what
        self.lit = self.kinds(texel[0])
        # the texels all across which the rays meet the kind (a quarter of a pixel off too): an image
        # thinner than that comes and goes with the last digits of the eye's place
        i = np.flatnonzero(self.lit[back.used])
        dx, dy = np.array([(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)]).T[..., None]
        off = to_tangent(back.n0, pixel_rays(e, (px[i] + dx).ravel(), (py[i] + dy).ravel()), back.axes)
        same = trace(back.l0, back.n0, off, texture=np.tile(beside[i], 4))[0].reshape(4, -1) == self.lit[back.used[i]]
        steady = np.zeros(back.px.size, bool)
        steady[back.used[i[same.all(0)]]] = True
        self.dark, lit = (back.mix(np.where(self.lit[:, None] > 0, light * np.eye(3)[self.lit - 1], back.colour))
                          for light in BODY_LIGHT)
        self.own = np.stack([back.share(self.lit == k) > MIN_SHARE for k in (1, 2, 3)], -1)
        self.want = np.where(self.mesh, self.want, shown(lit).ravel())
        # a pixel's body: its heaviest texel's that has one
        at, w = (np.stack([q[i] for q in back.four]).reshape(4, -1) for i in (0, 1))
        top = np.take_along_axis(at, np.argmax(w * (self.lit[at] > 0), 0)[None], 0)[0]
        self.steady = steady[top].reshape(H, W)
        for to, what in zip((body, image, way), texel):
            to[~self.mesh] = what[top[~self.mesh]]

    def shows(self, img):
        """The kind each pixel of a picture shows. How a body is lit is not worked out, but the test's
        have one channel each: where the texture shows one, in part or whole, the other channels are
        known, and its own is not under the darkest."""
        show = shown(img)
        if FOVEA:
            right = np.where(self.own, img >= self.dark - MAX_COLOUR, np.abs(img - self.dark) <= MAX_COLOUR).all(-1)
            show = np.where(right & ~self.mesh, self.want, show)
        return show

    def apart(self, which):
        """The pixels round which, a pixel past REACH, nothing of their kind must show but their own image or
        body (which: its number, -1 none)."""
        alone = (which >= 0) & (self.mesh | self.steady)
        clear = REACH + 1
        padded, kind = np.pad(which, clear, constant_values=-1), np.pad(self.want, clear)
        for dy in range(2 * clear + 1):
            for dx in range(2 * clear + 1):
                near = np.s_[dy:dy + H, dx:dx + W]
                alone &= (padded[near] == which) | (kind[near] != self.want)
        return alone

    def outlines(self, number):
        """The bodies' outlines: where two kinds, or one and none, are side by side, the line is the
        nearer body's: it goes where that body goes. own: of each pixel near a line the image whose it
        is; long: how many pixels long each image's is."""
        line = np.full((H, W), -1)
        for axis in (0, 1):
            a, b = [slice(None)] * 2, [slice(None)] * 2
            a[axis], b[axis] = slice(None, -1), slice(1, None)
            a, b = tuple(a), tuple(b)
            part = (self.want[a] != self.want[b]) & self.known[a] & self.known[b]
            whose = np.where(self.way[a] <= self.way[b], number[a], number[b])
            line[a] = np.where(part, whose, line[a])
            line[b] = np.where(part, whose, line[b])
        off, at = ndimage.distance_transform_cdt(line < 0, 'chessboard', return_indices=True)
        near = (off <= REACH) & self.known
        near[:REACH] = near[-REACH:] = near[:, :REACH] = near[:, -REACH:] = False
        self.near = np.nonzero(near)
        self.whose = line[at[0][self.near], at[1][self.near]]
        # which body (a column) each image (a row) is of
        self.code = self.kinds(np.array([b for b, _ in self.names]))
        self.of_body = (np.array([b for b, _ in self.names])[:, None] == np.arange(len(BALLS) + len(CUBES))).astype(int)
        long = np.bincount(line[line >= 0], minlength=len(self.names)) / 2
        self.long = np.r_[long, long @ self.of_body]

    def fits(self, show):
        """How a picture fits each image's outline, and each body's, all its images taken as one: how many
        fewer pixels near it show another kind than they must if it is moved by up to REACH px; and how
        many more there show the body's kind than must."""
        y, x = self.near
        want, n = self.want[self.near], len(self.names)
        off = np.stack([np.bincount(self.whose[show[y + dy, x + dx] != want], minlength=n)
                        for dy in range(-REACH, REACH + 1) for dx in range(-REACH, REACH + 1)])
        off = np.hstack([off, off @ self.of_body])
        kind = np.r_[self.code, 0][self.whose]
        grown = np.bincount(self.whose, (show[self.near] == kind).astype(int) - (want == kind), minlength=n)
        return off[len(off) // 2] - off.min(0), grown @ self.of_body

    def wrong(self, show, fine=None):
        """What is wrong with the kinds a picture shows, a line a fault, and how near it is to one (the
        pixels astray and lacking, the least share of an image there is, how much of what they may the
        worst outline fits better moved, the worst body is larger or smaller). fine: pixels astray that
        are right."""
        astray, lacking = self.far(show)
        if fine is not None:
            astray &= ~fine
        astray, lacking = int(astray.sum()), int(lacking.sum())
        there = np.zeros((H, W), bool)
        for k in (1, 2):
            there |= (self.want == k) & ndimage.binary_dilation(show == k, np.ones((2 * REACH + 1, 2 * REACH + 1)))
        share = sum(np.bincount(which[there[where]], minlength=len(self.long)) for which, where in self.lone)
        share = np.where(self.sizes >= FEW, share / np.maximum(self.sizes, 1), 1.0)
        gain, grown = self.fits(show)
        gain = gain / (FEW + MAX_GAIN * self.long)
        grown = np.abs(np.r_[np.zeros(len(self.names)), grown]) / (FEW + MAX_GROWN * self.long)
        faults = [f'{n} px {what}' for n, what in ((astray, 'show a body where none is near'), (lacking, 'inside a body lack it')) if n > MAX_FAR]
        for bad, what in ((share < MIN_THERE, 'missing'), (gain > 1, 'moved'), (grown > 1, 'of another size')):
            faults += [f'{self.name(i)} {what}' for i in np.nonzero(bad)[0]]
        return faults, (astray, lacking, float(share.min()), float(gain.max()), float(grown.max()))

    def name(self, i):
        """The i-th image's name, or past those a body's."""
        body, image = self.names[i] if i < len(self.names) else (i - len(self.names), None)
        what = f'ball {body}' if body < len(BALLS) else f'cube {body - len(BALLS)}'
        return what if image is None else f'{what}, image {image}'

    def far(self, show):
        """The pixels that show a kind farther than MAX_EDGE px from where it must be, and those that lack
        one as far inside it."""
        astray = np.zeros((H, W), bool)
        for k in (1, 2):
            astray |= (show == k) & (self.dist[k] > MAX_EDGE)
        return astray & self.known, (self.deep > 0) & (show != self.deep) & self.known

    def fine(self, show):
        """Which of the pixels astray are right all the same: a ray within MAX_EDGE px of the pixel, or
        within a quarter of a pixel of a texel it mixes, meets that kind (thin)."""
        right = np.zeros((H, W), bool)
        for k in (1, 2):
            far = self.far(np.where(show == k, k, 0))[0]
            y, x = np.nonzero(far)
            right[y, x] = self.thin(x, y, k, MAX_EDGE, np.zeros(len(x), bool))
            far &= ~right
            if FOVEA and far.any():
                at = self.back.texels(far)
                met = np.zeros(self.back.px.size, bool)
                met[at] = self.thin(self.back.px.ravel()[at], self.back.py.ravel()[at], k, 0.25, np.ones(len(at), bool))
                right |= far & (self.back.share(met) > MIN_SHARE)
        return right

    def thin(self, xs, ys, kind, reach, alone):
        """Whether a ray within reach px of pixels (xs, ys)'s centres meets a body of that kind first: an
        image thinner than a pixel, a hundredth of one at a cube's corner on the eye's axis, which the
        rays at the centres all pass by and the rasterizer draws where a triangle covers one. Sought by
        Newton's steps on how near a ray comes to the kind's bodies (trace's gap, its gradient across
        the picture by rays THIN_H px off), from the centre, then from the ray of a grid round it
        (THIN_GRID across the reach) that comes nearest (the nearest stretch of a ray jumps from one way
        round the throat to another, and with it the gap's gradient), until a ray meets one (and no body
        of the other kind in front, but where alone)."""
        e, l0, n0, axes = D['eyes'][self.back.side], self.back.l0, self.back.n0, self.back.axes

        def meets(j, x, y):
            k, _, _, _ = trace(l0, n0, to_tangent(n0, pixel_rays(e, x, y), axes))
            return (k == kind) | alone[j]

        def gaps(x, y):
            return trace(l0, n0, to_tangent(n0, pixel_rays(e, x, y), axes), bodies=(kind,), gap=kind)[4]

        def newton(j, x, y):
            ok = np.zeros(len(j), bool)
            x = x.copy(); y = y.copy()
            live = np.ones(len(j), bool)
            for _ in range(THIN_STEPS):
                i = np.nonzero(live)[0]
                if len(i) == 0:
                    break
                m = len(i)
                gp = gaps(np.r_[x[i], x[i] + THIN_H, x[i]], np.r_[y[i], y[i], y[i] + THIN_H])
                g0 = gp[:m]
                gx, gy = (gp[m:2 * m] - g0) / THIN_H, (gp[2 * m:] - g0) / THIN_H
                met = g0 <= 0
                if met.any():
                    ok[i[met]] = meets(j[i[met]], x[i[met]], y[i[met]])
                    live[i[met]] = False
                gg = gx * gx + gy * gy
                go = ~met & np.isfinite(g0) & (gg > 0)
                live[i[~met & ~go]] = False
                i = i[go]
                x[i] -= THIN_OVER * g0[go] * gx[go] / gg[go]
                y[i] -= THIN_OVER * g0[go] * gy[go] / gg[go]
                live[i[np.hypot(x[i] - xs[j[i]], y[i] - ys[j[i]]) > reach]] = False
            return ok
        found = newton(np.arange(len(xs)), xs.astype(float), ys.astype(float))
        # the pixels left, all at once: many short traces cost more than a long one
        left = np.flatnonzero(~found)
        if not len(left):
            return found
        u = np.linspace(-1.0, 1.0, THIN_GRID)
        gu, gv = [a.ravel() for a in np.meshgrid(u, u)]
        disc = np.hypot(gu, gv) <= 1.0
        gu, gv = gu[disc], gv[disc]
        j = np.repeat(left[:, None], len(gu), 1)
        px, py = xs[j] + reach * gu, ys[j] + reach * gv
        gp = gaps(px.ravel(), py.ravel()).reshape(j.shape)
        hit = gp <= 0
        found[j[hit][meets(j[hit], px[hit], py[hit])]] = True
        more = ~found[left]
        b = np.argsort(gp[more], axis=1)[:, :THIN_STARTS]
        j, px, py = (np.take_along_axis(a[more], b, 1).ravel() for a in (j, px, py))
        found[j[newton(j, px, py)]] = True
        return found

    def spoiled(self, show):
        """The kinds a picture shows spoiled each way a body may be wrong in it: each gone, each of its
        images, each a pixel aside, larger and smaller, each drawn over one of the other kind that hides
        it."""
        n = len(BALLS) + len(CUBES)
        long, code = self.long[len(self.names):], self.kinds(np.arange(n))
        whose = np.where(self.number >= 0, self.body, -1)
        for i in np.nonzero(self.sizes >= FEW)[0]:
            yield f'{self.name(i)} gone', np.where(self.number == i if i < len(self.names) else whose == i - len(self.names), 0, show)
        for b in np.nonzero(long >= FEW)[0]:
            here = whose == b
            way = np.where(here, self.way, np.inf)
            around = show[tuple(ndimage.distance_transform_edt(here, return_distances=False, return_indices=True))]
            near, far, bad = here.copy(), np.zeros_like(here), {}
            for move, by, axis in MOVES:
                # over what is farther, and leaving what is round it
                to = np.roll(way, by, axis)
                there = np.roll(here, by, axis) & (here | (to < self.way))
                bad[move] = np.where(there, code[b], np.where(here, around, show))
                near |= there
                far |= here & np.roll(~here, by, axis) & (np.roll(self.way, by, axis) > self.way)
            bad['a pixel larger'] = np.where(near, code[b], show)
            bad['a pixel smaller'] = np.where(far, around, show)
            for how, kinds in bad.items():
                if (kinds != show).sum() >= max(MIN_CHANGED, MIN_ROUND * long[b]):
                    yield f'{self.name(len(self.names) + b)} {how}', kinds
        for k in (1, 2):
            y, x = np.nonzero((self.want == k) & self.known)
            e, more = D['eyes'][self.back.side], {}
            trace(self.back.l0, self.back.n0, to_tangent(self.back.n0, pixel_rays(e, x.astype(float), y.astype(float)), self.back.axes), bodies=(3 - k,), more=more)
            # (a strip along what shows of the kind behind is no more than an edge a pixel off)
            clear = self.dist[3 - k][y, x] > MAX_EDGE
            pairs, which = np.unique(np.stack([self.body[y, x], more['body']]), axis=1, return_inverse=True)
            for i, (front, behind) in enumerate(pairs.T):
                on = which.ravel() == i
                if behind >= 0 and (on & clear).sum() >= FEW:
                    bad = show.copy()
                    bad[y[on], x[on]] = 3 - k
                    yield f'{self.name(len(self.names) + behind)} over {self.name(len(self.names) + front)}', bad


def shown(img):
    """The kind of body each pixel shows: 1 a ball, 2 a cube, 0 none."""
    red, green = body_masks(img)
    return np.where(red, 1, np.where(green, 2, 0))


def main(args):
    pre = args[0]
    with open(pre + '.json') as f:
        load(json.load(f))
    eyes = args[1:2] or ['left', 'right']
    results = [check_eye(pre, i, name) for i, name in enumerate(('left', 'right')) if name in eyes]
    print('PASS' if results and all(results) else 'FAIL')


if __name__ == '__main__':
    main(sys.argv[1:])
