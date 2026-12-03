<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# OPS243 combined I/Q and speed/magnitude stream

The portable parser consumes one JSON object per CRLF-delimited wire record
(LF-only is also accepted). Empty records are ignored and counted. Public
tests use the deterministic synthetic stream in
`testdata/fixtures/synthetic-combined-stream.bin`; the separately preserved
field corpus is available only to authorized operators through the private
fixture opt-in described in `TESTING.md`.

## Typed records

`sample_time` and `trigger_time` are finite, non-negative decimal seconds.
`I` and `Q` are arrays of exactly 4096 integral values in `0..65535`; values
are written directly into caller-owned `uint16_t` arrays. A speed/magnitude
record contains `time`, `unit`, `speed`, and `magnitude`. This corpus uses
`mph`; both arrays contain one through five finite values and their counts must
match. The record stores a checked, rounded microsecond offset from
`ops_capture_t.sz_base_time_s`, five-element float arrays, counts, unit, and
flags in exactly 48 bytes. 320 records consume 15,360 bytes, leaving the base
time below the 16 KiB SZ budget.

Capture validity is explicit: each required field has a validity flag, the
capture carries a terminal reason, and clipping is represented by the
`clipped`/`clipping_known` flags. Public synthetic fixtures exercise these
states without embedding field-capture records.

`trigger_velocity_detected` accepts the legacy finite numeric value and the
structured top-level object emitted by XMC 1.3.3. The structured value is
parsed with the same bounded generic object grammar as other metadata and is
retained as unprojected metadata: nested `time` and `magnitude` keys do not
populate capture timestamps, velocity, I/Q, or SZ fields. An object-only or
partial record therefore cannot satisfy capture completion, and duplicate
top-level trigger fields remain invalid.

Firmware metadata objects are validated as JSON and counted in
`ignored_metadata`; they do not consume capture slots. Native split `PI/HD/ID/
KD/LD/DV`, `Hg/Ht`, and `#/%` fragments are not raw-wire evidence and are
reported as `UNSUPPORTED_LEGACY_FORMAT` rather than guessed.

## Completion and failure

`ops_parser_feed()` accepts arbitrary chunks and records injected monotonic
activity time. `ops_parser_poll()` never sleeps: before the first byte it stays
in progress; after bytes it completes only when all required fields exist and
the last activity is at least 750,000 microseconds old. Polling at 749,999
microseconds remains in progress. If the quiet interval expires before the
required fields, the typed result is `INCOMPLETE_CAPTURE`. UART errors, reset,
cancel, malformed JSON, invalid numbers, duplicate fields, count mismatches,
token/line overflow, capture/SZ overflow, unsupported units, and stack overflow
have distinct reason codes. A terminal result is sticky until reset.

The parser has no heap allocation, input-sized buffer, complete-line buffer, or
capture reparse. Key, string, and number tokens have independent fixed bounds;
high-water counters and byte/line/metadata counts are retained in the capture
diagnostics for deterministic partition tests and transport review.
