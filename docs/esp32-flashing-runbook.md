# ESP32 app-only flashing runbook

This is the canonical reference for the proven OPSLaunch ESP32 app-only
upload path. It updates only the application partition: bootloader, partition
table, NVS, and OTA metadata are preserved.

## Preconditions and harness

Use the integrated ESP32 on the OPS243 Wi-Fi board with the adapter port
assigned to this adapter instance. The proven preflight below retains the
validated classic ESP32 chip signatures, including `ESP32-D0WD`:

```zsh
opslaunch_app_upload() {
  emulate -L zsh
  setopt localoptions pipefail

  local product_root="${OPS_PRODUCT_ROOT:-$PWD}"
  local idf_path="${OPS_IDF_PATH:-$HOME/esp/esp-idf-v5.5.4}"
  local port="${OPS_PORT:-/dev/cu.usbserial-XXXX}"
  local image="${OPS_IMAGE:-$product_root-release-artifacts/firmware/opslaunch-iq.bin}"
  local image_sha256="${OPS_IMAGE_SHA256:?Set OPS_IMAGE_SHA256 from the release manifest}"
  local image_build_dir esptool output idf_version signature
  local -a required_signatures

  [[ "$image" == /* ]] || image="$product_root/$image"
  image_build_dir="${image:h}"
  esptool="$idf_path/components/esptool_py/esptool/esptool.py"
  required_signatures=(
    'Chip is ESP32-D0WD'
    'Stub running'
    'Staying in bootloader.'
  )

  # Export these only after their defaults are resolved so the monitor command
  # can use the exact image/build selected by this invocation.
  export OPS_PRODUCT_ROOT="$product_root"
  export OPS_IDF_PATH="$idf_path"
  export OPS_PORT="$port"
  export OPS_IMAGE="$image"
  export OPS_BUILD_DIR="$image_build_dir"
  export OPS_IMAGE_SHA256="$image_sha256"

  if [[ ! -d "$product_root" ]] || ! cd "$product_root"; then
    print -u2 -- "OPS upload: product root is unavailable: $product_root"
    return 1
  fi
  if [[ ! -d "$idf_path" ]] || [[ ! -f "$idf_path/export.sh" ]]; then
    print -u2 -- "OPS upload: ESP-IDF export is unavailable: $idf_path/export.sh"
    return 1
  fi
  export IDF_PATH="$idf_path"
  if ! source "$IDF_PATH/export.sh" >/dev/null 2>&1; then
    print -u2 -- "OPS upload: ESP-IDF export failed"
    return 1
  fi
  if ! command -v python >/dev/null 2>&1; then
    print -u2 -- "OPS upload: python is unavailable"
    return 1
  fi
  if ! command -v idf.py >/dev/null 2>&1; then
    print -u2 -- "OPS upload: idf.py is unavailable"
    return 1
  fi
  if ! command -v shasum >/dev/null 2>&1; then
    print -u2 -- "OPS upload: shasum is unavailable"
    return 1
  fi
  if ! output="$(idf.py --version 2>&1)"; then
    print -u2 -- "OPS upload: idf.py --version failed"
    print -u2 -- "$output"
    return 1
  fi
  idf_version="$output"
  if [[ "$idf_version" != 'ESP-IDF v5.5.4' ]]; then
    print -u2 -- "OPS upload: expected exact ESP-IDF v5.5.4, got: $idf_version"
    return 1
  fi
  print -r -- "$idf_version"
  if [[ ! -f "$esptool" ]]; then
    print -u2 -- "OPS upload: esptool.py is unavailable: $esptool"
    return 1
  fi
  if ! python "$esptool" --help >/dev/null 2>&1; then
    print -u2 -- "OPS upload: esptool.py --help failed"
    return 1
  fi
  if [[ ! -f "$image" ]]; then
    print -u2 -- "OPS upload: image is unavailable: $image"
    return 1
  fi
  if ! output="$(printf '%s  %s\n' "$OPS_IMAGE_SHA256" "$OPS_IMAGE" | shasum -a 256 -c - 2>&1)"; then
    print -u2 -- "$output"
    print -u2 -- "OPS upload: image SHA-256 check failed"
    return 1
  fi
  print -r -- "$output"

  if ! output="$(python "$esptool" --chip esp32 --port "$OPS_PORT" --before default_reset --after no_reset chip_id 2>&1)"; then
    print -u2 -- "$output"
    print -u2 -- "OPS upload: chip_id failed; write_flash was not attempted"
    return 1
  fi
  print -r -- "$output"
  for signature in "${required_signatures[@]}"; do
    if [[ "$output" != *"$signature"* ]]; then
      print -u2 -- "OPS upload: missing chip_id signature: $signature"
      print -u2 -- "OPS upload: write_flash was not attempted"
      return 1
    fi
  done

  if ! python "$esptool" --chip esp32 --port "$OPS_PORT" --baud 460800 --before no_reset --after no_reset write_flash --flash_mode dio --flash_freq 40m --flash_size 4MB --verify 0x20000 "$OPS_IMAGE"; then
    print -u2 -- "OPS upload: write_flash failed"
    return 1
  fi
  return 0
}

opslaunch_app_upload
```

