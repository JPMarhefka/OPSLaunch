# OPSLaunch host diagnostics

`tools.diagnostics` is a host-only, standard-library Python tool for inspecting
saved monitor logs, phone diagnostics exports, and OPS243 speed/magnitude logs.
Its offline `analyze`/`sz` modes never open or control a serial device. The
optional `capture` mode opens only the explicitly selected port and remains
passive after opening.

Run the tool with Python 3.12 or newer. Some current diagnostics source uses
Python syntax that macOS's older system `/usr/bin/python3` cannot parse; make
sure `python3` resolves to a supported interpreter before using the commands
below.

Run commands from the repository root (the directory containing `tools/` and
`testdata/`):

```sh
python3 -m tools.diagnostics analyze \
  --monitor /path/to/monitor.txt \
  --phone /path/to/diagnostics.json \
  --output-dir /path/to/new-output

python3 -m tools.diagnostics sz \
  --input /path/to/board-speed-magnitude.jsonl \
  --output-dir /path/to/new-output

python3 -m tools.diagnostics bundle \
  --monitor /path/to/stopped-monitor.txt \
  --phone /path/to/diagnostics-export.json \
  --sz /path/to/board-speed-magnitude.jsonl \
  --output-dir /path/to/new-bundle
```

`analyze` writes a JSON evidence report and a standalone HTML report. It keeps
source paths, line/offset provenance, raw source lines, boot markers, firmware hash, UART
recovery counters, capture/processing/rearm evidence, parser warnings, memory
observations, and timing intervals only when timestamps share the same ESP
uptime domain. A missing phone event is `unobserved`, not proof of data loss.
Old logs whose first-rx and complete snapshot IDs lag one another are retained
as `ambiguous`; sequence alone never establishes a cross-boot phone match.
`definite` is reserved for a validated type-8 frame with explicit shared device
and boot identity; phone wall-clock timestamps are never compared with ESP
uptime.
Watchdog trigger reports and actual `rst:` boot/reset markers are separate.
Phone TX records are transport evidence, not application acknowledgements.

The parser removes ANSI escapes and only a valid leading `YYYY-MM-DD
HH:MM:SS` monitor prefix for classification. Wall-clock prefixes are retained
in the raw evidence and are never mixed with ESP uptime timestamps. Genuine
timestamped reset, stack-overflow, and Brownout Detector lines are classified;
quoted prose, malformed date prefixes, and control-corrupted markers remain
unconfirmed.

Each v20 `processing[iq-observed]` line produces bounded per-channel I/Q
observations with exact zero/4095 and outside-12-bit counts, four inclusive
nominal edge bands, observed-extrema populations and longest runs, fractions,
warnings, and source lines. Missing, malformed, truncated, contradictory, or
invalid fields stay unknown. IQ counts are bounded to the native 4096 samples;
SZ and near-trigger records are bounded to 320 records and optional peak totals
to five peaks. Generic repeated fields are read only from their channel or
signed segment, so a missing I or positive value cannot inherit Q or negative
data. Longest runs are sample counts; durations appear only when the log
supplies a validated sample rate. Signed SZ and near-trigger observations
retain positive, negative, and zero counts plus paired signed speed/magnitude
values with explicit validity. A negative-only result or
`velocity_detected` metadata does not establish physical trigger direction.

Channel-4 `shot_result_publish`, `result_fragment_attempt`,
`result_notify_tx_event`, `result_notify_tx_observed`, and
`result_transfer_terminal` records are grouped only within a monitor session
and an observed transfer start. The reliability JSON, bundle manifest, and
HTML report expose publication state, transfer ID, offsets, chunk lengths,
return/status values, terminal outcome, source line evidence, and unknown
states. `state=complete` is accepted only with `notify_status=0`, matching
`current_offset=length`, and `continuation=0`; contradictory terminal fields
remain unknown. Numeric nonzero callback status is a local notify failure.
A local notify return of zero starts a transmit; a local terminal
complete means transmit completion only. Client receipt remains unknown
without a matched validated phone record, and `stored_offline` is not a notify
failure. Reused IDs across boots or reconnects are retained as separate or
unassociated evidence rather than joined by sequence or proximity.

