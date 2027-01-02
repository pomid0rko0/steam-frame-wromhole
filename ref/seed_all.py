"""Not for main: all throats of test_bodies.py by each of these seeds, a line of result for each: python3 ref/seed_all.py <seed>..."""
import concurrent.futures
import os
import sys
import time
import in_flake  # noqa: F401
import numpy as np
import app
import test_bodies as T


def main():
    only = [int(x) for x in os.environ.get('ONLY', '').split(',') if x]       # (some throats alone, to try the script)
    bad = 0
    for seed in map(int, sys.argv[1:]):
        t, rng = time.time(), np.random.default_rng(seed)
        shapes = T.SHAPES + [T.any_shape(rng) for _ in range(T.ANY)]
        wrong, died = [], []
        with concurrent.futures.ProcessPoolExecutor(len(os.sched_getaffinity(0)), max_tasks_per_child=1) as pool:
            runs = {i: pool.submit(T.shape_checks, i, s, 600, seed, app.uploads([(s[0], s[1] + 0.5 * s[2], s[1])])[0]) for i, s in enumerate(shapes) if not only or i in only}
            for i, run in runs.items():
                try:
                    if run.result():
                        wrong.append(i)
                except Exception as e:          # noqa: BLE001
                    died.append(i)
                    print(f'DIED: seed {seed} throat {i} {shapes[i]}: {e!r}', flush=True)
        print(f'ИТОГ: зерно {seed}: {len(runs) - len(wrong) - len(died)} горл из {len(runs)} верны; с ошибкой {[(i, shapes[i]) for i in wrong]}; не досчитаны {[(i, shapes[i]) for i in died]}; {(time.time() - t) / 60:.0f} мин', flush=True)
        bad += len(wrong) + len(died)
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
