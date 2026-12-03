# OPSLaunch BLE v1

The product exposes BLE only in normal mode. Wi-Fi is not initialized by the
normal startup path. NimBLE bonding uses Secure Connections with no display or
keyboard input and with MITM protection disabled, so pairing is the present-day
Just Works-style no-user-input flow and does not provide MITM resistance. The
DeviceInfo model emitted by the current firmware is `OPSLaunch-ESP32`; the
classic ESP32-WROOM target remains a build hardware detail, not the emitted
product model or an alpha-only protocol claim.

## UUIDs

All UUIDs use suffix `7C6D-4D4E-8F15-0A9D5E6B2430`:

| Object | UUID | properties |
| --- | --- | --- |
| Service | `7A420000-7C6D-4D4E-8F15-0A9D5E6B2430` | primary |
| DeviceInfo | `7A420001-7C6D-4D4E-8F15-0A9D5E6B2430` | read |
| Status | `7A420002-7C6D-4D4E-8F15-0A9D5E6B2430` | read/notify |
| Config | `7A420003-7C6D-4D4E-8F15-0A9D5E6B2430` | read/write-with-response/indicate |
| Command | `7A420004-7C6D-4D4E-8F15-0A9D5E6B2430` | write-with-response/indicate |
| ShotResult | `7A420005-7C6D-4D4E-8F15-0A9D5E6B2430` | read/notify |
| Diagnostics | `7A420006-7C6D-4D4E-8F15-0A9D5E6B2430` | read/notify |

Only DeviceInfo is readable before bonding. Every other characteristic
requires an encrypted bonded link; authenticated/MITM security is not required
by the documented Just Works policy. Callbacks copy a bounded request and signal
controller work; they never mutate configuration/result owners or allocate from
peer lengths. A bounded eight-entry idempotency cache keys commands by bonded
identity, sequence, and opcode.

DeviceInfo uses tags 1–5 for model, ESP firmware, protocol version, capabilities,
and stable identifier. The ESP firmware value is the product version `0.1.13`,
which is also used as the ESP-IDF app descriptor version. Maintenance
version/hash fields remain reserved compatibility inputs; this beta does not
offer a network update workflow. Tag 5 is exactly the six-byte factory eFuse
base MAC, encoded as
`BYTES`; it is stable across reconnects and power cycles and is validated as a
non-zero, non-`ff:ff:ff:ff:ff:ff` unicast identity before publication. Optional
UTF-8 tag 6 reports the XMC firmware version when the UART `?V` probe returned a
validated version record. Its absence means the XMC version was not reported;
the envelope remains `OP/1.0`.

## Wire envelope and TLVs

Every complete message is at most 768 bytes and is encoded as:

```
OP | major:u8 | minor:u8 | type:u8 | flags:u8 | sequence:u32le |
payload_length:u16le | TLVs...
```

The TLV header is `tag:u8, wire_type:u8, length:u16le`; all multibyte values
and IEEE-754 values are little endian. Wire types are unsigned/signed 8/16/32/64,
bool, binary32, binary64, UTF-8, bytes, and nested TLVs. Singleton tags sort by
tag; repeated metric tag `0x20` sorts by its leading metric ID. Duplicate
singletons, invalid widths, nonfinite values, invalid UTF-8, unsupported major
versions, oversize payloads, and required unknown tags (high bit set) are
rejected. Unknown optional tags are skipped. Minor versions are forward
compatible.

Message types are DeviceInfo, Status, ConfigGet/Set/Ack, Command/Ack,
ShotResult, Diagnostics, and reserved maintenance compatibility messages.
Shot metrics carry
presence, unit, source, kind, validity, reason, binary64 value, and optional
binary32 confidence. ShotResult emits exactly five repeated `0x20` byte fields,
IDs 1–5 (ball, club, smash, impact, spin), in that order. Metric records are
8 bytes when absent, 16 bytes when present, and 20 bytes with confidence;
confidence without presence, invalid enum values, nonfinite values, duplicate
or missing IDs, and noncanonical ordering are rejected by both C and Swift.
An optional `0x21` `BYTES` field carries the bounded post impact evidence used
by the phone's provisional launch model. Version 1 is at most 148 bytes:

| Offset | Field |
| ---: | --- |
| 0 | `version:u8` = 1 |
| 1 | `count:u8` = 6..8 |
| 2 | `association_policy:u8` = 1 |
| 3 | `clipping_flags:u8` (bit 0 known, bit 1 clipped) |
| 4 | `impact_offset:u32le` |
| 8 | `selected_record:u16le`, 10 `selected_peak:u8` |
| 11 | `impact_source:u8`, 12 `impact_reason:u8`, 13..15 reserved zero |
| 16 | `selected_speed:f32le` |
| 20 | `count` observations, 16 bytes each |

