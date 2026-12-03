# Known limitations

These limits describe OPSLaunch beta candidate 0.1.115 (117) and its
matching ESP32 I/Q firmware 0.1.13.

- Build 117 keeps flight estimates pending while the app calculates them
  and adds a User Mode support report. In the Dec 2 paired iPhone and OPS243
  check, the radar returned to **Ready** after all 16 capture results with no
  new **Attention** state. An earlier incomplete-capture **Attention** remains
  intermittent, and recovery has only been verified after a hardware restart.
- The app retains and exports the newest 100 complete I/Q/SZ captures, plus
  bounded incomplete records and shot-associated diagnostics. A physical
  >20-shot save/relaunch/export smoke remains an operator check; no claim is
  made from host evidence alone.
- In live use, a no-ball practice swing can occasionally be mistaken for a
  shot and produce a false distance reading.
- The firmware candidate is a classic ESP32 4-MB IQ-processor image for the
  integrated ESP32 on the OPS243 Wi-Fi board at firmware `0.1.13`. The
  authorized wired package, first-flash guide, and guarded application-only
  installation remain available. The iPhone app exposes no OTA UI and the
  beta offers no network firmware-update distribution path.
- The iPhone Release bundle identifier is `com.omnipresense`. External beta
  availability depends on platform processing and review.
- A fresh Release sandbox starts with empty history. No personal shot history
  or capture archive is included in the public source snapshot; this statement
  does not define behavior for upgrading an existing installation.
- The beta includes Warm-Up / Flat Practice, Target Practice / Target Range,
  and Challenge Range. It uses the approved Northeast models and maps with
  refreshed picker images for all three ranges. Authorized OPSLaunch artwork and
  contributions in the audited Northeast package are released under [CC BY
  4.0](../LICENSE-ART.md), with credit to JP Marhefka. Independent upstream
  components retain their own notices and terms. See the [license index](../LICENSES.md).
- Developer Mode is an explicit opt-in in Release and is off by default. It
  exposes radar configuration, diagnostics, validation, raw evidence,
  experimental I/Q controls, fallback estimates, and deterministic test-shot
  replay. Turning it off stops active developer capture/replay state while
  preserving user history and settings. No network firmware-update or
  maintenance credential flow is offered by this beta.
- Launch presents Total first and Carry as the secondary distance under the
  Flight Metrics title and inset. Impact Time remains in Developer diagnostics,
  not the primary Launch grid. In Range, Total, Carry, Club Speed, and the
  chevron remain visible with dashes during processing; the lower bubble shows
  Saving SZ/IQ and progress. Landing follows rollout and Follow holds the
  stopped ball for about one second before returning to the tee. Validation
  photo capture supports portrait and landscape with Take photo, Retake, Use
  photo, and Save reference. The camera stays in landscape when opened from Range.
- User Mode estimates Carry, Total, Apex, and Vertical Launch from the
  selected club and the ESP32’s Support 3 speed result when a compact I/Q
  shot qualifies. The bundled 0.1.13 firmware omits the measured launch-angle
  evidence used by the evidence-based flight path. Spin availability depends
  on the radar’s separate spin result.
- If the radar shows **Attention**, try reconnecting. If that fails, restart
  the radar and connect again. **Device → Share Support Diagnostics** shares
  recent radar events on demand. Raw capture is a Developer Mode option.
- Carry differences with unknown horizontal launch angle/off-centerline
  remain an acknowledged limitation. No physical accuracy claim is made by
  this source snapshot.
- The Nov 30 Toptracer comparison covers one range visit. Its distance and
  flight comparisons use the saved OPSLaunch club-based launch angle and
  fairway rollout model. Three attempts have missing OPSLaunch speed and
  trajectory values, and five saved results have no retained raw archive.
  [Field report](toptracer-comparison-2026-11-30.md) · [Per-shot CSV](toptracer-comparison-2026-11-30.csv)
