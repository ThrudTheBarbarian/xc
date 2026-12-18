---
title: "Performance: GPU"
description: How plain loops, which xcc makes par blocks of, run on every CPU thread and on GPUs through Metal, CUDA, Vulkan and WebGPU, measured with the released xcc.
---

Each figure is measured with the released 1.1 `xcc`, on an Apple
MacBook Pro with an M3 Max (Metal), a Linux machine with an AMD Ryzen 9
9955HX and its integrated Radeon (Vulkan), and a Windows machine with an RTX
5080 and an RTX 3090 (CUDA and Vulkan). How the CPU code compares with other
compilers is on [Performance: CPU](/compiler/performance/); GPUs on other
machines are on [Performance: networked](/compiler/benchmarks/network/).

## Parallel blocks

A [`par` block](/compiler/language/par/) runs a loop's iterations at once,
across every CPU thread, on the GPU, or across several devices at once: the
block is cut into tiles handed to every GPU the machine
has, and to the CPU, together. The GPU is reached through:

- **Metal** on Apple silicon;
- **CUDA** on an NVIDIA GPU under Windows;
- **Vulkan** on Linux, Windows and Android;
- **WebGPU** in a browser.

The programs in `benchmark/par` are plain loops: none of them says `par`.
xcc turns each loop whose iterations are independent into a `par` block by
itself (`--par-style=auto`, the default), so they are built with no flags.
They are:

- `mandelbrot`: a 2048×2048 escape-time image, at most 256 iterations a pixel;
- `perlin`: 2048×2048 improved noise, four octaves;
- `nbody`: the force on each of 8192 bodies from all the others;
- `saxpy`: `y = a·x + y` over 16 million integers, with a sum;
- `md5`, `md5_mask`: the hashcat MD5 workload, hashing 64 million candidates
  through the full 64-round compression and summing the digests;
- `mandel_deep`: the mandelbrot image at up to 65,536 iterations a pixel.

Each runs its block eight times and reports the best run. The single-device
modes are *one thread* (`XC_PAR=cpu XC_PAR_THREADS=1`), *all threads*
(`XC_PAR=cpu`) and *GPU* (`XC_PAR=gpu`). A block can also run on *every
GPU* (`XC_PAR=gpus`) or on *every device* (`XC_PAR=all`), and `XC_PAR_WORKERS=…`
names an exact set (`cuda`, `vulkan`, `metal`, `cpu`). `auto`, the default,
times the sets the machine can form and keeps the fastest; it
remembers the choice, per program and per machine, so later runs do not measure
again. Every mode's checksum must agree. On Windows *GPU* is CUDA and *Vulkan*
the same work through Vulkan (`XC_PAR_GPU=vulkan`).

### Apple M3 Max

Apple MacBook Pro, M3 Max, a 40-core GPU (12 performance and 4 efficiency cores), its GPU through Metal (ms; best of eight runs)

