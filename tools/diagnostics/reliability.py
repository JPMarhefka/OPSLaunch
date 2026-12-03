"""Evidence-preserving analyzer for OPSLaunch monitor logs and phone exports."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
import html
import json
import math
from pathlib import Path
import re
from typing import Any, Iterable


_ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
_TIME = re.compile(r"(?:[IWEV D])\s*\((\d+)\)")
_MONITOR_WALL_TIMESTAMP = re.compile(
    r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:\.\d{1,6})?)\s+"
)
_HASH = re.compile(r"ELF file SHA256:\s*([0-9a-fA-F]+)")
_KV = re.compile(r"([A-Za-z_][A-Za-z0-9_-]*)=([^\s]+)")
_RESET_PREFIX = re.compile(r"^\s*rst:", re.I)
_RESET_REASON = re.compile(
    r"^\s*rst:0x[0-9a-fA-F]+\s+\([A-Z0-9_]+\)"
    r"(?:,\s*boot:0x[0-9a-fA-F]+(?:\s+\([A-Z0-9_]+\))?)?\s*$"
)
_STACK_OVERFLOW = re.compile(
    r"^\s*(?:[EIWVD]\s*(?:\(\d+\))?\s*)?\*{3}error\*{3}\s+"
    r"a stack overflow in task\s+([A-Za-z0-9_.-]+)\s+has been detected\b",
    re.I,
)
_BROWNOUT_COMPLETE = re.compile(
    r"^\s*[EIWVD]\s*(?:\(\d+\))?\s+(?:bod\s*:\s*)?"
    r"brownout detector was triggered(?:\.|\b)(?:\s*;.*)?\s*$", re.I
)
_BROWNOUT_BARE = re.compile(r"^\s*brownout detector was triggered\.?\s*$", re.I)
_BROWNOUT_PARTIAL = re.compile(
    r"^\s*[EIWVD]\s*(?:\(\d+\))?\s+(?:bod\s*:|brownout\b)", re.I
)
_CONTROL_CORRUPT = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")
_TRANSFER_KINDS = {
    "shot_result_publish", "result_fragment_attempt", "result_notify_tx_event",
    "result_notify_tx_observed", "result_transfer_terminal",
}
_IQ_BANDS = (("0..8", "band0_8"), ("0..16", "band0_16"),
             ("4087..4095", "band4087_4095"), ("4079..4095", "band4079_4095"))
_MAX_OBSERVATION_COUNT = 1_000_000
_IQ_SAMPLE_LIMIT = 4096
_SZ_RECORD_LIMIT = 320
_SZ_PEAK_LIMIT = 5


def _monitor_parse_line(line: str) -> str:
    """Remove only ANSI and a valid idf_monitor wall-clock prefix.

    ESP log timestamps remain in the returned line and are parsed separately
    from the monitor's wall-clock prefix.  Date validation is deliberate so a
    damaged prefix cannot turn quoted or malformed text into a reset marker.
    """
    clean = _ANSI.sub("", line)
    match = _MONITOR_WALL_TIMESTAMP.match(clean)
    if not match:
        return clean
    try:
        datetime.strptime(match.group(1), "%Y-%m-%d %H:%M:%S" if "." not in match.group(1)
                          else "%Y-%m-%d %H:%M:%S.%f")
    except ValueError:
        return clean
    return clean[match.end():]


def _monitor_wall_timestamp(line: str) -> str | None:
    clean = _ANSI.sub("", line)
    match = _MONITOR_WALL_TIMESTAMP.match(clean)
    if not match:
        return None
    try:
        datetime.strptime(match.group(1), "%Y-%m-%d %H:%M:%S" if "." not in match.group(1)
                          else "%Y-%m-%d %H:%M:%S.%f")
    except ValueError:
        return None
    return match.group(1)


def _reset_marker_kind(text: str) -> str | None:
    """Return reset, partial_reset, or None without treating log prose as a boot."""
    if not _RESET_PREFIX.match(text):
        return None
    if "rst:" not in text.lower():
        return None
    # Replacement/NUL/control bytes are evidence of a damaged marker.  Tabs
    # are deliberately rejected too: a tab in the reason token has appeared
    # in truncated monitor output and must not create a new session.
    if "\ufffd" in text or "\t" in text or _CONTROL_CORRUPT.search(text):
        return "partial_reset"
    return "reset" if _RESET_REASON.search(text) else "partial_reset"


@dataclass
class Evidence:
    source: str
    line: int
    text: str
    timestamp_ms: int | None
    kind: str
    fields: dict[str, str] = field(default_factory=dict)
    raw_text: str | None = None
    wall_timestamp: str | None = None

    def as_dict(self) -> dict[str, Any]:
        return {"source": self.source, "line": self.line, "text": self.text,
                "timestamp_ms": self.timestamp_ms, "kind": self.kind, "fields": self.fields,
                "raw_text": self.raw_text if self.raw_text is not None else self.text,
                "wall_timestamp": self.wall_timestamp}


@dataclass
class ReliabilityResult:
    sessions: list[dict[str, Any]]
    attempts: list[dict[str, Any]]
    correlations: list[dict[str, Any]]
    evidence: list[dict[str, Any]]
    phone_events: list[dict[str, Any]]
    summary: dict[str, Any]
    capture_observations: list[dict[str, Any]] = field(default_factory=list)
    transfer_observations: list[dict[str, Any]] = field(default_factory=list)

    def as_dict(self) -> dict[str, Any]:
        return {"schema": 1, "sessions": self.sessions, "attempts": self.attempts,
                "correlations": self.correlations, "evidence": self.evidence,
                "phone_events": self.phone_events, "summary": self.summary,
                "capture_observations": self.capture_observations,
                "transfer_observations": self.transfer_observations}


def _event_kind(text: str) -> str:
    lower = text.lower()
    reset_kind = _reset_marker_kind(text)
    if reset_kind:
        return reset_kind
    for kind in _TRANSFER_KINDS:
        if kind in lower:
            return kind
    if "capture[failed]" in lower or "capture failed" in lower:
        return "capture_failed"
    if _STACK_OVERFLOW.match(text):
        return "stack_overflow"
    if _BROWNOUT_COMPLETE.match(text) or _BROWNOUT_BARE.match(text):
        return "brownout_confirmed"
    if _BROWNOUT_PARTIAL.match(text) and "detection enabled" not in lower:
        return "brownout_partial"
    if "capture[first-rx]" in lower or "first-rx" in lower:
        return "capture_first_rx"
    if "capture[complete]" in lower or "capture complete" in lower:
        return "capture_complete"
    if "capture[rearm-success]" in lower or "rearm-success" in lower:
        return "rearm_success"
    if "rearm" in lower:
        return "rearm"
    if "processing" in lower or "stage=" in lower:
        return "processing_stage"
    if "uart-recovery" in lower:
        return "uart_recovery"
    if "mem[" in lower or "stack_hw_bytes" in lower:
        return "resource_observation"
    if "parser" in lower and any(word in lower for word in ("fail", "error", "invalid", "overflow")):
        return "parser_failure"
    if "task watchdog got triggered" in lower or "watchdog timeout" in lower:
        return "wdt_warning"
    if "shot_result" in lower or "shot result" in lower:
        return "result_evidence"
    if "timeout" in lower or "timed out" in lower:
        return "timeout"
    return "log"


def _decode_shot_frame(payload_hex: str) -> tuple[int | None, str | None]:
    """Validate OP/1 framing and the required type-8 ShotResult TLV shape."""
    try:
        frame = bytes.fromhex(payload_hex)
    except ValueError:
        return None, "phone payloadHex is malformed"
    if len(frame) < 12 or frame[:2] != b"OP":
        return None, "phone payload is not a complete OP/1 frame"
    if frame[2] != 1:
        return None, "phone frame has unsupported OP major version"
    declared = int.from_bytes(frame[10:12], "little")
    if declared != len(frame) - 12:
        return None, "phone OP payload length is truncated or has trailing bytes"
    if frame[4] != 8:
        return None, "phone frame is not a shot_result (type 8)"
    tags: list[int] = []
    offset = 12
    metrics = 0
    while offset < len(frame):
        if len(frame) - offset < 4:
            return None, "phone shot TLV header is truncated"
        tag, wire_type = frame[offset], frame[offset + 1]
        length = int.from_bytes(frame[offset + 2:offset + 4], "little")
        offset += 4
        if length > len(frame) - offset:
            return None, "phone shot TLV is truncated"
        value = frame[offset:offset + length]
        if tag == 1 and wire_type == 4 and length == 8:
            tags.append(tag)
        elif tag == 2 and wire_type == 3 and length == 4:
            tags.append(tag)
        elif tag == 0x20 and wire_type == 13 and length >= 8:
            metrics += 1
        offset += length
    if 1 not in tags or 2 not in tags or metrics < 5:
        return None, "phone shot_result TLVs are incomplete"
    return int.from_bytes(frame[6:10], "little"), None


def _fragment_info(payload_hex: Any) -> tuple[int, int, int, int, bytes] | None:
    if not isinstance(payload_hex, str):
        return None
    try:
        raw = bytes.fromhex(payload_hex)
    except ValueError:
        return None
    if len(raw) < 8 or raw[0] != 0xA5:
        return None
    transfer_id = int.from_bytes(raw[2:4], "little")
    total = int.from_bytes(raw[4:6], "little")
    offset = int.from_bytes(raw[6:8], "little")
    flags = raw[1]
    body = raw[8:]
    if flags & ~0x03 or not 0 < total <= 768 or offset > total or offset + len(body) > total:
        return None
    return (transfer_id, total, offset, flags, body)


def _bounded_int(raw: str | None, *, minimum: int = 0,
                 maximum: int = _MAX_OBSERVATION_COUNT) -> int | None:
    if raw is None or not re.fullmatch(r"[0-9]+", raw):
        return None
    value = int(raw)
    return value if minimum <= value <= maximum else None


def _signed_bounded_int(raw: str | None, *, minimum: int = -2147483648,
                        maximum: int = _MAX_OBSERVATION_COUNT) -> int | None:
    if raw is None or not re.fullmatch(r"-?[0-9]+", raw):
        return None
    value = int(raw)
    return value if minimum <= value <= maximum else None


def _finite_float(raw: str | None) -> float | None:
    if raw is None:
        return None
    try:
        value = float(raw)
    except (TypeError, ValueError):
        return None
    return value if math.isfinite(value) else None


def _valid_flag(raw: str | None) -> bool | None:
    if raw in ("0", "false", "False"):
        return False
    if raw in ("1", "true", "True"):
        return True
    return None


def _count_pair(raw: str | None, *, maximum: int = _MAX_OBSERVATION_COUNT) -> tuple[int | None, int | None]:
    if raw is None or not re.fullmatch(r"[0-9]+/[0-9]+", raw):
        return None, None
    population_raw, run_raw = raw.split("/", 1)
    return (_bounded_int(population_raw, maximum=maximum), _bounded_int(run_raw, maximum=maximum))


def _metric(population: int | None, longest_run: int | None, denominator: int | None,
            *, sample_rate_hz: float | None = None) -> dict[str, Any]:
    valid = population is not None and longest_run is not None and denominator is not None
    if valid:
        valid = (0 <= population <= denominator and 0 <= longest_run <= denominator
                 and longest_run <= population)
    result: dict[str, Any] = {
        "population": population if valid else None,
        "longest_run": longest_run if valid else None,
        "fraction": (population / denominator) if valid and denominator else None,
        "longest_run_seconds": ((longest_run / sample_rate_hz)
                                 if valid and sample_rate_hz and sample_rate_hz > 0 else None),
    }
    return result


def _iq_channel(fields: dict[str, str], prefix: str, text: str | None = None) -> dict[str, Any]:
    channel_fields = {key: value for key, value in fields.items()
                      if key.startswith(f"{prefix}_") or key == f"{prefix}_validity"}
    generic_fields = fields
    if text:
        marker = re.search(rf"\b{re.escape(prefix)}_validity=\S+", text, re.I)
        if marker:
            end_match = re.search(r"\b[iq]_validity=\S+", text[marker.end():], re.I)
            segment = text[marker.start():marker.end() + (end_match.start() if end_match else len(text))]
            segment_fields = {key: value.strip('"') for key, value in _KV.findall(segment)}
            channel_fields.update(segment_fields)
            # Generic min/max/rail keys belong to this channel's segment.
            # The global dictionary has only the final repeated value (Q), so
            # using it as a fallback would silently copy Q into a missing I.
            generic_fields = segment_fields
    raw_fields = {key: value for key, value in channel_fields.items()
                  if key.startswith(f"{prefix}_") or key in {f"{prefix}_validity"}}
    warnings: list[str] = []
    validity = _valid_flag(channel_fields.get(f"{prefix}_validity"))
    count = _bounded_int(channel_fields.get(f"{prefix}_count"), minimum=1, maximum=_IQ_SAMPLE_LIMIT)
    minimum = _bounded_int(channel_fields.get(f"{prefix}_min"), maximum=65535)
    minimum = minimum if minimum is not None else _bounded_int(generic_fields.get("min"), maximum=65535)
    maximum = _bounded_int(channel_fields.get(f"{prefix}_max"), maximum=65535)
    maximum = maximum if maximum is not None else _bounded_int(generic_fields.get("max"), maximum=65535)
    exact_zero = _bounded_int(channel_fields.get(f"{prefix}_zero"))
    exact_zero = exact_zero if exact_zero is not None else _bounded_int(generic_fields.get("zero"))
    exact_4095 = _bounded_int(channel_fields.get(f"{prefix}_rail4095"))
    exact_4095 = exact_4095 if exact_4095 is not None else _bounded_int(generic_fields.get("rail4095"))
    outside12 = _bounded_int(channel_fields.get(f"{prefix}_outside12"))
    outside12 = outside12 if outside12 is not None else _bounded_int(generic_fields.get("outside12"))
    sample_rate_raw = channel_fields.get(f"{prefix}_sample_rate_hz") or generic_fields.get("sample_rate_hz")
    sample_rate = _finite_float(sample_rate_raw)
    if sample_rate is not None and not 0 < sample_rate <= 10_000_000:
        sample_rate = None
    if sample_rate_raw is not None and sample_rate is None:
        warnings.append(f"{prefix} IQ sample rate is missing, non-finite, or out of bounds")
    required = {"validity": validity, "count": count, "min": minimum, "max": maximum,
                "exact_zero": exact_zero, "exact_4095": exact_4095, "outside12": outside12}
    invalid_fields = [name for name, value in required.items() if value is None]
    if validity is False:
        warnings.append(f"{prefix} channel reported invalidity")
    if invalid_fields:
        warnings.append(f"{prefix} IQ observation missing or malformed: {', '.join(invalid_fields)}")
    if count is not None and minimum is not None and maximum is not None and minimum > maximum:
        warnings.append(f"{prefix} IQ observed min exceeds max")
        invalid_fields.append("range")
    for name, value in (("exact_zero", exact_zero), ("exact_4095", exact_4095), ("outside12", outside12)):
        if count is not None and value is not None and value > count:
            warnings.append(f"{prefix} IQ {name} exceeds count")
            invalid_fields.append(name)
    if minimum is not None and maximum is not None and outside12 is not None:
        outside_expected = minimum > 4095 or maximum > 4095
        if bool(outside12) != outside_expected:
            warnings.append(f"{prefix} IQ outside12 contradicts observed extrema")
            invalid_fields.append("outside12_consistency")
    bands: dict[str, dict[str, Any]] = {}
    for label, suffix in _IQ_BANDS:
        population, longest_run = _count_pair(channel_fields.get(f"{prefix}_{suffix}"), maximum=_IQ_SAMPLE_LIMIT)
        if population is None or longest_run is None:
            warnings.append(f"{prefix} IQ band {label} is missing or malformed")
        elif longest_run > population or (count is not None and (population > count or longest_run > count)):
            warnings.append(f"{prefix} IQ band {label} exceeds count")
        bands[label] = _metric(population, longest_run, count, sample_rate_hz=sample_rate)
    min_pop, min_run = _count_pair(channel_fields.get(f"{prefix}_min_pop"), maximum=_IQ_SAMPLE_LIMIT)
    max_pop, max_run = _count_pair(channel_fields.get(f"{prefix}_max_pop"), maximum=_IQ_SAMPLE_LIMIT)
    if min_pop is None or min_run is None or min_pop == 0:
        warnings.append(f"{prefix} IQ observed-min population/run is missing or malformed")
    elif min_run > min_pop or (count is not None and (min_pop > count or min_run > count)):
        warnings.append(f"{prefix} IQ observed-min population/run exceeds count")
    if max_pop is None or max_run is None or max_pop == 0:
        warnings.append(f"{prefix} IQ observed-max population/run is missing or malformed")
    elif max_run > max_pop or (count is not None and (max_pop > count or max_run > count)):
        warnings.append(f"{prefix} IQ observed-max population/run exceeds count")
    observed_min = {"value": minimum if minimum is not None else None,
                    **_metric(min_pop, min_run, count, sample_rate_hz=sample_rate)}
    observed_max = {"value": maximum if maximum is not None else None,
                    **_metric(max_pop, max_run, count, sample_rate_hz=sample_rate)}
    valid = not invalid_fields and validity is True and all(
        metric["population"] is not None for metric in bands.values()
    ) and observed_min["population"] is not None and observed_max["population"] is not None
    if not valid:
        count_out = None
        minimum_out = None
        maximum_out = None
        exact_zero_out = None
        exact_4095_out = None
        outside12_out = None
        bands = {label: _metric(None, None, None, sample_rate_hz=sample_rate)
                 for label, _ in _IQ_BANDS}
        observed_min = {"value": None, **_metric(None, None, None, sample_rate_hz=sample_rate)}
        observed_max = {"value": None, **_metric(None, None, None, sample_rate_hz=sample_rate)}
    else:
        count_out, minimum_out, maximum_out = count, minimum, maximum
        exact_zero_out, exact_4095_out, outside12_out = exact_zero, exact_4095, outside12
    edge_metrics: dict[str, dict[str, Any]] = {}
    for edge, low_label, high_label in (("edge8", "0..8", "4087..4095"),
                                         ("edge16", "0..16", "4079..4095")):
        low, high = bands[low_label], bands[high_label]
        if low["population"] is None or high["population"] is None or count_out is None:
            edge_metrics[edge] = _metric(None, None, None, sample_rate_hz=sample_rate)
        else:
            edge_metrics[edge] = _metric(
                low["population"] + high["population"],
                max(low["longest_run"], high["longest_run"]), count_out,
                sample_rate_hz=sample_rate)
    return {
        "valid": valid, "validity": validity, "count": count_out, "min": minimum_out,
        "max": maximum_out, "exact_zero": exact_zero_out, "exact_4095": exact_4095_out,
        "zero": exact_zero_out, "rail4095": exact_4095_out, "outside12": outside12_out,
        "sample_rate_hz": sample_rate if valid else None,
        "bands": bands, "edge8": edge_metrics["edge8"], "edge16": edge_metrics["edge16"],
        "observed_min": observed_min, "observed_max": observed_max,
        "raw_fields": raw_fields, "warnings": warnings,
    }


def _signed_observation(event: Evidence, *, kind: str) -> dict[str, Any]:
    fields = event.fields
    validity_raw = fields.get("validity", fields.get("valid"))
    validity = _valid_flag(validity_raw)
    warnings: list[str] = []
    records = _bounded_int(fields.get("records"), maximum=_SZ_RECORD_LIMIT)
    positive = _bounded_int(fields.get("positive"), maximum=_SZ_RECORD_LIMIT)
    negative = _bounded_int(fields.get("negative"), maximum=_SZ_RECORD_LIMIT)
    zero = _bounded_int(fields.get("zero"), maximum=_SZ_RECORD_LIMIT)
    scanned = _bounded_int(fields.get("scanned"), maximum=_SZ_RECORD_LIMIT)
    omitted = _bounded_int(fields.get("omitted"), maximum=_SZ_RECORD_LIMIT)
    peak_counts: dict[str, int | None] = {}
    peak_count_invalid = False
    for peak_key in ("peak_count", "peaks", "positive_peak_count", "negative_peak_count"):
        if peak_key not in fields:
            continue
        peak_value = _bounded_int(fields.get(peak_key), maximum=_SZ_PEAK_LIMIT)
        peak_counts[peak_key] = peak_value
        if peak_value is None:
            peak_count_invalid = True
            warnings.append(f"signed observation {peak_key} exceeds native peak limit")
    if validity is None:
        warnings.append("signed observation validity is missing or malformed")
    for name, value in (("records", records), ("positive", positive),
                        ("negative", negative), ("zero", zero)):
        if value is None:
            warnings.append(f"signed observation {name} is missing or malformed")
    if all(value is not None for value in (records, positive, negative, zero)):
        if records != positive + negative + zero:
            warnings.append("signed observation counts contradict records")
    if kind == "near_trigger":
        for name, value in (("scanned", scanned), ("omitted", omitted)):
            if value is None:
                warnings.append(f"near-trigger {name} is missing or malformed")
        if scanned is not None and records is not None and scanned < records:
            warnings.append("near-trigger scanned count is below records")

    strongest: dict[str, dict[str, Any]] = {}
    for sign in ("positive", "negative"):
        sign_fields = {key: value for key, value in fields.items()
                       if key.startswith(f"strongest_{sign}_")}
        generic_fields = fields
        marker = re.search(rf"\bstrongest_{sign}_valid=\S+", event.text, re.I)
        if marker:
            end_match = re.search(r"\bstrongest_(?:positive|negative)_valid=\S+", event.text[marker.end():], re.I)
            segment = event.text[marker.start():marker.end() + (end_match.start() if end_match else len(event.text))]
            segment_fields = {key: value.strip('"') for key, value in _KV.findall(segment)}
            sign_fields.update(segment_fields)
            # Generic speed/magnitude keys repeat for the two sign segments;
            # they must never be borrowed from the following sign.
            generic_fields = segment_fields
        sign_valid = _valid_flag(sign_fields.get(f"strongest_{sign}_valid"))
        speed = _finite_float(sign_fields.get(f"strongest_{sign}_speed"))
        speed = speed if speed is not None else _finite_float(generic_fields.get("speed"))
        magnitude = _finite_float(sign_fields.get(f"strongest_{sign}_magnitude"))
        magnitude = magnitude if magnitude is not None else _finite_float(generic_fields.get("magnitude"))
        sign_ok = ((sign == "positive" and speed is not None and speed > 0)
                   or (sign == "negative" and speed is not None and speed < 0))
        magnitude_ok = magnitude is not None and magnitude > 0
        pair_valid = sign_valid is True and sign_ok and magnitude_ok
        if sign_valid is None:
            warnings.append(f"strongest {sign} validity is missing or malformed")
        elif sign_valid and not pair_valid:
            warnings.append(f"strongest {sign} speed sign or positive magnitude is invalid")
        strongest[sign] = {"valid": pair_valid, "speed": speed if pair_valid else None,
                           "magnitude": magnitude if pair_valid else None,
                           "raw_validity": sign_valid}
    strongest_valid = all(item["valid"] or item["raw_validity"] is False
                          for item in strongest.values())
    valid = (validity is True and all(value is not None for value in (records, positive, negative, zero))
             and records == positive + negative + zero and strongest_valid
             and not peak_count_invalid
             and (kind != "near_trigger" or (scanned is not None and omitted is not None
                                               and scanned >= records)))
    # Preserve bounded signed counts as observations even when a contradiction
    # makes the aggregate invalid.  Consumers must use `valid` before treating
    # them as a coherent total.
    records_out, positive_out, negative_out, zero_out = records, positive, negative, zero
    return {
        "kind": kind, "valid": valid, "validity": validity, "records": records_out,
        "positive_count": positive_out, "negative_count": negative_out, "zero_count": zero_out,
        "strongest": strongest, "physical_trigger_direction": None,
        "scanned": scanned, "omitted": omitted,
        "peak_counts": peak_counts,
        "source": event.source, "line": event.line, "timestamp_ms": event.timestamp_ms,
        "raw_fields": dict(fields), "warnings": warnings,
    }


def _capture_observations(sessions: list[dict[str, Any]]) -> list[dict[str, Any]]:
    observations: list[dict[str, Any]] = []
    for session in sessions:
        for raw in session.get("events", []):
            kind = raw.get("kind")
            if kind not in {"processing_stage", "log"}:
                continue
            text = str(raw.get("text", ""))
            fields = raw.get("fields", {})
            if "processing[iq-observed]" in text.lower():
                i_channel = _iq_channel(fields, "i", text)
                q_channel = _iq_channel(fields, "q", text)
                warnings = i_channel["warnings"] + q_channel["warnings"]
                observations.append({
                    "kind": "iq", "valid": i_channel["valid"] and q_channel["valid"],
                    "capture": _bounded_int(fields.get("capture")), "session_id": session["id"],
                    "source": raw.get("source"), "line": raw.get("line"),
                    "timestamp_ms": raw.get("timestamp_ms"), "channels": {"i": i_channel, "q": q_channel},
                    "raw_fields": dict(fields), "warnings": warnings,
                })
            elif "processing[sz-observed]" in text.lower():
                event = Evidence(raw.get("source", ""), raw.get("line", 0), text,
                                 raw.get("timestamp_ms"), kind, fields, raw.get("raw_text"))
                observation = _signed_observation(event, kind="sz")
                observation.update({"capture": _bounded_int(fields.get("capture")),
                                   "session_id": session["id"]})
                observations.append(observation)
            elif "processing[near-trigger]" in text.lower():
                event = Evidence(raw.get("source", ""), raw.get("line", 0), text,
                                 raw.get("timestamp_ms"), kind, fields, raw.get("raw_text"))
                observation = _signed_observation(event, kind="near_trigger")
                observation.update({"capture": _bounded_int(fields.get("capture")),
                                   "session_id": session["id"]})
                observations.append(observation)
    return observations


def _transfer_id(fields: dict[str, str]) -> int | None:
    for key in ("transfer_id", "transfer", "id"):
        value = _bounded_int(fields.get(key), maximum=65535)
        if value is not None:
            return value
    return None


def _transfer_number(fields: dict[str, str], *keys: str, maximum: int = _MAX_OBSERVATION_COUNT) -> int | None:
    for key in keys:
        if key in fields:
            return _bounded_int(fields[key], maximum=maximum)
    return None


def _transfer_evidence(raw: dict[str, Any]) -> dict[str, Any]:
    return {"kind": raw.get("kind"), "source": raw.get("source"), "line": raw.get("line"),
            "timestamp_ms": raw.get("timestamp_ms"), "fields": dict(raw.get("fields", {}))}


def _new_transfer(session_id: int, raw: dict[str, Any], *, associated: bool) -> dict[str, Any]:
    fields = raw.get("fields", {})
    channel = _bounded_int(fields.get("channel"), maximum=255)
    transfer_id = _transfer_id(fields)
    return {
        "session_id": session_id, "channel": channel, "transfer_id": transfer_id,
        "associated": associated, "publication_state": "unknown", "packet_length": None,
        "publish_return": None, "fragment_attempts": [], "notify_tx_events": [],
        "terminal_outcome": "unknown", "transfer_state": "unknown",
        "client_receipt": "unknown", "notify_failed": False, "evidence": [],
        "warnings": [], "_started": raw.get("kind") == "shot_result_publish",
    }


def _append_transfer_event(transfer: dict[str, Any], raw: dict[str, Any]) -> None:
    kind = raw.get("kind")
    fields = raw.get("fields", {})
    transfer["evidence"].append(_transfer_evidence(raw))
    if kind == "shot_result_publish":
        state = fields.get("transport_state", fields.get("publication_state"))
        if state:
            transfer["publication_state"] = state
        transfer["packet_length"] = _transfer_number(fields, "packet_length", "total", maximum=768)
        transfer["publish_return"] = _transfer_number(fields, "publish_return", "return", "rc", maximum=255)
        transfer["_started"] = True
        if transfer["publication_state"] == "stored_offline":
            transfer["client_receipt"] = "unknown"
    elif kind == "result_fragment_attempt":
        offset = _transfer_number(fields, "offset", "fragment_offset", maximum=768)
        chunk = _transfer_number(fields, "chunk", "chunk_length", "length", maximum=768)
        frame_len = _transfer_number(fields, "frame_len", "frame_length", maximum=768)
        notify_return = _transfer_number(fields, "notify_rc", "notify_return", "return", "rc", maximum=255)
        status_raw = str(fields.get("status", "unknown")).lower()
        status_number = _bounded_int(fields.get("status"), maximum=255)
        item = {"source": raw.get("source"), "line": raw.get("line"),
                "timestamp_ms": raw.get("timestamp_ms"), "offset": offset, "chunk": chunk,
                "frame_len": frame_len, "notify_return": notify_return,
                "status": status_number if status_number is not None else status_raw,
                "raw_fields": dict(fields)}
        transfer["fragment_attempts"].append(item)
        transfer["_started"] = transfer["_started"] or offset == 0
        if (notify_return not in (None, 0) or (status_number is not None and status_number != 0)
                or status_raw in {
                "failed", "failure", "error", "rejected"}):
            transfer["notify_failed"] = True
    elif kind in {"result_notify_tx_event", "result_notify_tx_observed"}:
        status_raw = str(fields.get("status", fields.get("result", "unknown"))).lower()
        status_number = _bounded_int(fields.get("status", fields.get("result")), maximum=255)
        status = status_number if status_number is not None else status_raw
        item = {"source": raw.get("source"), "line": raw.get("line"),
                "timestamp_ms": raw.get("timestamp_ms"),
                "offset": _transfer_number(fields, "offset", "fragment_offset", "attempt_offset", maximum=768),
                "chunk": _transfer_number(fields, "chunk", "chunk_length", "attempt_chunk", "length", maximum=768),
                "attempt_offset": _transfer_number(fields, "attempt_offset", maximum=768),
                "attempt_chunk": _transfer_number(fields, "attempt_chunk", maximum=768),
                "current_offset": _transfer_number(fields, "current_offset", maximum=768),
                "status": status, "notify_status": status_number,
                "return": _transfer_number(fields, "return", "notify_rc", "rc", maximum=255),
                "raw_fields": dict(fields)}
        transfer["notify_tx_events"].append(item)
        if (item["return"] not in (None, 0)
                or (status_number is not None and status_number != 0)
                or status_raw in {"failed", "failure", "error", "rejected"}):
            transfer["notify_failed"] = True
    elif kind == "result_transfer_terminal":
        terminal_valid = False
        terminal_warning: str | None = None
        state_raw = str(fields.get("state", "")).lower()
        if "state" in fields:
            notify_status = None
            for key in ("notify_status", "status", "return"):
                if key in fields:
                    notify_status = _signed_bounded_int(fields[key], maximum=255)
                    break
            current_offset = _transfer_number(fields, "current_offset", maximum=768)
            length = _transfer_number(fields, "length", "packet_length", maximum=768)
            continuation = _transfer_number(fields, "continuation", maximum=1)
            if notify_status not in (None, 0):
                transfer["notify_failed"] = True
            required = (notify_status is not None, current_offset is not None,
                        length is not None and length > 0, continuation is not None)
            if not all(required) or (current_offset is not None and length is not None
                                     and current_offset > length):
                terminal_warning = "terminal state fields are missing, malformed, or contradictory"
            elif state_raw == "complete":
                terminal_valid = notify_status == 0 and current_offset == length and continuation == 0
                if not terminal_valid:
                    terminal_warning = "complete terminal contradicts notify status, offsets, or continuation"
            elif state_raw == "failed":
                terminal_valid = notify_status != 0
                if not terminal_valid:
                    terminal_warning = "failed terminal has a successful or unknown notify status"
            else:
                terminal_warning = "terminal state is unknown"
            if terminal_valid:
                transfer["terminal_outcome"] = "complete" if state_raw == "complete" else "failed"
            terminal_data = {"state": state_raw, "notify_status": notify_status,
                             "current_offset": current_offset, "length": length,
                             "continuation": continuation}
        else:
            # Keep the older additive event spelling readable for existing
            # recordings.  New state= events are validated above.
            outcome = str(fields.get("outcome", fields.get("terminal", fields.get("status", "unknown")))).lower()
            if outcome in {"complete", "completed", "success", "succeeded"}:
                transfer["terminal_outcome"] = "complete"
                terminal_valid = True
            elif outcome in {"failed", "failure", "error", "aborted", "rejected"}:
                transfer["terminal_outcome"] = "failed"
                terminal_valid = True
            elif outcome in {"pending", "in_progress", "started"}:
                transfer["terminal_outcome"] = "pending"
                terminal_valid = True
            terminal_data = {"state": outcome, "notify_status": None,
                             "current_offset": None, "length": None, "continuation": None}
        if terminal_warning:
            transfer["warnings"].append(terminal_warning)
        terminal_data.update({"source": raw.get("source"), "line": raw.get("line"),
                              "timestamp_ms": raw.get("timestamp_ms"),
                              "outcome": transfer["terminal_outcome"],
                              "valid": terminal_valid, "raw_fields": dict(fields)})
        transfer["terminal"] = terminal_data
    transfer["notify_failures"] = transfer["notify_failed"]
    if transfer["terminal_outcome"] == "complete":
        transfer["transfer_state"] = "complete"
    elif transfer["terminal_outcome"] == "failed":
        transfer["transfer_state"] = "failed"
    elif transfer["fragment_attempts"] or transfer["notify_tx_events"]:
        transfer["transfer_state"] = "pending"
    else:
        transfer["transfer_state"] = "unknown"


def _transfer_observations(sessions: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Group only within a monitor session and observed transfer starts.

    Transfer IDs are intentionally scoped to a session and a new offset-zero
    start.  A callback without a matching start remains a visible unassociated
    observation instead of being attached by sequence or line proximity.
    """
    transfers: list[dict[str, Any]] = []
    for session in sessions:
        session_transfers: list[dict[str, Any]] = []
        for raw in session.get("events", []):
            kind = raw.get("kind")
            if kind not in _TRANSFER_KINDS:
                continue
            fields = raw.get("fields", {})
            channel = _bounded_int(fields.get("channel"), maximum=255)
            if channel not in (None, 4):
                continue
            transfer_id = _transfer_id(fields)
            offset = _transfer_number(fields, "offset", "fragment_offset", maximum=768)
            starts = kind == "shot_result_publish" or (kind == "result_fragment_attempt" and offset == 0)
            candidate: dict[str, Any] | None = None
            if transfer_id is not None:
                same_id = [item for item in session_transfers if item.get("transfer_id") == transfer_id]
                if same_id and kind == "shot_result_publish":
                    # Publication is itself a new observed transfer start;
                    # repeated IDs after reconnects must not be merged.
                    candidate = None
                elif same_id and not (starts and same_id[-1].get("_started") and
                                      any(attempt.get("offset") == 0 for attempt in same_id[-1]["fragment_attempts"])):
                    candidate = same_id[-1]
                elif starts:
                    candidate = None
            elif not starts:
                # No ID means no safe association, even when there is a recent
                # publication on the same channel.
                candidate = None
            if candidate is None:
                candidate = _new_transfer(session["id"], raw, associated=starts)
                session_transfers.append(candidate)
                transfers.append(candidate)
            _append_transfer_event(candidate, raw)
        for item in session_transfers:
            item.pop("_started", None)
            if not item["associated"]:
                item["warnings"].append("transfer evidence has no matched publication or offset-zero start")
    return transfers


