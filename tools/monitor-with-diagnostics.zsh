#!/bin/zsh
# User-operated v18 monitor that finalizes an offline diagnostics bundle after
# the monitor child has closed its log. It never flashes or rewrites firmware.

opslaunch_resolve_port() {
  emulate -L zsh
  setopt localoptions nullglob

  local selected
  local candidate
  local -a candidates

  if (( ${+OPS_PORT} )); then
    selected="$OPS_PORT"
  else
    candidates=(
      /dev/cu.usbserial*(N)
      /dev/cu.usbmodem*(N)
      /dev/cu.wchusbserial*(N)
      /dev/cu.SLAB_USBtoUART*(N)
    )
    if (( ${#candidates} == 0 )); then
      print -u2 -- "OPS diagnostics monitor: no supported /dev/cu callout port found; set OPS_PORT explicitly"
      return 1
    fi
    if (( ${#candidates} > 1 )); then
      print -u2 -- "OPS diagnostics monitor: multiple supported /dev/cu callout ports found; set OPS_PORT explicitly:"
      for candidate in "${candidates[@]}"; do
        print -u2 -- "  $candidate"
      done
      return 1
    fi
    selected="${candidates[1]}"
  fi

  if [[ "$selected" != /dev/cu.* ]] || [[ "$selected" == /dev/cu. ]]; then
    print -u2 -- "OPS diagnostics monitor: OPS_PORT must be a /dev/cu.* callout device: ${selected:-<empty>}"
    return 1
  fi
  if [[ ! -c "$selected" ]]; then
    print -u2 -- "OPS diagnostics monitor: selected OPS_PORT is not an available character device: $selected"
    return 1
  fi

  export OPS_PORT="$selected"
  print -r -- "OPS diagnostics monitor: selected port: $OPS_PORT"
}

opslaunch_unique_run_dir() {
  emulate -L zsh
  local root="$1"
  local label="$2"
  local timestamp="${OPS_RUN_TIMESTAMP:-$(date +%Y%m%d-%H%M%S)}"
  local candidate="$root/${timestamp}-${label}"
  local suffix=2
  if [[ -z "$timestamp" || -z "$label" || "$timestamp" == */* || "$label" == */* ]]; then
    print -u2 -- "OPS diagnostics monitor: run timestamp and label must be non-empty path components"
    return 1
  fi
  if ! mkdir -p "$root"; then
    print -u2 -- "OPS diagnostics monitor: cannot create run root: $root"
    return 1
  fi
  while true; do
    if mkdir "$candidate" 2>/dev/null; then
      print -r -- "$candidate"
      return 0
    fi
    if [[ ! -e "$candidate" && ! -L "$candidate" ]]; then
      print -u2 -- "OPS diagnostics monitor: cannot create run directory: $candidate"
      return 1
    fi
    candidate="$root/${timestamp}-${label}-${suffix}"
    (( suffix++ ))
  done
}

opslaunch_v18_diagnostics_monitor() {
  emulate -L zsh
  setopt localoptions pipefail

  if ! opslaunch_resolve_port; then
    return 1
  fi

  local product_root="${OPS_PRODUCT_ROOT:-$PWD}"
  local idf_path="${OPS_IDF_PATH:-$HOME/esp/esp-idf-v5.5.4}"
  local build_dir="${OPS_BUILD_DIR:-$product_root/.build/firmware}"
  local run_label="${OPS_RUN_LABEL:-v18-diagnostics}"
  local run_root="${OPS_RUN_ROOT:-$product_root/test-logs/hardware}"
  local python_bin="${OPS_PYTHON:-python3}"
  local run_dir
  run_dir="$(opslaunch_unique_run_dir "$run_root" "$run_label")" || return 1
  local monitor_path="$run_dir/monitor.txt"
  local diagnostics_dir="$run_dir/diagnostics"
  local monitor_status=0
  local analysis_status=0

  export IDF_PATH="$idf_path"
  if ! source "$IDF_PATH/export.sh"; then
    print -u2 -- "OPS diagnostics monitor: IDF export failed: $IDF_PATH/export.sh"
    return 1
  fi
  if ! cd "$product_root"; then
    print -u2 -- "OPS diagnostics monitor: product root is not readable: $product_root"
    return 1
  fi

  print -r -- "Monitor log: $monitor_path"
  print -r -- "Stop the monitor with Ctrl+] when the user-owned capture is complete."
  script -q "$monitor_path" idf.py -B "$build_dir" -p "$OPS_PORT" monitor || monitor_status=$?

  # The script child has exited and closed monitor.txt before analysis begins.
  "$python_bin" -m tools.diagnostics bundle \
      --monitor "$monitor_path" --output-dir "$diagnostics_dir" || analysis_status=$?
  print -r -- "Diagnostics manifest: $diagnostics_dir/manifest.json"
  print -r -- "Diagnostics index: $diagnostics_dir/index.html"
  if (( monitor_status != 0 )); then
    print -u2 -- "OPS diagnostics monitor: monitor exited with status $monitor_status"
    return "$monitor_status"
  fi
  if (( analysis_status != 0 )); then
    print -u2 -- "OPS diagnostics monitor: diagnostics analysis exited with status $analysis_status"
    return "$analysis_status"
  fi
  return 0
}

if [[ "$ZSH_EVAL_CONTEXT" == toplevel* ]]; then
  opslaunch_v18_diagnostics_monitor
fi
