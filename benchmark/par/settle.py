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
