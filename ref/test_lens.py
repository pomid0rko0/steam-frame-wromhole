"""How much of a texel a body past the curved zone covers and where its ray meets it (godot/shaders/lens.gdshaderinc: lens_share, lens_first), against a search over the texel's rays in float64.
The eye where a formula may lose its digits or its roots: in the plane of each face and end, on each axis, on an edge's or a rim's way on, some of them a hair off that; the rays along the faces,
at the corners and the rims; and anywhere at all. Exit status 1 on any failure.
   python3 ref/test_lens.py [--seed N] [--many N]     (N: cases of each body at each kind of place)"""
import argparse
import re
import sys
import in_flake  # noqa: F401 (first: into the flake's shell)
import numpy as np
import moderngl
from inputs import GODOT

BALL, BOX, CUBE, PILLAR = range(4)          # lens.gdshaderinc's kinds
NAMES = 'ball', 'box', 'cube', 'pillar'
PLACES = 'anywhere', 'in a face', 'on an axis', 'on an edge'
WITHIN = 'anywhere, the rays coming together in it'
SIDE = 16                                    # rays across a texel and down
OFF = 0.4                                    # of a texel: how far off its share may be, at its outline. Two chords are off by up to 0.28 where one round just touches a texel, and a face the eye
#                                            # is level with, taken linear over a texel, by up to 0.35. Lost edges were off by 0.5 and more, holes by 1
NEAR = 0.05                                  # of a body's size: how much nearer or farther than any of its rays a texel may meet it
HALF = 0.5                                   # of a texel: how far off the floor may cut one, where an edge of a body is right at the floor and one of the faces tells for both
SLIVER = 0.25                                # of a texel: one with less of the body may take another place of it for where it is met
FEW = 0.002                                  # of the texels may have another share, but only where the rays come together in the body; and be off by the floor, or by where it is met
HAIR = 2e-3                                  # of a body's size: how far off its outline may be
TURN = 5.0                                   # degrees: how much its normal there may be off any of theirs
EDGE = 0.03                                  # of half an arc: how far off its end may be, a texel where one is sixty of them wide
ZONE = 3.0                                   # metres: how far from the throat's centre the bodies are at least
SUB = (np.arange(SIDE) + 0.5) / SIDE - 0.5

HEAD = '''#version 450
layout(local_size_x = 64) in;
layout(std430, binding = 0) readonly buffer Cases { vec4 rows[]; };
layout(std430, binding = 1) writeonly buffer Found { vec4 found[]; };
#define %s
#define LOOP
%s
%s
'''
SHARE = '''void main() {
	uint n = 8u * gl_GlobalInvocationID.x;
	if (n >= uint(rows.length())) return;
	vec4 a = rows[n], s = rows[n + 1u], e0 = rows[n + 2u], e1 = rows[n + 3u], d = rows[n + 4u], u = rows[n + 5u], nu = rows[n + 6u], more = rows[n + 7u];
	int kind = int(s.w);
	mat3 E = mat3(e0.xyz, e1.xyz, cross(e0.xyz, e1.xyz));
	// (as foveation.gdshaderinc's BODIES has it)
	LensRay q = LensRay(d.xyz, u.xyz, nu.xyz, d.w, u.w, nu.w, more.x, more.y);
	vec3 in_ = vec3(dot(a.xyz, q.d), dot(a.xyz, q.u), dot(a.xyz, q.nu));
	vec3 Ed = vec3(dot(E[0], q.d), dot(E[1], q.d), 0.0), Eu = vec3(dot(E[0], q.u), dot(E[1], q.u), 0.0), En = vec3(dot(E[0], q.nu), dot(E[1], q.nu), 0.0);
	Ed.z = Eu.x * En.y - En.x * Eu.y;
	Eu.z = En.x * Ed.y - Ed.x * En.y;
	En.z = Ed.x * Eu.y - Eu.x * Ed.y;
	vec4 part;
	vec2 middle;
	float much = lens_share(q, kind, in_, Ed, Eu, En, s.xyz, part, middle);
	vec3 normal, box, from, along;
	lens_ray(q, middle, from, along);
	float far = lens_first(kind, a.xyz, E, s.xyz, from, along, normal, box);
	float over = lens_over(far * along.z + from.z + more.z, along, normal, q.u, q.nu, (part.yw - part.xz) * vec2(q.du * in_.x - q.bn, q.dn * in_.x + q.bu));
	n = 2u * gl_GlobalInvocationID.x;
	found[n] = vec4(much, far, much * over, 0.0);
	found[n + 1u] = vec4(normal, 0.0);
}'''
# (as foveation.gdshaderinc's WINDOWS has it)
WINDOW = '''void main() {
	uint n = 8u * gl_GlobalInvocationID.x;
	if (n >= uint(rows.length())) return;
	vec4 c = rows[n], s = rows[n + 1u], e0 = rows[n + 2u], e1 = rows[n + 3u], en = rows[n + 4u];
	int kind = int(s.w);
	mat3 E = mat3(e0.xyz, e1.xyz, cross(e0.xyz, e1.xyz));
	vec3 t, nu;
	float w, half_;
	float turn, wide;
	vec3 a = rows[n + 5u].xyz;
	lens_turns(kind, c.xyz, E, s.xyz, en.xyz, a, turn, wide);
	vec2 sc = geo_sincos(turn + c.w * wide);
	t = sc.y * a + sc.x * cross(en.xyz, a);
	nu = cross(en.xyz, t);
	lens_window(kind, c.xyz * E, s.xyz, en.xyz * E, t * E, nu * E, en.w, w, half_);
	n = 2u * gl_GlobalInvocationID.x;
	found[n] = vec4(turn + c.w * wide, w, half_, wide);
}'''