`bundle` snapshots the explicitly selected regular files once, verifies that
each source did not change during the read, records an SHA-256 for every raw
copy, and stores moved-safe relative report links in a new output directory.
The output directory must not already exist; oversize, missing, directory,
symlink, FIFO, or changing inputs are rejected. A bundle is an operator
selection of evidence, not proof that monitor, phone, and SZ files came from
the same run or shot. Metadata observations retain their input and physical
line context: an active UART baud, a probe baud, and a recovered UART baud are
reported separately, while absent settings are explicitly unknown. A short
ELF SHA-256 shown in a log is retained as a prefix rather than treated as a
full binary hash. Failed UART recovery is retained separately and does not
populate the successful recovered-baud field. Null, unknown, and non-finite
metadata values remain unknown. Phone and SZ inputs are optional and are never
synthesized. The bundle index separates explicit processing failures from
startup timeout/parser evidence and separates validated RX, legacy, duplicate,
and unobservable phone observations.
Non-finite constants in a phone export are retained only in the exact raw
copy; derived reports replace them with JSON `null`, emit a source warning,
and do not count the event as a receipt or correlation.

Crash hardening is intentionally conservative. `confirmed_boots`/`resets` count
only clean, syntactically closed reset markers; damaged `rst:` fragments are
preserved as `partial_reset_markers` and form an uncertainty barrier rather
than a new session. Explicit stack-overflow errors and a completed Brownout
Detector trigger are counted separately (`stack_overflows` and
`brownout_confirmed`); incomplete BOD/Brownout text is only
`brownout_partial`. Watchdog reports alone are warnings, not fatal outcomes.
Each attempt has an independent `outcome`: `rearmed`, `failed`,
`interrupted`, or `unknown`. A capture-complete marker is not a result or
rearm acknowledgement; EOF and a partial brownout remain unknown, while an
explicit fatal event after completion and before rearm is interrupted. Fatal
and warning evidence is shown with source, line, and escaped text in the HTML
report under “Crash and reset evidence”; partial entries are labeled
uncertain rather than counted as confirmed crashes.

`sz` accepts UTF-8 or binary serial dumps with noisy/interleaved JSON, the
OpenFlight `board-speed-magnitude.jsonl` file, or a capture/session directory.
If a directory has no board file it may select a raw `rx.bin`; it never derives
SZ from I/Q. The viewer preserves native signed speed and units, colors points
by their original array position (Mag1/Mag2/etc.; not a tracked target), and
offers an explicitly labeled absolute-speed comparison checkbox. It includes
capture/unit selectors, source/line and raw-record hover text, a magnitude
plot/table, CSV export, normalized JSON export, and warnings for malformed,
truncated, non-finite, mismatched, mixed-unit, or pre-`sample_time` streaming
records. A missing `sample_time` is labeled as a fallback origin rather than a
fabricated capture-relative clock. Output files are not overwritten by default.
When multiple captures occur in one dump, each sample/trigger header creates a
separate capture metadata entry and the viewer draws the selected capture's
trigger marker; leading stream records are retained as excluded evidence.

For a growing monitor file, `--follow` refreshes one standalone HTML and JSON
output until Ctrl-C; it never opens a serial port. Trailing incomplete JSON is
reported and reread on the next refresh. Follow reserves new output filenames
once and refreshes only those files; an existing user's JSON/HTML is left alone.

```sh
python3 -m tools.diagnostics sz --follow \
  --input /path/to/growing-monitor.txt --output-dir /path/to/new-output
```

An optional passive capture requires an operator-selected port and baud:

```sh
python3 -m tools.diagnostics capture \
  --port '/operator-selected/serial-port' --baud 230400 \
  --max-bytes 16777216 --duration 30 --output-dir /path/to/new-capture
```

This example captures radar-side/XMC evidence for analysis. For ESP32 startup
and Bluetooth logs from the programmer port, use the [ESP32 serial logging guide](esp32-serial-logging.md).

There is no port scan or automatic selection. The reader requests DTR/RTS
inactive before opening, sends no bytes, never calls break/flush, and closes on
Ctrl-C or error. With no `--duration`, quiet reads are intentional and capture
continues until Ctrl-C or the finite `--max-bytes` cap (16 MiB by default).
USB
serial adapters and operating systems can still pulse modem-control lines, so
physical reset cannot be guaranteed. Only one serial owner should be attached;
another monitor or CoolTerm session can consume or alter the evidence. XMC USB
enumeration can route sensor output away from the ESP UART, so simultaneous ESP
and sensor-USB capture is not guaranteed. The USB interface may route to a
different UART and an existing ESP hex/monitor sample cannot reconstruct full
SZ; `230400` above is an operator-supplied example, not a claimed XMC setting.

The checked-in offline smoke commands use the available external OpenFlight
sample (read-only):

