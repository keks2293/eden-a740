# eden-a740

Everything about running Eden on the a740 machine: which Vulkan driver a run actually used, the
emulator-side bugs that make a slow run look like a driver problem, the runner that pins one ICD,
and the fps records.  Driver work itself lives in `../turnip-patches`.

## The machine

| what | value |
| --- | --- |
| GPU | Adreno 740 (`3d00000.gpu`, devfreq 220..680 MHz, governor `simple_ondemand`) |
| OS | Armada (aarch64), Mesa 26.2.6 packaged |
| Eden | `Eden-Linux-nightly-20261210-aarch64-clang-pgo.AppImage`, v0.8.5, Development Build `master-a5ddb07dd1` |
| game in the records | Super Mario Odyssey, title `0100000000010000` |

## The three drivers Eden can end up on

| arm | library | Mesa | loader | who sees it |
| --- | --- | --- | --- | --- |
| `bundled` | `<appimage>/lib/libvulkan_freedreno.so` | 26.3.1-arch1.3 | 1.4.363 | Eden only |
| `system` | `/usr/lib64/libvulkan_freedreno.so` | 26.2.6 | 1.4.354 | everyone |
| `patched` | `../out/p<level>/libvulkan_freedreno.so` | 27.0.0-devel line | 1.4.354 | by `VK_DRIVER_FILES` |
| (llvmpipe) | `/usr/lib64/libvulkan_lvp.so` | 26.2.6 | - | the CPU rasteriser |

Both turnips enumerate the same name, `Turnip Adreno (TM) 740`, and Eden's device picker shows
neither version nor ICD path.  See `docs/eden-bugs.md`.

## Start here when a run is slow

```sh
scripts/run-eden.sh system 60     # packaged turnip, 60 s, MangoHud CSV + Eden's own driver line
scripts/run-eden.sh bundled 60    # the Mesa inside the AppImage
scripts/run-eden.sh patched 60    # the newest patched line
GAME=/path/to/game.nsp scripts/run-eden.sh /path/to/freedreno_icd.json 90
```

The runner pins one ICD, so llvmpipe is not in the enumeration at all, then prints the two lines
Eden writes about the run (`Report: Driver:`, `Report: Device:`) and a p25/mean/min/max window of
the MangoHud CSV.  A run at 2 fps with the GPU clock on its 220 MHz floor and `llvmpipe` in that
line is the CPU rasteriser, not the driver.

## Records

- `docs/eden-bugs.md` - the bugs, with the log evidence, and what is not a driver bug.
- `results/eden-fps.log` - the fps runs behind the table in that file.
- `results/raw/eden/` - MangoHud CSVs and Eden logs per run (gitignored).

## Rule for any fps number here

An fps figure is only usable with four things attached: the ICD sha256, Eden's `Report: Driver:`
line, the resolution (`resolution_setup`), and the window of the timeline it came from.  Two
identical device names and three drivers on one machine make all four necessary.
