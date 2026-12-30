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
  every pixel, the bodies' too: its colour is one that must be there or next to it, but for single pixels, and
    small spots where a hair of the ray's direction decides (Near): nothing is there that must not be;
  with foveation, that its texture is the sharpest where the eye looks (check_gaze);
  both kinds of bodies are there to see, but for what the test says is not (the json's unseen);
  bodies: which body each pixel shows is worked out from the rays too (Bodies), the front one of all,
    whether a mesh of the app's draws it, by the pixel, or the picture's quad or foveation's texture, by
    the texel. The picture's red (balls) and green (cubes) are held against that:
      - no more than MAX_FAR pixels in all show a body farther than MAX_EDGE px from where one must be (but an
        image thinner than a pixel, which the ray at its centre passes by: thin), or lack one
        deeper than MAX_DEEP px inside it, or show the kind behind it there;
      - each body, and each image light makes of it round the throat, is there: MIN_THERE of its pixels
        that have no other of its kind next to them show it within REACH px, and so do all but MAX_BARE of
        the pixels a body covers all across (sure);
      - each stands where it must: moved by up to REACH px it fits its outline no better (by MAX_GAIN of
        the outline's pixels and FEW more), its patch's centre is within MAX_OFFSET px, and it covers no
        more and no less (by MAX_GROWN, MAX_GROWN_BALL of its outline and FEW; a ball in the curved zone as its mesh is, flat
        between its columns: sights.py's ball). A pixel each way is less
        than a mesh may be off here and there, so an image is judged by its whole outline: the part of it
        where it is in front, since the rest goes with what hides it;
      - of the pixels the texture's bodies tint, at most MAX_TINTED are of another colour than the mix of
        their texels, and each image of them is as strong as its texels make it (by MAX_ARC);
  the check itself: a limit so loose that a wrong eye passes or a view nobody looks at would show in no right picture, so
    the picture is spoiled each way a wrong eye may look, and each must fail that very check, or the eye
    does (a spoil so small that a right eye may be as far off is not tried: how many are not is printed). The background (spoiled): black, the other eye's, moved by a pixel, whole or a view of it, a black square here and there. The
    bodies (Bodies.spoiled): each gone, each of its images gone, each patch of them gone, each moved by a
    pixel each way, a pixel larger and smaller, each drawn over one of the other kind that hides it, those the
    floor in the curved zone hides drawn over it; all of the texture's gone, and moved by a pixel.
   python3 tools/compare/curved.py prefix [left|right]   (prefix.json, prefix_app_left.png, prefix_app_right.png;
                                                          an eye named: that eye alone)
Rendered with foveation (the json's fovea: each eye's g x, y, r0 and m, foveation.gd's warp), the
background, what is seen through the lens and the tail come from a texture whose texel at r pixels
from g spans sqrt(1 + (m (r - r0))^2) pixels along r beyond r0 (fewer across), one within. The same
texels are worked out here, for the background and for the bodies.
With CURVED_DIFF=1 in the environment it writes prefix_diff_left.png, _right.png: the picture dimmed,
where it lacks a body yellow, where it shows one too many cyan, the background of another colour magenta."""
import json, os, re, sys
import numpy as np
from PIL import Image
from scipy import ndimage
from scipy.spatial.distance import cdist

MAX_EDGE = 1.5          # px a body may show past where it must,
MAX_DEEP = 2.0          # and how far inside it must not lack
MAX_FAR = 10            # px of both together: right eyes have up to 8
MAX_BARE = 0            # px a body covers all across may have none of its kind round them: no app's mesh is left
                        # out for being thin there (ZoneSections.CULL_PX), and right eyes have none
MAX_GAP = 3             # px: nor, along the rows and the columns, one of a grid (GRID) all rays of which meet it, but each another
                        # image, with gaps between: those next to the line across the throat, thinner than a pixel
GAP = 6                 # px: none so far round one is tried
GRID = 4                # px between the pixels asked that
MAX_SOUGHT = 2000       # px: of more astray none is sought an image thinner than a pixel for
REACH = 2               # px: how far a picture is moved to see whether it fits better there
FEW = 20                # px: fewer say nothing: what an image or an outline may have wrong besides
MAX_GAIN = 0.08         # of an outline's pixels, how much better it may fit moved, and
MAX_GROWN = 0.25        # how many more or fewer of its kind there may be of a cube: right ones up to 0.90 of that, FEW and all,
MAX_GROWN_BALL = 0.2    # and of a ball: 0.83
AZIMUTHS = 64           # columns of the balls' meshes in the curved zone (Renderer.ZONE_AZIMUTHS; an image so thin that a
                        # mesh of fewer does is off by a fraction of a pixel, Renderer.ZONE_LODS)
MIN_MESH = 60           # px: of an image of fewer they leave nothing to speak of
MIN_THERE = 0.6         # of an image's pixels that must show its kind within REACH px
MAX_OFFSET = 0.47       # px between the centres of a patch of one kind, as it must be and as it shows (right ones up to 0.43),
MIN_THICK = 2.0         # of one of as many pixels to one of its outline, whole in the picture
MIN_TINT = 10           # of 255: where foveation's texture has a body in a pixel's colour by as much,
MAX_TINTED = 0.03       # that many of them may be of another colour: right ones up to 0.01, moved by a pixel from 0.07 on;
MAX_TAILED = 0.08       # and with those next to a body in the zone, that a texel shows by its middle ray, all of it or nothing: right ones up to 0.06
MAX_ARC = 0.5           # an image of those is as strong as its texels make it (1; gone 0) but for so much: right ones 0.75 to 1.2
MAX_LOOSE = 0.25        # and as much of it at most by texels the eye's last digits decide
MIN_CHANGED = 100       # px: a body moved or of another size is tried where that changes as many, and
MIN_ROUND = 0.6         # as much of its outline
STEP = 0.05             # m: RK4 steps on the fillets (a chord strays 0.3 mm from the path), and
STEP_CYL = 0.1          # steps on the cylinder (0.4 mm); out in a flat universe a chord is exact. A throat
                        # smaller than the video's takes them in proportion (load)
BLOCK = 8192            # rays traced at once: more than fit the core's cache take longer each
SPARE = 0.99            # of the distance to a body counts for leaving it out of a ray's steps: the rest
                        # is for the steps' error and the boxes' axes, rounded to float32
FAR = 1e7               # m: where a ray that passes the curved zone by ends if it meets nothing
NEAR_BY = 1e4           # m: the bodies out in the flat universes are nearer
RAY_MAX = 30000.0       # m along a ray at most (the cylinder's jumps make a long one cheap)
MAX_COLOUR = 3          # of 255, any channel: the GPU's float32 and the picture's 8 bits
NEXT = 1                # px: a pixel's colour is one of those that must be as near, or between them (Near)
MAX_SPOT = 35           # px: of a spot no colour near explains, where a hair decides what a texel shows (Backdrop.undecided), or
MAX_SPOT_TEXELS = 4     # texels, as much as one of foveation's texture spreads over: which of two things it shows a
                        # hair may decide; or
MAX_SPOT_LONG = 4       # texels from end to end (a line too many is long and thin)
MAX_SURE = 15           # px, and a texel, but no more than MAX_SPOT: of one no hair decides (9, or 11 of half a texel), but one
                        # pixel across next to field lines
MAX_STRANGE = 0.004     # of the picture: all of them together. Right ones up to 0.0027,
MAX_DECIDED = 0.0002    # and but for those a hair decides 0.00015,
MAX_BY_LINES = 0.0005   # and next to field lines, a pixel here and there of whose edges is another's, 0.00033
HAIR = 0.5              # rad: light that has turned so much more or less a quarter of a pixel off shows another thing
SQUARE = 12             # px: a black square as wide, or three texels, must be noticed, tried
SQUARES = 160           # px apart
SPECK = 5               # px: and one as wide, or two texels in all, where no hair decides what is there
TRIED = 70, 8, 8        # px, and texels in all or from end to end: a spot of more must be noticed
MAX_WRONG = 0.002       # of the background: where a hair of the ray's direction decides (the photon
                        # sphere's rings, the sun's rim) a right eye has up to half of this, and the
                        # background moved by one pixel ten times this
MIN_JUDGED = 0.8        # of the background: with foveation the texels that show a body take the rest
MIN_BACKGROUND = 0.5    # of the picture
BODY_LIGHT = 0.2, 1.5   # the darkest a body's channel is in foveation's texture (the 4 of curved_check.gd in the
                        # sky's light alone, at a cube's dark edge), and one that shows it
MIN_VIEW = 0.01         # of the picture: a view of the background as large is spoiled apart too
SHARE_RAYS = 32         # through a texel, to tell how much of it a body past the zone, a sun or an object covers, and
FINE_RAYS = 16          # through one of a pixel, but four times as many
MANY_ROUND = 0.1        # where they turn round the throat by so much, radians, from one side of it to the other: images may be thinner there than one part in sixteen
SHARE_OFF = 0.05        # by how much the picture's may be off that: half a pixel of an edge's place, in texels up to ten pixels wide. These rays tell it to 0.03
FULL_OFF = 0.01         # and by how much one of a texel all covered: its corner may be past an edge that none of these rays is
SUN_FAR = 1e6           # m: a sun is a ball so far off that where it is seen from does not matter
MIN_WEIGHT = 0.02       # and one whose colour can make it strange
MIN_SHARE = 1e-3        # a texel's share of a pixel's colour from which it can show in 8 bits
MAX_GOING = 5e-4        # of the picture
MAX_GAZE = 0.015        # of its width: foveation follows the gaze no closer (Foveation.GAZE_SLACK of half of it), and by whole pixels
ROUND = np.add.outer(np.abs(np.arange(-2, 3)), np.abs(np.arange(-2, 3))) < 4         # within 2 px and a bit
QUARTERS = np.array([(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)]).T[..., None]   # px off a centre
CLOSE = np.linspace(-0.36, 0.36, 17)[:, None]      # and as far off along the way to the throat's centre in the picture
THIN_STEPS = 8          # Newton's steps towards an image thinner than a pixel at most
THIN_H = 0.01           # px: the rays off a pixel's centre for the gradient of their gap
THIN_OVER = 1.1         # a step goes this much past where the gap's line crosses 0 (into the body)
THIN_GRID = 13          # rays across the reach's disc round a pixel to start Newton's steps from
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


def place_of(C):
    """The point C of R^4's (l, n)."""
    r, a = np.linalg.norm(C[:3]), abs(C[3])
    l = L + r - Rout if r >= Rout else a if a <= Lc else Lc + R * (np.arctan2(a - (h - R), Rout - r) - th0)
    return float(np.copysign(l, C[3])), C[:3] / r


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
    global D, FOVEA, rho0, h, R, lift, Lc, th0, L, Rout, W, H, BALLS, CUBES, ZONED, step, step_cyl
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
    # which bodies are drawn as the curved zone's (Renderer._zone_bodies): meshes, up to ZONE_IMAGES images of
    # each. Those that reach into it, whatever the app says: rays look for the others out in the flat universes alone, and one
    # wrongly left out would be missing here as well. And those the app draws so besides: that changes not what they look like, but
    # whether by the pixel or by the texel of foveation
    ZONED = np.array([np.linalg.norm(C[:3]) < Rout + size for C, size in BALLS + [(C, np.sqrt(3.0) * half) for C, _, half in CUBES]], bool)
    if D.get('zone') is not None:
        ZONED |= np.array(D['zone'], bool)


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


def trace(l0, n0, D4, smax=RAY_MAX, bodies=(1, 2), gap=0, turn=None, more=None, texture=None, only=None, floor=True):
    """Rays from (l0, n0) along unit tangent vectors D4 [m, 4]: what each meets first: 1 a ball,
    2 a cube, 3 the floor, 0 the sky, -1 still going at smax; the l, n of that place (the sky's: FAR
    out, so n is the ray's direction there) and the way to it. Only the
    body kinds in bodies are there, and the floor if floor. With gap a kind (1, 2), also how near each ray's steps come to
    a body of that kind on its way (gap_ball, gap_box: the least; negative where it meets one).
    Optional output turn[m]: unwrapped angle (rad) to the hit, including whole cylinder jumps.
    only[body]: of the bodies (the balls first, then the cubes) those there.
    more, a dict for more of each ray: its last straight stretch, out in a flat universe, if it ends
    on one (flat): from where (start, R^4's xyz), which way (aim), the way there (before) and its turn so far
    (turned); straight, whether that is the way from the eye, not from the curved zone.
    And of what it meets which body it is (body: the balls first, then the cubes; -1 none).
    texture[m]: only the bodies foveation's texture has count: the ones out in a flat universe seen
    through the zone, or by these rays that pass it near from where they are nearest to it on, and of
    those in the zone the images past the meshes'."""
    m = D4.shape[0]
    kind = np.full(m, -1); hit_l = np.zeros(m); hit_n = np.zeros((m, 3)); way = np.zeros(m)
    g = np.full(m, np.inf)
    if turn is not None:
        turn.fill(0)
    solid = [(number, code, body, seg, off) for number, (code, body, seg, off) in enumerate(
                 [(1, body, seg_ball, gap_ball) for body in BALLS] + [(2, body, seg_box, gap_box) for body in CUBES]) if code in bodies and (only is None or only[number])]
    centres = np.array([body[0] for _, _, body, _, _ in solid]).reshape(-1, 4)
    reach = np.array([body[1] if code == 1 else 2.0 * body[2] for _, code, body, _, _ in solid])
    which = np.full(m, -1)
    if turn is None and not (texture is None and more is None):
        turn = np.zeros(m)
    turned_to = np.zeros(m)
    start, aim, before = np.zeros((m, 3)), np.zeros((m, 3)), np.zeros(m)
    on_flat, straight = np.zeros((2, m), bool)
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
            what, met_body = np.zeros(len(k), int), np.full(len(k), -1)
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
                    number, code, body, seg, off = solid[one]
                    j = i[c == one]
                    u = seg(P0[j], P1[j], *body)
                    if texture is not None:
                        ray = idx[k[j]]
                        # (the zone's: not a body the ray is in already as its images past the meshes' begin; zone_tail.gdshaderinc)
                        if ZONED[number]:
                            there = (turn[ray] >= (ZONE_IMAGES - 1) * np.pi) & (u > 0)
                        else:
                            p, d = P0[j, :3], P1[j, :3] - P0[j, :3]
                            nearest = u * np.sum(d * d, -1) > -np.sum(p * d, -1)
                            there = (s[k[j]] > 0) | (abs(l0) < L) | (texture[ray] & nearest)
                        u = np.where(there, u, 2.0)
                    first = u < best[j]
                    what[j[first]] = code
                    met_body[j[first]] = number
                    best[j[first]] = u[first]
                    if gap == code:
                        to = idx[k[j]]
                        g[to] = np.minimum(g[to], off(P0[j], P1[j], *body))
                # (one that jumps onto the floor ends there)
                clear[k] = s[k] + np.where(jumped[k], 0.0, far.min(1)) - (2 * np.maximum(g[idx[k]], 0.0) if gap else 0.0)
            h0, h1 = P0[:, 2] + lift, P1[:, 2] + lift
            u = np.where((h0 > 0) & (h1 <= 0), h0 / np.where(h0 > h1, h0 - h1, 1.0), 2.0)
            u = np.where(k < a, np.where(grounded[k], 1.0, 2.0), u) if floor else np.full(len(k), 2.0)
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
            if more is not None:
                w = met & out
                to = idx[k[w]]
                start[to] = P0[w, :3]
                aim[to] = (P1[w, :3] - P0[w, :3]) / hs[k[w], None]
                before[to] = s[k[w]]
                turned_to[to] = turn[to]
                on_flat[to] = True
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
        s, now = s + hs, new
    if more is not None:
        more.update(start=start, aim=aim, before=before, flat=on_flat, straight=straight, body=which, turned=turned_to, turn=turn)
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
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../godot/inputs.json')) as f:
    ZONE_IMAGES = json.load(f)['layout']['ZONE_IMAGES']      # images of a body the meshes draw


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def between(a, b, k):
    return a + (b - a) * k


def chart(l, x):
    """A direction or place of R^4's xyz in its universe's chart (B's mirrored in x)."""
    return np.c_[np.where(l < 0, -x[:, 0], x[:, 0]), x[:, 1:]]


def look_sky(l, d, sun=True):
    """The sky's colour (linear) toward the chart direction d of l's universe, with the sun's disc or without."""
    A = (l > 0)[:, None]
    zenith, horizon, to_sun = (np.where(A, LOOK[k + '_A'], LOOK[k + '_B']) for k in ('ZENITH', 'HORIZON', 'SUN'))
    up = np.clip(d[:, 2:], 0.0, 1.0) ** 0.6
    cs = np.sum(d * to_sun, -1, keepdims=True)
    disc = sun * (cs > LOOK['SUN_COS'])
    return (horizon + (zenith - horizon) * up + LOOK['SUN'] * 0.25 * np.maximum(cs, 0.0) ** 64) * (1 - disc) + LOOK['SUN'] * 1.2 * disc


def side_a(l):
    """How much of universe A's colours the floor has at l: they turn to B's through the throat."""
    wide = min(1.5, L)
    return smoothstep(-wide, wide, l)[:, None]


def cells(l, n):
    """The floor's places (l, n) in its pattern: R^4's x, y and h - |w| + 1/2 (out in a flat universe the last
    is 1/2)."""
    at = embed(l, n)
    return np.c_[at[:, :2], h - np.abs(at[:, 3]) + 0.5]


def pattern(light, dark, q, fw, px):
    """The floor's pattern (linear) at the places q of it (cells): a checker of metre cells, light and dark,
    averaged over the footprint fw, white lines between them. px: how many of the picture's pixels
    across what is coloured is (a texel of foveation's), over which the cells' edges are wider and
    the lines, a pixel wide, cover less."""
    fw = np.maximum(fw, 1e-4)
    crowded = fw.max(-1, keepdims=True)
    # the mean of a square wave of period 2 over a box, along each axis: +1 on even cells
    box = fw * (1 + 0.5 * smoothstep(1.0, 2.0, px))[:, None]
    area = lambda x: np.abs(np.mod(x, 2.0) - 1.0)            # its integral, up to sign and a constant
    wave = (area(q - box / 2) - area(q + box / 2)) / box
    odd = 0.5 - 0.5 * np.prod(wave, -1, keepdims=True) * (1 - smoothstep(0.35, 0.8, crowded))
    col = dark * (1 - odd) + light * odd
    half = (LOOK['LINE'] / px)[:, None]
    line = np.clip(np.minimum(half + 0.5 - np.abs(q - np.round(q)) / fw, 2 * half), 0.0, 1.0)
    return col + (1 - col) * 0.75 * line.max(-1, keepdims=True) * (1 - smoothstep(0.15, 0.35, crowded))


def hazed(col, l, way):
    """The floor's colour through the haze: it fades to the horizon's."""
    haze = 1 - np.exp(-way / LOOK['HAZE'])[:, None]
    return col * (1 - haze) + between(LOOK['HORIZON_B'], LOOK['HORIZON_A'], side_a(l)) * haze


def look_floor(l, way, q, fw, px):
    """The floor's colour (linear), way metres off at the place q of its pattern, at l."""
    a, b = LOOK['FLOOR_A'].reshape(2, 3), LOOK['FLOOR_B'].reshape(2, 3)
    return hazed(pattern(*(between(b[i], a[i], side_a(l)) for i in (0, 1)), q, fw, px), l, way)


def srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return 255 * np.where(x <= 0.0031308, 12.92 * x, 1.055 * x ** (1 / 2.4) - 0.055)


def linear(x):
    x = np.asarray(x, float) / 255
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4)


class Texels:
    """An eye's rays, whatever they show, and how its picture is mixed of them. It is coloured at the
    centres of texels, its pixels or, with foveation (fovea: g's x and y, r0, m), those of
    foveation's texture (docs/geometry.md): the place at q texels from g is r / F(r) q pixels from
    it, and a pixel takes the bilinear mix of the four texels round it."""

    def __init__(self, side_i, fovea=None):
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
        self.q, self.warp = (qx, qy), (gx, gy, r0, m, bool(fovea))
        # the texture's corners lie far outside the picture: no pixel there
        rim = 4 * along
        used = (self.px > -rim) & (self.px < W + rim) & (self.py > -rim) & (self.py < H + rim)
        shape = used.shape
        self.rays = to_tangent(self.n0, pixel_rays(e, self.px.ravel(), self.py.ravel()), self.axes)
        kind = np.full(F.size, -1); l = np.ones(F.size); n = np.zeros((F.size, 3)); way = np.zeros(F.size)
        u = np.nonzero(used.ravel())[0]
        more = {}
        kind[u], l[u], n[u], way[u] = trace(self.l0, self.n0, self.rays[u], bodies=(), more=more)
        self.kind, self.l, self.n, self.way, self.used, self.more = kind, l, n, way, u, more
        self.met = []               # meet's
        # (Backdrop's: a part of which of them something covers, and how much the balls and the cubes)
        self.partly, self.bodies = np.zeros(F.size, bool), np.zeros((2, F.size), bool)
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
        self.views['floor in the zone'] = self.share((kind == 3) & (np.abs(l) < L)) > 0.5

    def spread(self, at, n):
        """The pixels (as pixel_rays has them) of n places in each of the texels at. What is seen past the zone is drawn out to rings round
        the way to the throat's centre: so the places part the texel into strips of one area across the rings, one in each, anywhere along it."""
        (gx, gy, r0, m, fovea), (qx, qy) = self.warp, (q.ravel()[at] for q in self.q)

        def place(x, y):
            F = np.hypot(x, y)
            out = np.where(F > r0, (r0 + np.sinh(m * np.maximum(F - r0, 0.0)) / m) / np.maximum(F, 1e-9), 1.0) if fovea else 1.0
            return gx + out * x - 0.5, gy + out * y - 0.5

        def angle(dx, dy):
            return np.arccos(np.clip(to_tangent(self.n0, pixel_rays(D['eyes'][self.side], *place(qx + dx, qy + dy)), self.axes)[:, 0], -1.0, 1.0))
        chance = np.random.default_rng(1)
        ax, ay = angle(0.5, 0.0) - angle(-0.5, 0.0), angle(0.0, 0.5) - angle(0.0, -0.5)
        turned = np.abs(ay) > np.abs(ax)
        a, b = (np.where(np.abs(q) < 1e-12, 1e-12, q)[:, None] for q in (np.where(turned, ay, ax), np.where(turned, ax, ay)))
        # of a point (x, y) anywhere in the texel, |a| x + |b| y has a trapezoid's density: its place for a share u of the area
        u, A, B = (chance.random((len(at), 1)) + np.arange(n)) / n, np.abs(a), np.abs(b)
        low = np.minimum(u, 1 - u)
        across = np.where(low < B / (2 * A), np.sqrt(2 * A * B * low) - (A + B) / 2, A * (low - 0.5)) * np.where(u < 0.5, 1, -1)
        lo, hi = np.maximum(-0.5, (across - A / 2) / B), np.minimum(0.5, (across + A / 2) / B)
        y = lo + (hi - lo) * ((chance.random((len(at), 1)) + np.arange(n) * 0.6180339887498949) % 1)
        x = (across - B * y) / A
        x, y = x * np.sign(a), y * np.sign(b)
        return place(qx[:, None] + np.where(turned[:, None], y, x), qy[:, None] + np.where(turned[:, None], x, y))

    def meet(self, beside=None):
        """Which body each of the rays used meets first (the balls first, then the cubes; -1 none), how far
        off, after what turn round the throat, and whether straight from the eye. With beside, as trace's
        texture: only what foveation's texture has.
        The way round the throat is the same whatever stands there, and the costly part: the bodies out in
        the flat universes are met on its straight stretches in closed form, and those in the zone are
        traced once for all pictures of a place that have no others there."""
        bodies = [(1, b) for b in BALLS] + [(2, b) for b in CUBES]
        zone = ZONED
        u, more = self.used, self.more
        kind, l, way, m = self.kind[u], self.l[u], self.way[u], len(u)
        body, far, turn, direct = np.full(m, -1), np.full(m, np.inf), np.zeros(m), np.zeros(m, bool)
        # the zone's
        keys = [(code, *np.concatenate([np.ravel(q) for q in b]).tolist()) for code, b in bodies]
        mine = {keys[i]: i for i in np.flatnonzero(zone)}
        if beside is not None:
            ask, known = np.flatnonzero(more['turn'] >= (ZONE_IMAGES - 1) * np.pi), None
        else:
            known = next((q for q in self.met if set(mine) <= set(q[0])), None)
            ask = np.arange(m)
        if known:
            names, which, far, turn = known[0], known[1], known[2].copy(), known[3].copy()
            body = np.array([mine.get(q, -2) for q in names] + [-1])[which]
            ask = np.flatnonzero(body == -2)       # another body is in front there
        if mine and len(ask):
            got, round_ = {}, np.zeros(len(ask))
            to = trace(self.l0, self.n0, self.rays[u[ask]], turn=round_, more=got, only=zone, texture=None if beside is None else beside[ask])[3]
            hit = got['body'] >= 0
            body[ask], far[ask], turn[ask] = got['body'], np.where(hit, to, np.inf), round_
            if beside is None and not known:
                names = list(mine)
                self.met.append((names, np.array([names.index(q) if q in mine else -1 for q in keys] + [-1])[body], far.copy(), turn.copy()))
        elif len(ask):
            body[ask], far[ask] = -1, np.inf
        # the others: before the zone, then on the ray's last way out
        ends, side = kind >= 0, np.sign(self.l0)
        stretches = [(np.flatnonzero(ends & more['flat'] & ~more['straight']), None)]
        if abs(self.l0) >= L:
            T = self.rays[u]
            first = np.flatnonzero(beside) if beside is not None else np.arange(m)
            stretches.append((first, (r_of(self.l0) * self.n0, side * T[first, :1] * self.n0 + T[first, 1:])))
        for i, start in stretches:
            if start is None:
                P, d, before, sides, reach = more['start'][i], more['aim'][i], more['before'][i], np.sign(l[i]), way[i] - more['before'][i]
            else:
                P, d, before, sides = np.tile(start[0], (len(i), 1)), start[1], np.zeros(len(i)), np.full(len(i), side)
                S = np.vstack([np.full(len(i), self.l0), np.tile(self.n0, (len(i), 1)).T, self.rays[u[i]].T])
                reach = np.where(more['straight'][i], way[i], flat_go(S)[0])
                if beside is not None:
                    # the texture has them from where the ray is nearest to the zone
                    before = -np.sum(P * d, 1)
                    P, reach = P + before[:, None] * d, reach - before
            reach = np.minimum(reach, NEAR_BY)
            for b in np.flatnonzero(~zone):
                code, (C, *shape) = bodies[b]
                on = np.flatnonzero(sides == np.sign(C[3]))
                a = np.c_[P[on], np.full(len(on), C[3])]
                z = a + np.c_[reach[on, None] * d[on], np.zeros(len(on))]
                q = (seg_ball if code == 1 else seg_box)(a, z, C, *shape)
                t = before[on] + q * reach[on]
                near = np.flatnonzero((q <= 1) & (t < far[i[on]]) & ((q > 0) | (beside is None)))
                j = i[on[near]]
                body[j], far[j], direct[j] = b, t[near], start is not None
                x, y = P[on[near]], a[near, :3] + (q[near] * reach[on[near]])[:, None] * d[on[near]]
                turn[j] = (0 if start is not None else more['turned'][j]) + np.arctan2(np.linalg.norm(np.cross(x, y), axis=1), np.sum(x * y, 1))
        return body, far, turn, direct

    def covered(self, pixels=None):
        """The pixels that mix a texel whose ray meets a body, whether the texture has that one or a mesh. With pixels: with
        foveation only the texels these mix, and none without it, where a pixel is but its own ray's."""
        body = np.zeros(self.px.size, bool)
        body[self.used] = self.meet()[0] >= 0
        if pixels is not None:
            mine = np.zeros_like(body)
            mine[self.texels(pixels) if FOVEA else []] = True
            body &= mine
        # (one that a part of whose rays meet it shows as faint as that)
        return self.share(body | self.partly & self.bodies.any(0)) > MIN_SHARE

    def footprint(self, x):
        """How much x, a value a texel (or a row of them), changes to the next texel, across and down."""
        x = x.reshape(self.shape + (-1,))
        d = np.abs(np.repeat(x[:, 1::2] - x[:, 0::2], 2, 1)) + np.abs(np.repeat(x[1::2] - x[0::2], 2, 0))
        return d.reshape(-1, x.shape[-1])

    def mix(self, colour):
        """The picture (sRGB) of these texels' colours (linear). A texel is a finished pixel: what is brighter than
        white is white before it is mixed."""
        return srgb(sum(w[..., None] * np.minimum(colour[at], 1.0) for at, w in self.four))

    def share(self, texels):
        """How much of each pixel's colour comes from these texels, 0..1."""
        return sum(w * texels[at] for at, w in self.four)

    def texels(self, pixels):
        """The texels these pixels mix."""
        return np.unique(np.concatenate([at[pixels & (w > MIN_SHARE)] for at, w in self.four]))


TRACED = {}             # texels_of's: a place's pictures all have the same rays, and those cost the most


def texels_of(side_i, fovea=None):
    """Texels, traced once for all pictures of a place."""
    place = json.dumps([D[k] for k in ('profile', 'lift', 'size', 'eyes', 'head')], default=np.ndarray.tolist)
    if TRACED.get('place') != place:
        TRACED.clear()
        TRACED['place'] = place
    key = side_i, tuple(fovea or ())
    if key not in TRACED:
        TRACED[key] = Texels(side_i, fovea)
    return TRACED[key]


class Backdrop(Texels):
    """What an eye must see where no body is: seen [H, W, 3], sRGB 0..255; ends [H, W]: its rays end.
    Each texel's colour is that of the ray through its centre, the floor's pattern filtered over the
    texel's own footprint: its ray's place on the floor against its neighbour's in the 2 x 2 square
    the GPU differentiates in.
    But for what covers a part of it past the zone, a sun, an object (view.py) or a body: an image there may be thinner than a
    texel, and by one ray it would be a row of dots, that run along it as the head turns (issue #309). So such a texel has as
    much of each as it covers of it, by many rays all over it (cover). bodies [2, texels]: how much of each the balls and the
    cubes out in the flat universes cover; partly: the texels asked; off [H, W]: by how much, of 255, a pixel's colour may
    be off for its texels' shares."""

    def __init__(self, side_i):
        vars(self).update(vars(texels_of(side_i, FOVEA and FOVEA[4 * side_i:4 * side_i + 4])))
        self.ground = self.colours()
        self.colour = self.ground.copy()
        self.cover()
        self.seen = self.mix(self.colour)
        self.off = self.blurred(self.colour, self.loose)

    def blurred(self, colour, loose):
        """By how much a pixel's colour, of 255, may be off if each texel's (linear) may be by loose."""
        light, more = (sum(w[..., None] * np.minimum(c[at], 1.0) for at, w in self.four) for c in (colour, np.repeat(loose[:, None], 3, 1)))
        return np.maximum(srgb(light + more) - srgb(light), srgb(light) - srgb(light - more)).max(-1)

    def settled(self, img):
        """A picture with the pixels that are right but for how much of their texels something covers (off) as they must be: it is the
        place of an edge, within half a pixel of the picture without foveation. But not where a body past the zone is in one of their texels: a faint arc of that
        changes them by no more, and would be gone."""
        right = (self.off > 0) & (np.abs(img - self.seen).max(-1) <= self.off + MAX_COLOUR) & (self.share(self.bodies.sum(0) > 0) == 0)
        return np.where(right[..., None], np.rint(self.seen).astype(img.dtype), img)

    def solids(self):
        """What there is past the zone: rows of (universe, centre (R^4's xyz), the reach of a ball it is in, of one in it)."""
        out = [(s, SUN_FAR * LOOK['SUN_' + k] * (s, 1, 1), *2 * [SUN_FAR * np.sqrt(1 - LOOK['SUN_COS'][0] ** 2)]) for s, k in ((1, 'A'), (-1, 'B'))]
        for (C, *shape), zone in zip(BALLS + CUBES, ZONED):
            if not zone:
                size = shape[-1]
                out.append((np.sign(C[3]), C[:3], size if len(shape) == 1 else np.sqrt(3.0) * size, size))
        return out

    def scenery(self, P, d, side, reach):
        """The first object along straight lines: how far (none: infinite), its colour and which it is (-1 none)."""
        return np.full(len(P), np.inf), np.zeros((len(P), 3)), np.full(len(P), -1)

    def past(self, kind, l, n, way, more, beside):
        """What rays (trace's) meet out past the zone: which body (-1 none), how far; whether a sun or an object, its colour, and which object."""
        P, d, before, side = more['start'].copy(), more['aim'], more['before'].copy(), np.sign(l)
        ends = more['flat'] & (kind >= 0)
        # seen straight, from where the ray is nearest to the zone, if it does not meet the floor before
        along = np.maximum(-np.sum(P * d, 1), 0.0) * more['straight']
        P += along[:, None] * d
        before += along
        i = np.flatnonzero(ends & (~more['straight'] | (beside & (along > 0) & (P[:, 2] >= -lift))))
        body, far = np.full(len(l), -1), np.full(len(l), np.inf)
        reach = np.minimum((way - before)[i], NEAR_BY)
        for b, (C, *shape) in enumerate(BALLS + CUBES):
            if ZONED[b]:
                continue
            on = np.flatnonzero(side[i] == np.sign(C[3]))
            a = np.c_[P[i[on]], np.full(len(on), C[3])]
            q = (seg_ball if b < len(BALLS) else seg_box)(a, a + np.c_[reach[on, None] * d[i[on]], np.zeros(len(on))], C, *shape)
            near = np.flatnonzero((q <= 1) & (q * reach[on] < far[i[on]]))
            body[i[on[near]]], far[i[on[near]]] = b, (q * reach[on])[near]
        t, col, which = self.scenery(P[i], d[i], side[i], reach)
        other, colour, thing = np.zeros(len(l), bool), np.zeros((len(l), 3)), np.full(len(l), -1)
        front = t < far[i]
        other[i[front]], colour[i[front]], thing[i[front]], body[i[front]] = True, col[front], which[front], -1
        far = far + before
        sun = ends & (kind == 0) & ~other & (body < 0) & (np.sum(chart(l, n) * np.where((l > 0)[:, None], LOOK['SUN_A'], LOOK['SUN_B']), 1) > LOOK['SUN_COS'])
        colour[sun] = np.minimum(1.2 * LOOK['SUN'], 1.0)
        return body, far, other | sun, colour, thing

    def cover(self):
        u, size, more = self.used, self.px.size, self.more
        beside = np.zeros(size, bool)
        beside[u] = self.beside(self.rays[u], self.px.ravel()[u], self.py.ravel()[u], self.along.ravel()[u])
        body, _, other, colour, _ = self.past(self.kind[u], self.l[u], self.n[u], self.way[u], more, beside[u])
        self.bodies, shown, faces = np.zeros((2, size)), np.zeros((size, 4)), np.zeros(size)
        for k, here in enumerate(((body >= 0) & (body < len(BALLS)), body >= len(BALLS))):
            self.bodies[k, u] = here
        shown[u] = np.c_[np.where(other[:, None], colour, 0.0), other]
        # which body, after what turn and how far off, by a ray of a texel its middle one passes by
        self.also = {k: np.full(size, none) for k, none in (('body', -1), ('turn', 0.0), ('way', np.inf))}
        self.also['rays'] = np.zeros((size, 4))
        goes = np.zeros(size, bool)
        goes[u] = more['flat'] & (self.kind[u] >= 0)
        at = self.near_edges(beside)
        self.partly = np.zeros(size, bool)
        self.partly[at] = True
        fine, thin = self.along.ravel()[at] <= 1.0, []
        for some, n in ((at[~fine], SHARE_RAYS), (at[fine], FINE_RAYS), (thin, 4 * FINE_RAYS)):
            some = np.array(some, int)
            for part in np.array_split(some, len(some) * n // 320000 + 1):
                if not len(part):
                    continue
                px, py = self.spread(part, n)
                T, got = to_tangent(self.n0, pixel_rays(D['eyes'][self.side], px.ravel(), py.ravel()), self.axes), {}
                kind, l, x, way = trace(self.l0, self.n0, T, bodies=(), more=got)
                body, far, other, colour, thing = self.past(kind, l, x, way, got, np.ones(len(T), bool))
                rows = lambda q: q.reshape((len(part), n) + q.shape[1:])
                faces[part] = 0.0
                self.bodies[0, part], self.bodies[1, part] = (rows(q).mean(1) for q in ((body >= 0) & (body < len(BALLS)), body >= len(BALLS)))
                shown[part] = rows(np.c_[np.where(other[:, None], colour, 0.0), other]).mean(1)
                # Where the floor in the zone ends a texel is that floor or what is past it by its middle ray, as all the rest of it is (ground): so past it are as much
                # of each as of those of its rays that go there
                past = np.where(goes[part], 1.0 / np.maximum(rows(got['flat'] & (kind >= 0)).mean(1), 1.0 / n), 0.0)
                self.bodies[:, part] *= past
                shown[part] *= past[:, None]
                if n == FINE_RAYS:
                    some_ = np.stack([*self.bodies[:, part], shown[part, 3]])
                    thin += part[(np.ptp(rows(got['turned']), axis=1) > MANY_ROUND) & ((some_ > 0) & (some_ < 1)).any(0)].tolist()
                # how unlike the light of one object is over what of it a texel sees
                for k in np.unique(thing[thing >= 0]):
                    its = rows(thing == k)
                    dark, bright = (f(np.where(its[..., None], rows(colour), none), 1) for f, none in ((np.min, np.inf), (np.max, -np.inf)))
                    faces[part] += np.where(its.any(1), (bright - dark).max(1, initial=0.0, where=its.any(1)[:, None]) * its.mean(1), 0.0)
                # (the body most of them meet)
                count = np.stack([rows(body == b).sum(1) for b in range(len(BALLS) + len(CUBES))] or [np.zeros(len(part))], 1)
                most = count.argmax(1)
                one = rows(body == np.repeat(most, n)).argmax(1) + n * np.arange(len(part))
                there = body[one] >= 0
                to, one = part[there], one[there]
                self.also['body'][to], self.also['way'][to], self.also['rays'][to] = body[one], far[one], T[one]
                hit = got['start'][one] + (far - got['before'])[one, None] * got['aim'][one]
                self.also['turn'][to] = got['turned'][one] + np.arctan2(np.linalg.norm(np.cross(got['start'][one], hit), axis=1), np.sum(got['start'][one] * hit, 1))
        share = shown[:, 3:]
        self.colour = (1 - share) * self.ground + shown[:, :3]
        # how far off a texel's colour may be: a part of it covered, by so much more or less; and an object's light there may be that of the
        # face more than half of what the texel sees of it is: the edge between two of its faces is within it no arc that breaks into dots
        thing = shown[:, :3] / np.maximum(share, 1e-9)
        ground = np.minimum(self.ground, 1.0)
        # (by the photon sphere, where rays of a texel go round many times apart, things are a few parts in a hundred of it, and none of so few rays may meet one:
        # what light that would have is not known then)
        unlike = np.where(share[:, 0] > 0, np.abs(thing - ground).max(1), np.where(self.partly, np.maximum(ground, 1.0 - ground).max(1), 0.0))
        self.loose = np.where(self.partly, SHARE_OFF, FULL_OFF) * unlike + 0.5 * faces

    def near_edges(self, beside):
        """The texels the edge of something past the zone may cross, by how far the lines of light through them are from it, against how
        far their neighbours' are off theirs."""
        u, more, size = self.used, self.more, self.px.size
        on = np.zeros(size, bool)
        on[u] = more['flat'] & (self.kind[u] >= 0)
        full = lambda q: np.zeros((size,) + q.shape[1:])
        d, c, nu, turned = full(self.rays[:, 1:]), full(self.rays[:, 1:]), full(self.rays[:, 1:]), np.zeros(size)
        d[u] = more['aim']
        c[u] = more['start'] - np.sum(more['start'] * d[u], 1, keepdims=True) * d[u]
        nu[u] = np.cross(self.n0, self.rays[u, 1:])
        nu /= np.maximum(np.linalg.norm(nu, axis=1, keepdims=True), 1e-12)
        turned[u] = more['turned']
        side, straight = np.sign(self.l), np.zeros(size, bool)
        straight[u] = more['straight']
        wide, aside, planes, wild = np.zeros((2, size)), np.zeros((2, size)), np.zeros((2, size)), np.zeros(size, bool)
        for axis in (0, 1):
            for by in (1, -1):
                to = np.roll(np.arange(size).reshape(self.shape), by, axis).ravel()
                both = on & on[to]
                here = both & (side == side[to]) & (np.abs(turned - turned[to]) < 0.5)
                wild |= both & ~here
                for out, q in ((wide, d), (aside, c), (planes, nu)):
                    out[axis] = np.maximum(out[axis], np.where(both, np.linalg.norm(q - q[to], axis=1), 0.0))
        wide, aside, planes = (0.75 * q.sum(0) for q in (wide, aside, planes))
        near = np.zeros(size, bool)
        i = np.flatnonzero(on)
        for its, C, reach, inner in self.solids():
            j = i if reach > 100 else i[~straight[i] | beside[i]]
            v = C - c[j]
            to = np.maximum(np.sum(v * d[j], 1), 0.0)
            off, may = np.linalg.norm(v - to[:, None] * d[j], axis=1), aside[j] + wide[j] * (to + reach)
            plane = np.abs(nu[j] @ C) <= reach + planes[j] * np.linalg.norm(C)
            # (one the floor cuts has an edge there too)
            cut = reach < 100 and C[2] - reach < -lift
            near[j] |= np.where(wild[j], plane, (side[j] == its) & (off <= reach + may) & (cut | (off > inner - may)))
        return np.flatnonzero(near)

    def beside(self, T, px, py, along):
        """Which of the rays T, of texels at (px, py) so large along r, pass so near the zone's disc, within two texels, that the
        texture has what is seen straight too; but not where the ray meets the floor before it is nearest to the zone."""
        if abs(self.l0) < L:
            return np.zeros(len(T), bool)
        e = D['eyes'][self.side]
        aside = np.linalg.norm(pixel_rays(e, px + 2 * along, py) - pixel_rays(e, px, py), axis=1)
        r = r_of(self.l0)
        b = r * np.linalg.norm(T[:, 1:], axis=1)
        ahead = -np.sign(self.l0) * T[:, 0]
        nearest = r * self.n0[2] + r * ahead * (T[:, 3] - ahead * self.n0[2])
        return (ahead > 0) & (b > Rout) & (b < Rout + aside * np.sqrt(np.maximum(r * r - b * b, 0.0))) & (nearest >= -lift)

    def things(self, T, beside):
        """What rays show, by numbers, each a row: the sky, the floor, a body and which, the universe, an object; how much the
        light has turned; and the colour of the sky or the object (sRGB: at the sun's edge and an object's that changes fast)."""
        more, turn = {}, np.zeros(len(T))
        kind, l, n, way = trace(self.l0, self.n0, T, texture=beside, more=more, turn=turn)
        colour = np.where((kind == 0)[:, None], look_sky(l, chart(l, n)), 0.0)
        thing = self.further(kind, l, way, more, colour)
        return [kind, np.sign(l), more['body'], thing], turn, srgb(colour)

    def further(self, kind, l, way, more, colour):
        """The objects the rays show, their colours into colour."""
        return np.full(len(l), -1)

    def undecided(self, texels):
        """Which of the texels a hair decides: rays a quarter of a pixel off their centres show another thing. (Asked once.)"""
        if not hasattr(self, 'asked'):
            self.asked, self.hair = np.zeros((2, self.px.size), bool)
        at = np.unique(texels[~self.asked[texels]])
        if len(at):
            px, py, along = (q.ravel()[at] for q in (self.px, self.py, self.along))

            def show(dx, dy):
                T = to_tangent(self.n0, pixel_rays(D['eyes'][self.side], px + dx, py + dy), self.axes)
                return self.things(T, self.beside(T, px + dx, py + dy, along))
            here, turn, colour = show(0, 0)
            for dx, dy in QUARTERS[..., 0].T:
                there, turned, other = show(dx, dy)
                self.hair[at] |= np.any([a != b for a, b in zip(here, there)], 0) | (np.abs(turned - turn) > HAIR) | (np.abs(other - colour).max(1) > MAX_COLOUR)
            self.asked[at] = True
        return self.hair[texels]

    def colours(self):
        """Each texel's colour (linear)."""
        q = cells(self.l, self.n)
        return np.where((self.kind == 3)[:, None], look_floor(self.l, self.way, q, self.footprint(q), self.size),
                        look_sky(self.l, chart(self.l, self.n), sun=False))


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


def check_gaze(of, side_i):
    """Whether foveation's texture is the sharpest where this eye looks (the json's gaze, the headset's), and as sharp for
    both. The place is the app's (fovea), and all else is worked out by it: with the other eye's a picture is right, and blurred
    where this one looks."""
    if not FOVEA:
        return True
    lt, rt, bt, tp = D['eyes'][side_i]['frustum']
    x, y, back = np.array(D['gaze']) @ np.array(D['eyes'][side_i]['basis'], float).T
    at = np.clip([(x / -back - lt) / (rt - lt) * W, (tp - y / -back) / (tp - bt) * H] if back < 0 else [W / 2, H / 2], 0, [W, H])
    aside = float(np.hypot(*(at - FOVEA[4 * side_i:4 * side_i + 2])))
    ok = aside <= MAX_GAZE * W + 1 and FOVEA[2:4] == FOVEA[6:8]
    print(f'{of}: the picture is the sharpest {aside:.1f} px from where the eye looks' + ('' if ok else ', WRONG'))
    return ok


def check_eye(pre, side_i, eye_name):
    names = ('left', 'right')
    img, other = (np.asarray(Image.open(f'{pre}_app_{name}.png').convert('RGB'), int)
                  for name in (eye_name, names[1 - names.index(eye_name)]))
    back = Backdrop(side_i)
    img = back.settled(img)
    bodies = Bodies(back)
    # where the picture shows no body and a ray meets one, it is the background that is wrong
    mixed = back.covered(~open_background(img))
    near = Near(*bodies.colours(), back)
    _, ok, line, off = check_background(img, back, mixed)
    strange, more = near.wrong(img)
    print(f'{eye_name}: eye l {back.l0:.3f} | {line} | {more}')
    # The check must notice a spoiled eye here and now, or its PASS says nothing: a limit loosened
    # too far, a view it does not look at.
    tried = {name: check_background(bad, back, mixed)[:2] for name, bad in spoiled(img, other, back)}
    blind = [name for name, (_, passes) in tried.items() if passes]
    own = Near(img, img, back)
    spots = {name: near.wrong(bad)[0] for name, bad in squares(img, near.texel) if own.foreign(bad)}
    spots.update((name, near.wrong(black, box, near.strange(img))[0]) for name, (box, black) in specks(img, own))
    blind += [name for name, noticed in spots.items() if not noticed]
    blind += [f'no {what}, for none is tried' for what in ('black square', 'black speck') if not any(what in name for name in spots)]
    least = min(tried, key=lambda name: tried[name][0])
    print(f'{eye_name}, its background spoiled {len(tried) + len(spots)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed')
          + f'; the least, {least}, {100 * tried[least][0]:.1f}% of another colour')
    show = bodies.shows(img)
    fine = bodies.fine(show)
    if os.environ.get('CURVED_DIFF'):
        out = (img * 0.4).astype(np.uint8)
        out[bodies.known & (bodies.want > 0) & (show != bodies.want)] = 255, 255, 0
        out[bodies.known & (bodies.want == 0) & (show > 0)] = 0, 255, 255
        out[off] = 255, 0, 255
        Image.fromarray(out).save(f'{pre}_diff_{eye_name}.png')
    # a check with nothing to look at would pass everything
    none = {what for what, group, k in (('balls', BALLS, 1), ('cubes', CUBES, 2)) if group and not (bodies.want == k).any()}
    amiss = sorted(none ^ set(D.get('unseen', [[], []])[side_i]))
    if none:
        print(f'{eye_name}: not to see: {", ".join(sorted(none))}')
    if amiss:
        print(f'{eye_name}: {", ".join(amiss)}: seen or not, against what the test says of this place')
    ok &= check_gaze(eye_name, side_i)
    return check_bodies(eye_name, bodies, img, show, fine) and ok and not strange and not blind and not amiss


def check_bodies(of, bodies, img, show, fine):
    """Whether a picture has the bodies it must, and spoiled each way would not pass (show, fine: Bodies'
    shows and fine of it)."""
    faults, (astray, lacking, share, gain, grown, aside) = bodies.wrong(show, fine)

    def off(img):
        return any(wrong > FEW + most * n for (n, wrong), most in zip(bodies.tinted(img), (MAX_TAILED, MAX_TINTED)))
    tinted, other = bodies.tinted(img)[0]
    if off(img):
        faults.append(f'{other} of {tinted} px with a body of the texture are of another colour')
    faults += [f'{bodies.name_of(body, image)}, an arc of {n} px, {strength:.2f} as strong as it must be' for body, image, n, strength in bodies.arcs(img) if abs(strength - 1) > MAX_ARC]
    going = int((bodies.going & (show > 0)).sum())
    if going > MAX_GOING * W * H:
        faults.append(f'{going} px of a body where the rays go on')
    print(f'{of}: {len(bodies.names) - 1} images of bodies on {int((bodies.number >= 0).sum())} px, {astray} px of a body where none is near, '
          f'{lacking} inside one lack it, {100 * share:.0f}% of one at least there; of what it may, an outline {gain:.2f} better moved, '
          f'a body {grown:.2f} larger or smaller; a centre {aside:.2f} px aside at most; '
          f'{other} of the {tinted} px the texture tints of another colour' + (f': {"; ".join(faults[:8])}' if faults else ''))
    if faults:
        # spoiling it more may mend it
        return False
    if len(bodies.names) == 1:
        return True
    tried = [(name, bodies.wrong(bad, fine & (bad == show), any=True)[0]) for name, bad in bodies.spoiled(show)]
    if tinted >= MIN_CHANGED:
        way = bodies.tint[..., None]
        tried.append(("all the texture's gone", off(np.where(way, bodies.back.seen, img))))
        for name, by, axis in MOVES:
            # (where texels are wide a pixel changes how much of one is covered by less than may be off: there the floor's pattern tells it)
            moved = np.roll(img, by, axis)
            changed = bodies.tint & any_channel(np.abs(moved - img) > bodies.off[..., None] + MAX_COLOUR)
            if any((changed & q).sum() > 2 * (FEW + most * (bodies.tint & q).sum()) for q, most in ((bodies.tint, MAX_TAILED), (~bodies.tailed, MAX_TINTED))):
                tried.append((f"all the texture's {name}", off(np.where(way, moved, img))))
            else:
                bodies.untried += 1
    for body, image, *_ in bodies.arcs(img):
        gone = np.where(bodies.of_arc(body, image)[..., None], bodies.back.seen, img)
        tried.append((f'{bodies.name_of(body, image)}, an arc, gone', any(q[:2] == (body, image) and abs(q[3] - 1) > MAX_ARC for q in bodies.arcs(gone))))
    blind = [name for name, found in tried if not found]
    print(f'{of}, the bodies spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed')
          + f'; {bodies.untried} more change too little to try')
    return bool(tried) and not blind


class Near:
    """A picture's every pixel explained by what must be seen there or in a pixel next to it: its colour in the range
    of theirs (low, high [H, W, 3]). Where a hair decides (Backdrop.undecided), single pixels are not, and with foveation
    what a texel or two give; a thing too many, or a part of one that is missing, is a larger spot of them. lines: the pixels
    next to field lines."""

    def __init__(self, low, high, back, judged=True, lines=False):
        size = (2 * NEXT + 1, 2 * NEXT + 1, 1)
        self.low, self.high = ndimage.minimum_filter(low, size) - MAX_COLOUR, ndimage.maximum_filter(high, size) + MAX_COLOUR
        self.known, self.lines = back.ends & judged, lines
        self.texel, self.along, self.back = back.share(back.size ** 2), back.share(back.along.ravel()), back

    def strange(self, img, box=np.s_[:, :]):
        """The pixels nothing explains, of the part box of a picture."""
        return any_channel((img < self.low[box]) | (img > self.high[box])) & self.known[box]

    def spots(self, off, few=FEW):
        """The spots of more than few px in a mask, the largest first: how many pixels, how many texels' worth that
        is, how many texels long, and where."""
        spot, _ = ndimage.label(ndimage.binary_dilation(off, np.ones((3, 3))), np.ones((3, 3)))
        size, out = np.bincount(spot[off], minlength=1), []
        boxes = ndimage.find_objects(spot)
        for i in np.flatnonzero(size > few):
            box = boxes[i - 1]
            y, x = np.nonzero(off[box] & (spot[box] == i))
            at = y + box[0].start, x + box[1].start
            out.append((int(size[i]), float((1 / self.texel[at]).sum()), float(np.hypot(np.ptp(y) + 1, np.ptp(x) + 1) / self.along[at].max()),
                        (int(at[1].mean()), int(at[0].mean()))))
        return sorted(out, reverse=True)

    def large(self, spots):
        return [q for q in spots if q[0] > MAX_SPOT and (q[1] > MAX_SPOT_TEXELS or q[2] > MAX_SPOT_LONG)]

    def decided(self, off):
        """The pixels of a mask no texel of which a hair decides."""
        y, x = np.nonzero(off)
        at, w = (np.stack([q[i][y, x] for q in self.back.four]) for i in (0, 1))
        some = w > MIN_WEIGHT
        hair = np.zeros(at.shape, bool)
        hair[some] = self.back.undecided(at[some])
        out = off.copy()
        out[y, x] = ~hair.any(0)
        return out

    def foreign(self, img, box=np.s_[:, :]):
        """Whether another picture, this one but for the part img, has so large a spot of what is not in this one there that it must
        be noticed (TRIED: not by the limits, or those loosened would leave nothing to notice)."""
        off = np.zeros((H, W), bool)
        off[box] = self.strange(img, box)
        px, texels, long = TRIED
        return any(q[0] > px and (q[1] > texels or q[2] > long) for q in self.spots(off))

    def wrong(self, img, box=np.s_[:, :], rest=None):
        """Whether there is a spot too large, or too many, and a line to print. Of a part of a picture: rest, the strange pixels
        round it."""
        off = np.zeros((H, W), bool) if rest is None else rest.copy()
        off[box] = self.strange(img, box)
        spots, n = self.spots(off), int(off.sum())
        large, left, by_lines = self.large(spots), 0, 0
        if n and not large and n <= MAX_STRANGE * W * H:
            # and those no hair decides
            rest = self.decided(off)
            by_lines = int((rest & self.lines).sum())
            left = int(rest.sum()) - by_lines
            # (a line's edge along a row of pixels is another's for many of them, one pixel across)
            large = [q for q in self.spots(rest & ~(self.lines & ~ndimage.binary_opening(rest, np.ones((2, 2)))), MAX_SURE) if q[1] > 1 or q[0] > MAX_SPOT]
        size, texels, long, at = (large or spots or [(0, 0.0, 0.0, None)])[0]
        many = n > MAX_STRANGE * W * H or left > MAX_DECIDED * W * H or by_lines > MAX_BY_LINES * W * H
        return bool(large) or many, f'{n} px nothing explains, {left} of them no hair decides, nor {by_lines} by the lines, {len(large)} spots too large' + (
            f' (the largest{"" if large else " other"} {size} px, {texels:.1f} texels, {long:.1f} long, at {at})' if at else '')


def squares(img, texel):
    """The picture with a small black square in it, here and there."""
    for y in range(SQUARES // 2, H, SQUARES):
        for x in range(SQUARES // 2, W, SQUARES):
            half = int(np.ceil(max(SQUARE, 3 * np.sqrt(texel[y, x])) / 2))
            bad = img.copy()
            bad[y - half:y + half, x - half:x + half] = 0
            yield f'a black square at ({x}, {y})', bad


def specks(img, own):
    """The part of a picture that is a smaller one, of SPECK px or two texels and more, where no hair decides what is there (own: the
    picture's Near of itself)."""
    boxes, there = {}, np.zeros((H, W), bool)
    for y in range(SQUARES // 4, H, SQUARES // 2):
        for x in range(SQUARES // 4, W, SQUARES // 2):
            wide = max(SPECK, int(np.ceil(1.5 * np.sqrt(own.texel[y, x]))))
            boxes[f'a black speck at ({x}, {y})'] = box = np.s_[y:y + wide, x:x + wide]
            there[box] = True
    sure = own.decided(there)
    for name, box in boxes.items():
        black = np.zeros_like(img[box])
        if (sure[box] & own.strange(black, box)).all():
            yield name, (box, black)


def apart(which, kind):
    """The pixels of things (which: a thing's number, -1 none) round which, a pixel past REACH, there is
    nothing of the same kind but the thing itself: what must show it, or it is missing."""
    clear = REACH + 1
    alone, padded, kinds = which >= 0, np.pad(which, clear, constant_values=-1), np.pad(kind, clear)
    for dy in range(2 * clear + 1):
        for dx in range(2 * clear + 1):
            near = np.s_[dy:dy + H, dx:dx + W]
            alone &= (padded[near] == which) | (kinds[near] != kind)
    return alone


def image_of(n0, rays, C, turn):
    """Which image of what stands at C (R^4's xyz) each ray from n0 meets after that turn: twice the whole turns it has made
    round the throat on its way to C, and one more if it goes the longer way round. (By the half turns to where it meets the
    thing one image would be two, where they are about a whole number.)"""
    to = np.mod(np.arctan2(np.sum(C * rays[:, 1:], 1), np.linalg.norm(rays[:, 1:], axis=1) * (C @ n0)), 2 * np.pi)
    return np.maximum(2 * np.round((turn - to) / (2 * np.pi)).astype(int) + (to > np.pi), 0)


class Bodies:
    """Which body an eye must see where: want [H, W], 0 none, 1 a ball, 2 a cube; known: where a ray says
    so (and it is not left out). Which body it is (body: the balls first, then the cubes; -1 none),
    which image of it (image: numbered), how far away (way).
    A body out in the eye's own flat universe is a mesh, and so are the first ZONE_IMAGES images of one
    in the curved zone: there a pixel shows what its own ray meets. Everything else is what the
    picture's quad draws, by the pixel or, with foveation, by the texel (docs/geometry.md).
    ignore: pixels to leave out; reach [H, W]: how far each pixel's ray goes before something else
    hides a body: those are left out too. most_bare: instead of MAX_BARE."""

    def __init__(self, back, ignore=None, reach=None, most_bare=None):
        self.back, e = back, D['eyes'][back.side]
        self.most_bare = MAX_BARE if most_bare is None else most_bare
        pixels = texels_of(back.side)
        at = np.full(pixels.px.size, -1)
        at[pixels.used] = np.arange(len(pixels.used))
        at = at[pixels.four[0][0].ravel()]
        body, way, turn, direct = (q[at] for q in pixels.meet())
        image = self.numbered(pixels.rays[pixels.used[at]], body, turn)
        self.known = ((pixels.kind[pixels.used[at]] >= 0) | (body >= 0)).reshape(H, W)
        self.going = ~self.known
        self.floor = ((pixels.kind[pixels.used[at]] == 3) & (body < 0)).reshape(H, W)
        if ignore is not None:
            self.known &= ~ignore
        self.want = own = self.kinds(body)
        self.lit = np.zeros(back.px.size, int)      # the kind each of foveation's texels shows
        self.covered = np.zeros(back.px.size, bool) # and whether bodies are most of it: so far off as they it is then
        self.mesh, self.steady, self.tint, self.tailed = np.ones(H * W, bool), *(np.zeros((H, W), bool) for _ in range(3))
        zone = np.r_[ZONED, False]
        self.mesh = (body >= 0) & np.where(zone[body], turn < ZONE_IMAGES * np.pi, direct)
        self.texture(e, body, image, way)
        # (and of the texture those too faint to show their kind: what tints a pixel)
        self.faint = np.where(~self.mesh, body * 10 ** 6 + image, -1).reshape(H, W)
        self.body, self.image, self.way = (np.where(self.want > 0, q, none).reshape(H, W)
                                           for q, none in ((body, -1), (image, -1), (way, np.inf)))
        self.want, self.mesh = self.want.reshape(H, W), self.mesh.reshape(H, W)
        if reach is not None:
            self.known &= ~ndimage.binary_dilation((self.want > 0) & (self.way > reach), np.ones((3, 3)))
        self.dist = {k: ndimage.distance_transform_edt(self.want != k) for k in (1, 2)}
        self.tint = self.known & ~self.mesh & (np.abs(self.dark - back.seen).max(-1) > MIN_TINT)
        # where the picture must have it without fail: all across the pixel, or the texel, the rays meet it
        inner = sum(ndimage.binary_erosion(self.want == k, np.ones((3, 3)), border_value=1) for k in (1, 2)) > 0
        # (without foveation so are the zone's bodies by their meshes and past them: where one such thin image is before another goes by less than a quarter of a pixel)
        self.sure = np.where(self.mesh | (np.r_[ZONED, False][self.body] & (not FOVEA)), inner, self.steady) & (self.want > 0)
        own = own.reshape(H, W)
        grid = np.zeros((H, W), bool)
        grid[::GRID, ::GRID] = True
        y, x = np.nonzero((own > 0) & np.where(self.mesh, ~inner, grid) & self.known)
        all_across, filled = np.zeros((2, H, W), bool)
        all_across[y, x], filled[y, x] = self.fills(x, y, own[y, x], turn.reshape(H, W)[y, x])
        self.sure = (self.sure | (self.mesh & filled)) & self.known
        self.gaps = np.where(grid & self.mesh & all_across & ~filled, own, 0)
        # each image a number, its pixels
        named, number = np.unique(self.body * 10 ** 6 + self.image, return_inverse=True)
        self.names = [(int(q) // 10 ** 6, int(q) % 10 ** 6) for q in named]
        number = number.reshape(H, W)
        inside = [self.want == k for k in (1, 2)]
        self.deep = sum(np.where(ndimage.distance_transform_edt(here) > MAX_DEEP, k, 0) for k, here in zip((1, 2), inside))
        self.number = np.where(self.known & (self.want > 0), number, -1)
        self.outlines(number)
        # what each image, and each body, has to itself: the pixels with no other of the kind next to them,
        # by which it is seen to be missing
        seen, whose = self.mesh | self.steady, np.where(self.number >= 0, self.body, -1)
        self.lone = [(self.number[q], q) for q in [seen & apart(self.number, self.want)]]
        self.lone += [(len(self.names) + whose[q], q) for q in [seen & apart(whose, self.want)]]
        self.sizes = sum(np.bincount(which, minlength=len(self.long)) for which, _ in self.lone)
        # the patches of each kind, and those whose centres say where they are
        self.patches, self.patch = [], np.full((H, W), -1)
        for k in (1, 2):
            here = (self.want == k) & self.known
            lab, n = ndimage.label(ndimage.binary_dilation(here, iterations=REACH))
            edge = here & ~ndimage.binary_erosion(here, border_value=1)
            size, rim, loose = (np.bincount(lab[q], minlength=n + 1) for q in (here, edge, here & ~seen))
            cut = np.unique(np.concatenate([lab[q] for q in (0, -1, np.s_[:, 0], np.s_[:, -1], ~self.known)]))
            whole = (size >= FEW) & (size >= MIN_THICK * rim) & (loose <= MAX_LOOSE * size)
            whole[np.r_[0, cut]] = False
            self.patches.append((np.where(whole[lab], lab, 0), n + 1))
            self.patch = np.where(here, lab + self.patch.max() + 1, self.patch)
        self.centres = self.centred(self.want)

    def fills(self, x, y, kind, turn, beside=None):
        """Of the pixels (x, y) whose rays meet a kind after so much of a turn: whether the rays a quarter of a pixel off
        meet it too, and whether it is all that there is so near. The four say that as well, if they meet the same image; but
        next to the photon sphere each may meet another, with gaps between them. Those images are strips round the throat's
        centre, so there by a row of rays across them (CLOSE). beside: as trace's texture."""
        back = self.back

        def rays(dx, dy, i):
            return to_tangent(back.n0, pixel_rays(D['eyes'][back.side], (x[i] + dx).ravel(), (y[i] + dy).ravel()), back.axes)

        def meet(at, i):
            T = rays(*at, i)
            turned, n = np.zeros(len(T)), len(at[0])
            met = trace(back.l0, back.n0, T, turn=turned, texture=None if beside is None else np.tile(beside[i], n))[0]
            return (met.reshape(n, -1) == kind[i]).all(0), (np.abs(turned.reshape(n, -1) - turn[i]) < np.pi).all(0)
        across, one = meet(QUARTERS, np.arange(len(x)))
        filled, several = across.copy(), np.flatnonzero(across & ~one)
        if len(several):
            up = np.array([rays(dx, dy, several)[:, 0] - rays(-dx, -dy, several)[:, 0] for dx, dy in ((0.25, 0), (0, 0.25))])
            up /= np.maximum(np.linalg.norm(up, axis=0), 1e-300)
            filled[several] = meet(CLOSE[None] * up[:, None], several)[0]
        return across, filled

    def numbered(self, rays, body, turn):
        """Which image of its body (-1 none) each ray meets."""
        return image_of(self.back.n0, rays, np.array([b[0][:3] for b in BALLS + CUBES] + [np.zeros(3)])[body], turn)

    def kinds(self, body):
        return np.where(body < 0, 0, np.where(body < len(BALLS), 1, 2))

    def texture(self, e, body, image, way):
        """The pixels no mesh covers, of foveation's texture."""
        back = self.back
        rays, px, py = back.rays[back.used], back.px.ravel()[back.used], back.py.ravel()[back.used]
        beside = back.beside(rays, px, py, back.along.ravel()[back.used])
        lit, far, turn, _ = back.meet(beside)
        texel = [np.full(back.px.size, none) for none in (-1, -1, np.inf)]
        for to, what in zip(texel, (lit, self.numbered(rays, lit, turn), far)):
            to[back.used] = what
        # (one a texel's middle ray passes by, by another ray of it)
        also = (texel[0] < 0) & (back.also['body'] >= 0)
        for to, what in zip(texel, (back.also['body'], None, back.also['way'])):
            if what is not None:
                to[also] = what[also]
        texel[1][also] = self.numbered(back.also['rays'][also], back.also['body'][also], back.also['turn'][also])
        self.lit = self.kinds(texel[0])
        # the texels all across which the rays meet the kind (a quarter of a pixel off too): an image
        # thinner than that comes and goes with the last digits of the eye's place
        i = np.flatnonzero(self.lit[back.used])
        steady = np.zeros(back.px.size, bool)
        steady[back.used[i[self.fills(px[i], py[i], self.lit[back.used[i]], turn[i], beside[i])[1]]]] = True
        # so much of each colour as the bodies cover of a texel; those in the zone, by its middle ray, all of it or nothing
        share, zone = back.bodies.T.copy(), np.flatnonzero(np.r_[ZONED, False][texel[0]])
        share[zone] = np.eye(3)[self.lit[zone] - 1, :2]
        self.covered = share.sum(1) > 0.5
        some = back.partly & (share.sum(1) > 0)
        some[zone] = False
        self.tailed = back.share(np.isin(np.arange(back.px.size), zone)) > MIN_SHARE
        self.dark, lit = (back.mix(self.mixed(share, light)) for light in BODY_LIGHT)
        self.off = np.maximum(back.off, back.blurred(self.mixed(share, 1.0), np.where(some, SHARE_OFF, FULL_OFF * (share.sum(1) > 0))))
        self.own = np.stack([back.share(share[:, k] > 0) > MIN_SHARE for k in (0, 1)] + [np.zeros((H, W), bool)], -1)
        self.want = np.where(self.mesh, self.want, np.where(self.own.any(-1), shown(lit), 0).ravel())
        # a pixel's body: its heaviest texel's that has one
        at, w = (np.stack([q[i] for q in back.four]).reshape(4, -1) for i in (0, 1))
        top = np.take_along_axis(at, np.argmax(w * (self.lit[at] > 0), 0)[None], 0)[0]
        self.steady = steady[top].reshape(H, W)
        for to, what in zip((body, image, way), texel):
            to[~self.mesh] = what[top[~self.mesh]]

    def mixed(self, share, light):
        """The texels' colours (linear) with so much of them of the balls and the cubes, of this light."""
        return np.minimum(self.back.colour, 1.0) * (1 - share.sum(1, keepdims=True)) + light * np.c_[share, np.zeros(len(share))]

    def colours(self):
        """The range of colours each pixel may have, the background and the bodies: low, high."""
        low, high = (self.dark - self.off[..., None], np.where(self.own, 255.0, self.dark + self.off[..., None]))
        for k in (1, 2):
            here = (self.mesh & (self.want == k))[..., None]
            low, high = (np.where(here, light * np.eye(3)[k - 1], q) for light, q in ((srgb(np.array(BODY_LIGHT[0])), low), (255.0, high)))
        return low, high

    def shows(self, img):
        """The kind each pixel of a picture shows. How a body is lit is not worked out, but the test's
        have one channel each: where the texture shows one, in part or whole, the other channels are
        known, and its own is not under the darkest."""
        show = shown(img)
        return np.where(self.right(img) & ~self.mesh, self.want, show)

    def right(self, img):
        off = self.off[..., None] + MAX_COLOUR
        return np.where(self.own, img >= self.dark - off, np.abs(img - self.dark) <= off).all(-1)

    def tinted(self, img):
        """Of the pixels the texture's bodies change the colour of, in part or whole, first all, then those that mix no texel of a body in the zone: how many, how many are
        of another than they must be."""
        return [(int(q.sum()), int((q & ~self.right(img)).sum())) for q in (self.tint, self.tint & ~self.tailed)]

    def of_arc(self, body=None, image=None):
        """The pixels of the texture's arcs, or of one."""
        here = self.tint & ~self.tailed & (self.faint >= 0)
        return here if body is None else here & (self.faint == body * 10 ** 6 + image)

    def arcs(self, img):
        """Each image's pixels of those the texture tints, however thin it is, and if no texel is all its own: its body and which image, how many, how strong it is there.
        1: as its texels make it, 0: all is of the colour behind it, 2: twice as wide. How a body is lit is not worked out: it is told by how much of the light behind
        it is gone, in the channels that are not its own. (Pixel by pixel the pattern behind may be off by as much as a faint arc changes it, but not all along it.)"""
        behind, must = linear(self.back.seen), linear(self.dark)
        here = self.of_arc()[..., None] & ~self.own & (np.abs(self.dark - self.back.seen) >= MIN_TINT)
        some = here.any(-1)
        hides, does = ((np.where(here, q - behind, 0.0) * (must - behind)).sum(-1)[some] for q in (must, linear(img)))
        # (a pixel something else is in front of says no more than one with twice as much of the arc)
        does = np.clip(does, 0.0, 2.0 * hides)
        names, at, n = np.unique(self.faint[some], return_inverse=True, return_counts=True)
        strength = np.bincount(at, does, len(names)) / np.bincount(at, hides, len(names))
        return [(int(k) // 10 ** 6, int(k) % 10 ** 6, int(a), float(b)) for k, a, b in zip(names, n, strength) if a >= FEW]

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
        inside = self.known.copy()
        inside[:REACH] = inside[-REACH:] = inside[:, :REACH] = inside[:, -REACH:] = False
        self.near = np.nonzero((off <= REACH) & inside & (line >= 0).any())
        self.whose = line[at[0][self.near], at[1][self.near]]
        # which body (a column) each image (a row) is of
        self.code = self.kinds(np.array([b for b, _ in self.names]))
        self.of_body = (np.array([b for b, _ in self.names])[:, None] == np.arange(len(BALLS) + len(CUBES))).astype(int)
        long = np.bincount(line[line >= 0], minlength=len(self.names)) / 2
        self.long = np.r_[long, long @ self.of_body]
        # of each kind the pixels near its own lines, whatever other kind's line is nearer: an image thinner than a
        # pixel shows at one row or the next by the last digits of the eye's place, and where that is by another's line
        # the pixels it takes would be nobody's, those it leaves its own
        self.of_kind = []
        for k in (1, 2):
            mine = (line >= 0) & (self.code[line] == k)
            off, at = ndimage.distance_transform_cdt(~mine, 'chessboard', return_indices=True)
            by = np.nonzero((off <= REACH) & inside & mine.any())
            self.of_kind.append((k, by, line[at[0][by], at[1][by]]))
        # what the balls' meshes in the curved zone leave bare of them
        import sights
        meshes = ((self.mesh & (self.want == 1) & self.known) * (number + 1)).ravel()
        self.flat = np.zeros((H, W), bool)
        large = np.flatnonzero(np.bincount(meshes, minlength=len(self.names) + 1)[1:] >= MIN_MESH)
        for i in sorted(large, key=lambda i: -self.names[i][1]):        # (the farthest first: the light's ways serve the others)
            if ZONED[self.names[i][0]] and self.names[i][1] < ZONE_IMAGES:
                self.flat |= (number == i) & self.mesh & (self.want == 1) & ~sights.ball(self.back.side, *self.names[i], AZIMUTHS)

    def fits(self, show):
        """How a picture fits each image's outline, and each body's, all its images taken as one: how many
        fewer pixels near it show another kind than they must if it is moved by up to REACH px; and how
        many more there show the body's kind than must, but for what the balls' meshes leave bare."""
        y, x = self.near
        want, n = self.want[self.near], len(self.names)
        off = np.stack([np.bincount(self.whose[show[y + dy, x + dx] != want], minlength=n)
                        for dy in range(-REACH, REACH + 1) for dx in range(-REACH, REACH + 1)])
        off = np.hstack([off, off @ self.of_body])
        grown = np.zeros(n)
        for k, by, whose in self.of_kind:
            there = show[by] == k
            grown += np.bincount(whose, there.astype(int) - ((self.want[by] == k) & ~(self.flat[by] & ~there)), minlength=n)
        return off[len(off) // 2] - off.min(0), grown @ self.of_body

    def wrong(self, show, fine=None, any=False):
        """What is wrong with the kinds a picture shows, a line a fault, and how near it is to one (the
        pixels astray and lacking, the least share of an image there is, how much of what they may the
        worst outline fits better moved, the worst body is larger or smaller, how far aside the worst
        patch's centre is). fine: pixels astray that are right; any: one fault is enough."""
        astray, lacking = self.far(show)
        if fine is not None:
            astray &= ~fine
        astray, lacking = int(astray.sum()), int(lacking.sum())
        if any and astray + lacking > MAX_FAR:
            return ['far'], None
        there = np.zeros((H, W), bool)
        for k in (1, 2):
            there |= (self.want == k) & ndimage.binary_dilation(show == k, np.ones((2 * REACH + 1, 2 * REACH + 1)))
        bare, far = self.sure.copy(), np.zeros((H, W), bool)
        for k in (1, 2):
            bare &= (self.want != k) | ~ndimage.binary_dilation(show == k, ROUND)
            gaps = self.gaps == k
            if gaps.any():
                far |= gaps & (ndimage.distance_transform_cdt(show != k, 'taxicab') > MAX_GAP)
        bare = int((bare | far).sum())
        if any and bare > self.most_bare:
            return ['bare'], None
        share = sum(np.bincount(which[there[where]], minlength=len(self.long)) for which, where in self.lone)
        share = np.where(self.sizes >= FEW, share / np.maximum(self.sizes, 1), 1.0)
        gain, grown = self.fits(show)
        # (moved by a pixel, an outline shorter than FEW changes fewer than that)
        gain = np.where(self.long < FEW, 0, gain / (FEW + MAX_GAIN * self.long))
        grown = np.r_[np.zeros(len(self.names)), grown]
        ball = np.r_[self.code == 1, np.arange(len(BALLS) + len(CUBES)) < len(BALLS)]
        grown = np.abs(grown) / (FEW + np.where(ball, MAX_GROWN_BALL, MAX_GROWN) * self.long)
        aside = np.hypot(*(self.centred(show) - self.centres))
        faults = [f'{n} px {what}' for n, what, most in ((astray, 'show a body where none is near', MAX_FAR - lacking), (lacking, 'inside a body lack it', MAX_FAR - astray),
                                                    (bare, 'of a body show none near', self.most_bare)) if n > max(most, 0)]
        for bad, what in ((share < MIN_THERE, 'missing'), (gain > 1, 'moved'), (grown > 1, 'of another size')):
            faults += [f'{self.name(i)} {what}' for i in np.nonzero(bad)[0]]
        faults += [f'a patch {aside[i]:.2f} px aside, at ({self.centres[1, i]:.0f}, {self.centres[0, i]:.0f})' for i in np.nonzero(aside > MAX_OFFSET)[0]]
        return faults, (astray, lacking, float(share.min()), float(gain.max()), float(grown.max()), float(aside.max()))

    def name(self, i):
        """The i-th image's name, or past those a body's."""
        return self.name_of(*(self.names[i] if i < len(self.names) else (i - len(self.names), None)))

    def name_of(self, body, image):
        what = f'ball {body}' if body < len(BALLS) else f'cube {body - len(BALLS)}'
        return what if image is None else f'{what}, image {image}'

    def centred(self, show):
        """The centre of what shows its kind in each patch: (y, x), a column a patch."""
        out = []
        for k, (lab, n) in zip((1, 2), self.patches):
            y, x = np.nonzero((lab > 0) & (show == k))
            at = lab[y, x]
            out.append(np.stack([np.bincount(at, q, minlength=n) for q in (y, x)]) / np.maximum(np.bincount(at, minlength=n), 1))
        return np.hstack(out)

    def far(self, show):
        """The pixels that show a kind farther than MAX_EDGE px from where it must be, and those that lack
        one as far inside it."""
        astray = np.zeros((H, W), bool)
        for k in (1, 2):
            astray |= (show == k) & (self.dist[k] > MAX_EDGE)
        return astray & self.known, (self.deep > 0) & (show != self.deep) & self.known

    def fine(self, show):
        """Which of the pixels astray are right all the same: a ray within MAX_EDGE px of the pixel, or
        within a quarter of a pixel of a texel it mixes, meets that kind (thin). None is sought for if
        there are more than MAX_SOUGHT: that eye is wrong, and the search would take minutes."""
        right = np.zeros((H, W), bool)
        if self.far(show)[0].sum() > MAX_SOUGHT:
            return right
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
                with np.errstate(invalid='ignore'):     # (a ray that ends before it is near any body: no gap)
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
        it, those the floor hides drawn over that."""
        n = len(BALLS) + len(CUBES)
        long, code = self.long[len(self.names):], self.kinds(np.arange(n))
        whose = np.where(self.number >= 0, self.body, -1)

        def gone(here):
            # with what of it a picture has a pixel or two past where it must be, by another kind's line too
            k = self.want[here][0]
            return np.where(here | (ndimage.binary_dilation(here, np.ones((3, 3)), REACH) & (show == k) & (self.want != k)), 0, show)
        self.untried = int((np.bincount(self.number[self.number >= 0], minlength=len(self.names)) >= FEW).sum() - (self.sizes[:len(self.names)] >= FEW).sum())
        for i in np.nonzero(self.sizes >= FEW)[0]:
            yield f'{self.name(i)} gone', gone(self.number == i if i < len(self.names) else whose == i - len(self.names))
        clear = self.sure & apart(self.patch, self.want)
        for i in np.nonzero(np.bincount(self.patch[clear], minlength=1) > 2 * self.most_bare + 3)[0]:
            y, x = np.nonzero(self.patch == i)
            yield f'a patch of {len(y)} px at ({x[0]}, {y[0]}) gone', gone(self.patch == i)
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
                if (kinds != show).sum() >= max(MIN_CHANGED, FEW + MIN_ROUND * long[b]):
                    yield f'{self.name(len(self.names) + b)} {how}', kinds
                else:
                    self.untried += 1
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
        for k in (1, 2):
            y, x = np.nonzero(self.gaps == k)
            # (where so many may be bare, most_bare, one says nothing)
            if len(y) and not self.most_bare:
                i = len(y) // 2
                here = np.abs(np.arange(H) - y[i])[:, None] + np.abs(np.arange(W) - x[i]) <= GAP
                yield f'none round ({x[i]}, {y[i]})', np.where(here & (show == k), 0, show)
        if abs(lift) < Rout:
            # (what is behind the floor by every GRID-th pixel)
            y, x = np.nonzero((np.add.outer(np.arange(H) % GRID, np.arange(W) % GRID) == 0) & self.floor)
            T = to_tangent(self.back.n0, pixel_rays(D['eyes'][self.back.side], x.astype(float), y.astype(float)), self.back.axes)
            hidden = np.zeros((H, W), int)
            hidden[y, x] = trace(self.back.l0, self.back.n0, T, floor=False)[0]
            hidden = np.where(self.floor & self.known, hidden[np.arange(H)[:, None] // GRID * GRID, np.arange(W) // GRID * GRID], 0)
            here = np.isin(hidden, (1, 2))
            if sum((here & (hidden == k) & (self.dist[k] > MAX_EDGE)).sum() for k in (1, 2)) >= MIN_CHANGED:
                yield 'bodies through the floor', np.where(here, hidden, show)


def any_channel(mask):
    """mask.any(-1) of [H, W, 3], several times as fast."""
    return mask[..., 0] | mask[..., 1] | mask[..., 2]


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
    # (the module that the others import, not another copy of it)
    import curved
    curved.main(sys.argv[1:])
