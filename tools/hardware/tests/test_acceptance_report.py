# SPDX-License-Identifier: AGPL-3.0-or-later

import importlib.util
from pathlib import Path

import pytest


MODULE_PATH = Path(__file__).parents[1] / "run_acceptance.py"
SPEC = importlib.util.spec_from_file_location("run_acceptance", MODULE_PATH)
assert SPEC is not None and SPEC.loader is not None
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


def test_default_report_is_dry_run_and_never_auto_selects() -> None:
    report = MODULE.build_report(port=None, mutate=False, confirmed=False)
    assert report["dry_run"] is True
    assert report["auto_selected_serial"] is False
    assert report["serial_port"] is None
    assert all(" flash" not in command for command in report["commands_shown_not_executed"])
    assert "<operator-selected-port>" in report["commands_shown_not_executed"][1]


def test_explicit_port_is_preserved_without_opening_it() -> None:
    report = MODULE.build_report(port="/dev/cu.usbserial-OPS243", mutate=False, confirmed=False)
    assert report["serial_port"] == "/dev/cu.usbserial-OPS243"
    assert report["auto_selected_serial"] is False
    assert report["dry_run"] is True


def test_mutation_requires_explicit_confirmation() -> None:
    with pytest.raises(ValueError):
        MODULE.build_report(port="/dev/cu.test", mutate=True, confirmed=False)
    report = MODULE.build_report(port="/dev/cu.test", mutate=True, confirmed=True)
    assert report["dry_run"] is False
    assert report["mutation_confirmed"] is True
    assert any(" flash" in command for command in report["commands_shown_not_executed"])
