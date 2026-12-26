"""Analyse a tools/repeats.sh run. All variants and both foveation modes share one
float64 reference per pose and eye. Keep misses at the centre, even for slivers
that the stereo suite correctly excludes from its pass/fail criterion.
"""
from concurrent.futures import ProcessPoolExecutor
import argparse
import json
import os
from pathlib import Path

import numpy as np
from PIL import Image

import curved as rays


def choose(scene, limits):
    """Select a single split before seeing any colour or timing. See docs/repeats.md."""
    radius, h, fillet = scene['profile']
    lc = h - fillet
    eye_offset = max(np.linalg.norm(np.subtract(e['origin'], scene['head']['pos'])) for e in scene['eyes'])
    head = scene['head']['l']
    if abs(head) + eye_offset >= lc:
        return limits[0]
    distance = 0
    for b in scene['balls'] + scene['cubes']:
        reach = b['r'] if 'r' in b else 2 * b['half']
        w = b['c'][3]
        if abs(w) + reach >= lc:
            return limits[0]
        distance = max(distance, abs(w - head) + reach + eye_offset)
    px = min(min((right - left) / scene['size'][0], (top - bottom) / scene['size'][1])
             for left, right, bottom, top in (e['frustum'] for e in scene['eyes']))
    # atan is 1-Lipschitz. Compare directions one turn apart, from (K-1) pi on.
    for k in sorted(limits):
        if k > 1 and 2 * distance / (np.pi * radius * (k * k - 1)) <= 8 * px:
            return k
    return max(limits)


def reference(eye, limits):
    # Horizontal cuts cross rings from the first to the limiting direction.
    # No use of the renderer to choose samples, even if a whole image is missing.
    rows = (np.arange(24) + 0.5) * rays.H / 24
    x, y = (v.ravel() for v in np.meshgrid(np.arange(rays.W), rows.astype(int)))
    l, n, axes = rays.eye_of(eye)

    def directions(dx, dy):
        return rays.to_tangent(n, rays.pixel_rays(eye, x + dx, y + dy), axes)

    def hits(d, bodies=(1, 2)):
        turn = np.empty(len(d))
        kind, ll, nn, _ = rays.trace(l, n, d, smax=10 * rays.RAY_MAX, bodies=bodies, turn=turn)
        return kind, np.floor(turn / np.pi).astype(int), ll, nn

    d = directions(0, 0)
    kind, j, ll, nn = hits(d)
    known = kind >= 0
    kind[kind == 3] = 0  # floor or sky
    body = kind > 0
    stable = known.copy()
    for dx, dy in ((-.25, -.25), (.25, -.25), (-.25, .25), (.25, .25)):
        k, _, _, _ = hits(directions(dx, dy))
        k[k == 3] = 0
        stable &= k == kind
    # A connected cut of this half-turn through the pixel centre is
    # narrower than one pixel if both ends have already left it.
    thin = body & (j > 0)
    for dx in (-.5, .5):
        k, order, _, _ = hits(directions(dx, 0))
        thin &= (k >= 0) & ((k != kind) | (order != j))
    # Trace the other kind alone to check which colour wins where both occur.
    other = np.full_like(j, -1)
    for front in (1, 2):
        where = np.flatnonzero(kind == front)
        if where.size and rays.BALLS and rays.CUBES:
            k, order, _, _ = hits(d[where], (3 - front,))
            behind = k == 3 - front
            other[where[behind]] = order[behind]
    # One cube per pose. The same 4% border as the dark edge in the renderer.
    (centre, axes4, half), = rays.CUBES
    box = np.abs((rays.embed(ll, nn) - centre) @ axes4[:3].T) / half
    edge = (kind == 2) & (np.sort(box)[:, 1] >= .96)
    b = rays.r_of(l) * np.linalg.norm(d[:, 1:], axis=1)
    groups = {'known': known, 'background': kind == 0, 'stable': stable, 'direct': body & (j == 0),
              'stable_repeat': stable & body & (j > 0),
              'repeat': body & (j > 0), 'thin': thin, 'edge': edge,
              'overlap': other >= 0, 'return': body & (j > 0) & (b > rays.rho0),
              'beyond': body & (j >= limits[0]), 'deep': body & (j >= 1000)}
    for k in limits:
        groups[f'seam{k}'] = body & (j >= max(0, k - 2)) & (j <= k)
        groups[f'cross{k}'] = (other >= k) & (j < k)
    return x, y, kind, groups, int(j[body].max(initial=-1))


def measure(path, x, y, kind, groups):
    with Image.open(path) as image:
        if image.size != (rays.W, rays.H):
            raise ValueError(f'{path}: wrong eye dimensions')
        rgb = np.asarray(image.convert('RGB'))[y, x].astype(int)
    ball, cube = rays.body_masks(rgb)
    got = ball.astype(int) + 2 * cube
    wrong = got != kind
    errors = {name: int(np.count_nonzero(mask & wrong)) for name, mask in groups.items()}
    errors['swapped'] = int(np.count_nonzero(groups['overlap'] & wrong & (got > 0)))
    return errors


def worker(fine):
    if fine:
        rays.STEP /= 2
        rays.STEP_CYL /= 2


