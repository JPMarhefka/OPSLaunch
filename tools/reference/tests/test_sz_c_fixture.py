"""Verify that the checked-in C golden fixture is derived from the oracle."""

# SPDX-License-Identifier: AGPL-3.0-or-later

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


PRODUCT_ROOT = Path(__file__).resolve().parents[3]
ARTIFACT = PRODUCT_ROOT / "testdata" / "reports" / "sz-pipeline-golden.json"
SCRIPT = PRODUCT_ROOT / "tools" / "reference" / "generate_sz_c_fixture.py"
FIXTURE = PRODUCT_ROOT / "host_tests" / "sz_pipeline_golden_fixture.h"


class SzCFixtureTests(unittest.TestCase):
    def test_fixture_regenerates_byte_identically_from_oracle_artifact(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sz-c-fixture-") as directory:
            output = Path(directory) / FIXTURE.name
            subprocess.run(
                [
                    sys.executable,
                    "-B",
                    str(SCRIPT),
                    "--artifact",
                    str(ARTIFACT),
                    "--output",
                    str(output),
                ],
                cwd=PRODUCT_ROOT,
                check=True,
            )
            self.assertEqual(output.read_bytes(), FIXTURE.read_bytes())


if __name__ == "__main__":
    unittest.main()
