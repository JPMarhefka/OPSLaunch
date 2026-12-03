#!/usr/bin/env python3
"""Dry-run-by-default OPSLaunch hardware acceptance command planner.

This tool never discovers or opens a serial device. A port is accepted only
when the operator supplies it explicitly, and mutations require both
``--mutate`` and ``--confirm-mutation``. The default output is a machine-
readable plan whose commands are shown but not executed.
"""

# SPDX-License-Identifier: AGPL-3.0-or-later

from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path


def build_report(*, port: str | None, mutate: bool, confirmed: bool) -> dict[str, object]:
    if mutate and not confirmed:
        raise ValueError("--mutate requires --confirm-mutation")
    selected_port = port if port is not None else "<operator-selected-port>"
    commands = [
        "idf.py -B build/t12-idf build",
        f"idf.py -B build/t12-idf -p {selected_port} monitor",
        f"idf.py -B build/t12-idf -p {selected_port} flash",
    ]
    if not mutate:
        commands = [command for command in commands if " flash" not in command]
    return {
        "schema": 1,
        "created_at_utc": datetime.now(timezone.utc).isoformat(),
        "dry_run": not mutate,
        "mutation_confirmed": bool(mutate and confirmed),
        "serial_port": port,
        "auto_selected_serial": False,
        "commands_shown_not_executed": commands,
        "stop_conditions": [
            "stop if wiring, board identity, or firmware hash differs",
            "stop on UART/parser overflow, watchdog reset, or fatal diagnostic",
            "stop before flash unless the operator explicitly confirms mutation",
            "stop before live OTA; no maintenance Wi-Fi is started by this runner",
        ],
        "status": "planned" if not mutate else "mutation-authorized-plan",
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", help="operator-selected serial port; never auto-discovered")
    parser.add_argument("--report", type=Path, help="write JSON report to this path")
    parser.add_argument("--mutate", action="store_true", help="include flash mutation in the plan")
    parser.add_argument("--confirm-mutation", action="store_true", help="explicitly confirm mutation")
    args = parser.parse_args(argv)
    try:
        report = build_report(port=args.port, mutate=args.mutate, confirmed=args.confirm_mutation)
    except ValueError as error:
        parser.error(str(error))
    rendered = json.dumps(report, indent=2, sort_keys=True) + "\n"
    if args.report is not None:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(rendered, encoding="utf-8")
    print(rendered, end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
