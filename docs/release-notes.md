# OPSLaunch Beta 0.1.115 (117)

Created by JP Marhefka. This beta connects the iPhone app over Bluetooth to an
OPS243 radar through the integrated ESP32 on the OPS243 Wi-Fi board, using
OPSLaunch firmware 0.1.13.

Build 117 (`0.1.115`) pairs with ESP32 I/Q firmware `0.1.13`. It adds
support diagnostics in User Mode and updates the Flight Metrics display and
recovery messages. In the Dec 2 paired iPhone and OPS243 check, the radar
returned to **Ready** after all 16 capture results with no new **Attention**
state. An earlier incomplete-capture **Attention** remains intermittent, and
recovery has only been verified after a hardware restart.

## In this beta

- **Launch** puts **Total** first, with secondary **Carry**, alongside speed,
  spin, smash factor, and confidence. The **Flight Metrics** card holds the
  same layout during processing and keeps flight estimates pending while the
  phone calculates them. User Mode uses the existing flight model with the
  ESP32’s Support 3 ball-speed result for qualifying compact I/Q shots. Impact
  Time is available in Developer diagnostics.
- **Range** includes Warm-Up / Flat Practice, Target Practice / Target Range,
  and Challenge Range. This beta uses the approved Northeast range models
  and maps with refreshed picker images for all three ranges. Landing follows
  rollout, while Follow holds the stopped ball for about one second before
  returning to the tee.
- Authorized OPSLaunch artwork and contributions in the audited 12-file
  Northeast package are available under [CC BY 4.0](../LICENSE-ART.md), with
  credit to JP Marhefka. Independent upstream components retain their own
  notices and terms. See the [license index](../LICENSES.md).
- **Developer Mode** is available as an opt-in from Settings, off by default.
  It exposes radar configuration, diagnostics, validation evidence, fallback
  estimates, experimental I/Q controls, deterministic test-shot replay, and
  the latest 100 complete I/Q/SZ captures with bounded incomplete evidence.
- **Shots** saves practice history by session. Rename or delete a session
  from the session picker, compare carry in Bag Distances, or export the
  selected shots as CSV.
- **Device** handles local Bluetooth pairing and shows the monitor’s state,
  firmware, protocol version, and signal strength. **Share Support
  Diagnostics** opens the iOS share sheet with recent radar events, shot
  sequence numbers, and failure reasons. If the radar shows **Attention**,
  try reconnecting. If that fails, restart the radar and connect again.
- **Recovery and validation** include
  persistent Range validation controls with shared portrait and landscape
  photo capture (**Take photo**, **Retake**, **Use photo**, and **Save
  reference**), a camera that stays in landscape in Range, new-session selection on the
  first durable shot, explicit evidence when raw logging stops, stale-shot
  masking during live processing or recovery, explicit resync/reconnect
  actions, and Range camera/landing presentation above terrain.
- **Range** keeps the **Total**, **Carry**, **Club Speed**, and chevron HUD
  visible while a shot is processing, showing dashes until values are ready.
  The status bubble shows **Saving SZ/IQ** and raw transfer progress.
- **Integrated ESP32 I/Q firmware** supplies ball and club speed when the
  capture supports those readings. Spin appears when the radar returns a
  usable result. The flight model uses the selected club and estimates
  launch angle, apex, carry, and total distance for qualifying shots.

## Setup

- **iPhone** on iOS 17 or later with beta build **0.1.115 (117)**.
- **Integrated ESP32 on the OPS243 Wi-Fi board** using the classic ESP32 target
  with 4 MB flash and the supplied **0.1.13** firmware image, connected to an
  **OPS243 radar**.
- When a matching firmware distribution is authorized, verify its checksum
  and follow the [first-flash guide](firmware-first-flash.md).

The wired first-flash and application-only installation procedures for the
integrated ESP32 are the supported firmware installation path when an
authorized image is available. The iPhone app does not expose an OTA UI or
network firmware-update path.

[Watch the product demo](product-demo.md) for a recorded iPhone walkthrough.
The Nov 30 comparison paired 31 Toptracer photos with build 114 shots. Of
those, 28 have both monitors' readings. [Field report](toptracer-comparison-2026-11-30.md) · [Per-shot CSV](toptracer-comparison-2026-11-30.csv)

See the [range asset audit](release-asset-audit.md) for the exact
Northeast resources and [known limitations](known-limitations.md) for validation details.

## Firmware checksum

Verify `OPSLaunch-ESP32-IQ-0.1.13.zip` against this SHA-256 before flashing:

```text
255b9cc4cb05e77a047e8382eefa57863bc2055f8321407ab42a41ec4bb44f2a
```

Use the [first-flash guide](firmware-first-flash.md). Report beta issues with
the [beta issue form](https://github.com/JPMarhefka/OPSLaunch/issues/new?template=beta-report.yml).
