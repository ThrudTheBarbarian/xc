# compare.py — the Python tutorial: the same Mandelbrot escape counts from
# numpy, from numba and from the xc library (mandel.xc, built with
# xcc --emit-python), timed. Prints each one's best time and whether its
# counts match numpy's.
import os, sys, time
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

W, H, LIMIT = 2048, 1536, 256
X0, Y0, STEP = np.float32(-2.2), np.float32(-1.2), np.float32(3.2 / W)

def with_numpy():
    cr = np.broadcast_to(np.arange(W, dtype=np.float32) * STEP + X0, (H, W))
    ci = np.broadcast_to((np.arange(H, dtype=np.float32) * STEP + Y0)[:, None], (H, W))
    zr = np.zeros((H, W), np.float32)
    zi = np.zeros((H, W), np.float32)
    n = np.zeros((H, W), np.uint16)
    alive = np.ones((H, W), bool)
    for _ in range(LIMIT):
        zr2, zi2 = zr * zr, zi * zi
        alive &= zr2 + zi2 <= 4.0
        if not alive.any():
            break
        n += alive
        zi = np.where(alive, np.float32(2.0) * zr * zi + ci, zi)
        zr = np.where(alive, zr2 - zi2 + cr, zr)
    return n

def with_numba():
    from numba import njit, prange
    @njit(parallel=True)
    def escapes(x0, y0, step, w, h, limit):
        out = np.empty((h, w), np.uint16)
        for y in prange(h):
            for x in range(w):
                cr = x0 + np.float32(x) * step
                ci = y0 + np.float32(y) * step
                zr = np.float32(0.0)
                zi = np.float32(0.0)
                n = 0
                while n < limit and zr * zr + zi * zi <= np.float32(4.0):
                    t = zr * zr - zi * zi + cr
                    zi = np.float32(2.0) * zr * zi + ci
                    zr = t
                    n += 1
                out[y, x] = n
        return out
    return lambda: escapes(X0, Y0, STEP, W, H, LIMIT)

def with_xc():
    import mandel
    return lambda: np.from_dlpack(mandel.escapes(float(X0), float(Y0), float(STEP), W, H, LIMIT))

def best(f, runs=5):
    f()                              # warm up: compile, measure, settle
    f()
    times = []
    for _ in range(runs):
        t = time.perf_counter()
        r = f()
        times.append(time.perf_counter() - t)
    return min(times), r

want = with_numpy()
for name in sys.argv[1:] or ["numpy", "numba", "xc"]:
    f = with_numpy if name == "numpy" else with_numba() if name == "numba" else with_xc()
    t, r = best(f, 3 if name == "numpy" else 5)
    same = np.count_nonzero(r != want)
    print("%-6s %8.1f ms  %s" % (name, t * 1000, "same counts" if same == 0 else "%d counts differ" % same))
