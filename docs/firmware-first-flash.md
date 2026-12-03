# First-flash the integrated OPS243 ESP32

Install OPSLaunch **0.1.13 I/Q** on the **integrated ESP32 on the OPS243 Wi-Fi
board** with an ESP32 programming adapter and a USB data cable. The adapter
controls boot mode and reset because the OPS243 has no physical BOOT or RST
buttons. Run Espressif's `esptool.py` on your laptop to write the firmware.
For startup and connection troubleshooting, see [Record ESP32 serial logs](esp32-serial-logging.md).

## Identify the right connection

The photographed OPS243 is **PCB REV D6**. On that board, find the two-row,
ten-pin connector marked `WiFi`. Use the **second row of five under `WiFi`**,
the even-numbered row with `2` and `10` printed at its ends. Use those labels
to orient the plug if you turn the board around. Verify the connector location
and pin labels against your board's revision before connecting.

| OPS243 pin | OPS243 label | Programmer lead |
| ---: | --- | --- |
| 2 | `BOOT0` | 🟦 Blue `IO0` |
| 4 | `RXD` | 🟨 Yellow `TX` |
| 6 | `TXD` | 🟥 Red `RX` |
| 8 | `GND` | ⬛ Black `GND` |
| 10 | `RSTn` | 🟩 Green `EN` |

The colors are from the example programmer harness. Match signal labels if
your colors differ. Connect programmer `TX` to OPS243 `RXD` and programmer
`RX` to OPS243 `TXD`. The separate XMC/JTAG connection is for radar debugging.

![OPS243 Rev D6 overview and close-up. The red box marks the even-numbered WiFi row, with pins 10, 8, 6, 4, and 2 from left to right as pictured.](media/ops243-rev-d6-wifi-header.jpg)

## Power the OPS243

For **PCB Rev C and later**, use a regulated 5–24 V DC supply on the OPS243's
**bottom main connector**. **PCB Rev B uses the OPS243's 5 V USB supply.** The
board is turned sideways in the photo.

| Main connector pin | Board label | Connect to |
| ---: | --- | --- |
| 9 | `5-24V` | `+5-24V` output |
| 10 | `GND` | Power supply ground |

