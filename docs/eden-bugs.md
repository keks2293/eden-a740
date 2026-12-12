# Eden on the a740: emulator bugs, and what is not a driver bug

Super Mario Odyssey (title `0100000000010000`) at 2 fps on this machine and 30 fps on Android is
not a four-times-a-patch problem.  It is the emulator rendering on the CPU.  This file separates
the two, so a slow-report is not answered with a driver patch.

## What the machine actually has

| what | where | version | sha256 (library) |
| --- | --- | --- | --- |
| Eden | `~/Applications/Eden-Linux-nightly-20261210-aarch64-clang-pgo.AppImage` | v0.8.5, Development Build `master-a5ddb07dd1` | - |
| turnip bundled in that AppImage | `<appimage>/lib/libvulkan_freedreno.so`, ICD `share/vulkan/icd.d/freedreno_icd.json` | Mesa 26.3.1-arch1.3, loader 1.4.363 | `a4f7fb5633483359ce93ab9093962a413624a15b499844b1a7f7785d70d05c23` |
| packaged turnip | `/usr/lib64/libvulkan_freedreno.so`, ICD `/usr/share/vulkan/icd.d/freedreno_icd.aarch64.json` | Mesa 26.2.6, Vulkan 1.4.354 | `sha256sum /usr/lib64/libvulkan_freedreno.so` |
| llvmpipe | `/usr/lib64/libvulkan_lvp.so`, ICD `lvp_icd.aarch64.json` | Mesa 26.2.6 (LLVM 22.1.8) | - |

Both turnips enumerate the same device name, `Turnip Adreno (TM) 740`.  Eden's picker shows the
name and nothing else.

## Bugs

**E1. The device picker can select llvmpipe, and nothing says so.**
`~/.config/eden/qt-config.ini` holds `vulkan_device=0`, an index into Eden's own enumeration.  A
run with `vulkan_device=0` recorded, in `~/.local/share/eden/log/eden_log.txt`:

```
Render.Vulkan <Info> renderer_vulkan.cpp:274: Report: Driver: llvmpipe 26.2.6
Render.Vulkan <Info> renderer_vulkan.cpp:275: Report: Device: llvmpipe (LLVM 22.1.8, 128 bits)
```

and in the same session, at 393 s, `SerializeVulkanPipelineCache: ... 0100000000010000/...`, i.e.
the game ran, on the CPU.  Supporting signature: `/sys/class/devfreq/3d00000.gpu/cur_freq` stayed
at its 220 MHz floor for the whole run, because no GPU work was submitted; ldvmpipe on 8 cores
gives about 2 fps where the GPU gives about 30.

The emulator treats the CPU rasteriser as a normal Vulkan device, keeps it first in the list, and
has no gate ("software rendering, expect 1-2 fps") and no warning.

The same run also explains "the game takes forever to launch".  With llvmpipe the first launch sat
173 s before even creating the renderer (`LoadDiskResources: Total Pipeline Count: 0`, i.e. nothing
cached, every pipeline compiled on the CPU), while a turnip launch on this machine is ready at
4.3 s and loads 241 pipelines from the disk cache at 4.5 s:

```
[   4.308197] Report: Driver: turnip ...
[   4.493802] LoadDiskResources: Total Pipeline Count: 241
[   5.654853] SerializeVulkanPipelineCache: ... vulkan_pipelines.bin
```

So both symptoms of this one bug - 2 fps in game and minutes of launch - are the CPU rasteriser
compiling and drawing everything.  Nothing here is about the driver.

**E2. Two identical device names, no version.**
The AppImage ships its own turnip, and Eden also sees the packaged one, so the list contains
`Turnip Adreno (TM) 740` twice - Mesa 26.3.1 and Mesa 26.2.6 - plus `llvmpipe`.  The picker gives
no driver version, no ICD path and no way to tell them apart, so "the first Turnip" is a guess:
it is whichever ICD the loader enumerated first, and a user cannot report which driver a run used.

**E3. The driver is only reported to the log, not to the UI.**
`Report: Driver:` / `Report: Device:` exist (they are what settled E1), but only in the log file.
A user reporting a slowdown has to be told to grep a log to say what rendered the frame.