| benchmark | one thread | all threads | GPU | all devices | `auto` | GPU vs all threads | GPU's first run |
|---|---|---|---|---|---|---|---|
| [`mandelbrot`](/compiler/benchmark-sources/#mandelbrot) | 168 | 13.8 | 1.1 | 1.2 | 994 µs | 12.5× faster | 80.8 |
| [`md5`](/compiler/benchmark-sources/#md5) | 1375 | 108 | 4.9 | 5.7 | 5.0 | 22× faster | 98.2 |
| [`md5_mask`](/compiler/benchmark-sources/#md5_mask) | 1084 | 85.0 | 4.2 | 4.4 | 4.2 | 20× faster | 93.5 |
| [`nbody`](/compiler/benchmark-sources/#nbody) | 18.3 | 1.5 | 1.1 | 1.0 | 1.1 | 1.42× faster | 87.4 |
| [`perlin`](/compiler/benchmark-sources/#perlin) | 77.4 | 6.3 | 1.1 | 1.2 | 1.2 | 5.6× faster | 82.7 |
| [`saxpy`](/compiler/benchmark-sources/#saxpy) | 1.5 | 1.1 | 1.2 | 1.2 | 1.1 | 1.05× slower | 5.9 |

### AMD Ryzen 9 9955HX

AMD Ryzen 9 9955HX (16 cores, 32 threads), Linux, its integrated Radeon 610M (2 compute units, 128 shader lanes) through Vulkan (ms; best of eight runs)

| benchmark | one thread | all threads | GPU | all devices | `auto` | GPU vs all threads | GPU's first run |
|---|---|---|---|---|---|---|---|
| [`mandelbrot`](/compiler/benchmark-sources/#mandelbrot) | 56.2 | 2.4 | 9.3 | 9.4 | 2.4 | 3.9× slower | 30.9 |
| [`md5`](/compiler/benchmark-sources/#md5) | 229 | 9.5 | 108 | 109 | 9.6 | 11.3× slower | 138 |
| [`md5_mask`](/compiler/benchmark-sources/#md5_mask) | 199 | 8.3 | 88.8 | 87.2 | 8.3 | 10.7× slower | 116 |
| [`nbody`](/compiler/benchmark-sources/#nbody) | 7.5 | 534 µs | 3.3 | 3.4 | 555 µs | 6.2× slower | 25.4 |
| [`perlin`](/compiler/benchmark-sources/#perlin) | 73.2 | 5.2 | 5.0 | 5.3 | 3.4 | 1.05× faster | 25.9 |
| [`saxpy`](/compiler/benchmark-sources/#saxpy) | 3.3 | 2.2 | 9.7 | 2.5 | 2.2 | 4.4× slower | 10.1 |

### Intel Core i5-14500 with an RTX 5070

Intel Core i5-14500 (14 cores, 20 threads), Linux, an NVIDIA RTX 5070 through CUDA and Vulkan (from 0.88) (ms; best of eight runs; measured with 1.0.4)

| benchmark | one thread | all threads | GPU | Vulkan | all devices | `auto` | GPU vs all threads | GPU's first run | Vulkan's first run |
|---|---|---|---|---|---|---|---|---|---|
| [`mandelbrot`](/compiler/benchmark-sources/#mandelbrot) | 102 | 8.4 | 199 µs | 250 µs | 236 µs | 199 µs | 42× faster | 122 | 121 |
| [`md5`](/compiler/benchmark-sources/#md5) | 647 | 61.8 | 1.5 | 2.5 | 1.7 | 1.5 | 42× faster | 215 | 119 |
| [`md5_mask`](/compiler/benchmark-sources/#md5_mask) | 526 | 48.6 | 1.2 | 2.1 | 1.3 | 1.2 | 39× faster | 124 | 122 |
| [`nbody`](/compiler/benchmark-sources/#nbody) | 18.5 | 3.4 | 369 µs | 344 µs | 398 µs | 369 µs | 9.2× faster | 122 | 114 |
| [`perlin`](/compiler/benchmark-sources/#perlin) | 94.9 | 9.3 | 380 µs | 601 µs | 412 µs | 374 µs | 25× faster | 250 | 116 |
| [`saxpy`](/compiler/benchmark-sources/#saxpy) | 4.3 | 2.5 | 6.3 | 14.7 | 2.6 | 2.5 | 2.6× slower | 11.0 | 27.3 |

### Raspberry Pi 5

Raspberry Pi 5 (four Cortex-A76 cores at 2.4 GHz), Raspberry Pi OS, its VideoCore VII GPU (V3D 7.1) through Vulkan (from 0.89) (ms; best of eight runs)

| benchmark | one thread | all threads | GPU | all devices | `auto` | GPU vs all threads | GPU's first run |
|---|---|---|---|---|---|---|---|
| [`mandel_deep`](/compiler/benchmark-sources/#mandel_deep) | 50771 | 13523 | 8394 | 8356 | 5700 | 1.61× faster | 8467 |
| [`mandelbrot`](/compiler/benchmark-sources/#mandelbrot) | 325 | 86.5 | 110 | 111 | 63.8 | 1.28× slower | 158 |
| [`md5`](/compiler/benchmark-sources/#md5) | 2874 | 719 | 660 | 1133 | 609 | 1.09× faster | 708 |
| [`md5_mask`](/compiler/benchmark-sources/#md5_mask) | 2339 | 585 | 474 | 475 | 327 | 1.23× faster | 524 |
| [`nbody`](/compiler/benchmark-sources/#nbody) | 95.1 | 23.8 | 23.7 | 23.9 | 16.0 | the same | 67.4 |
| [`perlin`](/compiler/benchmark-sources/#perlin) | 323 | 81.1 | 56.2 | 77.4 | 55.2 | 1.44× faster | 130 |
| [`saxpy`](/compiler/benchmark-sources/#saxpy) | 26.8 | 34.5 | 120 | 57.6 | 28.6 | 3.5× slower | 135 |

### AMD Ryzen 9 5950X with an RTX 5080 and an RTX 3090

AMD Ryzen 9 5950X (16 cores, 32 threads), Windows, an NVIDIA RTX 5080 through CUDA and an RTX 3090 through Vulkan (ms; best of eight runs)

| benchmark | one thread | all threads | GPU | all GPUs | Vulkan | all devices | `auto` | GPU vs all threads | GPU's first run | Vulkan's first run |
|---|---|---|---|---|---|---|---|---|---|---|
| [`mandelbrot`](/compiler/benchmark-sources/#mandelbrot) | 84.7 | 4.2 | 140 µs | 195 µs | 291 µs | 198 µs | 149 µs | 30× faster | 142 | 222 |
| [`md5`](/compiler/benchmark-sources/#md5) | 712 | 32.5 | 895 µs | 788 µs | 1.6 | 790 µs | 894 µs | 36× faster | 133 | 228 |
| [`md5_mask`](/compiler/benchmark-sources/#md5_mask) | 574 | 27.5 | 748 µs | 660 µs | 1.4 | 690 µs | 748 µs | 37× faster | 127 | 226 |
| [`nbody`](/compiler/benchmark-sources/#nbody) | 14.9 | 1.1 | 396 µs | 441 µs | 727 µs | 442 µs | 397 µs | 2.7× faster | 98.0 | 232 |
| [`perlin`](/compiler/benchmark-sources/#perlin) | 102 | 7.1 | 442 µs | 496 µs | 705 µs | 374 µs | 443 µs | 16.2× faster | 112 | 229 |
| [`saxpy`](/compiler/benchmark-sources/#saxpy) | 4.8 | 3.1 | 5.4 | 5.4 | 16.8 | 3.2 | 3.1 | 1.76× slower | 16.3 | 27.5 |

### Chrome: wasm32 and WebGPU

Chrome on the Apple M4 Max: wasm32 (one thread) and WebGPU (from 0.73); measured with 0.86, as the M3 Max has no Chrome (ms; best of eight runs)

| benchmark | one thread | all threads | GPU | `auto` | GPU vs one thread | GPU's first run |
|---|---|---|---|---|---|---|
| [`mandelbrot`](/compiler/benchmark-sources/#mandelbrot) | 466 | – | 2.0 | 1.3 | 233× faster | 44.0 |
| [`md5`](/compiler/benchmark-sources/#md5) | 4310 | – | 5.4 | 5.4 | 798× faster | 85.5 |
| [`md5_mask`](/compiler/benchmark-sources/#md5_mask) | 3460 | – | 4.3 | 4.3 | 805× faster | 15.2 |
| [`nbody`](/compiler/benchmark-sources/#nbody) | 59.7 | – | 1.7 | 1.5 | 35× faster | 45.6 |
| [`perlin`](/compiler/benchmark-sources/#perlin) | 115 | – | 2.2 | 2.7 | 52× faster | 12.5 |
| [`saxpy`](/compiler/benchmark-sources/#saxpy) | 1.5 | – | 30.2 | 1.5 | 20× slower | 74.1 |




What the tables show:

- **A discrete GPU wins by a wide margin** on the programs that do real work per
  element — `md5` hashes 64 million candidates in about a millisecond on one
  discrete card against hundreds on the CPU — and `auto` finds that and uses it.
- **`saxpy` stays on the CPU.** It does one multiply-add for every eight bytes
  it moves, so copying to and from the GPU outweighs the arithmetic, and `auto`
  keeps it on the CPU everywhere.
- **The tile queue scales a block across GPUs, where that pays.**
  `saxpy` spreads across both cards as the sum of their PCIe links — one GPU
  16 ms, both 7.9 — though it is memory-bound, so the CPU still wins and `auto`
  keeps it there. `md5` at 64 million candidates takes 0.9 ms on one card and
  0.7 on both: a block this short gains little from a second card, since the
  queue's cost per tile is paid twice, and `auto` chooses between them by
  measuring. A second GPU pays most on a block big enough to need its compute
  and not bound by the transfer to it.
- **Mixed graphics APIs.** The scheduler does not require one API: a block
  can run one card through CUDA beside another through Vulkan, so an NVIDIA
  and an AMD card could share a block the same way.
- **The Raspberry Pi 5** (from 0.89): the V3D runs `par` blocks through
  Vulkan in 32-bit kernels, as it has no 64-bit integers. On its own it
  trails the four cores on most blocks and edges them on `md5`; `auto`
  measures both and then the two together, and runs `perlin`, `md5`,
  `md5_mask` and `mandel_deep` across the CPU and the GPU at once:
  `mandel_deep` in 9.6 s, against 14.0 s on the cores and 22.9 s on the GPU
  alone, where GCC with OpenMP takes about 32 s
  ([Performance: C](/compiler/benchmarks/c/)). The "all devices" column is
  the set forced from the start, before `auto` has measured the CPU, so it is
  mostly the GPU's tiles.
- **The Ryzen's integrated Radeon** has 128 shader lanes against the CPU's 32
  threads. It just beats them on `mandelbrot`, `perlin` and `md5` and loses on
  `nbody` and `saxpy`, where `auto` keeps the CPU.
- **Vulkan against CUDA:** the RTX 3090 through Vulkan against the RTX 5080 through CUDA, two cards, so this compares the APIs only roughly: Vulkan is slower on `mandel_deep` (27.7 ms against 17.5) and `mandelbrot` (291 µs against 140 µs) and `md5` (1.6 ms against 895 µs) and `md5_mask` (1.4 ms against 748 µs) and `nbody` (727 µs against 396 µs) and `perlin` (705 µs against 442 µs) and `saxpy` (16.8 ms against 5.4).
- **The first run** carries one-off costs (building the kernel, and on NVIDIA
  creating the driver context and compiling the PTX or SPIR-V), so it is shown
  apart: a few tens of milliseconds on Metal and the integrated GPU, and on the
  3090 16 to 147 ms through CUDA and 27 to 282 ms through Vulkan. `auto` pays it
  once, while it measures.

## Reproducing

```
python3 benchmark/par/run.py              # the par tables
python3 benchmark/page.py
```