![OPS243 Rev D6 with red boxes around pin 9 for regulated 5–24 V DC within the board's rating and pin 10 for ground.](media/ops243-rev-d6-power-input.jpg)

See [OmniPreSense electrical specifications](https://omnipresense.com/wp-content/uploads/2024/01/OPS243-Product-Brief_004-F.pdf#page=2) and the [header pinout, Figure 5](https://omnipresense.com/wp-content/uploads/2024/06/AN-014-C_UART-and-Arduino-Support.pdf#page=6).

For battery power, use a compatible battery-management board and a regulated
output within the applicable input limit for your board revision. Connect the
battery system only to that supported input. [OmniPreSense battery enclosure](https://omnipresense.com/product/ops243-wifi-enclosure-with-battery-support/)

Use **one board power input at a time**. The programmer's USB cable powers the
programmer and carries serial data. With the programmer connected, the radar
uses its selected power input and shares `GND` through the WiFi harness. Apply
the supply voltage only to the designated power input. The programming signals
are **3.3 V logic**. Do not apply 5 V logic to the WiFi pins.

The OPS243's built-in USB serial interface has been unreliable during
OPSLaunch use. Capture ESP32 logs through the [programmer's USB serial port](esp32-serial-logging.md).

## Official Wi-Fi enclosure files

If the radar is installed in the publisher's battery-supported enclosure, use
the authoritative [OmniPreSense OPS243 enclosure repository](https://github.com/omnipresense/OPS243_enclosure).
Its maintained files include

- [OPS-DS-012-A datasheet](https://github.com/omnipresense/OPS243_enclosure/blob/main/OPS-DS-012-A_OPS243-ENC.pdf)
  for the mechanical details, assembly instructions, and bill of materials.
- [Top enclosure STEP file](https://github.com/omnipresense/OPS243_enclosure/blob/main/OPS243GolfEnclosureTop_WiFi_261011.stp)
  and [bottom enclosure STEP file](https://github.com/omnipresense/OPS243_enclosure/blob/main/OPS243GolfEnclosureBtm_WiFi_261011.stp)
  for the publisher's CAD files.

OmniPreSense recommends ABS or ASA and 100% infill for the top lid. The
enclosure's micro-USB port charges the battery. OPSLaunch receives radar
readings over Bluetooth through the integrated ESP32. For wired ESP32
flashing, connect the programmer to the five-pin `WiFi` row and power the board
as described above. OmniPreSense maintains and distributes the linked design
files.

## Connect the programmer

1. Turn off and unplug the OPS243. Choose one board power arrangement from
   [Power the OPS243](#power-the-ops243), and keep any connected
   Raspberry Pi disconnected during flashing.
2. Fit the adapter to the confirmed five-pin row. The adapter and OPS243 share
   `GND`. On the documented harness the adapter controls `BOOT0` and `RSTn`
   directly, so leave the `PRGM` button released and omit a `BOOT0`-to-ground
   jumper.

   ![Actual programmer harness connected to the OPS243, with a red box around the five contacts on the even-numbered WiFi row.](media/ops243-rev-d6-programmer-connected.jpg)

3. Connect the adapter to your laptop over USB. Identify the new serial port
   before proceeding. On a Mac it usually appears under `/dev/cu.*`. Check the
   cable and adapter driver if no new port appears.
4. Check the wiring, then power the OPS243 using the selected board supply.

On the example programmer, **RST** resets the ESP32 through `EN`/`RSTn`.
Press **RST** with **PRGM** released to restart OPSLaunch. The `IO0`/`BOOT0`
line selects boot mode: the ESP32 enters the serial bootloader when the line
is low at reset. The commands below use the programmer's automatic boot and
reset control. Use your programmer's instructions for its manual **PRGM**
button sequence.

## Verify the firmware package

Obtain the authorized `OPSLaunch-ESP32-IQ-0.1.13.zip` package from the
[project release](https://github.com/JPMarhefka/OPSLaunch/releases) when it is
available. It is for the classic ESP32 target with 4 MB flash and
`OPS_DEVICE_IQ_PROCESSOR=ON`. See the [firmware release guide](firmware-release.md)
for the package layout.

1. Verify the archive against the single authoritative checksum in the
   [release notes](release-notes.md#firmware-checksum):

   ```sh
   shasum -a 256 OPSLaunch-ESP32-IQ-0.1.13.zip
   ```

2. Unzip the package, open a terminal in `firmware-iq-0.1.13`, and verify its
   files. Continue only if every file reports `OK`.

   ```sh
   shasum -a 256 -c SHA256SUMS
   ```

3. Read `firmware-manifest.json`. Confirm the target is `esp32`, the flash
   size is **4 MB**, the version is **0.1.13**, and I/Q processing is enabled.
4. In the same terminal, set the package folder, your ESP-IDF v5.5.4 install
   folder, and the port you identified above. Replace the two example paths
   on the last two lines with yours.

   ```sh
   export OPSLAUNCH_FIRMWARE_ROOT="$PWD"
   export IDF_PATH="$HOME/esp/esp-idf-v5.5.4"
   export OPS_PORT="/dev/cu.usbserial-XXXX"
   ```

## Decide which operation applies

- **First flash:** use this only as a clean install on a blank or explicitly
  approved integrated ESP32. It writes the bootloader, partition table, initial
  OTA metadata, and application image.
- **Application-only update:** use this when the board already runs the
  OPSLaunch 4-MB partition layout and its owner has approved an application
  update. It preserves the bootloader, partition table, NVS, and OTA metadata.

If you cannot establish which state the board is in, stop. Do not erase flash
or use the full-image procedure as a guess. An unknown layout is not permission
to perform a first flash.

## First flash: full image

After checking the package, wiring, and serial port, run Espressif's tool from
your ESP-IDF installation. Use these offsets for the package's verified 4-MB
layout. This is a clean install only on a blank or explicitly approved ESP32.
The `--erase-all` option clears the entire ESP32 flash, including factory
firmware, settings, NVS, and pairings. Before running the command, save any
settings or factory recovery image you need. The command clears the integrated
ESP32 SPI flash only. The separate XMC radar firmware is left alone.

Check the four image hashes against the manifest before running this command.

```sh
source "$IDF_PATH/export.sh" && \
python "$IDF_PATH/components/esptool_py/esptool/esptool.py" \
  --chip esp32 --port "$OPS_PORT" --baud 460800 \
  --before default_reset --after hard_reset write_flash --erase-all --verify \
  --flash_mode dio --flash_freq 40m --flash_size 4MB \
  0x1000 "$OPSLAUNCH_FIRMWARE_ROOT/bootloader/bootloader.bin" \
  0x8000 "$OPSLAUNCH_FIRMWARE_ROOT/partition_table/partition-table.bin" \
  0xf000 "$OPSLAUNCH_FIRMWARE_ROOT/ota_data_initial.bin" \
  0x20000 "$OPSLAUNCH_FIRMWARE_ROOT/opslaunch.bin"
```

For background on ESP32 boot mode and GPIO0 reset behavior, see Espressif's
[Boot Mode Selection](https://docs.espressif.com/projects/esptool/en/latest/esp32/advanced-topics/boot-mode-selection.html).

## Application-only update

For a board that already has the OPSLaunch partition layout, use the
[canonical app-only flashing runbook](esp32-flashing-runbook.md). It performs
the fail-closed `chip_id` and image-hash checks before writing only
`opslaunch.bin` at `0x20000` with the proven guarded harness:
`--before no_reset --after no_reset`, 460800 baud, and `--verify`. Do not copy
a bare historical `esptool` command, erase flash, or substitute a different
reset mode.

The runbook expects these values to come from the same extracted package:

```sh
export OPS_PRODUCT_ROOT="/path/to/OPSLaunch"
export OPS_IDF_PATH="$IDF_PATH"
export OPS_IMAGE="$OPSLAUNCH_FIRMWARE_ROOT/opslaunch.bin"
export OPS_IMAGE_SHA256="<exact opslaunch.bin SHA-256 from the package manifest>"
```

Keep the matching ELF and manifest for diagnostics.

## After installation

1. Power the OPS243 off before disconnecting the programmer. Then return the
   monitor to its normal power arrangement.
2. Open **Device** in OPSLaunch, scan for and select the monitor, and wait for
   it to report ready.
3. Confirm firmware **0.1.13**. Then select the club in **Launch** and use
   **Shots** to review the session.
