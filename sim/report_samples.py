"""Audit the sampled DUT signals from a run_verilator.sh regression."""
import itertools
from pathlib import Path
import sys

out = Path(sys.argv[1])
for mode in (1, 0):
    states, edges, demand = set(), set(), set()
    legal = {int(pair, 16) for pair in (
        "00 11 22 33 44 55 66 77 88 01 12 23 34 45 50 27 56 60 73 "
        "20 53 28 58 68 78 80"
    ).split()}
    if mode == 0:
        legal.update([0x08, 0x18, 0x38, 0x48])
    for seed in (1, 17, 2026):
        previous = None
        with (out / f"m{mode}-s{seed}.samples").open() as samples:
            for line in samples:
                reset_n, state, request, urgent, present = map(int, line.split())
                if not reset_n:
                    previous = None
                    continue
                states.add(state)
                demand.add((request, urgent, present))
                if previous is not None:
                    edges.add(previous * 16 + state)
                previous = state
    for label, expected, actual in (
        ("states", set(range(9)), states),
        ("edges", legal, edges),
        ("demand", set(itertools.product(range(4), range(2), range(4))), demand),
    ):
        if actual - expected:
            raise SystemExit(f"FAIL mode={mode} unexpected {label}: {actual - expected}")
        print(f"mode={mode} {label} {len(actual)}/{len(expected)} "
              f"({100*len(actual)/len(expected):.1f}%) holes={sorted(expected-actual)}")
