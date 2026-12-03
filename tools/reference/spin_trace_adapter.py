#!/usr/bin/env python3
"""Frame-local instrumentation for the locked OpenFlight ``detect_spin`` path.

The adapter deliberately observes one real ``detect_spin`` invocation.  It does
not duplicate the algorithm: NumPy/SciPy call wrappers record the returned
values and ``sys.settrace`` retains the authoritative frame locals and helper
returns.  This file is development-only and is never imported by product C.
"""

from __future__ import annotations

import functools
import hashlib
import json
import sys
from pathlib import Path
from typing import Any, Callable


INSTRUMENTATION_VERSION = "ops243-spin-trace-v1"
TRACE_FUNCTIONS = frozenset(
    {
        "detect_spin",
        "_ball_signal_end_sample",
        "_local_noise_floor",
        "_spin_peak_is_persistent",
        "_build_spin_candidates",
        "_phase_spin_confirmation",
        "_phase_spin_candidate",
        "_select_spin_peak",
    }
)

# The source hash in the generated manifest pins these line anchors to the
# supplied snapshot.  A changed authoritative source must fail generation
# rather than silently producing stage data from a shifted frame layout.
EXPECTED_LINE_MAP = {
    "_local_noise_floor": 588,
    "_spin_peak_is_persistent": 625,
    "_ball_signal_end_sample": 662,
    "detect_spin": 809,
    "_build_spin_candidates": 1275,
    "_phase_spin_confirmation": 1332,
    "_phase_spin_candidate": 1385,
    "_select_spin_peak": 1452,
}
LINE_MAP_SHA256 = hashlib.sha256(
    (json.dumps(EXPECTED_LINE_MAP, sort_keys=True) + "\n").encode("utf-8")
).hexdigest()


class SpinTrace:
    """Collect actual locals, helper returns, and wrapped numeric call values."""

    def __init__(self, processor_path: Path) -> None:
        self.processor_path = processor_path.resolve()
        self.detect_locals: dict[str, Any] = {}
        self.detect_line_locals: list[dict[str, Any]] = []
        self.detect_return: Any = None
        self.helper_returns: list[dict[str, Any]] = []
        self.calls: dict[str, list[dict[str, Any]]] = {
            "butter": [],
            "sosfiltfilt": [],
            "polyfit": [],
            "find_peaks": [],
        }

    def _is_processor_frame(self, frame: Any) -> bool:
        try:
            return Path(frame.f_code.co_filename).resolve() == self.processor_path
        except OSError:
            return False

    def global_trace(self, frame: Any, event: str, arg: Any) -> Any:
        if event == "call" and self._is_processor_frame(frame):
            if frame.f_code.co_name in TRACE_FUNCTIONS:
                return self.local_trace
        return None

    def local_trace(self, frame: Any, event: str, arg: Any) -> Any:
        function = frame.f_code.co_name
        if event == "line" and function == "detect_spin":
            self.detect_line_locals.append(
                {"line": frame.f_lineno, "locals": dict(frame.f_locals)}
            )
        if event == "return":
            locals_snapshot = dict(frame.f_locals)
            if function == "detect_spin":
                self.detect_locals = locals_snapshot
                self.detect_return = arg
            else:
                caller = frame.f_back.f_code.co_name if frame.f_back is not None else None
                self.helper_returns.append(
                    {
                        "function": function,
                        "caller": caller,
                        "line": frame.f_lineno,
                        "locals": locals_snapshot,
                        "value": arg,
                    }
                )
            return None
        return self.local_trace

    def record_call(self, name: str, args: tuple[Any, ...], value: Any) -> None:
        self.calls[name].append({"args": args, "value": value})

    def call_records(self, function: str, caller: str | None = None) -> list[dict[str, Any]]:
        return [
            record
            for record in self.helper_returns
            if record["function"] == function
            and (caller is None or record["caller"] == caller)
        ]


def validate_line_map(processor: Any) -> None:
    """Reject a source snapshot whose traced function anchors moved."""

    actual = {
        name: int(getattr(processor, name).__code__.co_firstlineno)
        for name in EXPECTED_LINE_MAP
    }
    if actual != EXPECTED_LINE_MAP:
        raise RuntimeError(
            f"detect_spin trace line map changed: expected {EXPECTED_LINE_MAP}, got {actual}"
        )


def _wrapper(trace: SpinTrace, name: str, function: Callable[..., Any]) -> Callable[..., Any]:
    @functools.wraps(function)
    def wrapped(*args: Any, **kwargs: Any) -> Any:
        value = function(*args, **kwargs)
        trace.record_call(name, args, value)
        return value

    return wrapped


def run_actual_detect_spin(
    processor: Any,
    processor_module: Any,
    capture: Any,
    ball_speed_mph: float,
    ball_timestamp_ms: float,
    expected_spin_rpm: float | None = None,
) -> tuple[Any, SpinTrace]:
    """Invoke the actual method once while retaining its stage evidence."""

    validate_line_map(processor)
    trace = SpinTrace(Path(processor_module.__file__))
    originals = {
        "butter": processor_module.butter,
        "sosfiltfilt": processor_module.sosfiltfilt,
        "find_peaks": processor_module.find_peaks,
        "polyfit": processor_module.np.polyfit,
    }
    processor_module.butter = _wrapper(trace, "butter", originals["butter"])
    processor_module.sosfiltfilt = _wrapper(trace, "sosfiltfilt", originals["sosfiltfilt"])
    processor_module.find_peaks = _wrapper(trace, "find_peaks", originals["find_peaks"])
    processor_module.np.polyfit = _wrapper(trace, "polyfit", originals["polyfit"])
    previous_trace = sys.gettrace()
    sys.settrace(trace.global_trace)
    try:
        result = processor.detect_spin(
            capture,
            ball_speed_mph=ball_speed_mph,
            ball_timestamp_ms=ball_timestamp_ms,
            expected_spin_rpm=expected_spin_rpm,
        )
    finally:
        sys.settrace(previous_trace)
        processor_module.butter = originals["butter"]
        processor_module.sosfiltfilt = originals["sosfiltfilt"]
        processor_module.find_peaks = originals["find_peaks"]
        processor_module.np.polyfit = originals["polyfit"]
    if trace.detect_return is not result:
        raise RuntimeError("trace did not capture the actual detect_spin return")
    return result, trace