def _parse_monitor(source: str, data: bytes) -> tuple[list[dict[str, Any]], list[Evidence]]:
    text = data.decode("utf-8", errors="replace")
    sessions: list[dict[str, Any]] = []
    evidence: list[Evidence] = []
    current: dict[str, Any] | None = None
    pending: list[Evidence] = []
    for line_number, original in enumerate(text.split("\n"), 1):
        # Count LF-delimited physical lines. Some monitor captures contain
        # CRCRLF; stripping only terminator CRs keeps source line provenance
        # aligned with editors and `nl`, without splitting on the extra CR.
        raw_line = original.rstrip("\r")
        line = _ANSI.sub("", raw_line)
        parse_line = _monitor_parse_line(raw_line)
        wall_timestamp = _monitor_wall_timestamp(raw_line)
        timestamp_match = _TIME.search(parse_line)
        timestamp = int(timestamp_match.group(1)) if timestamp_match else None
        reset_kind = _reset_marker_kind(parse_line)
        if reset_kind == "reset":
            current = {"id": len(sessions), "boot_marker": line, "firmware_sha256": None,
                       "timestamp_domain": "esp_uptime_ms", "events": [], "source": source}
            sessions.append(current)
        hash_match = _HASH.search(parse_line)
        if hash_match and current is not None:
            current["firmware_sha256"] = hash_match.group(1)
        kind = reset_kind or _event_kind(parse_line)
        if kind != "log" or hash_match:
            fields = {key: value.strip('"') for key, value in _KV.findall(parse_line)}
            if kind == "stack_overflow":
                task_match = _STACK_OVERFLOW.match(parse_line)
                if task_match:
                    fields["task"] = task_match.group(1)
            item = Evidence(source, line_number, line, timestamp, kind, fields, raw_line, wall_timestamp)
            evidence.append(item)
            if current is None:
                pending.append(item)
            else:
                current["events"].append(item.as_dict())
    if not sessions:
        current = {"id": 0, "boot_marker": None, "firmware_sha256": None,
                   "timestamp_domain": "unknown", "events": [], "source": source}
        current["events"] = [item.as_dict() for item in pending]
        sessions.append(current)
    return sessions, evidence


