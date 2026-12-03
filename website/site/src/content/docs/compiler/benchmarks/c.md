---
title: "Performance: C"
description: Plain C built by xcc, against the same C built by GCC and clang, on one thread and on every thread with OpenMP.
---

xcc compiles C ([C programs](/compiler/usage/c-programs/)): it reads a `.c`
file through clang's front end and generates the code itself. These are the
seven par benchmarks as plain C, the same files for every compiler, timed on
an AMD Ryzen 9 9955HX (32 hardware threads) running Linux, with xcc 1.0.4,
GCC 15.2 and clang 21.1, and on a Raspberry Pi 5.

Each machine has two tables, which measure different things and are never
mixed: one thread is the code each core runs; every thread adds how a
compiler spreads a loop across the cores.

## AMD Ryzen 9 9955HX

### One thread

Each compiler builds the plain C with no parallel code: `xcc -O3` against
`gcc -O3 -march=native` and `clang -O3 -march=native`.

Milliseconds; the median of up to fifteen runs.

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 8631 | 56161 | 58379 | **6.5× faster** | **6.8× faster** |
| `mandelbrot` | 55.7 | 326 | 334 | **5.8× faster** | **6.0× faster** |
| `md5` | 229 | 386 | 212 | **1.69× faster** | **1.08× slower** |
| `md5_mask` | 188 | 277 | 176 | **1.47× faster** | **1.07× slower** |
| `nbody` | 5.99 | 27.2 | 96.0 | **4.5× faster** | **16.0× faster** |
| `perlin` | 67.1 | 64.3 | 74.7 | **1.04× slower** | **1.11× faster** |
| `saxpy` | 3.32 | 3.28 | 3.56 | **1.01× slower** | **1.07× faster** |
| geometric mean | | | | **2.4× faster** | **2.5× faster** |

The three do not compute quite the same arithmetic. GCC fuses a multiply and
the add that follows it into one fused multiply-add instruction by default
(`-ffp-contract=fast`, outside strict ISO C mode), and clang and xcc do so
within a single expression (`-ffp-contract=on`). xcc's fused code is in the
AVX2 and AVX-512 copies of a function that the program picks at load, so on
this machine its multiply-adds are fused too. `perlin` is mostly
multiply-adds, and GCC's fusing across statements is part of its lead there.

### Every thread

The same C, run across all 32 threads:

- **xcc:** `xcc -O3 --par-style=auto` on the unchanged files. `--par-style=auto` finds
  the loops that can run in parallel and runs them as `par` blocks; here they
  are kept on the CPU (`XC_PAR=cpu`), so this is CPU against CPU.
- **GCC and clang:** `-O3 -march=native -fopenmp`, on a copy of each file
  with one `#pragma omp parallel for` line (with its `reduction` clause where
  the loop has one) before the timed loop: the work a programmer does to get
  OpenMP's threads.

Milliseconds; the median of up to fifteen runs. xcc is ahead of both on
5 of the 7.

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 370 | 2178 | 2238 | **5.9× faster** | **6.0× faster** |
| `mandelbrot` | 2.45 | 12.2 | 12.8 | **5.0× faster** | **5.2× faster** |
| `md5` | 9.40 | 16.1 | 15.6 | **1.72× faster** | **1.66× faster** |
| `md5_mask` | 8.15 | 12.1 | 13.0 | **1.48× faster** | **1.60× faster** |
| `nbody` | 0.50 | 1.31 | 9.85 | **2.6× faster** | **19.5× faster** |
| `perlin` | 4.82 | 4.35 | 7.05 | **1.11× slower** | **1.46× faster** |
| `saxpy` | 2.23 | 2.19 | 2.36 | **1.02× slower** | **1.06× faster** |
| geometric mean | | | | **2.1× faster** | **3.1× faster** |

The same programs on GPUs, where `--par-style=auto` sends them by default, are on
[Performance: GPU](/compiler/benchmarks/gpu/).

## Raspberry Pi 5

The same seven programs on a Raspberry Pi 5 Model B Rev 1.0 (Cortex-A76), its 4 cores, under Raspberry Pi
OS: xcc 1.0.4 cross-built them with `-A arm64-linux`; GCC 14.2 and clang 19.1
built them on the Pi, with the same flags as above.

### One thread

Milliseconds; the median of up to fifteen runs:

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 50237 | 127678 | 132479 | **2.5× faster** | **2.6× faster** |
| `mandelbrot` | 319 | 770 | 809 | **2.4× faster** | **2.5× faster** |
| `md5` | 2868 | 5154 | 2913 | **1.80× faster** | **1.02× faster** |
| `md5_mask` | 2321 | 4107 | 2386 | **1.77× faster** | **1.03× faster** |
| `nbody` | 95.0 | 108 | 97.2 | **1.13× faster** | **1.02× faster** |
| `perlin` | 294 | 286 | 339 | **1.03× slower** | **1.15× faster** |
| `saxpy` | 29.3 | 30.0 | 30.1 | **1.02× faster** | **1.03× faster** |
| geometric mean | | | | **1.55× faster** | **1.36× faster** |

### Every thread

xcc `--par-style=auto`, GCC and clang with OpenMP, milliseconds. xcc is ahead
of both on 5 of the 7:

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 13380 | 31949 | 34013 | **2.4× faster** | **2.5× faster** |
| `mandelbrot` | 85.3 | 193 | 203 | **2.3× faster** | **2.4× faster** |
| `md5` | 717 | 1296 | 732 | **1.81× faster** | **1.02× faster** |
| `md5_mask` | 580 | 1027 | 598 | **1.77× faster** | **1.03× faster** |
| `nbody` | 23.8 | 26.9 | 24.1 | **1.13× faster** | **1.01× faster** |
| `perlin` | 73.9 | 71.6 | 88.2 | **1.03× slower** | **1.19× faster** |
| `saxpy` | 34.5 | 34.4 | 34.2 | **the same** | **1.01× slower** |
| geometric mean | | | | **1.52× faster** | **1.34× faster** |

On the Pi, xcc's escape vectoriser runs `mandelbrot`'s and `mandel_deep`'s
per-pixel loop four pixels at a time in NEON, which neither GCC nor clang
vectorises.

## How they were measured

Every program prints its checksum and its best time over its own repeats; each
build was run several times, round-robin with the others, the machine idle
before each round, and the figure is the median of those runs' best times.
The spread from run to run is wide for all three compilers on this machine
(several tens of percent on the shortest programs), which is why one run is
never the figure. Every build of a program gave the same checksum.

The C sources and their OpenMP copies are in
[xcc-c-bench-sources-1.0.4.tar.bz2](/downloads/xcc-c-bench-sources-1.0.4.tar.bz2),
and in the repository's `benchmark/par/c/` and `benchmark/par/c/openmp/`;
`benchmark/par/c_run.py` repeats the whole measurement.
