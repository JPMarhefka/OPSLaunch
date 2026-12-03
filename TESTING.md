# OPSLaunch beta test matrix (release candidate 0.1.115 (117))

This file records reproducible local checks. A passing software check is not a
real-device, signed-distribution, or App Store validation.

| Area | Command or evidence | Status recorded for this snapshot |
| --- | --- | --- |
| Host C/CTest | `cmake -S host_tests -B build/host-tests -G Ninja`, build, and `ctest --test-dir build/host-tests --output-on-failure` | See `docs/test-matrix.md` |
| Swift package | `swift test --package-path mobile/ios` | See `docs/test-matrix.md` |
| iOS Release compile | `xcodebuild -project mobile/ios/OPSLaunchApp.xcodeproj -scheme OPSLaunch -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | Unsigned software check only |
| iOS Simulator | Release-candidate `.app` path and simulator runtime | Record exact path; no screenshot or UI claim without observing the candidate |
| ESP32 default | ESP-IDF v5.5.4 target build, size, source-boundary check | See `docs/test-matrix.md` |
| ESP32 device/I/Q | Same checks with `-DOPS_DEVICE_IQ_PROCESSOR=ON` | Release candidate variant |
| Hardware field smoke | Paired iPhone/OPS243 run on Dec 2 | 16 capture results; radar returned to Ready after all results with no new Attention. This does not cover every low-level recovery branch or a fresh flash. See `docs/release-notes.md`. |
| Hardware gates | Fresh firmware flash, clean-install BLE pairing, low-level UART recovery, and >20 save/relaunch/export smoke | Not claimed by this source snapshot; keep distinct from the paired field smoke above. |
| Range comparison | Toptracer field comparison | 31 photo-linked attempts with 28 paired readings. [Field report](docs/toptracer-comparison-2026-11-30.md) · [Per-shot CSV](docs/toptracer-comparison-2026-11-30.csv) |
| Distribution | Signed archive/export, provisioning, external beta review | Local signed export is verified; external processing/review and tester distribution are tracked separately. |

Logs and generated binaries belong outside tracked source. Keep a checksum
manifest next to any firmware bundle and identify the source checkpoint,
target, processor variant, and ESP-IDF version.

The host tests use generated protocol frames and deterministic algorithm
fixtures. Diagnostics tests also use short, de-identified log excerpts.
Personal shot archives and raw UART field captures stay outside the release
tree. The [test matrix](docs/test-matrix.md#range-comparison-record) records
the deidentified reference-monitor comparison and its scope limits.
