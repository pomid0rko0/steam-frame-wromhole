"""Not for main: the faults of test_bodies.py k, k + n, ..., each in a process of its own: python3 ref/faults.py k/n"""
import concurrent.futures
import os
import sys
import in_flake  # noqa: F401
import test_bodies as T

if __name__ == '__main__':
    k, n = map(int, sys.argv[1].split('/'))
    with concurrent.futures.ProcessPoolExecutor(len(os.sched_getaffinity(0)), max_tasks_per_child=1) as pool:
        runs = {i: pool.submit(T.finds_spoilt, i, 0) for i in range(k, len(T.SPOILT + T.SAME), n)}
        bad = [i for i, run in runs.items() if run.exception() or run.result()]
    print('ИТОГ: порчи', sorted(runs), 'не найдены или с ошибкой', bad, [repr(runs[i].exception()) for i in bad], flush=True)
    sys.exit(1 if bad else 0)