def unit(v):
    return v / np.linalg.norm(v, axis=-1, keepdims=True)


def dot(a, b):
    return (a * b).sum(-1)


def sizes(kind, n, rng):
    """the bodies' sizes, and half of each along each of its axes"""
    size = {BALL: lambda: np.c_[rng.uniform(0.05, 1.5, n), np.zeros((n, 2))], BOX: lambda: np.tile([0.75] * 3, (n, 1)), CUBE: lambda: np.tile(rng.uniform(0.06, 0.4, n)[:, None], (1, 3)),
            PILLAR: lambda: np.tile([0.45, 0.0, 2.0], (n, 1))}[kind]()
    ext = np.c_[size[:, 0], size[:, 0], size[:, 0 if kind == BALL else 2]]     
    return size, ext


def cases(kind, place, n, rng):
    """rows for the shader, float32: the body's middle, sizes and axes, and the ray with how it changes over a texel (LensRay)"""
    size, ext = sizes(kind, n, rng)
    # the eye, in the body's own axes from its middle, half a metre to twelve off
    eye = unit(rng.normal(size=(n, 3))) * (rng.uniform(0.5, 12, n) + ext.max(1))[:, None]
    k, side = rng.integers(0, 3, n), rng.choice([-1.0, 1.0], (n, 3)); i = np.arange(n)
    hair = (rng.normal(size=(n, 3)) * rng.choice([0, 0, 1e-6, 1e-4, 1e-2], (n, 1)))
    if place == 'in a face':
        k = np.where(rng.random(n) < 0.5, 2, k)
        eye[i, k] = (side * ext + hair)[i, k]
    if place == 'on an axis':
        for q in (1, 2):
            eye[i, (k + q) % 3] = hair[i, (k + q) % 3]
    if place == 'on an edge':
        a = rng.uniform(0, 2 * np.pi, n) if kind in (BALL, PILLAR) else np.pi / 4 + np.pi / 2 * rng.integers(0, 4, n); r = 1.0 if kind in (BALL, PILLAR) else np.sqrt(2)
        rim = np.c_[r * np.cos(a), r * np.sin(a)] * ext[:, :2]
        for q in (1, 2):
            eye[i, (k + q) % 3] = np.where(k == 2, rim[:, q - 1], (side * ext)[i, (k + q) % 3]) + hair[i, (k + q) % 3]
    # (and still some way off it: along what is left of where it was, past the body)
    near = (abs(eye) < ext + 0.3).all(1); q = (k + 1) % 3 if place != 'on an axis' else k
    eye[i[near], q[near]] = (np.sign(eye + 1e-12) * (ext + rng.uniform(0.3, 3, (n, 1))))[i[near], q[near]]
    # what it looks at: a place on the body, more often at its ends, corners and rims
    aim = np.clip(rng.uniform(-1.4, 1.4, (n, 3)), -1, 1)
    if kind in (BALL, PILLAR):
        aim[:, :2] = unit(rng.normal(size=(n, 2))) * np.sqrt(rng.random((n, 1))).clip(rng.choice([0, 0.97], (n, 1)))
    if kind == BALL:
        aim = unit(rng.normal(size=(n, 3)))
    aim *= ext
    same = rng.random(n) < (0.5 if place == 'in a face' else 0.0)      # along the face it is in
    aim[i[same], k[same]] = eye[i[same], k[same]]
    d = unit(aim - eye)
    # across: any way, or so that the rays' plane is a face's or holds an axis
    across = np.where(rng.random((n, 1)) < 0.5, rng.normal(size=(n, 3)), np.eye(3)[rng.integers(0, 3, n)] + hair)
    nu = across - dot(across, d)[:, None] * d
    nu = np.where(np.linalg.norm(nu, axis=1, keepdims=True) > 1e-3, nu, np.cross(d, rng.normal(size=(n, 3))))
    nu = unit(nu); u = np.cross(nu, d)
    # the body turned as it likes, for toys, and all that in R^4's xyz: the ray passes the throat's centre at b, and the eye is s on from there
    turn = np.linalg.qr(rng.normal(size=(n, 3, 3)))[0] if kind == CUBE else np.tile(np.eye(3), (n, 1, 1))
    turn[np.linalg.det(turn) < 0] *= -1
    out = lambda v: np.einsum('nk,nkj->nj', v, turn)
    d, u, nu = out(d), out(u), out(nu)
    b, s = rng.uniform(0, 4, n) * rng.choice([0, 1, 1, 1], n), rng.uniform(0, 4, n)
    c = s[:, None] * d - b[:, None] * u - out(eye)
    # a texel is up to a sixteenth of the body wide there; its rays part as if they came from up to three metres behind the eye, by no more than from 0.3 m off
    to = np.maximum(-dot(out(eye), d), 0.3); wide = np.minimum(rng.choice([5e-4, 1.3e-3, 5e-3, 2e-2], n) * to, ext.min(1) / 8)
    behind = s[:, None] - rng.uniform(0, 3, (n, 2)); behind = np.where((place == WITHIN) & (rng.random((n, 2)) < 0.7), dot(c, d)[:, None] + np.where(rng.random((n, 2)) < 0.5, hair[:, :2], rng.uniform(-1, 1, (n, 2)) * ext.max(1)[:, None]), behind); du, dn = (wide * rng.uniform(0.3, 1, n) * rng.choice([-1, 1], n) / np.maximum(abs(dot(c, d) - behind[:, q]), 0.3) for q in (0, 1))
    more = np.c_[du, dn, du * behind[:, 0], -dn * behind[:, 1]]
    rows = np.zeros((n, 8, 4), 'f4')
    rows[:, 0, :3], rows[:, 1, :3], rows[:, 1, 3], rows[:, 2, :3], rows[:, 3, :3] = c, size, kind, turn[:, 0], turn[:, 1]
    # the floor, as far under the throat's centre: somewhere across the body
    rows[:, 7, 2] = -c[:, 2] + rng.uniform(-1, 1, n) * (abs(turn[:, :, 2]) * ext).sum(1)
    rows[:, 4], rows[:, 5], rows[:, 6], rows[:, 7, :2] = np.c_[d, b], np.c_[u, more[:, 0]], np.c_[nu, more[:, 1]], more[:, 2:]
    return rows


