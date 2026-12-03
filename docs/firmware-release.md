# Firmware release identity

Firmware releases use a semantic version separate from the iOS app and the
radar module's XMC version. Candidate `0.1.13` adds I/Q speed confidence to
the integrated ESP32 on the OPS243 Wi-Fi board, using the classic ESP32 4-MB
target built with `OPS_DEVICE_IQ_PROCESSOR=ON`.

For each new ESP firmware release:

1. Choose the next intentional semantic version and update the single
   `OPS_FIRMWARE_VERSION` definition in `main/firmware_version.h`. Do not use a
   clock-derived value or copy the app version.
2. Update the expected release and forward/equal/downgrade examples in the
   reserved update-policy regression test
   `host_tests/test_ota_policy.c`, the DeviceInfo release assertion in
   `host_tests/test_device_info_encoder.c`, and the expected target descriptor
   version in `host_tests/CMakeLists.txt`. Update the expected version in the
   cross-language C DeviceInfo fixture test in `DiagnosticsCompletenessTests.swift`.
3. Build with the pinned ESP-IDF version. CMake derives the project/app
   descriptor version from the header; DeviceInfo and the reserved update
   policy read the same definition. Run the DeviceInfo and update-policy host
   tests, then the target
   `test_firmware_version_metadata` check against the new ELF and project
   descriptor. Verify the DeviceInfo capability bytes from the built artifact.
4. Package the resulting image and matching ELF together with their SHA-256
   hashes, the firmware version and source checkpoint. Keep earlier release
   bundles intact. For a wired application-only installation, use the
   [canonical ESP32 flashing runbook](esp32-flashing-runbook.md), which
   validates the image manifest before accessing a serial port.

A firmware version identifies a release, not the XMC module's reported version
or the iPhone application build. Do not claim a hardware validation from a
software-only build.

## Candidate build and package

The reproducible build uses ESP-IDF v5.5.4, the classic `esp32` target, and
the repository's `partitions.csv`. Run it from the repository root, writing
generated files outside tracked source:

```zsh
source "$IDF_PATH/export.sh"
idf.py -B "$OPSLAUNCH_ARTIFACT_ROOT/firmware-iq-build" \
  -DOPS_DEVICE_IQ_PROCESSOR=ON set-target esp32
idf.py -B "$OPSLAUNCH_ARTIFACT_ROOT/firmware-iq-build" \
  -DOPS_DEVICE_IQ_PROCESSOR=ON build
```

The package must contain `opslaunch.bin`, its matching `opslaunch.elf`, the
resolved `sdkconfig`, and a manifest with source commit, target, flash layout,
variant, version, and SHA-256 values. It is evidence outside the repository;
do not commit generated binaries or SDK configuration.

The 0.1.13 package's manifest records the original build checkpoint. The
corresponding firmware source and build configuration are in this release
tree. The public ZIP removes local build paths from the debug files and
retains the original flash images byte for byte.

## Guarded first flash (full image)

A full-image install is a clean install on a blank or explicitly approved
ESP32. It uses `write_flash --erase-all --verify`, clearing the integrated
ESP32 SPI flash, including factory firmware, settings, NVS, and pairings,
before writing the bootloader, partition table, initial OTA data, and
application. Before running the command, save any settings or factory recovery
image you need. The separate XMC radar firmware is left alone. Use the [first-flash
guide](firmware-first-flash.md#first-flash-full-image) for package verification,
the verified 4-MB image offsets, and the complete flash command.

## Guarded application-only update

For a board already running this repository's 4-MB layout, write the fixed
application partition at `0x20000` (`ota_0`) using the matching `opslaunch.bin`
and `--verify`. The runbook and `partitions.csv` establish this offset; do not
infer active/inactive slot selection from the fixed write. Confirm chip, flash
size, partition table identity, and manifest hash first. This is a wired
application-only installation, not the iPhone app's OTA UI, and it leaves the
bootloader, partition table, NVS, and `otadata` unchanged. Follow the
[canonical ESP32
flashing runbook](esp32-flashing-runbook.md); its proven harness uses
`--before no_reset --after no_reset` for this write.

The slot offset is valid only for this exact `partitions.csv`; do not infer it
from a different board or an older release. If the board uses another layout,
stop and use a full first-flash procedure after owner approval. The firmware
retains guarded maintenance/OTA compatibility code and dual-slot boot
behavior, but this beta does not offer an iPhone OTA UI or a network firmware
distribution path.
