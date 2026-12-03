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

check_no_matches() {
    scan_pattern=$1
    scan_label=$2
    violation_message=$3

    if grep -n -i -E "$scan_pattern"; then
        echo "$violation_message" >&2
        exit 1
    else
        scan_status=$?
        if [ "$scan_status" -ne 1 ]; then
            echo "$scan_label scan failed (grep status $scan_status)" >&2
            exit 1
        fi
    fi
    return 0
}

check_no_file_matches() {
    scan_pattern=$1
    scan_label=$2
    violation_message=$3
    shift 3

    if grep -R -n -i -E "$scan_pattern" "$@"; then
        echo "$violation_message" >&2
        exit 1
    else
        scan_status=$?
        if [ "$scan_status" -ne 1 ]; then
            echo "$scan_label scan failed (grep status $scan_status)" >&2
            exit 1
        fi
    fi
    return 0
}

for artifact in "$image" "$elf" "$map"; do
    if [ ! -f "$artifact" ]; then
        echo "required boundary artifact is missing: $artifact" >&2
        exit 1
    fi
done

check_no_file_matches "$pattern" "active source graph" \
    "forbidden legacy runtime reference in active source graph" \
    main components CMakeLists.txt sdkconfig.defaults partitions.csv

if command -v "$nm_tool" >/dev/null 2>&1; then
    if ! nm_output=$("$nm_tool" -C "$elf"); then
        echo "final ELF symbol scan failed" >&2
        exit 1
    fi
    printf '%s\n' "$nm_output" | check_no_matches "$pattern" "final ELF symbol" \
        "forbidden legacy symbol in final image"
fi

if [ "$image" -ot "$map" ] || [ "$image" -ot "$elf" ]; then
    echo "final image is older than the latest linker map or ELF; boundary evidence is invalid" >&2
    exit 1
fi

check_no_file_matches '0x00000000.*(dram|iram).*segment data does not fit' \
    "final linker map" \
    "final linker map reports a memory overflow" "$map"

if ! strings_output=$(strings "$image"); then
    echo "final image string scan failed" >&2
    exit 1
fi
printf '%s\n' "$strings_output" | check_no_matches "$pattern" "final image string" \
    "forbidden legacy string in final image"

echo "OPSLaunch active source and image boundary: clean"
