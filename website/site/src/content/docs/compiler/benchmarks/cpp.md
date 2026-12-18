---
title: "Performance: C++"
description: Plain C++ built by xcc, against the same C++ built by g++ and clang++, on one thread and on every thread with OpenMP.
---

xcc compiles C++ ([C++ programs](/compiler/usage/cpp-programs/)): it reads a
`.cpp` file through clang's front end, takes its loops and generates their
code itself. These are the seven par benchmarks as plain C++ (`std::vector`,
`std::array`, templates, the loops in functions of their own), the same files
for every compiler, timed on an AMD Ryzen 9 9955HX (32 hardware threads) running
Linux, with xcc 1.1, GCC 15.2 and clang 21.1.

Each machine has two tables, which measure different things and are never
mixed: one thread is the code each core runs; every thread adds how a
compiler spreads a loop across the cores.

## AMD Ryzen 9 9955HX

### One thread

Each compiler builds the plain C++ with no parallel code: `xcc -O3` against
`g++ -O3 -march=native` and `clang++ -O3 -march=native`, all `-std=c++17`.

Milliseconds; the median of up to fifteen runs.

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 8794 | 56103 | 58419 | **6.4× faster** | **6.6× faster** |
| `mandelbrot` | 56.9 | 327 | 334 | **5.7× faster** | **5.9× faster** |
| `md5` | 231 | 387 | 212 | **1.68× faster** | **1.09× slower** |
| `md5_mask` | 196 | 276 | 176 | **1.41× faster** | **1.11× slower** |
| `nbody` | 5.97 | 6.02 | 95.8 | **1.01× faster** | **16.1× faster** |
| `perlin` | 67.6 | 64.0 | 73.5 | **1.06× slower** | **1.09× faster** |
| `saxpy` | 4.61 | 5.07 | 4.91 | **1.10× faster** | **1.07× faster** |
| geometric mean | | | | **1.90× faster** | **2.5× faster** |

### Every thread

The same C++, run across all 32 threads:

- **xcc:** `xcc -O3 --par-style=auto` on the unchanged files, its blocks kept
  on the CPU (`XC_PAR=cpu`), so this is CPU against CPU.
- **GCC and clang:** `-O3 -march=native -fopenmp`, on a copy of each file
  with a `#pragma omp parallel for` line (with its `reduction` clause where the
  loop has one) before each loop that does the work.

Milliseconds; the median of up to fifteen runs. xcc is ahead of both on
5 of the 7.

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 372 | 2180 | 2235 | **5.9× faster** | **6.0× faster** |
| `mandelbrot` | 2.58 | 39.6 | 36.1 | **15.3× faster** | **14.0× faster** |
| `md5` | 9.51 | 16.2 | 15.7 | **1.71× faster** | **1.65× faster** |
| `md5_mask` | 8.37 | 12.1 | 13.0 | **1.45× faster** | **1.56× faster** |
| `nbody` | 0.51 | 1.31 | 10.0 | **2.6× faster** | **19.8× faster** |
| `perlin` | 5.07 | 4.50 | 7.24 | **1.13× slower** | **1.43× faster** |
| `saxpy` | 2.44 | 2.18 | 2.52 | **1.12× slower** | **1.03× faster** |
| geometric mean | | | | **2.4× faster** | **3.5× faster** |

## Raspberry Pi 5

The same seven programs on a Raspberry Pi 5 Model B Rev 1.0 (Cortex-A76), its 4 cores: xcc 1.1
cross-built them with `-A arm64-linux`; GCC 14.2 and clang 19.1 built them on the Pi,
with the same flags as above.

### One thread

Milliseconds; the median of up to fifteen runs:

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 63308 | 127797 | 135955 | **2.0× faster** | **2.1× faster** |
| `mandelbrot` | 402 | 774 | 821 | **1.93× faster** | **2.0× faster** |
| `md5` | 2860 | 5154 | 2929 | **1.80× faster** | **1.02× faster** |
| `md5_mask` | 2380 | 4126 | 2377 | **1.73× faster** | **the same** |
| `nbody` | 95.0 | 92.8 | 95.6 | **1.02× slower** | **1.01× faster** |
| `perlin` | 303 | 297 | 339 | **1.02× slower** | **1.12× faster** |
| `saxpy` | 29.8 | 28.4 | 28.5 | **1.05× slower** | **1.05× slower** |
| geometric mean | | | | **1.41× faster** | **1.25× faster** |

### Every thread

xcc `--par-style=auto`, GCC and clang with OpenMP, milliseconds. xcc is ahead
of both on 3 of the 7:

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 16863 | 32187 | 33132 | **1.91× faster** | **1.96× faster** |
| `mandelbrot` | 109 | 370 | 393 | **3.4× faster** | **3.6× faster** |
| `md5` | 715 | 1293 | 729 | **1.81× faster** | **1.02× faster** |
| `md5_mask` | 595 | 1027 | 593 | **1.73× faster** | **the same** |
| `nbody` | 24.0 | 26.9 | 23.9 | **1.12× faster** | **the same** |
| `perlin` | 76.3 | 75.6 | 85.7 | **1.01× slower** | **1.12× faster** |
| `saxpy` | 35.9 | 35.8 | 35.6 | **the same** | **1.01× slower** |
| geometric mean | | | | **1.56× faster** | **1.35× faster** |

## How they were measured

As for [Performance: C](/compiler/benchmarks/c/): every program prints its
checksum and its best time over its own repeats; each build was run several
times, round-robin with the others, the machine idle before each round, and
the figure is the median of those runs' best times. Every build of a program
gave the same checksum, the same as the C version's.

The C++ sources and their OpenMP copies are in the repository's
`benchmark/par/cpp/` and `benchmark/par/cpp/openmp/`;
`benchmark/par/c_run.py --lang c++` repeats the whole measurement.