def meets(kind, size, p, g):
    """from where to where along g the line through p, both in the body's axes, is in it (from > upto: it is not)"""
    with np.errstate(all='ignore'):
        if kind == BALL:
            a, half = -dot(p, g) / dot(g, g), size[..., 0] ** 2 - dot(np.cross(p, g), np.cross(p, g)) / dot(g, g)
            half = np.sqrt(half / dot(g, g))
            return np.where(half >= 0, a - half, 1.0), np.where(half >= 0, a + half, -1.0)
        lo, hi = np.sort(np.stack([(-size - p) / g, (size - p) / g]), axis=0)
        lo, hi = np.where(g == 0, np.where(abs(p) <= size, -np.inf, np.inf), lo), np.where(g == 0, np.where(abs(p) <= size, np.inf, -np.inf), hi)
        if kind != PILLAR:
            return lo.max(-1), hi.min(-1)
        way = np.hypot(g[..., 0], g[..., 1]); off = (p[..., 0] * g[..., 1] - p[..., 1] * g[..., 0]) / way
        a, half = -(p[..., 0] * g[..., 0] + p[..., 1] * g[..., 1]) / way ** 2, np.sqrt((size[..., 0] - off) * (size[..., 0] + off)) / way
        on = abs(off) <= size[..., 0]
        inside = np.hypot(p[..., 0], p[..., 1]) <= size[..., 0]
        a, half = np.where(way == 0, 0.0, a), np.where(way == 0, np.where(inside, np.inf, -np.inf), np.where(on, half, -np.inf))
        return np.maximum(a - half, lo[..., 2]), np.minimum(a + half, hi[..., 2])


