"""Not for main: one share of one seed's throats of test_bodies.py, by shape_checks' own numbers. A process that dies leaves its throat without a verdict, and that fails.
   python3 ref/seed_shapes.py <seed> <share> <of>"""
import concurrent.futures
import sys
import in_flake  # noqa: F401
import numpy as np
import app
import test_bodies as T


def main(seed, share, of):
    rng = np.random.default_rng(seed)
    shapes = T.SHAPES + [T.any_shape(rng) for _ in range(T.ANY)]
    mine, bad = [i for i in range(len(shapes)) if i % of == share], 0
    with concurrent.futures.ProcessPoolExecutor(3, max_tasks_per_child=1) as pool:
        runs = {i: pool.submit(T.shape_checks, i, shapes[i], 600, seed, app.uploads([(shapes[i][0], shapes[i][1] + 0.5 * shapes[i][2], shapes[i][1])])[0]) for i in mine}
        for i, run in runs.items():
            try:
                wrong = run.result()
            except Exception as e:          # noqa: BLE001
                print(f'DIED: seed {seed} throat {i} {shapes[i]}: {e!r}', flush=True)
                wrong = 1
            print(f'seed {seed} throat {i}: {wrong} wrong', flush=True)
            bad += bool(wrong)
    print(f'seed {seed}, share {share} of {of}: {len(mine)} throats, {bad} bad')
    return bad


if __name__ == '__main__':
    sys.exit(1 if main(*(int(a) for a in sys.argv[1:4])) else 0)
