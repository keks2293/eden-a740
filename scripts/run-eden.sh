#!/usr/bin/env bash
# Launch Eden on one chosen Vulkan ICD and measure fps, so a Slow report can be told apart
# from a driver problem.
#
# Eden (AppImage) ships its own Mesa Vulkan drivers in share/vulkan/icd.d, and the system has
# another Turnip.  Both enumerate one identical device name, "Turnip Adreno (TM) 740", and the
# device picker shows no version, so "the first Turnip" can be the bundled one, the system one,
# or - if llvmpipe sorts first - the CPU rasteriser, which renders Super Mario Odyssey at about
# 2 fps where the GPU gives 30 (docs/eden-bugs.md).
#
# This pins exactly one ICD, so llvmpipe is not in the enumeration at all, prints the driver and
# device Eden really used (from its own log, the only place that reports it), and records a
# MangoHud CSV of fps, frametime, GPU clock and load.
#
#   scripts/run-eden.sh [system|bundled|patched|<path.json>] [seconds]
#
#     system   the packaged turnip in /usr/share/vulkan/icd.d
#     bundled  the turnip inside the Eden AppImage (the one its device list can also offer)
#     patched  the newest out/p<level>/freedreno_icd.hostout.json (scripts/build-line.sh)
#     <path>   an explicit freedreno_icd*.json
#
#   GAME=<path.nsp>   override the game; default is Eden's own recentFiles entry
#   TAG=<name>        suffix for this run's directory under results/raw/eden
#
# The window is fixed at 5..seconds-3 of MangoHud's timeline, the same way
# scripts/fps-window.py reads game logs; the game's own screen at that point is whatever it
# boots into, so arm-to-arm comparison is valid and cross-game numbers are not.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
arm="${1:-system}"
secs="${2:-60}"
appimage="${EDEN_APPIMAGE:-/var/home/armada/Applications/Eden-Linux-nightly-20261210-aarch64-clang-pgo.AppImage}"
extract="${EDEN_EXTRACT:-/tmp/opencode/eden-appimage}"
tag="${TAG:-}"
outdir="$repo/results/raw/eden/${tag:-$(date +%Y%m%dT%H%M%S)-$arm}"
mkdir -p "$outdir"

[[ -f "$appimage" ]] || { echo "Eden AppImage not found: $appimage" >&2; exit 1; }

game="${GAME:-}"
if [[ -z "$game" ]]; then
    # Eden stores the paths it was opened with, quoted and comma-separated, and an exFAT
    # drive's label can move between /media and /run/media, so the stored path is stale as
    # often as not.
    line="$(sed -n 's/^Paths\\recentFiles=//p' ~/.config/eden/qt-config.ini | head -1)"
    line="${line%\"}"; line="${line#\"}"
    IFS=',' read -ra stored <<< "$line"
    for cand in "${stored[@]}"; do
        cand="${cand#"${cand%%[![:space:]]*}"}"; cand="${cand%"${cand##*[![:space:]]}"}"
        cand="${cand%\"}"; cand="${cand#\"}"
        for p in "$cand" "${cand/#\/media\//\/run\/media\/}"; do
            [[ -f "$p" ]] && { game="$p"; break 2; }
        done
    done
fi
[[ -f "$game" ]] || { echo "game not found: '$game' (set GAME=)" >&2; exit 1; }

case "$arm" in
system)  icd=/usr/share/vulkan/icd.d/freedreno_icd.aarch64.json ;;
bundled)
    if [[ ! -f "$extract/squashfs-root/lib/libvulkan_freedreno.so" ]]; then
        echo "extracting the AppImage into $extract ..." >&2
        rm -rf "$extract"; mkdir -p "$extract"
        (cd "$extract" && "$appimage" --appimage-extract >/dev/null 2>&1)
    fi
    icd="$outdir/bundled_icd.json"
    python3 - "$extract/squashfs-root/lib/libvulkan_freedreno.so" "$icd" <<'PY'
import json, sys
lib, out = sys.argv[1], sys.argv[2]
json.dump({"ICD": {"api_version": "1.4.363", "library_path": lib},
           "file_format_version": "1.0.1"}, open(out, "w"), indent=1)
PY
    ;;
patched)
    icd="$(ls -d "$repo"/../out/p*/freedreno_icd.hostout.json 2>/dev/null | sort -V | tail -1)"
    [[ -f "$icd" ]] || { echo "no out/p*/freedreno_icd.hostout.json; build a line first" >&2; exit 1; }
    ;;
*)       icd="$arm" ;;
esac

[[ -f "$icd" ]] || { echo "ICD json not found: $icd" >&2; exit 1; }
lib=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ICD"]["library_path"])' "$icd")
echo "arm=$arm icd=$icd"
echo "library=$lib sha256=$(sha256sum "$lib" | cut -d' ' -f1)"
echo "game=$game seconds=$secs"

if pgrep -x eden >/dev/null; then
    # Never kill an emulator this runner did not start: a launch from the desktop is the user's,
    # and killing it looks exactly like "Eden closes when the game starts".  A second copy would
    # also share the GPU and spoil the window, so the runner refuses instead.
    echo "Eden is already running; close it (or wait) before measuring" >&2
    exit 1
fi

env -u VK_DRIVER_FILES -u VK_ICD_FILENAMES -u TU_DEBUG -u TU_AUTOTUNE_FLAGS \
    VK_DRIVER_FILES="$icd" \
    MANGOHUD=1 MANGOHUD_CONFIG="autostart_log,log_interval=1000,log_duration=$secs,output_folder=$outdir,ram,vram" \
    setsid "$appimage" -g "$game" > "$outdir/run.log" 2>&1 &
launched=$!

# The AppImage's AppRun is not the process that renders: it execs into the emulator, or starts
# it as a child, so $! is not always the PID to stop.  Nothing else was running (checked
# above), so the emulators alive now are this run's.
sleep 3
eden_pids="$(pgrep -x eden | tr '\n' ' ')"
[[ -n "$eden_pids" ]] || { echo "Eden did not start" >&2; exit 1; }

# MangoHud finalises its CSV when log_duration expires, so the window has to outlive it.
sleep $((secs + 15))
for p in $eden_pids; do kill "$p" 2>/dev/null || true; done
kill "$launched" 2>/dev/null || true
sleep 5
for p in $eden_pids; do kill -9 "$p" 2>/dev/null || true; done
kill -9 "$launched" 2>/dev/null || true
sleep 2

csv="$({ ls -t "$outdir"/*.csv 2>/dev/null | head -1; } || true)"
echo "=== Eden's own report ==="
grep -E "Report: (Driver|Device)" ~/.local/share/eden/log/eden_log.txt | tail -2 || true
echo "=== launch timeline (seconds since process start) ==="
grep -E "Init: Eden Version|Load: Loading |Report: Driver:" ~/.local/share/eden/log/eden_log.txt |
    sed -E 's/^\[ *([0-9.]+)\].*: ([^:]+: )?/\1  /' | head -4 || true
if grep -q "llvmpipe" <<<"$(grep -E "Report: Device:" ~/.local/share/eden/log/eden_log.txt | tail -1)"; then
    echo "WARNING: llvmpipe again - the runner selected the CPU rasteriser, numbers are not GPU"
fi
echo "=== fps ==="
if [[ -n "$csv" ]]; then
    echo "csv=$csv"
    python3 "$repo/scripts/fps-window.py" "$csv" 5 $((secs - 3)) || true
else
    echo "no MangoHud csv in $outdir (is the mangohud layer installed?)" >&2
fi