def quality(args):
    out, name, modes, limits, side, eye = args
    scene = json.loads((out / f'forward-{limits[0]}' / f'{modes[0]}.json').read_text())
    rays.load(scene)
    x, y, kind, groups, last = reference(scene['eyes'][side], limits)
    result = {'rays': len(x), 'max_image': last, 'counts': {g: int(m.sum()) for g, m in groups.items()}}
    for mode in modes:
        wrong = {}
        for k in limits:
            prefix = out / f'forward-{k}' / mode
            wrong[k] = measure(f'{prefix}_app_{eye}.png', x, y, kind, groups)
        if name == 'rings':
            prefix = out / f'forward-{limits[0]}' / mode
            wrong['off'] = measure(f'{prefix}_no_tail_{eye}.png', x, y, kind, groups)
        if mode.endswith('-0'):
            prefix = out / 'forward-1' / mode
            wrong['unbounded'] = measure(f'{prefix}_unbounded_{eye}.png', x, y, kind, groups)
        wrong['adaptive'] = wrong[choose(scene, limits)]
        result[mode] = wrong
    print(name, eye, 'max image', last, 'repeats', result['counts']['repeat'], flush=True)
    return name, eye, result


def timings(out, limits):
    baseline = out / f'forward-{limits[0]}'
    modes = sorted(p.stem for p in baseline.glob('*.timing'))
    if not modes:
        raise ValueError('missing timings')
    scenes, results, jobs = {}, {}, {}
    samples = None
    for mode in modes:
        scene = json.loads((baseline / f'{mode}.json').read_text())
        name, level = mode.split('-')
        geometry = {k: v for k, v in scene.items() if k != 'fovea'}
        if geometry != scenes.setdefault(name, geometry) or bool(scene['fovea']) != bool(int(level)):
            raise ValueError(f'{mode}: geometry or foveation mismatch')
        jobs.setdefault(name, []).append(mode)
        pick = choose(scene, limits)
        row = {'choice': pick}
        for k in limits:
            gpu, memory, times = [], [], []
            for order in ('forward', 'reverse'):
                prefix = out / f'{order}-{k}' / mode
                if json.loads(prefix.with_suffix('.json').read_text()) != scene:
                    raise ValueError(f'{prefix}: different input')
                data = json.loads(prefix.with_suffix('.timing').read_text())
                values = np.asarray(data['samples'])
                if samples is None:
                    samples = len(values)
                if (data['images'] != k or data['case'] != name or data['level'] != int(level)
                        or not samples or values.shape != (samples, 7) or not np.isfinite(values).all()
                        or np.any(np.diff(values[:, :3], axis=0) <= 0) or np.any(values[:, 3:5] <= 0)
                        or np.any((values[:, 6] > 0) != bool(int(level)))):
                    raise ValueError(f'{prefix}: invalid samples')
                gpu.append(np.median(values[:, 3]))
                memory.append(data['buffers'] + data['textures'])
                times.extend(values[:, 3:])
            row[k] = {'median_ms': np.median(times, axis=0).tolist(), 'p95_ms': float(np.percentile(times, 95, axis=0)[0]),
                      'orders_ms': gpu, 'bytes': memory}
        results[mode] = row
    if any(len(group) != 2 for group in jobs.values()):
        raise ValueError('need both foveation modes for each pose')
    return results, jobs, samples


def totals(eyes, jobs, limits):
    results = {}
    for level in sorted({mode.split('-')[1] for group in jobs.values() for mode in group}):
        counts = {}
        errors = {k: {} for k in [*limits, 'adaptive']}
        for name, pair in eyes.items():
            mode = f'{name}-{level}'
            for record in pair.values():
                for group, n in record['counts'].items():
                    counts[group] = counts.get(group, 0) + n
                for k, row in errors.items():
                    for group, n in record[mode][k].items():
                        row[group] = row.get(group, 0) + n
        results[level] = {'counts': counts, 'errors': errors}
    return results


def main(out, fine):
    limits = list(map(int, (out / 'limits').read_text().split()))
    timing, jobs, samples = timings(out, limits)
    tasks = [(out, name, modes, limits, i, eye) for name, modes in jobs.items()
             for i, eye in enumerate(('left', 'right'))]
    eyes = {}
    for mode, row in timing.items():
        print(mode, 'choice', row['choice'], 'GPU ms', ' '.join(f'{k}: {row[k]["median_ms"][0]:.3f}' for k in limits))
    with ProcessPoolExecutor(max_workers=min(len(tasks), int(os.getenv('JOBS', '4'))),
                             initializer=worker, initargs=(fine,)) as pool:
        for name, eye, result in pool.map(quality, tasks):
            eyes.setdefault(name, {})[eye] = result
    summary = {'revision': (out / 'revision').read_text().strip(), 'limits': limits, 'fine': fine,
               'frames_per_order': samples, 'timing': timing, 'eyes': eyes, 'totals': totals(eyes, jobs, limits)}
    for eye in ('left', 'right'):
        for name in ('outside', 'fillet'):
            if not eyes[name][eye]['counts']['return']:
                raise ValueError(f'{name} {eye}: no returning repeats sampled')
        r = eyes['rings'][eye]
        for group in ['edge', 'thin', 'deep', 'overlap'] + [f'seam{k}' for k in limits if k > 1]:
            if not r['counts'][group]:
                raise ValueError(f'{eye}: no {group} samples')
        for mode in jobs['rings']:
            if r[mode]['off']['beyond'] <= r[mode][limits[0]]['beyond']:
                raise ValueError(f'{mode} {eye}: control did not detect the missing tail')
    for level, values in summary['totals'].items():
        for variant, row in values['errors'].items():
            print('level', level, 'K', variant, 'errors / samples',
                  ' '.join(f'{g} {row[g]}/{values["counts"][g]}' for g in ('repeat', 'stable_repeat', 'deep', 'return')))
    path = out / ('summary-fine.json' if fine else 'summary.json')
    path.write_text(json.dumps(summary, indent=2) + '\n')
    print('summary:', path)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('out', type=Path)
    parser.add_argument('--fine', action='store_true', help='halve the steps in the curved zone')
    args = parser.parse_args()
    main(args.out, args.fine)
