"""Paired percentile intervals, in percentage points of word error rate."""
from random import Random


def paired_interval(pairs, *, seed=1, draws=5000):
    """Each independent unit contributes (candidate errors - baseline errors, words)."""
    if len(pairs) < 2 or draws < 1 or any(n <= 0 for _, n in pairs):
        raise ValueError("Need at least two nonempty units and positive draw count")
    rng = Random(seed)

    def difference(sample):
        return 100 * sum(e for e, _ in sample) / sum(n for _, n in sample)

    values = sorted(difference(rng.choices(pairs, k=len(pairs))) for _ in range(draws))
    return dict(delta_pp=difference(pairs), ci95_pp=[values[draws // 40], values[39 * draws // 40]],
                seed=seed, draws=draws, units=len(pairs))
