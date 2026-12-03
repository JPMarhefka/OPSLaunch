<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Historical SZ shot-pipeline parity record (Task 7)

This document preserves the fixed-memory SZ ball/club/impact adaptation in
`components/ops_algorithms/shot_processing.c` as a historical Task 7 software
parity record. It is not the public build-117 Support 3 contract, a current
release gate, or a claim of calibrated launch-monitor accuracy. The six
supplied captures have no external ground truth; current physical field
evidence is reported separately in the release notes and known limitations.

## Attribution and derivation boundary

The implementation is a direct portable adaptation of the cited OpenFlight
rolling-buffer behavior under the provisional `AGPL-3.0-or-later` policy.
The authoritative tree is read-only and was not modified.

| Item | Identity |
| --- | --- |
| Upstream archive SHA-256 | `ba2b386242f5c7787ab09301969729c3e04c764bbc5a885e54ea1802b12f9360` |
| Embedded OpenFlight commit | `a00b8e48cb977faf05be513f76454bce67bdf28f` |
| Snapshot | `dirty-supplied-snapshot` |
| Upstream source root | `reference/openflight/` |
| `src/openflight/rolling_buffer/processor.py` | `69ccf713634c67f9207c34f737b00238a492465d01851d52d2dc7445a78065f0` |
| `src/openflight/rolling_buffer/types.py` | `fff7fd728a400c83d788adbebf37fed5b1024319a963c5c640718fe66971b0fa` |
| focused `tests/test_rolling_buffer.py` | `9f3afbc44128dcdf25aeddef55e71d0ee93fcc09770a8d9b53e0e846536bd7f2` |

The first hash above is copied from the immutable manifest and must be
checked against the supplied tree before a new oracle run.  The source path
and source hash identity are also serialized in
`testdata/reports/sz-pipeline-golden.json` by
`tools/reference/sz_pipeline_oracle.py`.  The adapter imports the OpenFlight
`RollingBufferProcessor`, `SpeedReading`, `SpeedTimeline`, `IQCapture`, and
`ClubType` types; it does not import the experimental multitaper spin path.
The upstream notices remain in the read-only source tree, and this component
and adapter carry SPDX `AGPL-3.0-or-later` notices.

The source-to-port map is:

| OpenFlight behavior | C port / oracle evidence |
| --- | --- |
| `_find_consistent_ball_speed` | 1-mph ties-to-even buckets, fastest repeated bucket, ±2 mph actual-speed selection in `process_ball_stage`; oracle calls the cited method and records the same stage. |
| `process_capture` ball timestamp selection | ±3 mph outbound maximum-magnitude selection, first wire-order tie, closest-speed fallback. |
| `find_club_speed` / `_find_club_speed_by_magnitude` | Fixed 30-ms branch, onset, plateau, quantile, contamination, SW/LW terminal, and 0.67–0.85 magnitude fallback in `process_club_stage`. |
| `_quantile_reading` | NumPy default linear quantile reproduced with fixed insertion-sort work and nearest-observed/tie-latest selection. |
| `estimate_impact` | Same candidate and transition rules, with raw SZ record-time midpoint and no I/Q FFT half-window center offset. Trigger fallback retains `XMC_TRIGGER` ownership. |

## Frozen processing contract

`ops_process_sz()` validates one immutable `ops_capture_t`: capture validity,
`1..320` records, paired `1..5` speed/magnitude peaks, MPH units, finite
values, and nondecreasing microsecond offsets.  Invalid shape, bound, unit,
time, or nonfinite input returns an explicit rejection and no present metric.

At most `320 * 5 = 1600` candidates are flattened into caller-owned scratch.
Only negative wire speeds are normalized (`speed < 0`); zero and positive
directions are counted and ignored.  No unconditional absolute value is
used.  Diagnostics expose ignored inputs, candidate indices, selected bucket
and repetition, timestamp choice, club path/fallback, impact source/reason,
and clipping state.

Stage values remain available in diagnostics for clipped captures, but when
`clipping_known && clipped`, ball/club/smash product metrics are absent with
`CLIPPED_INPUT`.  Impact may remain `VALID` when its transition or trigger
timing is independent and checked.  Unknown clipping is recorded as unknown;
it is never guessed clean.  Smash is present only for positive valid ball and
club speeds.

## Oracle and deterministic goldens

The development-only adapter is run explicitly with the locked OpenFlight
environment:

```text
uv run --project reference/openflight --locked --isolated --python 3.11 python \
  tools/reference/sz_pipeline_oracle.py \
  --reference-root reference/openflight \
  --golden-root testdata/golden \
  --output testdata/reports/sz-pipeline-golden.json
```

The artifact is outside immutable `testdata/golden/`, contains all six
normalized candidate lists, stage decisions, final contract fields, exact
input hashes, and source identity.  Regeneration was run twice and compared
byte-for-byte.  Numeric stage parity uses absolute `1e-5` or relative
`5e-4`; discrete classifications, indices, and reasons are exact.

The C golden target is generated from that artifact rather than maintaining a
parallel expected-value table.  The dependency-free generator is:

```text
python3 -B tools/reference/generate_sz_c_fixture.py \
  --artifact testdata/reports/sz-pipeline-golden.json \
  --output host_tests/sz_pipeline_golden_fixture.h
```

`tools/reference/tests/test_sz_c_fixture.py` regenerates the header into a
temporary file and compares bytes with the committed include.  The C target
consumes that include and checks every required stage index/path/source/reason
plus final metric presence, value, unit, kind, validity, and reason for all
six shots.  The checked-in fixture is 16,724 bytes (SHA-256
`ff67388527aeed1520e33ad603e7e9bdd2a2efa65c7fb04b289406b30db4a4b0`).

## Fixed-memory ledger

Measured with Apple Clang in the host test translation unit:

| Object | Exact `sizeof` |
| --- | ---: |
| `ops_capture_t` | 31,824 bytes |
| `ops_parser_t` | 1,448 bytes |
| `ops_shot_scratch_t` | 44,808 bytes |
| `ops_shot_result_t` | 192 bytes |
| `ops_shot_diagnostics_t` | 144 bytes |
| Capture + parser + Task 7 scratch/result/diagnostics | 78,416 bytes |

The 100-KiB working-set target is therefore met with 23,984 bytes of headroom
(exactly `102,400 - 78,416 = 23,984` bytes).  Scratch is fixed-size and
caller-owned.  The processing path contains no heap allocation, VLA,
recursion, unbounded loop, or mutable global state.

## Assurance and unresolved evidence

The targeted unit suite covers direction/zero rejection, ties-to-even and
fastest repeated bins, exact inclusive/outside ±2 and ±3 boundaries,
magnitude ties, a six-value non-wedge 0.70 midpoint/tie-latest plateau,
both SW and LW terminal quantiles, contamination fallback,
clear/weak/missing impact, trigger unavailable, smash, clipping known/unknown,
malformed inputs, null arguments, and the 1600-candidate capacity edge.  The
six-shot golden test loads every immutable SZ JSONL file and checks normalized
counts, all discrete stage indices/values/paths/source/reasons, clipping, and
all final metric fields.  Host CMake/CTest and ESP-IDF build commands are
recorded in the Task 7 report; this checkout must have those tools available
for the final firmware assurance run.

No hardware captures were run by this task. The historical 25-complete-capture
acceptance target and external ground truth were not established by this parity
record; they must not be inferred from its host results or treated as a
constraint on the shipped Support 3 path. Current field observations remain
separate release evidence.
