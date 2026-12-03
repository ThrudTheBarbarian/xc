---
title: "Performance: C++"
description: Plain C++ built by xcc, against the same C++ built by g++ and clang++, on one thread and on every thread with OpenMP.
---

xcc compiles C++ ([C++ programs](/compiler/usage/cpp-programs/)): it reads a
`.cpp` file through clang's front end, takes its loops and generates their
code itself. These are the seven par benchmarks as plain C++ (`std::vector`,
`std::array`, templates, the loops in functions of their own), the same files
for every compiler, timed on an AMD Ryzen 9 9955HX (32 hardware threads) running
Linux, with xcc 1.0.4, GCC 15.2 and clang 21.1.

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
| `mandel_deep` | 57241 | 56088 | 58403 | **1.02× slower** | **1.02× faster** |
| `mandelbrot` | 341 | 326 | 334 | **1.05× slower** | **1.02× slower** |
| `md5` | 231 | 386 | 212 | **1.68× faster** | **1.09× slower** |
| `md5_mask` | 196 | 275 | 176 | **1.40× faster** | **1.12× slower** |
| `nbody` | 97.1 | 6.02 | 95.8 | **16.1× slower** | **1.01× slower** |
| `perlin` | 74.9 | 64.0 | 73.5 | **1.17× slower** | **1.02× slower** |
| `saxpy` | 4.79 | 4.96 | 4.93 | **1.03× faster** | **1.03× faster** |
| geometric mean | | | | **1.35× slower** | **1.03× slower** |

### Every thread

The same C++, run across all 32 threads:

- **xcc:** `xcc -O3 --par-style=auto` on the unchanged files, its blocks kept
  on the CPU (`XC_PAR=cpu`), so this is CPU against CPU.
- **GCC and clang:** `-O3 -march=native -fopenmp`, on a copy of each file
  with a `#pragma omp parallel for` line (with its `reduction` clause where the
  loop has one) before each loop that does the work.

Milliseconds; the median of up to fifteen runs. xcc is ahead of both on
1 of the 7.

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 2433 | 2209 | 2234 | **1.10× slower** | **1.09× slower** |
| `mandelbrot` | 14.6 | 38.0 | 36.0 | **2.6× faster** | **2.5× faster** |
| `md5` | 9.49 | 16.2 | 8.46 | **1.71× faster** | **1.12× slower** |
| `md5_mask` | 8.36 | 12.1 | 7.27 | **1.45× faster** | **1.15× slower** |
| `nbody` | 6.91 | 1.33 | 10.0 | **5.2× slower** | **1.45× faster** |
| `perlin` | 5.31 | 4.46 | 6.88 | **1.19× slower** | **1.30× faster** |
| `saxpy` | 2.21 | 2.15 | 2.48 | **1.03× slower** | **1.12× faster** |
| geometric mean | | | | **1.01× slower** | **1.21× faster** |

## Raspberry Pi 5

The same seven programs on a Raspberry Pi 5 Model B Rev 1.0 (Cortex-A76), its 4 cores: xcc 1.0.4
cross-built them with `-A arm64-linux`; GCC 14.2 and clang 19.1 built them on the Pi,
with the same flags as above.

### One thread

Milliseconds; the median of up to fifteen runs:

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 140518 | 127757 | 135948 | **1.10× slower** | **1.03× slower** |
| `mandelbrot` | 856 | 774 | 821 | **1.10× slower** | **1.04× slower** |
| `md5` | 2860 | 5154 | 2929 | **1.80× faster** | **1.02× faster** |
| `md5_mask` | 2380 | 4126 | 2377 | **1.73× faster** | **the same** |
| `nbody` | 145 | 92.8 | 95.6 | **1.56× slower** | **1.51× slower** |
| `perlin` | 310 | 297 | 339 | **1.04× slower** | **1.10× faster** |
| `saxpy` | 28.4 | 28.5 | 28.6 | **1.01× faster** | **1.01× faster** |
| geometric mean | | | | **1.07× faster** | **1.05× slower** |

### Every thread

xcc `--par-style=auto`, GCC and clang with OpenMP, milliseconds. xcc is ahead
of both on 2 of the 7:

| benchmark | xcc | GCC | clang | xcc against GCC | xcc against clang |
|---|---|---|---|---|---|
| `mandel_deep` | 37340 | 32187 | 33130 | **1.16× slower** | **1.13× slower** |
| `mandelbrot` | 226 | 370 | 393 | **1.64× faster** | **1.74× faster** |
| `md5` | 715 | 1293 | 729 | **1.81× faster** | **1.02× faster** |
| `md5_mask` | 595 | 1027 | 593 | **1.72× faster** | **the same** |
| `nbody` | 36.2 | 27.0 | 23.9 | **1.34× slower** | **1.51× slower** |
| `perlin` | 77.4 | 75.6 | 85.7 | **1.02× slower** | **1.11× faster** |
| `saxpy` | 35.9 | 35.7 | 35.5 | **1.01× slower** | **1.01× slower** |
| geometric mean | | | | **1.18× faster** | **1.02× faster** |

## How they were measured

As for [Performance: C](/compiler/benchmarks/c/): every program prints its
checksum and its best time over its own repeats; each build was run several
times, round-robin with the others, the machine idle before each round, and
the figure is the median of those runs' best times. Every build of a program
gave the same checksum, the same as the C version's.

The C++ sources and their OpenMP copies are in the repository's
`benchmark/par/cpp/` and `benchmark/par/cpp/openmp/`;
`benchmark/par/c_run.py --lang c++` repeats the whole measurement.
