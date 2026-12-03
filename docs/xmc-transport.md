<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# OPS243/XMC launch UART transport

The active ESP-IDF adapter is `components/ops_transport_esp/launch_uart.c` with
the public header in `components/ops_transport_esp/include/launch_uart.h`.
The host regression target compiles this same adapter source; it is not a
second application copy. In the integrated image the controller authorizes
the adapter at the normal runtime boundary; this page describes that bounded
UART/recovery implementation and its dedicated bench evidence.

The Task 3-derived launch-monitor UART boundary uses UART1 fixed to TX GPIO17
and RX GPIO16. The OPS243 physical target has no independent reset output:
reset is
explicitly unavailable and remains high-impedance; no reset GPIO is configured
or driven. Wake GPIO26 is hardware-pending and is never configured or driven by
the ESP backend. The IDF driver installs at an explicit 19,200 baud before
recovery; the configured/persisted recovery candidate remains 2,000,000 baud,
and the link requires verified 230,400-baud runtime operation. It uses an
8,192-byte RX ring, a 20-entry event queue, and a priority-12 drain task.
Incoming data is delivered inline to a callback through a fixed 512-byte
chunk buffer; no newline pattern interrupt or per-chunk allocation is used.

`launch_uart_write` is length-based and writes exactly the supplied bytes. The
firmware probe is the explicit two-byte `?V` request. The supported physical
probe order is 230,400, 19,200, 115,200, 57,600, 9,600, 460,800, and 2,000,000
baud. This diagnostic candidate first probes factory-rate 19,200 whenever the
configured baud differs, then falls back to the configured/persisted baud path
unchanged; after the command reset cycle, 19,200 is preferred and the remaining
rates are appended with duplicate removal. The bounded probe scans CR/LF-delimited
records and accepts only a complete top-level JSON record containing a string
or numeric `Version` member; same-line framing garbage is rejected. ESP-only
probe logs report bounded per-baud valid, timeout, or invalid evidence, with at
most a 64-byte hex sample for invalid responses. This line-scoped handling
matches OpenFlight's probe framing and OmniPreSense's immediate UART reporting
behavior.

After a successful probe, the validated top-level `Version` value is retained
in a bounded buffer for the optional DeviceInfo tag 6. String values are
decoded from JSON escapes and numeric values retain their literal text; failed
or over-capacity extraction is not published.

If the 19,200-first probe fails, the subsequent configured-baud `?V` probe,
when at 2,000,000 baud, is written and TX-flushed before a real timeout or
invalid version response keeps recovery on that live link. Recovery then writes
exactly `GS` at 2,000,000 baud, flushes TX, waits 100 ms, clears and flushes
stale RX input, and retries that `?V` probe once. Set-baud, RX-flush, `?V`
write, TX-flush, and negative adapter-read failures do not permit `GS`; only a
genuine response failure does. If the configured 2,000,000-baud path still
fails, recovery probes the established 230,400-baud runtime candidate once.
That candidate may write exactly one `GS` at 230,400 baud under the same
response-failure rule and then validates `?V` at that baud. No other rate may
issue `GS`, and a valid runtime reply is accepted directly without a duplicate
probe or command. A rolling XMC therefore recovers without entering the later
GPIO/gentle-reset phases when either known candidate succeeds. A fully
nonresponsive recovery consumes up to twelve probes in this bounded path; the
hard maximum remains 16 probes and the 51,400-ms startup supervision bound
includes all bounded TX/callback waits, eight candidate transition TX/settle
allowances, and
both possible 100-ms `GS` waits. The arm/re-arm command tables and the
`P!` policy remain unchanged.

Before each probe's RX flush, the adapter event queue is polled with a fixed
16-event cap so queued frame, parity, FIFO, buffer-full, break, and unknown
fault evidence is retained under the baud that preceded the transition. A
second bounded poll records events raised during the candidate read. DATA
notifications remain hints and are never dispatched through the normal parser
while probing. Negative HAL reads are counted and logged separately from
zero-byte quiet timeouts, and never authorize a rolling-mode command.

For a valid response at a non-runtime baud, the transition writes exactly four
bytes, `DII5`, drains TX, changes the ESP UART to 230,400, waits 200 ms, makes
one non-blocking diagnostic read of already-queued transition bytes, then
flushes RX and requires another valid version probe at 230,400 within 1,000 ms.
A valid probe already at 230,400 is accepted without transition; invalid probes
never trigger a blind transition. Recovery is finite: passive ESP-only
RX resynchronization runs first. If it fails, the unavailable GPIO phase is
recorded as typed capability context but cannot prevent the bounded gentle
command reset: wait 100 ms, set 4,800 baud and wait 100 ms, send exactly two
Ctrl-C bytes with a 12-bit break and flush TX, wait 100 ms, set 19,200 baud and
wait 100 ms, send exactly two Ctrl-C bytes without a terminator or break and
flush TX, then wait 100 ms and flush RX before probing. Every phase records a
typed failure, and the per-attempt summary reports probe count, response bytes,
timeouts, invalid responses, negative read failures, bounded probe-event faults,
and typed UART fault counters. GPIO26 remains hardware-pending rather than
guessed.

The portable adapter behavior is directly informed by OpenFlight's UART
negotiation implementation in
`../reference/openflight/src/openflight/ops243.py` at reference commit
`a00b8e48cb977faf05be513f76454bce67bdf28f` (the
`UART_BAUD_COMMANDS`, `negotiate_uart_baud`, `_raise_uart_baud`,
`_probe_firmware_version`, and `_send_command` sections). The supplied
OpenFlight repository is reference material only; no source file there is
modified by this task.

The Dec 2 build-117 iPhone/OPS243 field run verified normal paired operation:
the radar returned to Ready after all 16 capture results. That field result
does not cover every low-level UART probe, baud-transition, GPIO-capability, or
fault-injection branch described here. Dedicated bench coverage remains open
until an identified serial adapter for the integrated ESP32 is available. The
hardware record refers to an ESP-WROOM adapter as a target-specific validation
detail, not a public product requirement; do not flash an unverified
`/dev/cu.*` device. No guarantee is made that an `INCOMPLETE_CAPTURE` can
recover autonomously without reconnect or hardware restart; the public
operator guidance retains those limitations.
