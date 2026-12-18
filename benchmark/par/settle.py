"""settle.py: how many times the par harnesses run a build in one mode.

A figure of a few milliseconds or more settles in a few runs. A sub-millisecond
one does not: on a discrete GPU, perlin's 0.6 ms Vulkan figure spread over
250 us across 30 runs, four times the difference a best of three then
reported between two releases whose kernels were the same byte for byte
(#1726). So a mode runs at least `least` times; while its best is under
`under_us` it goes on until the best has moved by no more than `tol` over the
last `window` runs, at most `most` runs or `seconds` of wall time.

The figure published is still the best run's (best_us, and that run's
first_us), so the pages keep their meaning; beside it go the number of runs,
and the median and lower quartile of the runs' best times.

More runs steady a figure within one measurement, not across days: a
discrete GPU's clocks drift over minutes, and perlin's Vulkan median moved by
14% between two blocks of runs ten minutes apart. Two releases' sub-millisecond
GPU figures, measured on different days, differ by up to about 10% with
nothing changed; a difference that size is checked by running the two builds
alternately in one session before it is called a change.
"""
import math
import statistics
import time


def runs(run_once, least, under_us=5000, window=10, tol=0.01, most=60, seconds=240):
    """Call run_once() until the figure settles; return what each call
    returned, in order. run_once returns (checksum, best_us, first_us, ...)
    and does its own checks."""
    got, bests = [], []
    t0 = time.monotonic()
    while True:
        g = run_once()
        got.append(g)
        bests.append(min(x[1] for x in got))
        n = len(got)
        if n < least:
            continue
        if bests[-1] >= under_us:
            break                       # milliseconds: the best of `least` holds
        if n >= least + window and bests[-1] >= bests[-1 - window] * (1 - tol):
            break                       # the last `window` runs moved it by tol at most
        if n >= most or time.monotonic() - t0 > seconds:
            break
    return got


def figure(got):
    """The mode's entry: the best run's best_us and first_us, the number of
    runs, and the median and lower quartile of their best times (one lucky
    run moves the best; the quartile and median show where the runs lie)."""
    b = min(got, key=lambda x: x[1])
    t = sorted(x[1] for x in got)
    return {"best_us": b[1], "first_us": b[2], "runs": len(got),
            "median_us": int(statistics.median(t)), "q1_us": t[(len(t) - 1) // 4]}



def median_ci(r):
    """A 95% confidence interval for the median of the sorted values r, from
    their order statistics (no assumption about their distribution)."""
    n = len(r)
    h = 1.96 * math.sqrt(n) / 2
    return r[max(0, int(math.floor(n / 2 - h)))], r[min(n - 1, int(math.ceil(n / 2 + h)) - 1)]


def verdict(r, flag=0.03):
    """"slower" or "faster" when the median ratio's whole confidence interval
    lies past 1 +- flag, "level" when it lies wholly within, else None."""
    lo, hi = median_ci(r)
    if lo > 1 + flag:
        return "slower"
    if hi < 1 - flag:
        return "faster"
    if lo >= 1 - flag and hi <= 1 + flag:
        return "level"
    return None


def pairs(run_old, run_new, least=6, most=60, seconds=400, flag=0.03):
    """Run the old build and the new one alternately (old, new, old, new...)
    and settle on their ratio (new's best over old's), not on either figure: a
    drift in the machine over the run (a GPU's clocks) moves both builds
    alike. Pairs go on until the median ratio's confidence interval decides
    (verdict), after at least `least`, at most `most` pairs or `seconds`."""
    got = []
    t0 = time.monotonic()
    while True:
        got.append((run_old(), run_new()))
        if len(got) < least:
            continue
        if verdict(sorted(n[1] / max(o[1], 1) for o, n in got), flag) is not None:
            break
        if len(got) >= most or time.monotonic() - t0 > seconds:
            break
    return got


def ratio(got, flag=0.03):
    """A mode's comparison: the median of the per-pair ratios (new over old;
    above 1 is slower), its 95% confidence interval, the ratios' quartiles
    (one pair's spread), the number of pairs, each build's best, and the
    verdict: "slower" or "faster" when the median's whole interval lies past
    1 +- flag, "level" when wholly within, "unsettled" when the pairs ran out
    first. The quartiles are not what decides: one pair's spread does not
    shrink with more pairs, the median's interval does."""
    r = sorted(n[1] / max(o[1], 1) for o, n in got)
    lo, hi = median_ci(r)
    return {"ratio": round(statistics.median(r), 4), "ci_lo": round(lo, 4), "ci_hi": round(hi, 4),
            "q1": round(r[(len(r) - 1) // 4], 4), "q3": round(r[(3 * len(r)) // 4], 4),
            "pairs": len(got), "verdict": verdict(r, flag) or "unsettled",
            "old_best_us": min(o[1] for o, _ in got), "new_best_us": min(n[1] for _, n in got)}
