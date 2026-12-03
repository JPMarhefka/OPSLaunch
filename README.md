![OPSLaunch, an open-source golf launch monitor with a ball on a tee at the right of a sunset range](docs/media/opslaunch-cover.jpg)

# Build a golf launch monitor for your iPhone

OPSLaunch connects your **OPS243 radar** to an iPhone over Bluetooth through the **integrated ESP32 on the OPS243 Wi-Fi board**. Pick a club, take a swing, and see the speeds the radar picked up. Save the shot to a practice session or follow its modeled flight across a 3D range when enough launch data is available.

[Join the TestFlight beta](#join-the-testflight-beta) · [See a sample shot](docs/product-demo.md) · [Set up the monitor](docs/firmware-first-flash.md) · [Build from source](#build-and-install-from-source)

## Join the TestFlight beta

Open the [OPSLaunch TestFlight invitation](https://testflight.apple.com/join/RymbjVXg) on an iPhone running iOS 17 or later. Install TestFlight if prompted, then tap **Accept** and **Install** to get OPSLaunch.

For beta access questions, [email JP Marhefka](mailto:contact@jpmarhefka.com?subject=OPSLaunch%20TestFlight%20beta).

## From swing to saved shot

1. **Capture the swing.** The radar sends its signal to the integrated ESP32 over a serial connection. The paired I/Q firmware processes the return and sends the available ball speed, club speed, smash factor, and spin estimate to the phone.
2. **Read the distance.** On Launch, **Total** is the large yardage and **Carry** is the smaller reading. Carry ends at first ground contact. Total includes bounce and rollout. Both are estimates. A shot can have speed readings even when its launch data is insufficient to model a flight.
3. **Review your session.** Open **Shots** to compare results by club, correct a club assignment, or export selected shots as CSV. Use **Bag Distances** to see the gaps between clubs.

<p align="center">
  <img src="docs/media/launch-readout-116.gif" alt="A real 7-iron shot on iPhone goes from Ready through Processing to Flight Metrics with 187.2 yards total and 165.2 yards carry." width="350">
</p>
<p align="center">A 7-iron shot recorded on an iPhone. OPSLaunch estimates <strong>187.2 yd total</strong> and <strong>165.2 yd carry</strong>.</p>

**Apex** is the modeled peak height. **Vertical Launch** is the estimated starting angle. Both can vary from shot to shot.

## Pick a range

| Warm-Up | Target Practice | Challenge Range |
| --- | --- | --- |
| ![Flat driving range with distance markers](docs/media/range-warm-up.jpg) | ![Target greens guarded by bunkers](docs/media/range-target-practice.jpg) | ![A green surrounded by water on the Challenge Range](docs/media/range-challenge.jpg) |
| Practice on an open, flat field. | Choose a green and work on approach shots. | See how the landing surface changes the rollout. |

The surrounding woods were added for these renders.

Open the full-screen **Range View** from Launch to choose a scene and camera. To try a modeled shot before connecting a monitor, turn on **Developer Mode** in Settings and tap **Test Shot** in Range Controls.

## Set up the hardware

Use the **integrated ESP32 on the OPS243 Wi-Fi board** (classic ESP32, 4 MB flash) with OPSLaunch **0.1.13 I/Q** firmware. The bottom header accepts a regulated 5–24 V DC supply within your board's rating. The USB port accepts 5 V. For a wired install, connect an ESP32 programming adapter to the five-pin `WiFi` row. Once the firmware is installed, open **Device** in OPSLaunch, select the monitor, and wait for **Ready**.

[Power the OPS243](docs/firmware-first-flash.md#power-the-ops243) · [Flash the firmware](docs/firmware-first-flash.md) · [Record ESP32 serial logs](docs/esp32-serial-logging.md)

<p align="center">
  <img src="docs/media/ops243-enclosure-gallery.jpg" alt="Assembled black OPS243 enclosure on a tripod at left. At right, the battery and power board are above the mounted green radar board." width="646">
</p>
<p align="center">The 3D-printed enclosure on its tripod, with the battery compartment above the mounted radar board at right.</p>

See [Official Wi-Fi enclosure files](docs/firmware-first-flash.md#official-wi-fi-enclosure-files)
for the publisher's datasheet and STEP files, plus the charging and programming
notes for this enclosure.

To build the I/Q firmware from source, use ESP-IDF v5.5.4 and run these commands from the repository root.

```sh
source "$IDF_PATH/export.sh"
idf.py -B build/iq -DOPS_DEVICE_IQ_PROCESSOR=ON set-target esp32
idf.py -B build/iq -DOPS_DEVICE_IQ_PROCESSOR=ON build
```

[Verify a firmware package](docs/firmware-release.md)

## Build and install from source

To build and install from source, open `mobile/ios/OPSLaunchApp.xcodeproj` in Xcode, select the **OPSLaunch** scheme, set your development team for device signing, connect an iPhone running iOS 17 or later, select that connected iPhone as the run destination, and choose **Product → Run**.

Use **Device → Share Support Diagnostics** to share recent radar events when reporting a problem. Developer Mode adds raw I/Q recording, reference photos for validation sessions, and deterministic Test Shot replay.

[Release notes](docs/release-notes.md) · [Verification and tests](TESTING.md) · [Nov 30 Toptracer field report](docs/toptracer-comparison-2026-11-30.md) · [Known limitations](docs/known-limitations.md) · [Report a beta issue](https://github.com/JPMarhefka/OPSLaunch/issues/new?template=beta-report.yml)

## Credits and licenses

Created by **JP Marhefka**. OPSLaunch software uses AGPL-3.0-or-later. The project’s contributions to the audited Northeast range artwork use CC BY 4.0 with credit to JP Marhefka. The license index includes the OpenFlight attribution and applicable third-party notices.

[License index](LICENSES.md) · [Range artwork](LICENSE-ART.md) · [Source provenance](docs/source-provenance.md)