**E4. The saved render resolution is 3x.**
`resolution_setup=3` in the same config, on a 1920x1080 panel: about 9x the fragment work of 1x.
Independent of the driver, and enough on its own to turn 30 fps into a slideshow on an a740.

None of these are turnip bugs; the driver cannot see, warn about or fix the device choice.  What
the driver can do is make a wrong choice impossible to launch and cheap to detect.

## Workaround that ships here

`scripts/run-eden.sh [system|bundled|patched|<path.json>] [seconds]` pins exactly one ICD through
`VK_DRIVER_FILES`, so llvmpipe is not in the enumeration at all, and it prints the two lines Eden
writes about the run, so a report always carries which driver and which device rendered it.  With
MangoHud it also records an fps/frametime/clock/load CSV under `results/raw/eden/`, read with
`scripts/fps-window.py` like the game runs in `scripts/run-game.sh`.

```
scripts/run-eden.sh system 60     # packaged Mesa 26.2.6
scripts/run-eden.sh bundled 60    # the turnip inside the AppImage, Mesa 26.3.1
scripts/run-eden.sh patched 60    # the newest out/p<level>/freedreno_icd.hostout.json
```

## Where the launch time goes (limits, not bugs)

Three separate ceilings, measured on this machine on 2026-12-12:

| path | measured | how |
| --- | --- | --- |
| game ROM, `sdg2` exFAT over USB, `Slim` | 35.7 MB/s | `dd if=<nsp> of=/dev/null bs=4M iflag=direct` |
| internal `/var`, btrfs on eMMC `mmcblk0p3` | 367 MB/s read, 194 MB/s write | `dd ... oflag=direct` / `iflag=direct` |
| RAM | 7.31 GiB, swap is zram0 7.66 GiB with 4.0 GiB used during a run | `free -h`, `/proc/swaps` |

The NSP is 5.23 GB, so a launch that reads it from the card spends about 147 s in read alone, and
the page cache cannot keep it: a running Eden (3.0 GiB RSS) plus the desktop leaves 0.8 GiB free,
so the next launch reads the card again.  Eden's own log from a warm-cache run still needed 24.7 s
to reach `Load: Loading SUPER MARIO ODYSSEY ...`.

So the fix for launch time is not a driver change: keep the ROM on the internal eMMC and point
Eden's game list at it.  The zram number is the other half - the machine swaps 4 GiB during play,
which also costs frames; that is a 7.31 GiB limit, not a turnip one.

`scripts/run-eden.sh` prints this timeline for every run, so the effect of moving a ROM is
measurable instead of felt:

```
=== launch timeline (seconds since process start) ===
0.000  Eden Version: Eden Development Build | master-a5ddb07dd1-master
24.737 Load: Loading SUPER MARIO ODYSSEY (0100000000010000) ...
24.881 Report: Driver: turnip Mesa driver ...
```

Moved to `~/Games` on the eMMC and added as a game directory, the same launch:

```
 0.004  Init: Eden Version ...
 3.983  Load: Loading SUPER MARIO ODYSSEY (0100000000010000) ...
 4.432  Report: Driver: turnip Mesa driver 26.2.6
```

24.7 s of card reading became 4.0 s, and the ROM now stays in the page cache between launches.

## Measured

Same machine, same game, same save state, one variance-only caveat: the screen is whatever the
game boots into, and the window is 5..57 s of MangoHud's timeline (the `fps-window.py` default
shape).  The device line is Eden's own.

<!-- results/eden-fps.log, 2026-12-12 -->
| arm | driver (from Eden's log) | p25 | mean | frametime | GPU clock | GPU load |
| --- | --- | --- | --- | --- | --- | --- |
| system | turnip Mesa driver 26.2.6 | | | | | |
| bundled | | | | | | |
| patched (p76) | | | | | | |

Read the numbers as "is the GPU being used at all", not as a driver comparison: 2 fps with the
clock on its 220 MHz floor means llvmpipe, and no amount of driver work changes that.