Each observation is `post_impact_offset:u32le, positive_radial_speed:f32le,
normalized_weight:f32le, record:u16le, peak:u8, reserved:u8`. Times are unique,
increasing, and within 150 ms; weights are finite and in `(0,1]`. This
association policy is provisional and does not claim calibrated launch angle
or carry accuracy. A missing, duplicated, unsupported, or malformed optional
field leaves the five raw metrics usable and omits derived analysis with a
typed reason; malformed envelope lengths and TLV bounds still reject the
complete frame.
ConfigAck fields 1–6 are status, applied revision, pending revision, threshold,
magnitude, and power-reduction readback. Absence and invalidity are not encoded
as numeric zero.

Status keeps fields 1–4 unchanged (state, applied revision, pending revision,
and uptime). A terminal Failed snapshot may add optional tag 5 as `BYTES`,
exactly 24 bytes, format version 1. The record is little endian:

| Offset | Field |
| ---: | --- |
| 0 | `format:u8` = 1 |
| 1 | controller failure reason `u8` |
| 2 | parser reason `u8` |
| 3 | flags `u8`, bit 0 means parser progress is available; other bits are zero |
| 4 | capture sequence `u32le` |
| 8 | snapshot generation `u32le` |
| 12 | parser bytes received `u32le` |
| 16 | progress validity mask `u16le` (sample time, trigger time, I, Q, SZ, trigger velocity, capture, received byte) |
| 18 | I count `u16le` |
| 20 | Q count `u16le` |
| 22 | SZ count `u16le` |

When bit 0 is clear, the validity mask and all counts are zero. The record is
emitted only for a Failed state, and parser progress is read after the parser
has reached its terminal boundary. Startup failures may therefore carry no
progress while retaining the typed controller reason. Older clients and
malformed or unknown version 5 fields ignore the optional record and continue
to process the base Status. The phone retains one validated record in the
optional diagnostics JSON field `last_controller_failure`; it survives Ready
statuses and normal disconnects, but is scoped to the connected device and does
not change the current controller state. If tag 5 is present with an invalid
wire type or bounded payload, the base Status still applies and the phone
records `status_failure_record_invalid` in its bounded `last_protocol_error`
field; the raw Status remains in the capped protocol record history.

Status may also carry optional tag 6, a `BYTES` speed-ready preview. It is a
version 1, exactly 40-byte extension emitted once after valid speed selection
and before spin/flight processing. It is never a ShotResult, accepted-history
record, or rearm boundary. Unknown optional tags remain skippable, so older
clients continue to consume Status fields 1–4 (and optional failure tag 5).

| Offset | Field |
| ---: | --- |
| 0 | `version:u8` = 1 |
| 1 | `present_flags:u8`: bit 0 ball, bit 1 club, bit 2 smash; other bits zero |
| 2 | `source:u8`: 1 `ops243_sz`, 2 `ops243_iq` |
| 3 | reserved, zero |
| 4 | capture `sequence:u32le` (must equal Status sequence) |
| 8 | capture `uptime_us:u64le` |
| 16 | ball speed `f64le`, mph; required and finite in `(0,300]` |
| 24 | club speed `f64le`, mph; present only when flag 1 and finite in `(0,300]` |
| 32 | smash factor `f64le`; present only with club and finite in `(0,5]` |

The phone scopes a preview to the live connection generation and capture
sequence. Processing/Receiving for a newer capture clears the previous
preview; Ready does not, because its sequence may name the next rearm while
the current ShotResult is still in flight. A matching final result replaces
the preview exactly once, and stale, duplicate, lower-uptime, or old-generation
previews are ignored. A malformed tag 6 is diagnosed and discarded while the
base Status remains usable. Preview ball/club values are displayed as
`DERIVED_MEASUREMENT` speed readings; the optional smash provenance is
`sz_derived` for the SZ backend. Carry, Total, Vertical Launch, and Apex stay
pending until the final selected trajectory is available; Apex is displayed in
feet while stored trajectory values remain yards.

The Status state byte uses 0 for runtime READY, 1 for RECEIVING, 2 for
PROCESSING, and 3 for FAILED. During preadvertising startup only, firmware may
publish state 4 (Preparing) while the UART owner establishes the XMC link;
clients must treat it as connecting/not armable. Unknown states fail closed.

ShotResult may additionally carry an optional `0x22` `BYTES` timing record. It
is version 1, exactly 40 bytes, and is self-correlated by the capture sequence
at offset 4; offset 1 is a validity mask and each valid duration is a
little-endian microsecond `u32` at offsets 8, 12, 16, 20, 24, 28, 32, and 36
(I/Q coefficients, FFT, peak scan, I/Q total, SZ total, spin total, overall,
and first-nonempty-RX-to-completion acquisition). A clear validity bit means
the value is absent, never measured zero; legacy or unknown timing versions
are ignored while the five canonical metrics remain usable.

