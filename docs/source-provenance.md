# Source provenance and standalone boundary

The active OPSLaunch repository contains a standalone firmware image. The supplied
`mqtt_blufi_uart` archive is an immutable legacy reference for maintenance
engineering and XMC-to-ESP serial-read provenance only; it is not an active
source tree or runtime dependency.

## Immutable archive identities

| Artifact | SHA-256 | Embedded provenance | Active-tree role |
| --- | --- | --- | --- |
| `mqtt_blufi_uart-master.zip` (out-of-tree evidence) | `3539e536fb47c939296f813859c80397e269dfdf2fd0690f2c684e61857f9cc0` | `74a88d7a29d582ce55153fb0cdae6ce7791a705b` | reference-only; never modified or rebuilt |
| `openflight.zip` (out-of-tree evidence) | `ba2b386242f5c7787ab09301969729c3e04c764bbc5a885e54ea1802b12f9360` | `a00b8e48cb977faf05be513f76454bce67bdf28f` | read-only algorithmic reference |
| `session-20260813T004127Z.zip` (out-of-tree evidence) | `9aad963526607bebf4e10c85e0810d22aeabbaea98938860e30de5115f0fb09e` | supplied session archive | preserved evidence input |

The project records preserve the earlier extracted ESP baseline at `80485ad`.
The standalone firmware builds from the sources in this repository.

## OpenFlight reference identity

The OpenFlight snapshot in `reference/openflight/` was supplied in
`openflight.zip` and supports offline validation and selected code adaptations.
Its embedded repository
reports branch `integrate/local-work-on-upstream`, HEAD
`a00b8e48cb977faf05be513f76454bce67bdf28f`, and the supplied dirty snapshot.
The reference tree is not modified by the standalone-firmware remediation.

`reference/openflight/` contains the source selected for offline validation
alongside the upstream license, README, and contribution notices. For files
outside this snapshot, see the [full OpenFlight repository](https://github.com/open-flight/openflight).

OpenFlight-derived code remains AGPL-3.0-or-later and carries source-path and
archive identity in its derivation documentation. The portable OPS243
transport/state/parser/algorithm components and their tests preserve their
existing notices and evidence; only the ESP UART adapter path and build
ownership changed in this remediation.

## Build identity

The documented target is the integrated ESP32 on the OPS243 Wi-Fi board, with
the classic ESP32-WROOM-32D identifier retained for the target-specific build
record. The active project is named `opslaunch`, uses ESP-IDF v5.5.4, and
selects the repository `partitions.csv` custom table for 4-MB flash. The table
provides two equal
application slots and an `otadata` partition so the firmware's existing boot
selection, rollback, and protocol-compatibility checks remain build-correct.
This beta does not offer network firmware distribution or an OTA endpoint.

## XMC recovery correction identity

The bounded XMC startup-recovery correction retains the supplied archive as
reference-only and derives its physical probe order from the read-only
OpenFlight `BAUD_PROBE_ORDER` definition. The gentle Ctrl-C reset sequence is
bounded to the supplied legacy UART write behavior; no legacy runtime, network,
MQTT, Wi-Fi, BLUFI, or forced `DII2` sweep is restored. The active implementation
preserves the AGPL-3.0-or-later notice and remains in
`components/ops_transport_esp/launch_uart.c` with host coverage in
`host_tests/test_launch_uart.c`.
