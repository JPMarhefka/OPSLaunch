"""Create a portable, evidence-preserving host diagnostics bundle."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import html
import json
import math
import os
from pathlib import Path
import re
import stat
from typing import Any, Iterable

from .json_stream import extract_json_objects
from .reliability import analyze_monitor, render_report
from .sz import load_sz, render_viewer


TOOL_ID = "opslaunch-host-diagnostics"
SCHEMA = 1
DEFAULT_MAX_BYTES = 32 * 1024 * 1024
_APP_VERSION = re.compile(r"\bApp version:\s*([^\s]+)", re.I)
_ELF_HASH = re.compile(r"\bELF file SHA256:\s*([0-9a-fA-F]+)", re.I)
_UART = re.compile(r"\bUART(\d+)\s+TX=(\d+)\s+RX=(\d+)\s+baud=(\d+)", re.I)
_PROBE = re.compile(r"\bprobe\s+baud=(\d+)", re.I)
_RECOVERY = re.compile(r"\buart-recovery\s+result=([^\s]+).*?\bbaud=(\d+)", re.I)
_ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
_PROCESSING_FAILURE = re.compile(r"\bprocessing\s*(?:\[\s*(?:failed|failure)\s*\]|(?:failed|failure)\b)", re.I)
_KNOWN_SETTINGS = (
    "trigger_direction", "trigger_magnitude_threshold", "trigger_velocity_threshold_mph",
    "effective_trigger_configuration", "processing_enabled",
)
_KNOWN_METADATA = (
    "esp_app_version", "esp_elf_hash", "uart_active_baud", "uart_probe_baud",
    "uart_recovery_baud", "uart_recovery_failure", "sensor_version", "sensor_uart_baud", "sz_unit",
    *_KNOWN_SETTINGS,
)


def _sanitize_derived(value: Any, warnings: list[str], *, path: str) -> tuple[Any, bool]:
    """Make parsed evidence safe for derived JSON without changing raw copies.

    ``json.loads`` intentionally accepts JavaScript's non-standard NaN and
    Infinity constants.  Those values are retained in the byte-for-byte input
    copy, but must never leak into a published manifest or report.  Returning
    a null plus an invalid flag keeps the distinction visible to callers.
    """
    if isinstance(value, float) and not math.isfinite(value):
        warnings.append(f"non-finite phone value at {path}; retained as unknown/unobservable")
        return None, True
    if isinstance(value, dict):
        invalid = False
        cleaned: dict[Any, Any] = {}
        for key, item in value.items():
            clean, item_invalid = _sanitize_derived(item, warnings, path=f"{path}.{key}")
            cleaned[key] = clean
            invalid = invalid or item_invalid
        return cleaned, invalid
    if isinstance(value, list):
        invalid = False
        cleaned_list = []
        for index, item in enumerate(value):
            clean, item_invalid = _sanitize_derived(item, warnings, path=f"{path}[{index}]")
            cleaned_list.append(clean)
            invalid = invalid or item_invalid
        return cleaned_list, invalid
    return value, False


def _known_json_value(value: Any) -> bool:
    if value is None:
        return False
    if isinstance(value, float):
        return math.isfinite(value)
    if isinstance(value, dict):
        return all(_known_json_value(item) for item in value.values())
    if isinstance(value, list):
        return all(_known_json_value(item) for item in value)
    return True


@dataclass(frozen=True)
class Snapshot:
    input_id: str
    role: str
    index: int
    original_path: Path
    bundle_path: str
    data: bytes
    sha256: str

    @property
    def size_bytes(self) -> int:
        return len(self.data)


def _regular(path: Path, label: str) -> os.stat_result:
    if path.is_symlink():
        raise ValueError(f"{label} must be a regular file, not a symlink: {path}")
    try:
        info = path.stat()
    except OSError as exc:
        raise ValueError(f"{label} is not readable: {path}: {exc}") from exc
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"{label} must be a regular file: {path}")
    return info


def _snapshot(path: Path, maximum: int, label: str) -> bytes:
    if maximum <= 0:
        raise ValueError("--max-bytes must be positive")
    before = _regular(path, label)
    try:
        with path.open("rb") as stream:
            fd_before = os.fstat(stream.fileno())
            data = stream.read(maximum + 1)
            fd_after = os.fstat(stream.fileno())
    except OSError as exc:
        raise ValueError(f"unable to read {label} {path}: {exc}") from exc
    if len(data) > maximum:
        raise ValueError(f"{label} exceeds --max-bytes ({maximum}): {path}")
    if (before.st_dev != fd_before.st_dev or before.st_ino != fd_before.st_ino
            or before.st_size != fd_before.st_size or before.st_mtime_ns != fd_before.st_mtime_ns
            or fd_before.st_dev != fd_after.st_dev or fd_before.st_ino != fd_after.st_ino
            or fd_before.st_size != fd_after.st_size or fd_before.st_mtime_ns != fd_after.st_mtime_ns
            or len(data) != fd_after.st_size):
        raise ValueError(f"{label} changed while being snapshotted; stop the writer and retry: {path}")
    return data


def _safe_suffix(path: Path) -> str:
    suffix = path.suffix.lower()
    return suffix if suffix and re.fullmatch(r"\.[a-z0-9]{1,8}", suffix) else ".bin"


def _observe(observations: list[dict[str, Any]], seen: set[tuple[Any, ...]], *, input_id: str,
             bundle_path: str, line: int, context: str, key: str, value: Any,
             warnings: list[str] | None = None) -> None:
    if value is None:
        stored_value: Any = "unknown (null)"
    else:
        derived_warnings = warnings if warnings is not None else []
        stored_value, invalid = _sanitize_derived(value, derived_warnings,
                                                  path=f"{bundle_path}:{line}:{key}")
        if invalid and warnings is None:
            # This branch is defensive: metadata callers normally pass the
            # warning sink, but never let non-finite values enter observations.
            stored_value = "unknown (non-finite)"
    marker_value = json.dumps(stored_value, ensure_ascii=True, sort_keys=True, separators=(",", ":"))
    marker = (input_id, line, context, key, marker_value)
    if marker in seen:
        return
    seen.add(marker)
    observations.append({"source": input_id, "path": bundle_path, "line": line,
                         "context": context, "key": key, "value": stored_value})


def collect_metadata(snapshots: Iterable[Snapshot]) -> dict[str, Any]:
    observations: list[dict[str, Any]] = []
    seen: set[tuple[Any, ...]] = set()
    warnings: list[str] = []
    present: set[str] = set()
    for snapshot in snapshots:
        text = snapshot.data.decode("utf-8", errors="replace")
        for line_number, original in enumerate(text.split("\n"), 1):
            line = _ANSI.sub("", original).rstrip("\r")
            match = _APP_VERSION.search(line)
            if match:
                app_version = match.group(1)
                known_version = app_version.lower() not in {"null", "unknown", "notavailable", "n/a"}
                if known_version:
                    present.add("esp_app_version")
                else:
                    warnings.append(f"unknown ESP app version at {snapshot.bundle_path}:{line_number}")
                _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                         line=line_number, context="monitor app initialization", key="esp_app_version",
                         value=app_version if known_version else None)
            match = _ELF_HASH.search(line)
            if match:
                present.add("esp_elf_hash")
                value = match.group(1)
                scope = "full" if len(value) == 64 else "prefix"
                _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                         line=line_number, context=f"monitor ELF report ({scope} hash)", key="esp_elf_hash",
                         value=value)
            match = _UART.search(line)
            if match:
                present.add("uart_active_baud")
                _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                         line=line_number, context=f"active UART{match.group(1)} TX={match.group(2)} RX={match.group(3)}",
                         key="uart_active_baud", value=match.group(4))
            match = _PROBE.search(line)
            if match:
                present.add("uart_probe_baud")
                _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                         line=line_number, context="probe only; not active UART configuration",
                         key="uart_probe_baud", value=match.group(1))
            match = _RECOVERY.search(line)
            if match:
                if match.group(1) == "1":
                    present.add("uart_recovery_baud")
                    _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                             line=line_number, context="UART recovery succeeded (result=1)",
                             key="uart_recovery_baud", value=match.group(2))
                else:
                    present.add("uart_recovery_failure")
                    _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                             line=line_number, context=f"UART recovery failed (result={match.group(1)})",
                             key="uart_recovery_failure",
                             value={"result": match.group(1), "baud": int(match.group(2))})
        if snapshot.role not in ("monitor", "sz"):
            continue
        try:
            records = list(extract_json_objects(snapshot.data, source=snapshot.bundle_path, max_objects=10_000))
            warnings.extend(extract_json_objects.warnings)  # type: ignore[attr-defined]
        except (UnicodeError, ValueError) as exc:
            warnings.append(f"metadata JSON scan failed for {snapshot.bundle_path}: {exc}")
            records = []
        for record in records:
            value = record.value
            if "UartBaudRate" in value:
                if _known_json_value(value.get("UartBaudRate")):
                    present.add("sensor_uart_baud")
                _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                         line=record.line, context="sensor JSON", key="sensor_uart_baud",
                         value=value.get("UartBaudRate"), warnings=warnings)
            if "Version" in value:
                if _known_json_value(value.get("Version")):
                    present.add("sensor_version")
                _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                         line=record.line, context="sensor JSON", key="sensor_version", value=value.get("Version"),
                         warnings=warnings)
            if "unit" in value:
                if _known_json_value(value.get("unit")):
                    present.add("sz_unit")
                _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                         line=record.line, context="SZ JSON record", key="sz_unit", value=value.get("unit"),
                         warnings=warnings)
            for key in _KNOWN_SETTINGS:
                if key in value:
                    if _known_json_value(value[key]):
                        present.add(key)
                    _observe(observations, seen, input_id=snapshot.input_id, bundle_path=snapshot.bundle_path,
                             line=record.line, context="observed JSON setting", key=key, value=value[key],
                             warnings=warnings)
    unknown = [key for key in _KNOWN_METADATA if key not in present]
    return {"observations": observations, "unknown_categories": unknown, "warnings": warnings}


_PHONE_DEVICE_INFO_KEYS = (
    "model", "esp_firmware", "xmc_firmware", "advertised_protocol",
    "advertised_capabilities", "advertised_stable_identifier",
    "core_bluetooth_identifier",
)
_PHONE_VALUE_KEYS = ("threshold_tenths_mph", "magnitude", "power_reduction")
_PHONE_CONFIRMATION_KEYS = ("applied_revision", "pending_revision", "values")
_PHONE_PROPOSAL_KEYS = ("expected_revision", "proposed_revision", "values")
_PHONE_ACK_KEYS = (
    "receipt_timestamp_us", "envelope_sequence", "status", "status_description",
    "applied_revision", "pending_revision", "values", "request_operation",
    "application_outcome", "connection_id",
)


def _phone_mapping(value: Any, allowed: tuple[str, ...], warnings: list[str], path: str) -> dict[str, Any] | None:
    if not isinstance(value, dict):
        warnings.append(f"invalid phone diagnostics object at {path}; retained as unknown")
        return None
    return {key: value[key] for key in allowed if key in value}


def _phone_string_fields(source: dict[str, Any], keys: tuple[str, ...],
                         warnings: list[str], path: str) -> dict[str, Any]:
    projected: dict[str, Any] = {}
    for key in keys:
        if key not in source:
            continue
        value = source[key]
        if isinstance(value, str) and value:
            projected[key] = value
        else:
            warnings.append(f"invalid phone string at {path}.{key}; retained as unknown")
    return projected


def _phone_uint_fields(source: dict[str, Any], ranges: dict[str, tuple[int, int]],
                       warnings: list[str], path: str) -> dict[str, Any]:
    projected: dict[str, Any] = {}
    for key, (minimum, maximum) in ranges.items():
        if key not in source:
            continue
        value = source[key]
        if isinstance(value, int) and not isinstance(value, bool) and minimum <= value <= maximum:
            projected[key] = value
        else:
            warnings.append(f"invalid phone integer at {path}.{key}; retained as unknown")
    return projected


def _phone_values(value: Any, warnings: list[str], path: str) -> dict[str, Any] | None:
    source = _phone_mapping(value, _PHONE_VALUE_KEYS, warnings, path)
    if source is None:
        return None
    projected = _phone_uint_fields(source, {
        "threshold_tenths_mph": (10, 2000), "magnitude": (1, 2000),
        "power_reduction": (0, 7),
    }, warnings, path)
    return projected or None


def _project_phone_configuration(value: Any, warnings: list[str], path: str) -> dict[str, Any] | None:
    source = _phone_mapping(value, ("connection_id", "confirmed", "local_proposal", "acknowledgements"),
                            warnings, path)
    if source is None:
        return None
    projected: dict[str, Any] = {}
    if "connection_id" in source:
        strings = _phone_string_fields(source, ("connection_id",), warnings, path)
        if "connection_id" in strings:
            projected["connection_id"] = strings["connection_id"]
    if "confirmed" in source:
        confirmed = _phone_mapping(source["confirmed"], _PHONE_CONFIRMATION_KEYS,
                                   warnings, f"{path}.confirmed")
        if confirmed is not None:
            revisions = _phone_uint_fields(confirmed, {
                "applied_revision": (0, 2**32 - 1),
                "pending_revision": (0, 2**32 - 1),
            }, warnings, f"{path}.confirmed")
            confirmed = {**revisions}
            if "values" in source["confirmed"]:
                values = _phone_values(source["confirmed"].get("values"), warnings,
                                       f"{path}.confirmed.values")
                if values is not None:
                    confirmed["values"] = values
            projected["confirmed"] = confirmed
    if "local_proposal" in source:
        if source["local_proposal"] is None:
            projected["local_proposal"] = None
        else:
            proposal = _phone_mapping(source["local_proposal"], _PHONE_PROPOSAL_KEYS,
                                       warnings, f"{path}.local_proposal")
            if proposal is not None:
                revisions = _phone_uint_fields(proposal, {
                    "expected_revision": (0, 2**32 - 1),
                    "proposed_revision": (0, 2**32 - 1),
                }, warnings, f"{path}.local_proposal")
                proposal = {**revisions}
                if "values" in source["local_proposal"]:
                    values = _phone_values(source["local_proposal"].get("values"), warnings,
                                           f"{path}.local_proposal.values")
                    if values is not None:
                        proposal["values"] = values
                projected["local_proposal"] = proposal
    if "acknowledgements" in source:
        records = source["acknowledgements"]
        if not isinstance(records, list):
            warnings.append(f"invalid phone ACK history at {path}.acknowledgements; retained as unknown")
        else:
            projected_records: list[dict[str, Any]] = []
            for index, record in enumerate(records[-40:]):
                ack = _phone_mapping(record, _PHONE_ACK_KEYS, warnings,
                                      f"{path}.acknowledgements[{index}]")
                if ack is None:
                    continue
                ack = {
                    **_phone_uint_fields(ack, {
                        "receipt_timestamp_us": (0, 2**64 - 1),
                        "envelope_sequence": (0, 2**32 - 1),
                        "status": (0, 255),
                        "applied_revision": (0, 2**32 - 1),
                        "pending_revision": (0, 2**32 - 1),
                    }, warnings, f"{path}.acknowledgements[{index}]"),
                    **_phone_string_fields(ack, (
                        "status_description", "connection_id"), warnings,
                        f"{path}.acknowledgements[{index}]"),
                }
                original_ack = record if isinstance(record, dict) else {}
                if "request_operation" in original_ack:
                    operation = original_ack["request_operation"]
                    if isinstance(operation, str) and operation in {
                        "config_get", "config_set", "unsolicited", "uncorrelated",
                    }:
                        ack["request_operation"] = operation
                    else:
                        warnings.append(f"invalid phone ACK operation at {path}.acknowledgements[{index}]; retained as unknown")
                if "application_outcome" in original_ack:
                    outcome = original_ack["application_outcome"]
                    if isinstance(outcome, str) and outcome in {
                        "accepted", "rejected_firmware_status", "rejected_stale_readback",
                        "rejected_incomplete_readback", "rejected_invalid_readback", "uncorrelated",
                    }:
                        ack["application_outcome"] = outcome
                    else:
                        warnings.append(f"invalid phone ACK outcome at {path}.acknowledgements[{index}]; retained as unknown")
                if "values" in original_ack:
                    values = _phone_values(original_ack.get("values"), warnings,
                        f"{path}.acknowledgements[{index}].values")
                    if values is not None:
                        ack["values"] = values
                projected_records.append(ack)
            projected["acknowledgements"] = projected_records
    return projected


def collect_phone_structured_diagnostics(snapshots: Iterable[Snapshot]) -> dict[str, Any]:
    """Project only the explicit completeness keys from phone JSON exports.

    This intentionally does not run the monitor/SZ metadata scanner against
    phone files. Unknown phone fields therefore cannot masquerade as sensor
    versions, units, or firmware settings.
    """
    observations: list[dict[str, Any]] = []
    seen: set[tuple[Any, ...]] = set()
    warnings: list[str] = []
    present: set[str] = set()
    for snapshot in snapshots:
        if snapshot.role != "phone":
            continue
        try:
            root = json.loads(snapshot.data.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            warnings.append(f"phone diagnostics JSON scan failed for {snapshot.bundle_path}: {exc}")
            continue
        if not isinstance(root, dict):
            warnings.append(f"phone diagnostics root is not an object at {snapshot.bundle_path}:1")
            continue
        projected: dict[str, Any] = {}
        for key in ("device_info", "configuration", "app_version", "app_build"):
            if key not in root:
                continue
            value = root[key]
            if key == "device_info":
                source = _phone_mapping(value, _PHONE_DEVICE_INFO_KEYS, warnings,
                                        f"{snapshot.bundle_path}:1:device_info")
                if source is not None:
                    value = {
                        **_phone_string_fields(source, (
                            "model", "esp_firmware", "xmc_firmware", "advertised_protocol",
                            "advertised_stable_identifier", "core_bluetooth_identifier"),
                            warnings, f"{snapshot.bundle_path}:1:device_info"),
                        **_phone_uint_fields(source, {"advertised_capabilities": (0, 2**32 - 1)},
                                              warnings, f"{snapshot.bundle_path}:1:device_info"),
                    } or None
                else:
                    value = None
            elif key == "configuration":
                value = _project_phone_configuration(
                    value, warnings, f"{snapshot.bundle_path}:1:configuration")
            elif not isinstance(value, str) or not value:
                warnings.append(f"invalid phone {key} at {snapshot.bundle_path}:1; retained as unknown")
                value = None
            if value is not None:
                present.add(key)
            projected[key] = value
        for key, value in projected.items():
            _observe(observations, seen, input_id=snapshot.input_id,
                     bundle_path=snapshot.bundle_path, line=1,
                     context="phone diagnostics snapshot", key=key, value=value,
                     warnings=warnings)
    unknown = [key for key in ("device_info", "configuration", "app_version", "app_build")
               if key not in present]
    if not any(snapshot.role == "phone" for snapshot in snapshots):
        unknown.append("phone_export")
    return {"observations": observations, "unknown_categories": unknown, "warnings": warnings}


def _write_new(path: Path, data: bytes | str) -> None:
    mode = "xb"
    payload = data.encode("utf-8") if isinstance(data, str) else data
    with path.open(mode) as stream:
        stream.write(payload)


def _artifact(path: Path, root: Path) -> dict[str, Any]:
    data = path.read_bytes()
    return {"path": path.relative_to(root).as_posix(), "size_bytes": len(data),
            "sha256": hashlib.sha256(data).hexdigest()}


def create_bundle(monitors: Iterable[Path], phones: Iterable[Path], sz_files: Iterable[Path],
                  output_dir: Path, *, max_bytes: int = DEFAULT_MAX_BYTES) -> dict[str, Any]:
    if max_bytes <= 0:
        raise ValueError("--max-bytes must be positive")
    descriptors: list[tuple[str, int, Path]] = []
    descriptors.extend(("monitor", index, path) for index, path in enumerate(monitors, 1))
    descriptors.extend(("phone", index, path) for index, path in enumerate(phones, 1))
    descriptors.extend(("sz", index, path) for index, path in enumerate(sz_files, 1))
    snapshots: list[Snapshot] = []
    for role, index, path in descriptors:
        data = _snapshot(path, max_bytes, role)
        bundle_name = f"{role}-{index:03d}{_safe_suffix(path)}"
        snapshots.append(Snapshot(f"{role}-{index}", role, index, path, f"inputs/{bundle_name}",
                                  data, hashlib.sha256(data).hexdigest()))
    if output_dir.exists() or output_dir.is_symlink():
        raise ValueError(f"output directory already exists; refusing overwrite: {output_dir}")
    try:
        output_dir.mkdir(parents=True, exist_ok=False)
    except FileExistsError as exc:
        raise ValueError(f"output directory already exists; refusing overwrite: {output_dir}") from exc
    inputs_dir = output_dir / "inputs"
    reports_dir = output_dir / "reports"
    inputs_dir.mkdir()
    reports_dir.mkdir()
    try:
        for snapshot in snapshots:
            _write_new(output_dir / snapshot.bundle_path, snapshot.data)
        monitor_data = [(s.bundle_path, s.data) for s in snapshots if s.role == "monitor"]
        phone_data = [(s.bundle_path, s.data) for s in snapshots if s.role == "phone"]
        reliability = analyze_monitor(monitor_data, phone_exports=phone_data, max_bytes=max_bytes)
        phone_sanitization_warnings: list[str] = []
        sanitized_phone_events: list[dict[str, Any]] = []
        invalid_phone_event = False
        for index, event in enumerate(reliability.phone_events):
            cleaned, invalid = _sanitize_derived(event, phone_sanitization_warnings,
                                                  path=f"phone_events[{index}]")
            if not isinstance(cleaned, dict):
                cleaned = {"classification": "unobservable", "raw": None}
                invalid = True
            if invalid:
                invalid_phone_event = True
                cleaned["classification"] = "unobservable"
                cleaned["warning"] = "non-finite phone evidence is not a valid receipt"
            sanitized_phone_events.append(cleaned)
        reliability.phone_events = sanitized_phone_events
        if invalid_phone_event:
            # Non-finite phone fields cannot safely participate in the
            # analyzer's sequence hint. Preserve the correlation shape while
            # conservatively withdrawing any positive classification.
            for attempt in reliability.attempts:
                attempt["phone_match"] = "unobserved"
            for correlation in reliability.correlations:
                correlation["classification"] = "unobserved"
        if phone_sanitization_warnings:
            reliability.summary.setdefault("phone_warnings", []).extend(phone_sanitization_warnings)
        reliability_json = json.dumps(reliability.as_dict(), allow_nan=False,
                                      indent=2, sort_keys=True) + "\n"
        reliability_json_path = reports_dir / "reliability.json"
        _write_new(reliability_json_path, reliability_json)
        reliability_html_path = render_report(reliability, reports_dir, filename="reliability.html")
        sz_artifacts: list[dict[str, Any]] = []
        for snapshot in snapshots:
            if snapshot.role != "sz":
                continue
            sz_dir = reports_dir / f"sz-{snapshot.index:03d}"
            sz_dir.mkdir()
            sz_data = load_sz(snapshot.data, source=snapshot.bundle_path)
            normalized_path = sz_dir / "normalized.json"
            _write_new(normalized_path, json.dumps(sz_data.as_dict(), allow_nan=False,
                                                   indent=2, sort_keys=True) + "\n")
            viewer_path = render_viewer(sz_data, sz_dir, filename="viewer.html")
            sz_artifacts.append({"id": snapshot.input_id, "input": snapshot.bundle_path,
                                 "normalized": normalized_path.relative_to(output_dir).as_posix(),
                                 "viewer": viewer_path.relative_to(output_dir).as_posix(),
                                 "points": len(sz_data.points), "records": sz_data.records,
                                 "units": sz_data.units, "warnings": sz_data.warnings})
        phone_summary = {"validated_rx": 0, "legacy_ambiguous": 0,
                         "unobservable": 0, "resync_repeated_delivery": 0,
                         "duplicate_export_projection": 0, "other": 0}
        for event in reliability.phone_events:
            classification = event.get("classification", "unknown")
            raw = event.get("raw") or {}
            if classification == "resync_repeated_delivery":
                phone_summary["resync_repeated_delivery"] += 1
            elif classification == "duplicate_export_projection":
                phone_summary["duplicate_export_projection"] += 1
            elif classification == "unobservable":
                phone_summary["unobservable"] += 1
            elif raw.get("_legacy_export"):
                phone_summary["legacy_ambiguous"] += 1
            elif event.get("decoded_type") == 8 and classification == "observed":
                phone_summary["validated_rx"] += 1
            else:
                phone_summary["other"] += 1
        metadata = collect_metadata(snapshots)
        phone_structured = collect_phone_structured_diagnostics(snapshots)
        metadata["warnings"].extend(phone_sanitization_warnings)
        if not any(snapshot.role == "phone" for snapshot in snapshots):
            metadata["unknown_categories"].append("phone_export")
        if not any(snapshot.role == "sz" for snapshot in snapshots):
            metadata["unknown_categories"].append("sz_input")
        input_entries = [{"id": s.input_id, "role": s.role, "original_path": str(s.original_path),
                          "bundle_path": s.bundle_path, "size_bytes": s.size_bytes, "sha256": s.sha256}
                         for s in snapshots]
        stage_evidence = sum(1 for event in reliability.evidence if event.get("kind") == "processing_stage")
        processing_failures = sum(1 for event in reliability.evidence
                                  if event.get("kind") == "processing_stage"
                                  and _PROCESSING_FAILURE.search(event.get("text", "")))
        parser_failures = sum(1 for event in reliability.evidence if event.get("kind") == "parser_failure")
        timeout_evidence = sum(1 for event in reliability.evidence if event.get("kind") == "timeout")
        processing_summary = {"stage_evidence": stage_evidence, "explicit_failures": processing_failures,
                              "parser_failures": parser_failures, "timeout_evidence": timeout_evidence}
        artifacts = [_artifact(reliability_json_path, output_dir), _artifact(reliability_html_path, output_dir)]
        for item in sz_artifacts:
            artifacts.extend(_artifact(output_dir / item[key], output_dir) for key in ("normalized", "viewer"))
        unknown = metadata["unknown_categories"]
        manifest = {"schema": SCHEMA, "tool": TOOL_ID,
                    "created_utc": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
                    "grouping_statement": "Operator-selected evidence grouping; not verified as one run or shot.",
                    "inputs": input_entries, "metadata": metadata,
                    "phone_structured_diagnostics": phone_structured,
                    "reliability_summary": reliability.summary, "reliability_correlations": reliability.correlations,
                    "capture_observations": reliability.capture_observations,
                    "transfer_observations": reliability.transfer_observations,
                    "processing_summary": processing_summary,
                    "phone_observations": reliability.phone_events,
                    "phone_summary": phone_summary,
                    "sz_reports": sz_artifacts, "artifacts": artifacts,
                    "unknowns": unknown or ["none: all known metadata categories had observations"]}
        manifest_path = output_dir / "manifest.json"
        index_path = output_dir / "index.html"
        links = []
        for item in input_entries:
            links.append(f'<li>{html.escape(item["role"])} {item["id"]}: '
                         f'<a href="{html.escape(item["bundle_path"], quote=True)}">raw copy</a> '
                         f'({item["size_bytes"]} bytes, SHA-256 {html.escape(item["sha256"])}; '
                         f'original: <code>{html.escape(item["original_path"])}</code>)</li>')
        sz_links = "".join(f'<li>{html.escape(item["id"])}: '
                           f'<a href="{html.escape(item["normalized"], quote=True)}">normalized JSON</a> · '
                           f'<a href="{html.escape(item["viewer"], quote=True)}">offline viewer</a> '
                           f'({item["points"]} points; records: {item["records"]}; units: {html.escape(", ".join(item["units"]) or "unknown")}; '
                           f'warnings: {html.escape("; ".join(item["warnings"]) or "none")})</li>'
                         for item in sz_artifacts) or "<li>Not supplied (unknown)</li>"
        unknown_html = "".join(f"<li>{html.escape(key)}</li>" for key in unknown) or "<li>None</li>"
        summary = reliability.summary
        outcomes = ", ".join(f"{html.escape(key)} {value}" for key, value in sorted(summary.get("attempt_outcomes", {}).items()))
        phone_text = ("not supplied (unknown)" if not phone_data else
                      ", ".join(f"{html.escape(key)} {value}" for key, value in sorted(phone_summary.items())) or "no RX shot observations")
        phone_structured_html = "".join(
            f'<li>{html.escape(item["key"])} = {html.escape(str(item["value"]))} '
            f'(phone snapshot; {html.escape(item["path"])}:{item["line"]})</li>'
            for item in phone_structured["observations"]
        ) or "<li>Not supplied (unknown)</li>"
        phone_structured_unknown_html = "".join(
            f"<li>{html.escape(key)}</li>" for key in phone_structured["unknown_categories"]
        ) or "<li>None</li>"
        visible_warnings = metadata["warnings"] + phone_structured["warnings"]
        capture_summary = (f"IQ {summary.get('iq_observations', 0)}; SZ {summary.get('sz_observations', 0)}; "
                           f"near-trigger {summary.get('near_trigger_observations', 0)}")
        transfer_summary = (f"{summary.get('transfer_observations', 0)} transfers; "
                            f"{summary.get('transfer_complete', 0)} terminal complete; "
                            f"{summary.get('transfer_failed', 0)} terminal failed; client receipt remains unknown without matched phone evidence")
        index_html = f'''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>OPSLaunch diagnostics bundle</title><style>body{{font:14px system-ui,sans-serif;max-width:1100px;margin:1rem auto;color:#17202a}}code{{overflow-wrap:anywhere}}li{{margin:.35rem 0}}</style><h1>OPSLaunch diagnostics bundle</h1><p><strong>Operator-selected evidence grouping; not verified as one run or shot.</strong> This bundle proves reproducible inputs and observations, not radar measurement accuracy.</p><p><a href="manifest.json">Manifest</a> · <a href="reports/reliability.html">Reliability report</a> · <a href="reports/reliability.json">Reliability JSON</a></p><h2>Reliability summary</h2><p>Sessions: {summary['sessions']} · attempts: {summary['attempts']} · complete markers: {summary['complete_attempts']} · WDT warnings: {summary['wdt_warnings']} · rearm-success records: {summary['rearm_successes']} · outcomes: {outcomes}</p><p>Processing stage evidence records: {stage_evidence}; explicit processing-failure evidence: {processing_failures}; parser-failure evidence: {parser_failures}; timeout evidence: {timeout_evidence}. An absent stage/failure record is unobserved, not proof of zero failures.</p><p>Capture observations: {html.escape(capture_summary)}. Transfer observations: {html.escape(transfer_summary)}. See the standalone reliability report for source line evidence and unknown states.</p><p>Phone observations: {phone_text}. TX records are not counted as RX receipts; validated RX, legacy, duplicate, and unobservable classifications remain separate.</p><h2>Phone structured diagnostics</h2><p>These values are copied from explicit phone snapshot keys with source location; they do not verify device identity across inputs.</p><ul>{phone_structured_html}</ul><p>Unknown phone fields: </p><ul>{phone_structured_unknown_html}</ul><h2>Inputs</h2><ul>{''.join(links)}</ul><h2>SZ reports</h2><ul>{sz_links}</ul><h2>Observed metadata</h2><ul>{''.join(f'<li>{html.escape(item["key"])} = {html.escape(str(item["value"]))} ({html.escape(item["context"])}; {html.escape(item["path"])}:{item["line"]})</li>' for item in metadata["observations"]) or '<li>None observed</li>'}</ul><h2>Unknown metadata categories</h2><ul>{unknown_html}</ul><h2>Warnings</h2><ul>{''.join(f'<li>{html.escape(str(warning))}</li>' for warning in visible_warnings) or '<li>None</li>'}</ul></html>'''
        _write_new(index_path, index_html)
        artifacts.append(_artifact(index_path, output_dir))
        _write_new(manifest_path, json.dumps(manifest, allow_nan=False,
                                             indent=2, sort_keys=True) + "\n")
        return {"manifest": str(manifest_path), "index": str(index_path),
                "summary": reliability.summary, "inputs": input_entries}
    except Exception:
        # Leave only clearly incomplete owned output behind. Never remove a
        # pre-existing user directory, and do not publish manifest.json.
        raise
