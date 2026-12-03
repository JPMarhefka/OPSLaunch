"""Command-line entry points for offline OPSLaunch host diagnostics."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys
import time

from .capture import capture_port
from .bundle import create_bundle, DEFAULT_MAX_BYTES
from .reliability import analyze_monitor, render_report
from .sz import load_input, render_viewer


def _unique(directory: Path, filename: str) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    candidate = directory / filename
    if not candidate.exists():
        return candidate
    stem, suffix = candidate.stem, candidate.suffix
    index = 2
    while (candidate := directory / f"{stem}-{index}{suffix}").exists():
        index += 1
    return candidate


def _read_limited(path: Path, maximum: int) -> tuple[bytes, bool]:
    if maximum <= 0:
        raise ValueError("--max-bytes must be positive")
    with path.open("rb") as stream:
        data = stream.read(maximum + 1)
    return data[:maximum], len(data) > maximum


def _analyze(args: argparse.Namespace) -> int:
    monitors = []
    truncations = []
    for path in args.monitor:
        data, truncated = _read_limited(path, args.max_bytes)
        monitors.append((str(path), data))
        if truncated: truncations.append(str(path))
    phones = []
    for path in args.phone:
        data, truncated = _read_limited(path, args.max_bytes)
        phones.append((str(path), data))
        if truncated: truncations.append(str(path))
    result = analyze_monitor(monitors, phone_exports=phones)
    if truncations:
        result.summary["input_truncations"] = truncations
    args.output_dir.mkdir(parents=True, exist_ok=True)
    json_path = _unique(args.output_dir, "host-diagnostics.json")
    json_path.write_text(json.dumps(result.as_dict(), indent=2, sort_keys=True) + "\n", encoding="utf-8")
    html_path = render_report(result, args.output_dir)
    print(json.dumps({"json": str(json_path), "html": str(html_path), "summary": result.summary}, indent=2, sort_keys=True))
    return 0


def _sz(args: argparse.Namespace, *, sleep=time.sleep) -> int:
    if args.follow and args.input.is_dir():
        raise ValueError("--follow requires a growing file, not a directory")
    follow_paths: dict[str, Path | None] = {"normalized": None, "viewer": None}
    follow_stat: list[tuple[int, int] | None] = [None]
    def run_once() -> None:
        result = load_input(args.input, max_bytes=args.max_bytes, max_points=args.max_points)
        try:
            stat = args.input.stat()
            current_stat = (stat.st_ino, stat.st_size)
            if follow_stat[0] is not None and (current_stat[0] != follow_stat[0][0] or current_stat[1] < follow_stat[0][1]):
                result.warnings.append("follow input rotated or truncated; capture history restarted from current file")
            follow_stat[0] = current_stat
        except OSError:
            pass
        args.output_dir.mkdir(parents=True, exist_ok=True)
        if args.follow and follow_paths["normalized"] is None:
            follow_paths["normalized"] = _unique(args.output_dir, "sz-normalized.json")
        normalized = follow_paths["normalized"] if args.follow else _unique(args.output_dir, "sz-normalized.json")
        assert normalized is not None
        normalized.write_text(json.dumps(result.as_dict(), indent=2, sort_keys=True) + "\n", encoding="utf-8")
        if args.follow and follow_paths["viewer"] is None:
            follow_paths["viewer"] = render_viewer(result, args.output_dir)
        elif args.follow:
            follow_paths["viewer"] = render_viewer(result, args.output_dir, filename=follow_paths["viewer"].name, overwrite=True)  # type: ignore[union-attr]
        else:
            follow_paths["viewer"] = render_viewer(result, args.output_dir)
        viewer = follow_paths["viewer"]
        assert viewer is not None
        print(json.dumps({"normalized": str(normalized), "viewer": str(viewer),
                          "points": len(result.points), "warnings": result.warnings}, indent=2, sort_keys=True), flush=True)
    if args.follow:
        try:
            while True:
                run_once()
                sleep(0.5)
        except KeyboardInterrupt:
            return 0
    else:
        run_once()
    return 0


def _capture(args: argparse.Namespace) -> int:
    result = capture_port(args.port, args.baud, args.output_dir, max_bytes=args.max_bytes, duration=args.duration)
    print(json.dumps({"output_dir": str(result.output_dir or args.output_dir), "bytes": len(result.data),
                      "port": result.port, "baud": result.baud,
                      "termination_reason": result.termination_reason}, sort_keys=True))
    return 0


def _bundle(args: argparse.Namespace) -> int:
    result = create_bundle(args.monitor, args.phone, args.sz, args.output_dir,
                           max_bytes=args.max_bytes)
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="python3 -m tools.diagnostics", description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    analyze = sub.add_parser("analyze", help="analyze monitor logs and optional phone exports")
    analyze.add_argument("--monitor", type=Path, action="append", required=True, help="monitor/log file; repeatable")
    analyze.add_argument("--phone", type=Path, action="append", default=[], help="phone diagnostics export; repeatable")
    analyze.add_argument("--output-dir", type=Path, required=True)
    analyze.add_argument("--max-bytes", type=int, default=32 * 1024 * 1024,
                         help="bounded bytes read per monitor/phone file")
    analyze.set_defaults(handler=_analyze)
    sz = sub.add_parser("sz", help="load a raw dump, board JSONL, or capture/session directory")
    sz.add_argument("--input", type=Path, required=True)
    sz.add_argument("--follow", action="store_true", help="refresh a growing file until Ctrl-C; never opens serial")
    sz.add_argument("--output-dir", type=Path, required=True)
    sz.add_argument("--max-bytes", type=int, default=32 * 1024 * 1024)
    sz.add_argument("--max-points", type=int, default=100_000)
    sz.set_defaults(handler=_sz)
    capture = sub.add_parser("capture", help="passively capture an explicitly selected serial port")
    capture.add_argument("--port", required=True)
    capture.add_argument("--baud", type=int, required=True)
    capture.add_argument("--output-dir", type=Path, required=True)
    capture.add_argument("--max-bytes", type=int, default=16 * 1024 * 1024)
    capture.add_argument("--duration", type=float)
    capture.set_defaults(handler=_capture)
    bundle = sub.add_parser("bundle", help="create a portable evidence bundle from selected files")
    bundle.add_argument("--monitor", type=Path, action="append", required=True,
                        help="regular monitor/log file; repeatable")
    bundle.add_argument("--phone", type=Path, action="append", default=[],
                        help="regular phone diagnostics export; repeatable")
    bundle.add_argument("--sz", type=Path, action="append", default=[],
                        help="regular SZ dump/board JSONL; repeatable")
    bundle.add_argument("--output-dir", type=Path, required=True,
                        help="new output directory; must not already exist")
    bundle.add_argument("--max-bytes", type=int, default=DEFAULT_MAX_BYTES,
                        help="maximum bytes per selected input")
    bundle.set_defaults(handler=_bundle)
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return args.handler(args)
    except (OSError, ValueError, RuntimeError) as exc:
        parser.error(str(exc))
    return 2


if __name__ == "__main__":
    sys.exit(main())
