# CPU and WebGPU on the same films

On this machine the five-frame greyhound shot finished in 12.88 seconds
on the GPU and 23.83 seconds on four CPU workers. Once the scene was
ready, the median frame took 839 ms on the GPU and 3,489 ms on the CPU.
For a short, light job like Orbit the CPU won on total time.

| Film and settings | Frames | CPU total | GPU total | CPU per later frame | GPU per later frame | Later frame speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Greyhound](greyhound.json), 4 samples, 1 bounce | 5 | 23.83 s | 12.88 s | 3,489 ms | 839 ms | 4.16× |
| [Orbit](lighting.json), 8 samples, 3 bounces | 4 | 6.64 s | 2.59 s | 1,570 ms | 81 ms | 19.33× |
| [Orbit](orbit.json), 4 samples, 1 bounce | 5 | 0.94 s | 2.76 s | 142 ms | 62 ms | 2.29× |

## How to read the numbers

Measured at [660eb0f](https://github.com/mewhhaha/goose-shot/commit/660eb0f3502670c4a8caa93f80834ee31bd900b0)
on Linux x86-64, a Ryzen 7 3800X and a GeForce RTX 2070 SUPER with
Vulkan driver 620.85.02 and wgpu-py 0.33.0. Other work was running on
the machine. The linked JSON files include all timings and image errors.
Expect different results with other machines, workloads and CPU worker counts.

Each [run](../../renderers.py) builds the film in advance and uses the
same 960 × 540 camera, exact settings, seed 191 and frames starting at
f10 on both backends. Four rounds alternate which backend runs first.
The CPU uses `--cpu` and the GPU uses `--gpu --backend wgpu`. Each
command launches a fresh process with a populated driver cache.
The first ever shader compilation can take several seconds longer.

Totals are the median elapsed times of four commands per backend,
including startup, the first pose and writing linear PFM images. Later
frame times are medians over all frames after the first in each command
(16 observations for each five-frame case, 12 for the four-frame case).
They include scene updates, transfers, drawing and saving. The speedup is
the CPU median divided by the GPU median before rounding.

## Image checks

Every pair uses ungraded linear RGB. Across all 56 pairs the largest
per-frame mean absolute error was 0.00000858 per channel. Averages can
hide individual edge differences. The largest single-channel difference
was 0.153, and at most 205 of 518,400 pixels in a frame differed by
more than 1/255 in any channel. The greyhound maximum was 32 pixels.

## Repeat from the project root

Use [GPU setup](../../../docs/gpu_preview.md#install-and-select-a-device) and run a preview
first to populate the driver cache. The three commands print JSON.

```sh
./goose-shot orbit --gpu --backend wgpu --draft --still build/warm.png
python3 bench/renderers.py rig/footfall --set animal=0 --set gait=3 --size 960x540 --frames 5 --spp 4 --rounds 4
python3 bench/renderers.py orbit --size 960x540 --frames 4 --spp 8 --bounces 3 --rounds 4
python3 bench/renderers.py orbit --size 960x540 --frames 5 --spp 4 --rounds 4
```