def truth(kind, rows, more=1.0):
    """of each texel, by its rays: how much of it meets the body (so many times as large), and how much over the floor; how near and how far off they do, and their outward normals there (nan: it is missed)"""
    r = rows.astype(float); c, size = r[:, 0, :3], r[:, 1, :3] * more; E = np.stack([r[:, 2, :3], r[:, 3, :3], np.cross(r[:, 2, :3], r[:, 3, :3])], 1)
    d, b, u, du, nu, dn, bn, bu = r[:, 4, :3], r[:, 4, 3], r[:, 5, :3], r[:, 5, 3], r[:, 6, :3], r[:, 6, 3], r[:, 7, 0], r[:, 7, 1]
    own = lambda v: np.einsum('n...j,nkj->n...k', v, E); own2 = lambda v: np.einsum('nj,nkj->nk', v, E)
    v = lambda x: x[:, None, None, None]; x, y = SUB[None, :, None, None], SUB[None, None, :, None]; w = lambda q: q[:, None, None, :]
    g = w(d) + x * v(du) * w(u) + y * v(dn) * w(nu); m = (v(b) + x * v(bn)) * w(nu) + y * v(bu) * w(u) - np.cross(w(c), g); p = np.cross(g, m) / dot(g, g)[..., None]
    p, g, size = own(p), own(g), w(size); a, z = meets(kind, size, p, g); on = a < z
    # (how far off: from where the texel's middle ray passes the throat's centre)
    q = p + np.where(on, a, np.nan)[..., None] * g; far = dot(q, w(own2(d))) + dot(c, d)[:, None, None]
    if kind == BALL:
        n = q / size[..., :1]
    else:
        # the face it comes in by: the last of the pairs of planes, or the side, that it comes in between
        with np.errstate(all='ignore'):
            into = np.where(g == 0, -np.inf, np.minimum((-size - p) / g, (size - p) / g))
            if kind == PILLAR:
                flat = np.array([1, 1, 0]); into = np.stack([meets(BALL, size, p * flat, g * flat)[0], np.full(on.shape, -np.inf), into[..., 2]], -1)
        face = into.argmax(-1); n = -np.eye(3)[face] * np.sign(g)
        if kind == PILLAR:
            n = np.where((face < 2)[..., None], q * flat / size[..., :1], n)
    n = np.where(on[..., None], n, np.nan); high = np.einsum('n...k,nk->n...', q, E[:, :, 2]) + (c[:, 2] + r[:, 7, 2])[:, None, None]
    return on.mean((1, 2)), (on & (high > 0)).mean((1, 2)), np.nanmin(far, (1, 2), initial=np.inf), np.nanmax(far, (1, 2), initial=-np.inf), np.einsum('n...k,nkj->n...j', n, E).reshape(len(r), -1, 3)


