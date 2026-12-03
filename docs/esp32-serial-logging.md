# Record ESP32 serial logs

Use the programmer's USB serial port to watch startup and Bluetooth connection
logs from the integrated ESP32 on the OPS243 Wi-Fi board. The ESP32 console
runs on UART0 at **115200 baud, 8 data bits, no parity, 1 stop bit (8N1)**, with
hardware and software flow control off. The radar's own USB port can supply
power while the programmer carries the ESP32 console data.

## Connect and capture

1. With the OPS243 powered off, attach the programmer to the even-numbered
   `WiFi` row. Programmer `RX` receives the ESP32's `TXD`, and both share
   `GND`. Use an adapter with 3.3 V logic. [Programmer wiring and board power](firmware-first-flash.md)
2. Plug the programmer into the computer with a USB data cable. Find the port
   that appeared when you connected it. On macOS, look for the new
   `/dev/cu.*` device. On Windows, look in Device Manager under **Ports (COM & LPT)**.
3. Power the radar using one of the methods in the wiring guide. Close esptool
   and other programs using the programmer's port. Open it in a serial
   terminal at **115200 8N1** with flow control off. Start the terminal's
   log capture.
4. To record startup, leave **PRGM** released and tap the programmer's **RST**
   button once. Reconnect from **Device** in OPSLaunch after the radar starts.
   To record a problem during an active session, leave the app connected and
   reproduce the problem. Some adapters briefly pulse the reset lines when
   the port opens. If that happens, reconnect the app before recording.

The console prints logs automatically. For radar/XMC data or API commands, see
the separate [radar-side diagnostics guide](host-diagnostics.md).

## Command-line capture with pySerial

With pySerial installed, run `python -m serial.tools.list_ports` to identify
the programmer. Substitute its port in one of these examples. The commands
request deasserted DTR and RTS and write the output to `opslaunch-esp32.log`.
[pySerial terminal documentation](https://pyserial.readthedocs.io/en/latest/tools.html#serial-tools-miniterm)

**macOS**

```sh
python3 -m serial.tools.miniterm --raw --dtr 0 --rts 0 /dev/cu.usbserial-XXXX 115200 | tee opslaunch-esp32.log
```

**Windows PowerShell**

```powershell
py -m serial.tools.miniterm --raw --dtr 0 --rts 0 COM5 115200 | Tee-Object -FilePath opslaunch-esp32.log
```

Leave the terminal open to receive logs. Press **Ctrl+]** to exit miniterm and
release the port before flashing. For a blank console, check the port, board
power, shared ground, and the programmer's `RX` connection to the ESP32's
`TXD`. Review the relevant excerpt for device identifiers before posting it
publicly.

## Optional ESP-IDF monitor after a verified app-only write

After a verified app-only write, ESP-IDF Monitor can reset the board once and
capture the first boot lines. Leave **PRGM** released. Run the command from the
matching source checkout with the ESP-IDF environment active, `OPS_BUILD_DIR`
set to the matching ESP-IDF build directory, and `OPS_PORT` set to the programmer port.

```zsh
idf.py -B "$OPS_BUILD_DIR" -p "$OPS_PORT" monitor
```

The monitor should show OPSLaunch startup and Bluetooth activity. Press
**Ctrl+]** to exit. If you already pressed **RST**, use the following command
to attach after startup. The first boot lines may have already passed.

```zsh
idf.py -B "$OPS_BUILD_DIR" -p "$OPS_PORT" monitor --no-reset
```

[Wired flashing guide](firmware-first-flash.md) · [App-only flashing runbook](esp32-flashing-runbook.md#boot-and-monitor)