The Raspberry Pi is disconnected and the OPS board uses isolated power. Tie
adapter and OPS grounds together. Restore the original proven harness,
including target BOOT0 to adapter IO0 control. Do not add a direct BOOT0-ground
jumper and do not hold PROG for the canonical path.

Keep the commands parameterized. For the current beta, use the image and
SHA-256 from the same [firmware release package](firmware-release.md) and its
current manifest; no historical hardware image or hash is authoritative.

## Preflight and app-only write

Run `opslaunch_app_upload` once. Its only write path is fail-closed: it checks
the exact ESP-IDF version, esptool help, image existence and SHA-256, then
captures/displays `chip_id` and requires `Chip is ESP32-D0WD`, `Stub running`,
and `Staying in bootloader.` before issuing the immediate verified app-only
write at 460800 baud with `--before no_reset --after no_reset`, DIO, 40m, 4MB,
and offset `0x20000`. A failed check returns from the function and never runs
the write; it does not close the interactive shell. Do not copy a bare
esptool command from an older session. Do not use `--connect-attempts 0`; it
can connect indefinitely. Never erase flash, and never use
`--before default_reset` for the app-only write: on this harness that produced
`Wrong boot mode detected (0x13)`.

## Boot and monitor

After a verified write, normal boot is a single **RST**. For the optional
post-write console capture, follow the [ESP32 serial logging guide's ESP-IDF
monitor section](esp32-serial-logging.md#optional-esp-idf-monitor-after-a-verified-app-only-write).
No timed PROG/RST sequence is part of this workflow.

## Compact troubleshooting tree

1. **Preflight accepted?** Continue directly to the app-only write. If not,
   stop and do not repeat arbitrary button or jumper permutations.
2. **`Wrong boot mode detected (0x13)` or a passive reset capture shows
   `boot:0x13`?** Treat this as GPIO0 high. Verify the original BOOT0-to-IO0
   control wiring, common ground, isolated OPS power, disconnected Raspberry
   Pi, and that PROG is not being relied on. There is no direct BOOT0-ground
   jumper in the canonical path.
3. **No chip signature / no RX?** Confirm the port exists and is unowned, then
   make a passive 115200 reset capture to distinguish no RX from `boot:0x13`:

   ```zsh
   [[ -e "$OPS_PORT" ]] || print -u2 "missing serial port: $OPS_PORT"
   lsof "$OPS_PORT" || true
   ```

   Then close any monitor. With PROG released and BOOT0 normal, start this
   passive diagnostic capture, tap RST once, and inspect the ROM `boot:` line.
   Follow the [ESP32 serial logging guide's pySerial capture instructions](esp32-serial-logging.md#command-line-capture-with-pyserial)
   for the terminal command and exit procedure, then close the monitor before
   running esptool. This diagnostic is not part of the canonical upload after
   a successful preflight. A prior passive capture proved RX, reset, and power
   were good; the `0x13` result meant GPIO0 was high. Do not hold PROG or
   invent a timed reset sequence while this decision is unresolved.
4. **Image hash or write verification fails?** Stop. Recheck the image path,
   SHA-256, stable power/ground, and port ownership. Do not erase flash or
   retry with a different reset mode.

The canonical session is therefore: accepted `chip_id` preflight → immediate
`write_flash --before no_reset --after no_reset` at 460800 → one normal RST →
monitor. This sequence preserves the existing bootloader, partition table,
NVS, and OTA metadata.