def _phone_events(exports: Iterable[tuple[str, bytes]]) -> tuple[list[dict[str, Any]], int, list[str]]:
    events: list[dict[str, Any]] = []
    warnings: list[str] = []
    seen: set[str] = set()
    seen_sequences: set[tuple[str, str]] = set()
    duplicate_deliveries = 0
    for source, payload in exports:
        try:
            decoded = json.loads(payload.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            warnings.append(f"phone export {source} malformed: {exc}")
            continue
        candidates: list[dict[str, Any]] = []
        if isinstance(decoded, dict):
            shots = decoded.get("shots")
            if isinstance(shots, list):
                candidates.extend({**x, "_legacy_export": True} for x in shots if isinstance(x, dict))
            latest = decoded.get("latest_shot")
            if isinstance(latest, dict):
                candidates.append({**latest, "_legacy_export": True, "_latest_projection": True})
        elif isinstance(decoded, list):
            # Current DiagnosticsLogRecord export: only complete RX shot evidence counts.
            fragments: dict[tuple[str, str, int, int, int], list[tuple[dict[str, Any], tuple[int, int, int, int, bytes]]]] = {}
            for item in decoded:
                if not isinstance(item, dict):
                    continue
                purpose = str(item.get("purpose", "")).lower()
                direction = str(item.get("direction", "")).lower()
                if "shot" in purpose and direction in ("rx", "receive", "received", "inbound"):
                    # Decode complete OP/1 frames when available. Redacted or
                    # incomplete fragments remain evidence but are unobservable.
                    count = item.get("fragmentCount", item.get("fragment_count"))
                    fragment = _fragment_info(item.get("payloadHex", item.get("payload_hex")))
                    if fragment is not None and ((isinstance(count, int) and count > 1) or fragment[1] > len(fragment[4])):
                        channel = str(item.get("channel", ""))
                        transfer_id, total, offset, flags, fragment_data = fragment
                        timestamp_raw = item.get("timestampUS", item.get("timestamp_us", 0))
                        try:
                            time_bucket = int(timestamp_raw) // 5_000_000
                        except (TypeError, ValueError):
                            time_bucket = 0
                        fragments.setdefault((channel, purpose, transfer_id, total, time_bucket), []).append((item, fragment))
                    else:
                        candidates.append(item)
            for (channel, purpose, transfer_id, total, time_bucket), items in fragments.items():
                spans = sorted((fragment[2], fragment[2] + len(fragment[4]), fragment) for _, fragment in items)
                arrival_offsets = [fragment[2] for _, fragment in items]
                times = [item.get("timestampUS", item.get("timestamp_us")) for item, _ in items]
                numeric_times = [int(t) for t in times if isinstance(t, (int, float))]
                within_window = not numeric_times or max(numeric_times) - min(numeric_times) <= 5_000_000
                middle_flags_clear = all(not (fragment[3] & 0x03) for _, _, fragment in spans[1:-1])
                ordered = all(left < right for left, right in zip(arrival_offsets, arrival_offsets[1:]))
                complete = bool(within_window and ordered and spans and spans[0][0] == 0 and spans[-1][1] == total and spans[0][2][3] & 1 and spans[-1][2][3] & 2 and middle_flags_clear)
                no_overlap = all(left[1] <= right[0] for left, right in zip(spans, spans[1:]))
                covered = sum(end - start for start, end, _ in spans) == total
                if complete and no_overlap and covered:
                    first = dict(items[0][0])
                    assembled = bytearray(total)
                    for start, end, fragment in spans:
                        assembled[start:end] = fragment[4]
                    first["payloadHex"] = bytes(assembled).hex()
                    first["fragmentCount"] = 1
                    candidates.append(first)
                else:
                    # Keep one bounded placeholder so the report explains why
                    # this possible shot cannot be correlated.
                    candidates.append({**items[0][0], "_unobservable_fragment": True})
        for item in candidates:
            sequence = item.get("sequence", item.get("device_sequence"))
            if sequence is None:
                summary = str(item.get("summary", ""))
                match = re.search(r"(?:sequence|seq)[=: ]+(\d+)", summary, re.I)
                sequence = int(match.group(1)) if match else None
            timestamp = item.get("timestamp_us", item.get("timestampUS"))
            payload_hex = item.get("payloadHex", item.get("payload_hex"))
            decoded_type = None
            payload_warning = None
            legacy = bool(item.get("_legacy_export"))
            if item.get("_unobservable_fragment"):
                payload_warning = "phone frame fragments are incomplete, redacted, or have a gap"
            elif payload_hex and isinstance(payload_hex, str) and not item.get("redacted", item.get("redacted_bytes", False)):
                sequence, payload_warning = _decode_shot_frame(payload_hex)
                if payload_warning is None:
                    decoded_type = 8
            elif isinstance(item.get("fragmentCount"), int) and item.get("fragmentCount", 0) > 1:
                payload_warning = "phone frame fragments require complete unredacted reassembly"
            elif item.get("redacted", item.get("redacted_bytes", False)):
                payload_warning = "phone payload is redacted; frame cannot be decoded"
            elif not legacy:
                payload_warning = "current diagnostics record has no complete frame; sequence is unobservable"
            device_id = item.get("device_id") or item.get("deviceID")
            # Delivery IDs/timestamps change on reconnect; an identical
            # unredacted frame is the stable duplicate key.
            key = json.dumps([device_id, sequence, payload_hex or timestamp], sort_keys=True)
            event = {"source": source, "sequence": sequence, "timestamp_us": timestamp,
                     "device_id": device_id, "boot_id": item.get("boot_id", item.get("bootID")),
                     "decoded_type": decoded_type, "raw": item}
            if payload_warning:
                event["warning"] = payload_warning
            sequence_key = (str(device_id or ""), str(sequence))
            if key in seen or (device_id is None and sequence is not None and sequence_key in seen_sequences):
                if not item.get("_latest_projection"):
                    duplicate_deliveries += 1
                    event["classification"] = "resync_repeated_delivery"
                else:
                    event["classification"] = "duplicate_export_projection"
            elif payload_warning and not legacy:
                event["classification"] = "unobservable"
            else:
                seen.add(key)
                if sequence is not None:
                    seen_sequences.add(sequence_key)
                event["classification"] = "observed"
            events.append(event)
    return events, duplicate_deliveries, warnings


def analyze_monitor(monitors: Iterable[tuple[str, bytes]], *, phone_exports: Iterable[tuple[str, bytes]] = (), max_bytes: int = 32 * 1024 * 1024) -> ReliabilityResult:
    if max_bytes <= 0:
        raise ValueError("max_bytes must be positive")
    sessions: list[dict[str, Any]] = []
    evidence: list[dict[str, Any]] = []
    input_truncations: list[str] = []
    bounded_monitors: list[tuple[str, bytes]] = []
    for source, data in monitors:
        if len(data) > max_bytes:
            input_truncations.append(source)
        bounded_monitors.append((source, data[:max_bytes]))
    bounded_phones: list[tuple[str, bytes]] = []
    for source, data in phone_exports:
        if len(data) > max_bytes:
            input_truncations.append(source)
        bounded_phones.append((source, data[:max_bytes]))
    for source, data in bounded_monitors:
        parsed_sessions, parsed_evidence = _parse_monitor(source, data)
        base = len(sessions)
        for parsed_index, session in enumerate(parsed_sessions):
            session["id"] = base + session["id"]
            # This is per monitor input, not the merged session list: an EOF
            # in one independent file must not be treated as interrupted by
            # a reset found in a later file.
            session["_has_following_reset"] = parsed_index < len(parsed_sessions) - 1
            sessions.append(session)
        evidence.extend(item.as_dict() for item in parsed_evidence)
    attempts: list[dict[str, Any]] = []
    for session_index, session in enumerate(sessions):
        current: dict[str, Any] | None = None
        for event in session["events"]:
            kind = event["kind"]
            if kind == "capture_first_rx":
                current = {"session_id": session["id"], "start": event, "complete": None,
                           "rearm": None, "processing": [], "result_evidence": [],
                           "fatal_evidence": [], "classification": "unknown", "outcome": "unknown"}
                attempts.append(current)
            elif kind == "capture_complete":
                if current is None or current.get("complete") is not None:
                    current = {"session_id": session["id"], "start": None, "complete": event,
                               "rearm": None, "processing": [], "result_evidence": [],
                               "fatal_evidence": [], "classification": "unknown", "outcome": "unknown"}
                    attempts.append(current)
                else:
                    current["complete"] = event
                    start_time = (current.get("start") or {}).get("timestamp_ms")
                    complete_time = event.get("timestamp_ms")
                    if start_time is not None and complete_time is not None:
                        current.setdefault("timing_ms", {})["capture_to_complete"] = complete_time - start_time
                    start_seq = current["start"].get("fields", {}).get("sequence")
                    complete_seq = event.get("fields", {}).get("sequence")
                    current["classification"] = "definite" if start_seq and start_seq == complete_seq else "ambiguous"
            elif kind == "capture_failed":
                if current is None:
                    current = {"session_id": session["id"], "start": None, "complete": None,
                               "rearm": None, "processing": [], "result_evidence": [],
                               "fatal_evidence": [], "classification": "unknown", "outcome": "failed"}
                    attempts.append(current)
                current["failure_evidence"] = event
                current["outcome"] = "failed"
            elif current is not None and kind in ("rearm", "rearm_success"):
                if kind == "rearm_success":
                    current["rearm"] = event
                    current["rearm_success"] = event
                else:
                    current["rearm_start"] = event
                complete_time = (current.get("complete") or {}).get("timestamp_ms")
                rearm_time = event.get("timestamp_ms")
                if complete_time is not None and rearm_time is not None:
                    current.setdefault("timing_ms", {})["complete_to_rearm"] = rearm_time - complete_time
                if (kind == "rearm_success" and current.get("complete") is not None
                        and not current.get("fatal_evidence")
                        and current.get("outcome") != "failed"):
                    current["outcome"] = "rearmed"
            elif current is not None and kind in ("stack_overflow", "brownout_confirmed"):
                current.setdefault("fatal_evidence", []).append(event)
                if (current.get("complete") is not None
                        and current.get("rearm_success") is None
                        and current.get("outcome") not in ("failed", "interrupted")):
                    current["outcome"] = "interrupted"
                elif current.get("complete") is None:
                    current["outcome"] = "failed"
            elif current is not None and kind == "partial_reset":
                # A damaged reset marker is an uncertainty barrier.  Keep the
                # evidence, but never attach post-barrier timings to the
                # pre-barrier attempt.
                current["uncertainty_barrier"] = event
                if (current.get("complete") is not None
                        and current.get("rearm_success") is None
                        and current.get("outcome") not in ("failed", "interrupted")):
                    current["outcome"] = "unknown"
                current = None
            elif current is not None and kind == "processing_stage":
                if current["processing"] and current["processing"][-1].get("timestamp_ms") is not None and event.get("timestamp_ms") is not None:
                    current.setdefault("timing_ms", {}).setdefault("processing_stage_gaps", []).append(
                        event["timestamp_ms"] - current["processing"][-1]["timestamp_ms"])
                current["processing"].append(event)
            elif current is not None and kind == "result_evidence":
                current["result_evidence"].append(event)
        # EOF is not proof of loss or failure.  An attempt without an explicit
        # fatal/failure/rearm outcome remains unknown.
        if current is not None and current.get("outcome") not in ("failed", "interrupted", "rearmed"):
            # A clean reset starting the next session proves that this
            # unresolved attempt was interrupted. EOF on the final session
            # remains unknown.
            current["outcome"] = "interrupted" if session.get("_has_following_reset") else "unknown"

    for session in sessions:
        session.pop("_has_following_reset", None)
    phone_events, duplicate_deliveries, phone_warnings = _phone_events(bounded_phones)
    capture_observations = _capture_observations(sessions)
    transfer_observations = _transfer_observations(sessions)
    # Sequence is a useful hint only when a single boot has one occurrence; repeated/reset IDs remain ambiguous.
    by_sequence: dict[str, list[dict[str, Any]]] = {}
    for attempt in attempts:
        complete = attempt.get("complete") or {}
        seq = complete.get("fields", {}).get("sequence")
        if seq is not None:
            by_sequence.setdefault(str(seq), []).append(attempt)
    for attempt in attempts:
        complete = attempt.get("complete") or {}
        seq = complete.get("fields", {}).get("sequence")
        matches = [event for event in phone_events if seq is not None and str(event.get("sequence")) == str(seq)
                   and event.get("classification") == "observed"]
        attempt_device = complete.get("fields", {}).get("device_id") or complete.get("fields", {}).get("deviceID")
        identity_match = bool(attempt_device and matches[0].get("device_id") == attempt_device) if len(matches) == 1 else False
        attempt_boot = complete.get("fields", {}).get("boot_id") or complete.get("fields", {}).get("bootID")
        boot_match = bool(attempt_boot and matches[0].get("boot_id") == attempt_boot) if len(matches) == 1 else False
        if (len(matches) == 1 and identity_match and boot_match and len(by_sequence.get(str(seq), [])) == 1 and len(sessions) == 1):
            classification = "definite"
        elif matches:
            classification = "ambiguous"
        else:
            classification = "unobserved"
        attempt["phone_match"] = classification
    warnings = phone_warnings
    wdt_warnings = sum(1 for item in evidence if item["kind"] == "wdt_warning")
    resets = sum(1 for item in evidence if item["kind"] == "reset")
    partial_resets = sum(1 for item in evidence if item["kind"] == "partial_reset")
    stack_overflows = sum(1 for item in evidence if item["kind"] == "stack_overflow")
    brownout_confirmed = sum(1 for item in evidence if item["kind"] == "brownout_confirmed")
    brownout_partial = sum(1 for item in evidence if item["kind"] == "brownout_partial")
    uart = [item for item in evidence if item["kind"] == "uart_recovery"]
    memory = [item for item in evidence if "mem[" in item["text"].lower() or "stack_hw_bytes" in item["text"].lower()]
    rearm_successes = sum(1 for item in evidence if "rearm-success" in item["text"].lower())
    summary = {"sessions": len(sessions), "attempts": len(attempts), "complete_attempts": sum(1 for a in attempts if a.get("complete")),
               "in_progress_attempts": sum(1 for a in attempts if a.get("start") and not a.get("complete")),
               "attempt_outcomes": {outcome: sum(1 for a in attempts if a.get("outcome") == outcome)
                                    for outcome in ("rearmed", "failed", "interrupted", "unknown")},
               "wdt_warnings": wdt_warnings, "resets": resets, "confirmed_boots": resets,
               "partial_reset_markers": partial_resets, "stack_overflows": stack_overflows,
               "brownout_confirmed": brownout_confirmed, "brownout_partial": brownout_partial,
               "fatal_evidence": stack_overflows + brownout_confirmed,
               "uart_recovery_records": len(uart),
               "uart_timeouts": sum(int(x["fields"].get("timeouts", 0)) for x in uart if x["fields"].get("timeouts", "0").isdigit()),
               "parser_failures": sum(1 for x in evidence if x["kind"] == "parser_failure"),
               "memory_observations": len(memory), "rearm_successes": rearm_successes,
               "phone_duplicate_deliveries": duplicate_deliveries, "phone_warnings": warnings,
               "capture_observations": len(capture_observations),
               "iq_observations": sum(1 for item in capture_observations if item.get("kind") == "iq"),
               "sz_observations": sum(1 for item in capture_observations if item.get("kind") == "sz"),
               "near_trigger_observations": sum(1 for item in capture_observations if item.get("kind") == "near_trigger"),
               "transfer_observations": len(transfer_observations),
               "transfer_complete": sum(1 for item in transfer_observations if item.get("terminal_outcome") == "complete"),
               "transfer_failed": sum(1 for item in transfer_observations if item.get("terminal_outcome") == "failed")}
    if input_truncations:
        summary["input_truncations"] = input_truncations
    return ReliabilityResult(sessions=sessions, attempts=attempts,
                             correlations=[{"attempt_index": i, "classification": a.get("phone_match", "unobserved"),
                                            "sequence": (a.get("complete") or {}).get("fields", {}).get("sequence")} for i, a in enumerate(attempts)],
                             evidence=evidence, phone_events=phone_events, summary=summary,
                             capture_observations=capture_observations,
                             transfer_observations=transfer_observations)


def render_report(result: ReliabilityResult, output_dir: Path, *, filename: str = "host-diagnostics.html") -> Path:
    output_dir.mkdir(parents=True, exist_ok=True)
    target = output_dir / filename
    if target.exists():
        index = 2
        while (candidate := output_dir / f"{target.stem}-{index}{target.suffix}").exists():
            index += 1
        target = candidate
    data = json.dumps(result.as_dict(), ensure_ascii=True, separators=(",", ":")).replace("<", "\\u003c").replace(">", "\\u003e")
    rows = "".join(
        f"<tr><td>{a.get('session_id')}</td>"
        f"<td>{html.escape(str((a.get('complete') or {}).get('fields', {}).get('sequence', '—')))}</td>"
        f"<td>{html.escape(str(a.get('outcome', 'unknown')))}</td>"
        f"<td>{html.escape(str(a.get('phone_match', 'unobserved')))}</td>"
        f"<td>{html.escape(json.dumps(a.get('timing_ms', {}), sort_keys=True))}</td></tr>"
        for a in result.attempts
    )
    def source_link(source: Any, line: Any) -> str:
        label = f"{source}:{line}"
        source_text = str(source)
        # Bundle reports use inputs/... source names.  Keep links relative to
        # reports/ so copied bundles remain portable; absolute or URI-like
        # names stay escaped text and retain their provenance.
        if source_text and not source_text.startswith(("/", "\\")) and "://" not in source_text:
            href = "../" + source_text.lstrip("./") + f"#L{line}"
            return f'<a href="{html.escape(href, quote=True)}">{html.escape(label)}</a>'
        return html.escape(label)

    evidence_kinds = {"stack_overflow", "brownout_confirmed", "reset",
                      "wdt_warning", "capture_failed", "brownout_partial",
                      "partial_reset"}
    confirmed_kinds = {"stack_overflow", "brownout_confirmed", "reset", "capture_failed"}
    warning_kinds = {"wdt_warning"}
    def evidence_rows(kinds: set[str]) -> str:
        rows = []
        for item in result.evidence:
            kind = item.get("kind")
            if kind not in kinds:
                continue
            certainty = ("confirmed" if kind in confirmed_kinds else
                         "warning" if kind in warning_kinds else "partial/uncertain")
            rows.append(
                f"<li><strong>{certainty}</strong> <code>{html.escape(str(kind))}</code> "
                f"({source_link(item.get('source'), item.get('line'))}): "
                f"{html.escape(str(item.get('text')))}</li>"
            )
        return "".join(rows) or "<li>None observed</li>"
    confirmed_section = evidence_rows(confirmed_kinds | warning_kinds)
    uncertain_section = evidence_rows(evidence_kinds - confirmed_kinds - warning_kinds)
    fatal_section = (f"<h2 id=\"fatal_evidence\">Crash and reset evidence</h2>"
                     f"<h3>Confirmed and warning evidence</h3><ul>{confirmed_section}</ul>"
                     f"<h3>Partial or uncertain evidence</h3><ul>{uncertain_section}</ul>")
    def display(value: Any) -> str:
        return "unknown" if value is None else str(value)

    def percent(metric: dict[str, Any]) -> str:
        fraction = metric.get("fraction")
        return "unknown" if fraction is None else f"{fraction * 100:.4f}%"

    def iq_detail_rows(item: dict[str, Any]) -> str:
        rows: list[str] = []
        for channel_name in ("i", "q"):
            channel = item.get("channels", {}).get(channel_name, {})
            edge16 = channel.get("edge16", {})
            observed_min = channel.get("observed_min", {})
            observed_max = channel.get("observed_max", {})
            rows.append(
                f"<tr><td>iq/{channel_name}</td><td>{html.escape(display(item.get('capture')))}</td>"
                f"<td>{source_link(item.get('source'), item.get('line'))}</td>"
                f"<td>{html.escape(display(channel.get('valid')))}</td>"
                f"<td>count {html.escape(display(channel.get('count')))}; extrema "
                f"{html.escape(display(channel.get('min')))}..{html.escape(display(channel.get('max')))}; "
                f"exact 0/4095 {html.escape(display(channel.get('exact_zero')))} / {html.escape(display(channel.get('exact_4095')))}</td>"
                f"<td>edge16 {html.escape(percent(edge16))} ({html.escape(display(edge16.get('population')))} samples); "
                f"longest run {html.escape(display(edge16.get('longest_run')))} samples; "
                f"observed min {html.escape(display(observed_min.get('population')))} samples / run {html.escape(display(observed_min.get('longest_run')))}; "
                f"observed max {html.escape(display(observed_max.get('population')))} samples / run {html.escape(display(observed_max.get('longest_run')))}</td></tr>"
            )
        return "".join(rows)

    def signed_detail_row(item: dict[str, Any]) -> str:
        strongest = item.get("strongest", {})
        positive = strongest.get("positive", {})
        negative = strongest.get("negative", {})
        def peak_text(peak: dict[str, Any]) -> str:
            if not peak.get("valid"):
                return "unknown"
            return f"speed {display(peak.get('speed'))}, magnitude {display(peak.get('magnitude'))}"
        return (
            f"<tr><td>{html.escape(display(item.get('kind')))}</td><td>{html.escape(display(item.get('capture')))}</td>"
            f"<td>{source_link(item.get('source'), item.get('line'))}</td>"
            f"<td>{html.escape(display(item.get('valid')))}</td>"
            f"<td>records {html.escape(display(item.get('records')))}; positive/negative/zero "
            f"{html.escape(display(item.get('positive_count')))} / {html.escape(display(item.get('negative_count')))} / {html.escape(display(item.get('zero_count')))}; "
            f"strongest positive {html.escape(peak_text(positive))}; strongest negative {html.escape(peak_text(negative))}; "
            f"physical direction {html.escape(display(item.get('physical_trigger_direction')))}</td></tr>"
        )

    capture_rows = "".join(
        iq_detail_rows(item) if item.get("kind") == "iq" else signed_detail_row(item)
        for item in result.capture_observations
    )
    def transfer_sources(item: dict[str, Any]) -> str:
        return ", ".join(
            source_link(ev.get("source"), ev.get("line"))
            for ev in item.get("evidence", [])
        )
    transfer_rows = "".join(
        f"<tr><td>{html.escape(str(item.get('session_id')))}</td>"
        f"<td>{html.escape(str(item.get('channel', 'unknown')))}</td>"
        f"<td>{html.escape(str(item.get('transfer_id', 'unknown')))}</td>"
        f"<td>{html.escape(str(item.get('publication_state', 'unknown')))}</td>"
        f"<td>{html.escape(str(item.get('transfer_state', 'unknown')))}</td>"
        f"<td>{html.escape(str(item.get('terminal_outcome', 'unknown')))}</td>"
        f"<td>{html.escape(str(item.get('client_receipt', 'unknown')))}</td>"
        f"<td>{transfer_sources(item)}</td></tr>"
        for item in result.transfer_observations
    )
    observations_section = (
        "<h2>Capture observations</h2>"
        "<p>IQ edge populations, extrema, and run lengths are observations. They do not establish clipping; unknown values remain unknown.</p>"
        "<table><thead><tr><th>kind/channel</th><th>capture</th><th>source</th><th>valid</th><th>observed values</th><th>edge/run and signed evidence</th></tr></thead>"
        f"<tbody>{capture_rows or '<tr><td colspan=\"6\">None observed</td></tr>'}</tbody></table>"
        "<h2>Channel 4 transfer evidence</h2>"
        "<p>Local notify initiation and transmit completion do not establish client receipt."
        " Missing callbacks and terminal records remain pending or unknown.</p>"
        "<table><thead><tr><th>session</th><th>channel</th><th>transfer ID</th><th>publication</th>"
        "<th>local state</th><th>terminal</th><th>client receipt</th><th>evidence</th></tr></thead>"
        f"<tbody>{transfer_rows or '<tr><td colspan=\"8\">None observed</td></tr>'}</tbody></table>"
    )
    target.write_text(f'''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>OPSLaunch host diagnostics</title><style>body{{font:14px system-ui,sans-serif;max-width:1100px;margin:1rem auto;color:#17202a}}table{{border-collapse:collapse;width:100%}}td,th{{padding:.4rem;border-bottom:1px solid #ddd;text-align:left}}pre{{white-space:pre-wrap}}code{{white-space:pre-wrap}}</style><h1>OPSLaunch host diagnostics</h1><p>Sessions: {result.summary['sessions']} · attempts: {result.summary['attempts']} · complete: {result.summary['complete_attempts']} · in progress: {result.summary['in_progress_attempts']} · WDT reports: {result.summary['wdt_warnings']} · boot/reset markers: {result.summary['resets']} · partial reset markers: {result.summary['partial_reset_markers']} · stack overflows: {result.summary['stack_overflows']} · brownout reports: {result.summary['brownout_confirmed']} confirmed / {result.summary['brownout_partial']} partial · rearm successes: {result.summary['rearm_successes']} · memory observations: {result.summary['memory_observations']}</p><table><thead><tr><th>session</th><th>complete sequence</th><th>attempt outcome</th><th>phone correlation</th><th>timing evidence (ms)</th></tr></thead><tbody>{rows or '<tr><td colspan="5">No attempts observed</td></tr>'}</tbody></table>{fatal_section}{observations_section}<h2>Warnings</h2><pre>{html.escape(json.dumps(result.summary.get('phone_warnings', []), indent=2))}</pre><script>const REPORT={data};</script></html>''', encoding="utf-8")
    return target