Command opcode 3 is the explicit Reinitialize action. It is accepted from a
bonded non-Processing device after UART ownership has stopped. For a Failed
device it logs the terminal boundary, discards only an unapplied draft,
preserves the applied revision and accepted result, and then re-enters the
normal transport recovery sequence. Other advanced commands remain disabled
while Failed.

## Fragmentation

Notify/write paths use an eight-byte header: `0xa5, flags, transfer_id:u16le,
total_length:u16le, offset:u16le`, followed by data. START is bit 0 and END is
bit 1. The minimum ATT MTU 23 therefore leaves 12 data bytes. One transfer is
in flight per characteristic/direction, storage is fixed at 768 bytes, timeout
is five seconds, exact duplicates are accepted, and conflicting overlap,
changed-total, and out-of-range fragments are rejected. Long reads return the
latest immutable full value.

## Embedded boundary and memory profile

The ESP32 implementation uses NimBLE with one bonded connection and six
characteristics exactly matching the table above. DeviceInfo is the only
pre-bond-readable value; all other reads and writes are encrypted. GATT writes
copy at most one 768-byte request into an IRAM mailbox and wake the lower
priority controller task. They do not mutate configuration or result owners
from a NimBLE callback.

Notifications and indications have independent in-flight state per
characteristic. Six immutable characteristic stores back long reads, while the
notify/indicate path advances one 12-byte ATT-MTU-23 fragment per transmit
event. Busy Config/Command indications are retained in bounded per-characteristic
queues; notify values coalesce to the immutable latest value. A full queue
rejects before mutation and increments a congestion counter. Validated writes
dispatch Config and Command requests through the controller; reserved
maintenance message IDs remain stable for compatibility. The request sequence
is reused for Ack/Error. The ESP-only shot workspace derives candidate
coordinates from the immutable capture and reuses the binary64 spin envelope
array, preserving accepted host/golden behavior. The normal radar/BLE arena
is released before the reserved maintenance adapter boundary, allowing the
complete no-PSRAM image to link. No normal startup code initializes Wi-Fi or a
network transport.

The hand-authored packet set in `testdata/ble/v1-golden-packets.json` is shared
byte-for-byte with the Swift transport-neutral core; neither implementation
generates its own expected goldens. The shared
`testdata/ble/v1-invalid-required-tag.hex` fixture is rejected identically by C
and Swift.

### Optional full raw capture diagnostics (capability bit 6)

Firmware advertising DeviceInfo capability `0x40` accepts RawCaptureRequest
(type 13) on the existing encrypted Command characteristic and returns
RawCaptureReply (type 14) as a serialized indication on that characteristic.
There are still six GATT characteristics. The setting is per connection, off
at boot and after disconnect or timeout; it is not a radar configuration.

Request tags are operation U8 (1), token U64 (2, read/release only), canonical
byte offset U32 (3, read only), and enabled BOOL (4, set-mode only). Operations
are query 0, set-mode 1, read 2 and release 3. The reply echoes the envelope
sequence and contains operation/status/enabled/token/shot sequence/device
completion time/total bytes/CRC32/offset/chunk/state/format version in tags
1–12, respectively. Read chunks are at most 512 bytes. One request is pending
at a time; the immediately preceding read can be repeated exactly. A wrong
session token or offset never releases a capture. The indication FIFO owns a
complete immutable reply before release/rearm is committed.

`OPRC` format version 1 has a 128-byte little-endian header, then uint16 I,
uint16 Q, and 48-byte SZ records, up to 31,872 bytes total. Every SZ record
contains the signed stored Float32 speed bits and magnitude bits in their
original order. Flags distinguish unavailable values from zero; unused peak
slots are zero. CRC32 is IEEE reflected CRC32 of the entire canonical data.
The data is parsed capture input, not a raw UART text transcript.

The controller owns this single capture after processing. With raw mode on,
reset/rearm is deferred while the phone reads and verifies it. The UART owner
is paused or joined before the capture is reset; timeout, disconnect, cancel,
and conflicting mutating operations all release via that boundary. The idle
and absolute limits are 15 and 300 seconds. Each connection uses a random
64-bit epoch nonce and a monotonic counter for tokens; cross-boot random
collision is extremely unlikely, not mathematically impossible. Identity is
also tied to peer/connection, device sequence, and device completion time.
Failed parser or terminal processing captures are not exported by this mode;
they preserve the existing Failed state and do not automatically rearm.
