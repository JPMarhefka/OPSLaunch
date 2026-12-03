<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# OPS243 radar arm/re-arm state machine (historical derivation record)

This page is a historical derivation and parity record for the fixed-table,
event-driven translation of the audited OpenFlight OPS243 command call sites.
It is not a standalone claim of current physical acceptance; current build-117
field status is reported in the release notes and known limitations. The
direct derivation boundary is
OpenFlight commit `a00b8e48cb977faf05be513f76454bce67bdf28f`,
`reference/openflight/src/openflight/ops243.py` methods
`configure_for_internal_speed_trigger`,
`_restore_internal_speed_trigger_settings`, and
`rearm_internal_speed_trigger`, with matching internal-trigger assertions in
the upstream OpenFlight `tests/test_ops243.py` (not included in the bounded
vendored snapshot). The task packet's signed-off literal table is the authority
for the checked-in C tables and binary fixtures.

The bounded OpenFlight tests retain the historical default `S#16` and the
non-processing `Sz` path (with optional `SZ`). The original product Task 4
contract used `S#6` and uppercase `SZ`. On October 20, 2026, the user requested
`S#1`, `ST-50` and `SM100` after updating the radar to firmware 1.3.3. The v27
profile below implements that request and retains uppercase `SZ`, command
ordering and timing. OpenFlight provides the command provenance; the current
C tables and matching binary fixtures define the current product writes.

## Literal transport writes

Every table row is one complete length-based transport write. In particular,
the rows containing only `0d` are intentional writes; no helper appends a
terminator or combines adjacent rows. The binary fixtures are the raw
concatenation of these bytes, while the C table and host test preserve row
boundaries.

Arm (`radar-arm-sequence.bin`, 56 bytes):

| # | bytes | length |
|---:|---|---:|
| 1 | `PI` | 2 |
| 2 | `ST-50 0d` | 6 |
| 3 | `GC` | 2 |
| 4 | `S=30` | 4 |
| 5 | `0d` | 1 |
| 6 | `US` | 2 |
| 7 | `P0` | 2 |
| 8 | `S(` | 2 |
| 9 | `X=2` | 3 |
| 10 | `0d` | 1 |
| 11 | `R-` | 2 |
| 12 | `R>50` | 4 |
| 13 | `0d` | 1 |
| 14 | `OJ` | 2 |
| 15 | `OM` | 2 |
| 16 | `W0` | 2 |
| 17 | `S#1` | 3 |
| 18 | `0d` | 1 |
| 19 | `ST-50 0d` | 6 |
| 20 | `SM100 0d` | 6 |
| 21 | `SZ` | 2 |

After the final arm write succeeds, the state returns a passive deadline
exactly 300,000 microseconds after the injected write-success time. At the
deadline it enters `ARMED`.

Re-arm (`radar-rearm-sequence.bin`, 48 bytes):

| # | bytes | length |
|---:|---|---:|
| 1 | `GC` | 2 |
| 2 | `S=30` | 4 |
| 3 | `0d` | 1 |
| 4 | `US` | 2 |
| 5 | `P0` | 2 |
| 6 | `S(` | 2 |
| 7 | `X=2` | 3 |
| 8 | `0d` | 1 |
| 9 | `R-` | 2 |
| 10 | `R>50` | 4 |
| 11 | `0d` | 1 |
| 12 | `OJ` | 2 |
| 13 | `OM` | 2 |
| 14 | `W0` | 2 |
| 15 | `S#1` | 3 |
| 16 | `0d` | 1 |
| 17 | `ST-50 0d` | 6 |
| 18 | `SM100 0d` | 6 |
| 19 | `SZ` | 2 |

After the final re-arm write succeeds, the state returns a passive deadline
exactly 186,500 microseconds after the injected write-success time. Equality
with that deadline is sufficient for `READY`; no sleep or timer is owned by
this component. Re-arm never emits `PI`, `PA`, `S#0`, `S!`, `S#4`, `S#16`,
`Sz`, or `GS`, and its first write is always `GC`.

## States and events

The caller owns `radar_sequence_t`, supplies monotonic microseconds, performs
the returned write or transport-recovery action, and feeds back explicit
events. The states are `TRANSPORT_RECOVERY`, `CONFIGURING`, `ARMED`,
`RECEIVING`, `QUIET_COMPLETING`, `REARMING`, `READY`, and `FAILED`.

Initial entry is transport recovery. A successful recovery enters configuring
and exposes the arm table. A completed capture records its identifier/status,
briefly enters quiet/completing at an immediate deadline, then enters re-arm.
Runtime reset, cancel, parser overflow, UART error, and timeout all have one
outcome: transport recovery followed by re-arm when a prior arm/capture exists.
Before the first arm is complete, those disruptions are typed failures except
reset, which retries initial recovery/configuration. Recovery or write failure
enters `FAILED`; a re-arm write failure never erases the completed capture
identifier or status. Invalid event/state pairs return an explicit invalid
transition result and do not advance the table.

`DEADLINE_REACHED` is the sole passive-expiry event: it advances only while
`QUIET_COMPLETING` owns the matching stored deadline and the injected clock is
at or after that deadline. Before the deadline or outside a quiet wait it
returns `RADAR_SEQUENCE_RESULT_INVALID_TRANSITION`. `TIMEOUT` is always a
fault/disruption, including at a quiet deadline; it never advances to
`ARMED`, `REARMING`, or `READY`.
