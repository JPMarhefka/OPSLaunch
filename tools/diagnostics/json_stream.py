"""Bounded JSON object extraction from noisy monitor/serial streams."""

from __future__ import annotations

from dataclasses import dataclass, field
import json
from typing import Any, Iterator


@dataclass
class JsonRecord:
    value: dict[str, Any]
    source: str
    offset: int
    line: int
    raw: str
    warnings: list[str] = field(default_factory=list)


def extract_json_objects(data: bytes | str, *, source: str = "<input>", max_objects: int = 100_000) -> Iterator[JsonRecord]:
    """Yield complete JSON objects, ignoring non-JSON bytes and retaining provenance.

    The function scans balanced braces and never evaluates arbitrary text. Warnings are
    also exposed on ``extract_json_objects.warnings`` for callers consuming the iterator.
    """
    warnings: list[str] = []
    extract_json_objects.warnings = warnings  # type: ignore[attr-defined]
    text = data.decode("utf-8", errors="replace") if isinstance(data, bytes) else data
    decoder = json.JSONDecoder()
    i = 0
    count = 0
    n = len(text)
    while i < n and count < max_objects:
        start = text.find("{", i)
        if start < 0:
            break
        depth = 0
        in_string = False
        escaped = False
        end: int | None = None
        j = start
        while j < n:
            ch = text[j]
            if in_string:
                if escaped:
                    escaped = False
                elif ch == "\\":
                    escaped = True
                elif ch == '"':
                    in_string = False
            elif ch == '"':
                in_string = True
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    end = j + 1
                    break
            j += 1
        if end is None:
            message = f"incomplete JSON object at offset {start}"
            warnings.append(message)
            break
        candidate = text[start:end]
        try:
            value, consumed = decoder.raw_decode(candidate)
            if not isinstance(value, dict) or consumed != len(candidate):
                raise ValueError("object has trailing data")
        except (json.JSONDecodeError, ValueError) as exc:
            warnings.append(f"malformed JSON object at offset {start}: {exc}")
            i = end
            continue
        count += 1
        warning_copy = list(warnings)
        yield JsonRecord(value=value, source=source, offset=start,
                         line=text.count("\n", 0, start) + 1, raw=candidate,
                         warnings=warning_copy)
        i = end
    if count >= max_objects and i < n:
        warnings.append(f"object limit reached ({max_objects}); remaining input omitted")


extract_json_objects.warnings = []  # type: ignore[attr-defined]
