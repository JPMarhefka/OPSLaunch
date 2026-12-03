"""Deterministic checks for the bounded Task 7 SZ oracle artifact."""

# SPDX-License-Identifier: AGPL-3.0-or-later

from __future__ import annotations

import json
import math
import unittest
from pathlib import Path

from tools.reference import sz_pipeline_oracle


PRODUCT_ROOT = Path(__file__).resolve().parents[3]
ARTIFACT = PRODUCT_ROOT / "testdata" / "reports" / "sz-pipeline-golden.json"


def _assert_finite(test: unittest.TestCase, value: object) -> None:
    if isinstance(value, float):
        test.assertTrue(math.isfinite(value))
    elif isinstance(value, dict):
        for nested in value.values():
            _assert_finite(test, nested)
    elif isinstance(value, list):
        for nested in value:
            _assert_finite(test, nested)


class SzPipelineOracleTests(unittest.TestCase):
    def test_artifact_has_all_six_attributed_shots(self) -> None:
        payload = json.loads(ARTIFACT.read_text(encoding="utf-8"))
        self.assertEqual(payload["schema_version"], "ops243-sz-pipeline-v1")
        self.assertEqual(payload["constants"]["club_plateau_quantile"], 0.70)
        self.assertEqual(payload["constants"]["club_terminal_quantile"], 0.50)
        self.assertEqual(
            [shot["shot_id"] for shot in payload["shots"]],
            [f"shot-{number:02d}" for number in range(1, 7)],
        )
        adapter = payload["provenance"]["adapter"]
        self.assertEqual(adapter["license"], "AGPL-3.0-or-later")
        self.assertEqual(
            adapter["source_paths"],
            [
                "src/openflight/rolling_buffer/processor.py",
                "src/openflight/rolling_buffer/types.py",
            ],
        )
        self.assertEqual(len(payload["shots"][0]["normalized_candidates"]), 116)
        self.assertTrue(all(shot["input"]["manifest_artifacts"]["sz.jsonl"] for shot in payload["shots"]))
        _assert_finite(self, payload)

    def test_canonical_json_is_byte_identical(self) -> None:
        original = ARTIFACT.read_bytes()
        decoded = json.loads(original)
        self.assertEqual(original, sz_pipeline_oracle.canonical_json(decoded))

    def test_adapter_contains_only_bounded_openflight_imports(self) -> None:
        source = Path(sz_pipeline_oracle.__file__).read_text(encoding="utf-8")
        self.assertIn("openflight.rolling_buffer.processor", source)
        self.assertIn("openflight.rolling_buffer.types", source)
        self.assertIn("raw board reading time", source)
        self.assertNotIn("import multitaper", source.lower())


if __name__ == "__main__":
    unittest.main()
