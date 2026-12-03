#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
set -eu

image=${1:-build/t12-idf/opslaunch.bin}
elf=${2:-build/t12-idf/opslaunch.elf}
map=${3:-build/t12-idf/opslaunch.map}
nm_tool=${XTENSA_NM:-xtensa-esp32-elf-nm}
# HTTPS/Wi-Fi necessarily links ESP-IDF lwIP UDP/Ethernet primitives.  The
# boundary is against the legacy product/runtime ownership; generic IDF
# network symbols are allowed only as declared transport dependencies.
pattern='verkada|mqtt|webhook|blufi|legacy.?json|cloud'

if rg -n -i "$pattern" main components CMakeLists.txt sdkconfig.defaults partitions.csv; then
    echo "forbidden legacy runtime reference in active source graph" >&2
    exit 1
fi
if command -v "$nm_tool" >/dev/null 2>&1 && "$nm_tool" -C "$elf" | rg -n -i "$pattern"; then
    echo "forbidden legacy symbol in final image" >&2
    exit 1
fi
if [ -f "$map" ] && [ -f "$elf" ] && [ "$map" -nt "$elf" ]; then
    echo "final ELF is stale relative to the latest linker map; boundary evidence is invalid" >&2
    exit 1
fi
if [ -f "$map" ] && rg -n -i '0x00000000.*(dram|iram).*segment data does not fit' "$map"; then
    echo "final linker map reports a memory overflow" >&2
    exit 1
fi
if strings "$image" | rg -n -i "$pattern"; then
    echo "forbidden legacy string in final image" >&2
    exit 1
fi
echo "OPSLaunch active source and image boundary: clean"