```sh
python3 -m tools.diagnostics sz \
  --input "$OPSLAUNCH_FIXTURE_ROOT/board-speed-magnitude.jsonl" \
  --output-dir test-logs/host-diagnostics
```

That sample has a board header with 250 records, 250 speed/magnitude JSON
records, `mph` units, first point speed `-29.7` and magnitude `85.7` at offset
0 ms, and trigger offset `(2458.749 - 2458.732) * 1000 = 17` ms. These are
logged values, not a claim of measurement accuracy or a replacement radar
algorithm.

Tests are offline and require no package installation:

```sh
python3 -m unittest discover -s tools/diagnostics/tests -v
```

Only the optional `capture` command imports `pyserial`; install it in an
operator-managed virtual environment if needed. No IDF environment is sourced
and no global package installation is required for these tools.

## Complete phone diagnostics projection

The **complete Developer diagnostics export** is available in the app at
**Settings → Developer Mode → Device → Diagnostics → Export complete
diagnostics**. The shareable **Device → Share Support Diagnostics** export is a
separate redacted event timeline intended for manual support review.

The `events` envelope emitted by **Share Support Diagnostics** is not
interpreted by `--phone` for phone-shot correlation. A redacted 200-event
timeline can therefore yield zero decoded phone rows and zero parser warnings;
use it as a separate manual support timeline rather than as a correlatable
shot export.

For complete developer envelopes, the host correlator recognizes legacy phone
dictionaries with `shots` or `latest_shot`, and developer list exports
containing decoded inbound ShotResult records or complete fragments. The
envelope also contains `shots`, `latest_shot`, and `protocol_records`, but
correlation remains evidence-gated by device identity, sequence, completion
time, transfer state, and session boundaries. A complete developer export can
therefore produce zero decoded phone rows without a parser warning, and must
not be treated as proof of a client receipt or a matched shot.

The phone export's explicit `device_info`, `configuration`, `app_version`, and
`app_build` keys are projected into `manifest.json` under
`phone_structured_diagnostics`. The projection keeps the input path and line,
the full decoded model/ESP/XMC values, advertised capabilities and stable
factory ID, app-local CoreBluetooth identifier, confirmed configuration in
`threshold_tenths_mph`/magnitude/power-reduction units, local proposal, and the
bounded ConfigAck history with receipt timestamps, envelope sequences,
request operation, status, and application outcome. Only those typed keys are
read from phone JSON; arbitrary `Version`, `unit`, or settings fields are not
promoted. Invalid or non-finite typed values remain unknown with warnings.
Phone wall-clock receipt timestamps remain separate from ESP uptime, and
selected inputs are not presented as one verified run or device.

After a user-owned v18 monitor stops, the wrapper below closes the raw log and
creates a new sibling `diagnostics/` bundle. It never flashes or rewrites
firmware. Set `OPS_PORT` explicitly when running it; phone exports can be
added later only through an explicit `tools.diagnostics bundle --phone`
selection.

```zsh
export OPS_PORT="/dev/cu.usbserial-XXXX"
export OPS_PRODUCT_ROOT="${OPSLAUNCH_REPO:-$PWD}"
/bin/zsh -f "$OPS_PRODUCT_ROOT/tools/monitor-with-diagnostics.zsh"
```

The wrapper accepts `OPS_PRODUCT_ROOT`, `OPS_IDF_PATH`, `OPS_BUILD_DIR`,
`OPS_RUN_LABEL`, and `OPS_RUN_ROOT` overrides. It prints the exact manifest and
index paths. A monitor failure takes precedence over analysis failure; a
successful monitor with failed offline analysis returns the analysis status.

### Extract optional raw capture evidence

When a complete developer diagnostics JSON includes complete `raw_captures`,
run:

```sh
python3 -m tools.diagnostics.raw_capture path/to/OPSLaunch-Diagnostics.json path/to/output-directory
```

The extractor validates the OPRC version, lengths, counts, identity and CRC,
then writes one I/Q CSV, one SZ CSV and metadata JSON per complete capture.
SZ CSV includes each Float32 bit pattern as hexadecimal alongside the readable
value, including signed values; absent slots remain blank. `report.json`
retains incomplete-transfer reasons. Diagnostic CSV exports contain summaries,
not the full I/Q samples: use the complete JSON for extraction.
The phone downloads and retains raw evidence even if the separate ShotResult
notification was missed. `shot_result_match` reports whether an exact device,
sequence and completion-time match was present in the current phone history
when exported; false does not create or imply a replacement shot record.
