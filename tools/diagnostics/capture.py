"""Optional passive serial capture. No commands are ever sent to a device."""

from __future__ import annotations

from dataclasses import dataclass
import json
from pathlib import Path
import time
from typing import Any, Callable


@dataclass
class CaptureResult:
    data: bytes
    port: str
    baud: int
    chunks: list[dict[str, Any]]
    output_dir: Path | None = None
    termination_reason: str = "complete"


def capture_from_serial(serial: Any, *, port: str, baud: int, max_bytes: int,
                        duration: float | None = None, clock: Callable[[], float] = time.monotonic) -> CaptureResult:
    if max_bytes <= 0:
        raise ValueError("max_bytes must be positive")
    # Best-effort modem-line safety before opening is handled by capture_port;
    # setting these on an injected/open object remains safe and observable.
    for attribute in ("dtr", "rts"):
        try:
            setattr(serial, attribute, False)
        except Exception:
            pass
    started = clock()
    data = bytearray()
    chunks: list[dict[str, Any]] = []
    termination_reason = "max_bytes"
    try:
        while len(data) < max_bytes:
            if duration is not None and clock() - started >= duration:
                termination_reason = "duration"
                break
            block = serial.read(min(4096, max_bytes - len(data)))
            if block:
                offset = len(data)
                data.extend(block[: max_bytes - len(data)])
                chunks.append({"offset": offset, "length": len(data) - offset,
                               "monotonic_s": clock() - started})
            # Empty reads are normal between sensor records. Continue until
            # the finite byte/duration bound or Ctrl-C/error; callers that use
            # a non-blocking fake can still terminate via KeyboardInterrupt.
    except KeyboardInterrupt:
        termination_reason = "keyboard_interrupt"
    except Exception as exc:
        termination_reason = f"read_error:{type(exc).__name__}"
    finally:
        serial.close()
    return CaptureResult(bytes(data), port, int(baud), chunks, termination_reason=termination_reason)


def capture_port(port: str, baud: int, output_dir: Path, *, max_bytes: int = 16 * 1024 * 1024,
                 duration: float | None = 30.0) -> CaptureResult:
    if not port:
        raise ValueError("--port is required; ports are never auto-discovered")
    if baud <= 0:
        raise ValueError("--baud must be positive")
    if max_bytes <= 0:
        raise ValueError("max_bytes must be positive")
    if duration is not None and duration <= 0:
        raise ValueError("duration must be positive")
    output_dir.parent.mkdir(parents=True, exist_ok=True)
    selected_dir = None
    for index in range(1, 10_000):
        candidate = output_dir if index == 1 else output_dir.parent / f"{output_dir.name}-{index}"
        try:
            candidate.mkdir()
            selected_dir = candidate
            break
        except FileExistsError:
            continue
    if selected_dir is None:
        raise RuntimeError("unable to reserve a non-overwriting capture directory")
    try:
        import serial  # type: ignore
    except ImportError as exc:
        raise RuntimeError("serial capture requires optional pyserial; offline modes do not") from exc
    # Construct closed, configure modem lines, then open explicitly. This still
    # cannot guarantee a USB adapter will not pulse lines; document that limit.
    connection = serial.Serial(port=None, baudrate=baud, timeout=0.2)
    connection.dtr = False
    connection.rts = False
    connection.port = port
    connection.open()
    result = capture_from_serial(connection, port=port, baud=baud, max_bytes=max_bytes, duration=duration)
    with (selected_dir / "rx.bin").open("xb") as raw_file:
        raw_file.write(result.data)
    with (selected_dir / "chunks.jsonl").open("x", encoding="utf-8") as stream:
        for chunk in result.chunks:
            stream.write(json.dumps(chunk, sort_keys=True) + "\n")
    with (selected_dir / "capture.json").open("x", encoding="utf-8") as meta:
        meta.write(json.dumps({"port": port, "baud": baud,
            "bytes": len(result.data), "passive": True, "writes": 0,
            "termination_reason": result.termination_reason}, indent=2) + "\n")
    result.output_dir = selected_dir
    return result
