# ESP32 integration and configuration

This page preserves the Task 9/10 integration and memory evidence as a
development record. The public beta is build 117 (`0.1.115`) paired with
ESP32 I/Q firmware `0.1.13`; the historical size figures at the end are not
build-117 measurements and are not a physical hardware-acceptance claim.

For the proven hardware procedure to upload only the application partition,
see the [ESP32 app-only flashing runbook](esp32-flashing-runbook.md).

The standalone image has one `radar_controller_t` owner. It owns the parser,
capture, sequence handle, processing boundary, immutable result publication,
and typed configuration owner. `ops_uart_drain` runs at priority 12 and only
feeds bytes/counters into the bounded parser. The existing main task is raised
to priority 10 for runtime and performs quiet-window polling, one-shot
processing, deferred configuration application, and re-arm preparation; no
second controller task or stack is allocated.

## Configuration contract

The `opslaunch` NVS namespace contains one 20-byte little-endian blob under
`config`. It has a magic, schema, monotonic revision, threshold, magnitude,
power reduction, reserved byte, and CRC-32. NVS `set_blob` followed by
`nvs_commit` is used as the atomic write boundary. A corrupt/unknown blob loads
validated defaults and records a diagnostic; no NVS erase is performed. A
legacy scalar `baud` is migrated only when it equals 2,000,000.

Peer updates carry an expected revision. They are staged while receiving or
processing and applied before the next re-arm. A failed XMC/runtime or NVS
write leaves the pending revision intact and exposes a typed controller
failure. Dynamic wire substitutions are limited to `ST`, `R>`, `SM`, and
`P0`–`P7`; the fixed framing and ordering remain in the historical Task 4
sequence used by the current tables.

## Fixed memory and publication

The controller embeds one capture and a union of SZ/spin scratch because the
two algorithms never run concurrently. There is no per-shot heap or PSRAM
dependency. A sequence-locked immutable snapshot exposes the result only
after both shot and spin stages have completed. Parser and UART high-water
values are tracked; free-heap/largest-block and task stack high-water values
remain hardware measurements and are recorded by the acceptance runner.

The ESP-IDF 5.5.4 software build produces a dual-application-slot image
within the 4-MB partition table. The slots and boot metadata remain required
for boot-selection compatibility. Wired installation uses the authorized
release package and flashing guide once available; the beta offers no iPhone
OTA UI or network firmware distribution. No flash, serial bootloader action,
or physical resource measurement was performed for this development record.

## BLE integration (historical Task 10 record)

`main/launch_ble.c` registers the frozen six-characteristic NimBLE service,
requires encryption for every value except DeviceInfo, and copies one bounded
BLE request before waking the controller. Published values are retained in a
single bounded long-read mailbox and emitted through a one-fragment-at-a-time
notify/indicate path. NimBLE TX completion callbacks only record a bounded
per-characteristic status; the existing 10-ms main-loop pump advances at most
one fragment or queued head after the callback returns. This keeps synchronous
completion from nesting another ATT send while preserving the immutable FIFO,
indication retry ownership, reservation, and latest-value coalescing
contracts. This is intentionally a local BLE-only image; Wi-Fi is not started
in normal mode. The ESP-only shot storage/layout reductions are
documented in `ble-protocol.md`: candidate source coordinates are derived by
bounded scans of the immutable capture, and spin scratch remains binary64 so
the accepted T8 numerical behavior and golden outputs do not change.

CONNECT, ENC_CHANGE, and DISCONNECT GAP callbacks only publish fixed-size
lifecycle work. Peer identity and security state are mutated by the main-loop
pump; security records for stale handles or connection-session generations are
ignored. DISCONNECT publishes a producer-head barrier so pre-disconnect work
cannot resurrect a link, while later-session records remain available.
Saturating the lifecycle queue raises bounded overflow telemetry, discards the
queued snapshot fail-closed, and clears connection, authentication, and
transfer state. Disconnect cleanup uses a dedicated pending record, and
advertising recovery remains main-owned and retries until accepted.

The ESP main path emits one bounded capture completion/failure record when
receiving hands ownership to processing or failure, plus one re-arm start and
outcome record. These records include sequence/state/failure, parser and UART
high-water, snapshot generation, and bounded parser-progress/count evidence;
raw samples and per-sample XMC debug output are never logged. Capture/re-arm
control flow, arm/re-arm tables, and the `P!` policy are unchanged.

Historical Task 10 software evidence uses the clean `build/t10-double-reuse`
build:
the application image is `0x77c70` bytes, the smallest `0x1e0000` app slot has
`0x168390` bytes free, and `idf.py size` reports 460 bytes free DRAM and 5,941
bytes free IRAM. These are link-time values, not physical high-water
measurements.