def ext_of(rows):
    return rows[:, 1, :3].max(1).astype(float)


class Lens:
    def __init__(self, ctx, kernel, define, code=None):
        code = code or (GODOT / 'shaders/lens.gdshaderinc').read_text()
        i = code.index('// How far a thing reaches from its middle'); j = code.index("// The light of a body's point", i)
        # (the branches that ask for BODIES or WINDOWS end past what is taken)
        part = code[i:j]; part += '#endif\n' * (len(re.findall(r'^#if', part, re.M)) - len(re.findall(r'^#endif', part, re.M)))
        geo = (GODOT / 'shaders/geo.gdshaderinc').read_text(); k, l = geo.index('float geo_atan2('), geo.index('vec2 geo_sincos('); turns = '#define GEO_PI 3.14159265358979\n#define GEO_TINY 1e-30\n' + geo[k:geo.index('float geo_acos(', k)] + geo[l:geo.index('\n}\n', l) + 3]
        self.ctx, self.prog = ctx, ctx.compute_shader(HEAD % (define, turns, part) + kernel)

    def __call__(self, rows):
        a, o = self.ctx.buffer(rows.tobytes()), self.ctx.buffer(reserve=32 * len(rows))
        a.bind_to_storage_buffer(0); o.bind_to_storage_buffer(1)
        self.prog.run((len(rows) + 63) // 64)
        got = np.frombuffer(o.read(), 'f4').reshape(-1, 2, 4).astype(float); a.release(); o.release()
        return got


def window_cases(kind, place, n, rng):
    """rows for the shader, float32: a body as seen by the rays of a plane through the throat's centre, and by how much of its reach they pass it by; the way to the eye, and how far from the
    centre they pass. The centre is in a face's plane, on an axis or on an edge's way, and so may the eye be"""
    size, ext = sizes(kind, n, rng); hair = rng.normal(size=(n, 3)) * rng.choice([0, 0, 1e-6, 1e-4, 1e-2], (n, 1)); side = rng.choice([-1.0, 1.0], (n, 3)); i = np.arange(n)
    far = ZONE + np.linalg.norm(ext, axis=1) + rng.choice([0.01, 0.3, 3, 10], n) * rng.random(n)
    c = unit(rng.normal(size=(n, 3))) * far[:, None]; k = rng.integers(0, 3, n); en = unit(rng.normal(size=(n, 3))); same = rng.random(n) < 0.5; others = np.arange(3) != k[:, None]
    if place == 'in a face':
        c[i, k] = (side * ext + hair)[i, k]; en[i[same], k[same]] = hair[i[same], k[same]]
    if place == 'on an axis':
        c = np.where(others, hair, c); en[same] = np.where(rng.random((n, 1)) < 0.5, np.eye(3)[(k + 1) % 3], c)[same]
    if place == 'on an edge':
        c = np.where(others, side * ext + hair, c); en[same] = (np.eye(3)[(k + 1) % 3] + hair)[same]
    # (as far off as it was, by where it is not in a face)
    free = {'in a face': others, 'on an axis': ~others, 'on an edge': ~others}.get(place, np.ones((n, 3), bool)); c *= np.where(free, np.sqrt((far ** 2 - (c ** 2 * ~free).sum(1)) / (c ** 2 * free).sum(1))[:, None], 1)
    en = unit(en); turn = np.linalg.qr(rng.normal(size=(n, 3, 3)))[0] if kind == CUBE else np.tile(np.eye(3), (n, 1, 1)); turn[np.linalg.det(turn) < 0] *= -1
    rows = np.zeros((n, 8, 4), 'f4'); at = 2 * rng.integers(0, 24, n) / 23 - 1
    rows[:, 0], rows[:, 1, :3], rows[:, 1, 3], rows[:, 2, :3], rows[:, 3, :3] = np.c_[np.einsum('nk,nkj->nj', c, turn), at], size, kind, turn[:, 0], turn[:, 1]
    # (none as far as the nearest of the body is: a ray that passes the throat so far is not past the zone)
    b = 1.05 * ZONE * (2 * rng.integers(0, 32, n) / 31 - 1); near = 0.97 * np.linalg.norm(np.maximum(abs(c) - ext, 0), axis=1); rows[:, 4] = np.c_[np.einsum('nk,nkj->nj', en, turn), np.clip(b, -near, near)]
    # from where the planes are turned: any way across that to the eye
    aside = np.cross(rows[:, 4, :3], rng.normal(size=(n, 3))); rows[:, 5, :3] = unit(aside)
    return rows


def window_truth(kind, rows, turned, wide):
    """of the planes turned so far, and of all that are found to meet the body, wide to either side of the middle one: by how many of 720 those are too few and too many; and in each plane between
    which ways its rays meet the body"""
    r = rows.astype(float); size = r[:, 1, :3]; E = np.stack([r[:, 2, :3], r[:, 3, :3], np.cross(r[:, 2, :3], r[:, 3, :3])], 1); own = lambda v: np.einsum('n...j,nkj->n...k', v, E)
    en, a, b = unit(r[:, 4, :3]), r[:, 5, :3], r[:, 4, 3]; a = unit(a - dot(a, en)[:, None] * en); a_ = np.cross(en, a); c, en, a, a_ = (own(v) for v in (r[:, 0, :3], en, a, a_))
    way = lambda q: np.cos(q)[..., None] * a[:, None] + np.sin(q)[..., None] * a_[:, None]
    q = turned[:, None] - r[:, 0, 3:4] * wide[:, None] + np.pi * np.arange(-360, 360) / 720; v = way(q + np.pi / 2); size_ = size[:, None]
    reach = size_[..., 0] if kind == BALL else size_[..., 0] * np.hypot(v[..., 0], v[..., 1]) + size_[..., 2] * abs(v[..., 2]) if kind == PILLAR else dot(size_, abs(v))
    by = reach - abs(dot(c[:, None], v)); in_ = abs(np.pi * np.arange(-360, 360) / 720) < wide[:, None]; few, many = ((by > 0.01 * reach) & ~in_).sum(1), ((by < -0.01 * reach) & in_ & (wide < 0.5 * np.pi)[:, None]).sum(1)
    t = way(turned[:, None])[:, 0]
    def hit(w):
        d = np.cos(w)[..., None] * en[:, None] + np.sin(w)[..., None] * t[:, None]; p = b[:, None, None] * (np.sin(w)[..., None] * en[:, None] - np.cos(w)[..., None] * t[:, None]) - c[:, None]
        a, z = meets(kind, size[:, None], p, d)
        with np.errstate(all='ignore'):
            return (a < z) & (a + z > 0)
    mid = np.arctan2(dot(c, t), dot(c, en)); on = np.hypot(dot(c, t), dot(c, en)); mid = mid + np.arcsin(np.clip(b / on, -1, 1)); wide = np.minimum(3 * np.linalg.norm(size, axis=1) / on + 0.02, np.pi)
    w = mid[:, None] + wide[:, None] * np.linspace(-1, 1, 1201); on = hit(w); any_ = on.any(1); step = w[:, 1] - w[:, 0]; ends = []
    for first, way in ((on.argmax(1), -1), (on.shape[1] - 1 - on[:, ::-1].argmax(1), 1)):
        a = w[np.arange(len(w)), first]; z = a + way * step
        for _ in range(30):
            m = 0.5 * (a + z); in_ = hit(m[:, None])[:, 0]; a, z = np.where(in_, m, a), np.where(in_, z, m)
        ends.append(np.where(any_, a, np.nan))
    return few, many, ends[0], ends[1]


def main():
    arg = argparse.ArgumentParser(); arg.add_argument('--seed', type=int, default=0); arg.add_argument('--many', type=int, default=6000); arg = arg.parse_args()
    ctx = moderngl.create_standalone_context(backend='egl', require=450); lens, window = Lens(ctx, SHARE, 'BODIES'), Lens(ctx, WINDOW, 'WINDOWS'); rng = np.random.default_rng(arg.seed); fails = 0
    for kind in range(4):
        for place in (*PLACES, WITHIN):
            rows = np.concatenate([cases(kind, place, 1000, rng) for _ in range(-(-arg.many // 1000))]); got = lens(rows); much, far, over, normal = got[:, 0, 0], got[:, 0, 1], got[:, 0, 2], got[:, 1, :3]
            true = [np.concatenate(q) for q in zip(*(truth(kind, rows[i:i + 1000]) for i in range(0, len(rows), 1000)))]
            # (where the rays come together in the body a texel is less of it than its outline is told to: so the share is that of the body or of one a little smaller or larger)
            less, larger = (np.concatenate([truth(kind, rows[i:i + 1000], 1 + q * HAIR)[0] for i in range(0, len(rows), 1000)]) for q in (-1, 1))
            off = np.maximum(np.maximum(less - much, much - larger), 0); lost = ~(off <= OFF); seen = (true[0] > 0.02) & (much > 2e-3)
            # where it is met and by which face are those of some of its rays
            beyond = np.maximum(true[2] - far, far - true[3]) / ext_of(rows); much_ = true[0] > SLIVER; wrong = seen & ~(beyond < np.where(much_, NEAR, 2 * np.sqrt(3)))
            with np.errstate(all='ignore'):
                turn = np.nan_to_num(np.degrees(np.arccos(np.clip(np.einsum('nqj,nj->nq', true[4], normal), -1, 1))), nan=180).min(1)
            under = abs(over - true[1]); drowned = ~(under <= HALF); at = int(np.nan_to_num(under, nan=9).argmax())
            skew = seen & much_ & ~(turn < TURN); worst = int(np.nan_to_num(off, nan=9).argmax())
            # (of rays that come together in the body some meet it at both sides of the texel and miss it between: such a texel is taken for whole)
            some = FEW * len(rows); ok = not (place != WITHIN and lost.any()) and max(lost.sum(), wrong.sum(), skew.sum(), drowned.sum()) <= some; fails += not ok
            print(('PASS ' if ok else 'FAIL ') + f'{NAMES[kind]}, the eye {place}: of {len(rows)} texels {int((true[0] > 0).sum())} with it, {int(lost.sum())} with another share by over {OFF}, the most {off[worst]:.3f} '
                  f'({much[worst]:.3f} for {true[0][worst]:.3f}); {int(drowned.sum())} by the floor, the most {under[at]:.3f} ({over[at]:.3f} for {true[1][at]:.3f}); {int(wrong.sum())} meet it elsewhere, by up to {beyond[seen & much_].max():.3f} of its size, {int(skew.sum())} another face, by up to {turn[seen & much_].max():.1f} degrees', flush=True)
    for kind in range(4):
        for place in PLACES:
            rows = window_cases(kind, place, arg.many // 6, rng); got = window(rows)[:, 0]; few, many, first, last = window_truth(kind, rows, got[:, 0], got[:, 3]); w, half = got[:, 1], got[:, 2]
            # (of the body's own size, for one that is only touched has none; and the ways after a whole turn are the same)
            ext = np.linalg.norm(rows[:, 1, :3], axis=1) / np.linalg.norm(rows[:, 0, :3], axis=1); size = 0.5 * (last - first) + 0.05 * ext; met = np.isfinite(size); w = w - np.nan_to_num(2 * np.pi * np.round((w - 0.5 * (first + last)) / (2 * np.pi)))
            off = np.maximum(abs(w - half - first), abs(w + half - last)) / size; bad = met & ~(off < EDGE); ok = not (bad.any() or few.any() or many.any()); fails += not ok
            print(('PASS ' if ok else 'FAIL ') + f'{NAMES[kind]} from the throat, the centre {place}: of {len(rows)} it meets planes it is said not to {int((few > 0).sum())}, up to {few.max()} of 720, and the other way {int((many > 0).sum())}, '
                  f'up to {many.max()}; of {int(met.sum())} arcs {int(bad.sum())} end elsewhere, by up to {off[met].max():.4f} of half of one', flush=True)
    sys.exit(fails > 0)


if __name__ == '__main__':
    main()
