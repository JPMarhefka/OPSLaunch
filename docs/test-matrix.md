# Release test matrix

This matrix describes reproducible checks for the 0.1.115 (117) release candidate,
paired with the integrated ESP32 I/Q firmware 0.1.13. Generated logs, bundles, archives, and
hardware exports stay outside the source tree.

Build 117 carries User Mode support diagnostics, the current Flight Metrics
layout, and the current recovery messaging. This matrix keeps source checks,
operator checks, and distribution checks distinct.

This matrix separates reproducible source checks from checks that require
Apple signing, a simulator runtime, or physical hardware. Commands use the
repository root. Keep generated logs, bundles, archives, and hardware exports
outside tracked source.

| Area | Check | Candidate expectation | Evidence |
| --- | --- | --- | --- |
| Host | CMake + CTest | Run from the repository root; report pass/fail counts | Local command output |
| Swift | `swift test --package-path mobile/ios` | Run for build 117 and report total, skipped, pass, and failure counts | Local command output |
| Python | `python3 -m pytest tools/diagnostics/tests` | Run from the repository root; report pass/fail counts | Local command output |
| iOS | Signed or unsigned generic iPhoneOS Release build | Verify bundle metadata `0.1.115 (117)`, `com.omnipresense`, and encryption metadata | Local command output or release receipt |
| iOS UI | Launch, Device, Shots, and Range checks | Verify Launch Flight Metrics and the separate Impact Time diagnostic; validation photo capture, review, and save in portrait and landscape; Range stays in landscape while taking a photo; persistent Range HUD and dashes during processing; Saving SZ/IQ progress; new-session selection on the first durable shot; raw-logging stop evidence; recovery actions; validation and raw-capture retention; and Range camera and terrain safety | Local command output and operator observation |
| Simulator | Candidate Release `.app` build and CLI smoke | Record exact runtime and app path; make no screenshot claim without direct observation | Local command output |
| Firmware | ESP-IDF v5.5.4, classic ESP32 target on the integrated OPS243 Wi-Fi board, `OPS_DEVICE_IQ_PROCESSOR=ON` | Build and record size | Local command output |
| Firmware | ELF/manifest/checksum/source-boundary audit | Verify the checked-in source boundary and checksum manifest | Local command output |
| Hardware field smoke | Paired iPhone/OPS243 run on Dec 2 with the integrated ESP32 | 16 capture results; radar returned to Ready after all results with no new Attention. This does not establish fresh-flash, low-level UART-recovery, or >20 save/relaunch/export coverage. | Release notes and operator record |
| Hardware gates | Fresh firmware flash, clean-install pairing, low-level UART recovery, and >20 save/relaunch/export smoke | Remain operator checks distinct from the paired field smoke. | Operator record |
| Range comparison | Toptracer field comparison | 31 photo-linked attempts and 28 paired readings across two validation sessions | [Comparison report](toptracer-comparison-2026-11-30.md) and [per-shot CSV](toptracer-comparison-2026-11-30.csv) |
| Distribution | Team signing, export, external beta review | Local signed export is verified; external processing/review and tester distribution are tracked separately. | Local release receipt and external distribution record |

## Range comparison record

The Nov 30 comparison paired Toptracer screen photos with shots saved by build
114 and the integrated ESP32 I/Q firmware 0.1.13. The report covers the matching method,
displayed settings, field results, and sample sizes. The per-shot CSV
contains the transcribed readings and OPSLaunch values. [Comparison report](toptracer-comparison-2026-11-30.md) · [Per-shot CSV](toptracer-comparison-2026-11-30.csv)

The Nov 30 Toptracer comparison is the only external field comparison reported
for this beta. OpenFlight attribution and license information remain in the
[license index](../LICENSES.md) and its immutable source tree.

Keep generated logs, SDK configuration, DerivedData, app bundles, and firmware
binaries outside tracked source.
