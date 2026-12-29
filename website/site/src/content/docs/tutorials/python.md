---
title: "Tutorial: an xc function in a Python program"
description: "Step by step: replace a numpy function with an xc one, built as a Python module with xcc --emit-python, and time it against numpy and numba."
---

This tutorial takes one function out of a Python program and writes it in
xc. The rest of the program stays in Python. The function gets every CPU
core, and the GPU, through a `par` block. It takes about fifteen minutes. The
library and the comparison script are in the repository under
`compiler/examples/tutorials/python/`.

You need xcc, Python 3 with numpy, and, for the last step, numba. You need no
C compiler and no Python headers: the module xcc writes uses Python's own
`ctypes`.

## 1. The function

Our program draws the Mandelbrot set: for each pixel, how many steps
`z = z² + c` takes to leave the circle of radius 2, up to a limit. In numpy
the loop over pixels becomes whole-array operations, repeated for every step
with a mask of the pixels still inside:

```python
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
```

It is correct, and it does a lot of work it does not need: every step goes
over every pixel, inside or out, and each line makes a new array.

## 2. The same function in xc

Write it the plain way, one pixel at a time, and put the loop over pixels in
a `par` block so the pixels are shared out across the cores (or the GPU):

```c
// mandel.xc
#import "Par.xc"

extern tensor<u16, 2> escapes(f32 x0, f32 y0, f32 step, u32 w, u32 h, u32 limit)
    {
    tensor<u16, 2> out = new tensor<u16, 2>((u64)h, (u64)w);
    u16* p = out.data();
    u64 count = (u64)w * (u64)h;
    par :goal(accuracy)
        {
        for (u64 i in 0..count)
            {
            f32 cr = x0 + (f32)(i % (u64)w) * step;
            f32 ci = y0 + (f32)(i / (u64)w) * step;
            f32 zr = 0.0;
            f32 zi = 0.0;
            u32 n = 0;
            while (n < limit && zr * zr + zi * zi <= 4.0)
                {
                f32 t = zr * zr - zi * zi + cr;
                zi = 2.0 * zr * zi + ci;
                zr = t;
                n++;
                }
            p[i] = (u16)n;
            }
        }
    return out;
    }
```

- `extern` makes `escapes` part of the library's C-style interface, which
  is what Python calls.
- It returns a `tensor<u16, 2>`: a 2-D array of 16-bit counts. Python gets it
  as a numpy array without a copy.
- Each pixel is one work item, written at its own index, so no two items
  write the same element. In a library a `par` block reaches a tensor's
  elements through its pointer, `out.data()`.
- `:goal(accuracy)` keeps the arithmetic exactly as written, so the counts
  match numpy's bit for bit. Without it the block may fuse a multiply and an
  add, which is faster and changes a few thousand of the three million counts
  at the edge of the set.

## 3. Build it as a Python module

```sh
xcc -O2 --emit-python -o libmandel.dylib mandel.xc    # macOS
xcc -O2 --emit-python -o libmandel.so mandel.xc       # Linux
xcc -O2 -A win64 --emit-python -o libmandel.dll mandel.xc
```

Beside the library xcc writes `mandel.py`, the module that loads it. Keep the
two together (on Windows with the `libRuntime.dll` xcc puts beside them) and
import the module:

```python
import numpy as np
import mandel

counts = np.from_dlpack(mandel.escapes(-2.2, -1.2, 3.2 / 2048, 2048, 1536, 256))
print(counts.shape, counts.dtype)        # (1536, 2048) uint16
```

`mandel.escapes` takes Python numbers and returns an object that numpy's (or
PyTorch's) `from_dlpack` turns into an array over the same memory. A function
that takes a tensor takes a numpy array or a PyTorch tensor the same way,
also without a copy, and a wrong element type or rank raises `RuntimeError`
naming what arrived. [The command line](/compiler/usage/cli/) lists
everything that crosses.

## 4. Compare

`compare.py` times the three versions on a 2048 × 1536 image with a limit of
256 steps, the best of several runs after two to warm up (numba compiles on
its first call, and `par` measures where to run on its first ones), and
checks that each gives numpy's counts:

```sh
python3 compare.py numpy numba xc
XC_PAR=cpu python3 compare.py xc       # the CPU's threads only
```

The numba version is the xc loop in Python, with `@njit(parallel=True)` and
`prange` over the rows. On an AMD Ryzen 9 9955HX (16 cores, 32 threads)
running Linux, with numpy 2.5 and numba 0.68, the best of two rounds, every
version giving the same counts:

| Version | Time | Against numpy |
|---|---|---|
| numpy | 2288 ms | 1× |
| numba, `parallel=True` | 29.1 ms | 79× faster |
| xc, `par` on the CPU's threads (`XC_PAR=cpu`) | 15.5 ms | 148× faster |
| xc, `par` choosing (the default) | 15.6 ms | 147× faster |

numpy loses most of its time to the work the masks cannot skip and the
arrays each step makes. numba and xc both run the plain loop on every core;
xc's block is about twice as fast as numba's here. Left to choose, `par`
ran the block on this machine's CPU threads. On a machine with a GPU it can
use, it measures the block on both and keeps the faster, with no change to
the program.

## What else crosses

- Integers, floats, `bool` and `string` (UTF-8) as themselves.
- `tensor<T, R>` of plain integers, floats or `bool`, in either direction,
  through DLPack, with no copy.
- An error the function throws, as `RuntimeError` with its message.
- On x86-64 Windows and Linux, tensors in CUDA memory, which a `par` block
  on that device works on in place.

Anything else, such as an object or a struct passed by value, is left out
of the module, and the build says which function and why.
