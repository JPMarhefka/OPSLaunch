"""Focused standard-library tests for the reproducible SZ/IQ report."""

from __future__ import annotations

import copy
import json
import math
import tempfile
import unittest
from pathlib import Path

from tools.reference import compare_sz_iq


PRODUCT_ROOT = Path(__file__).resolve().parents[3]
GOLDEN_ROOT = PRODUCT_ROOT / "testdata" / "golden"
REPORT_PATH = PRODUCT_ROOT / "testdata" / "reports" / "sz-iq-comparison.json"
SHOT_IDS = [f"shot-{number:02d}" for number in range(1, 7)]
EXPECTED_RECORD_COUNTS = [70, 109, 180, 257, 170, 177]


class ComparisonReportTests(unittest.TestCase):
    def test_report_covers_ordered_shots_counts_provenance_stages_and_discrepancies(self) -> None:
        report = compare_sz_iq.build_comparison_report(GOLDEN_ROOT)

        self.assertEqual(report["schema_version"], compare_sz_iq.COMPARISON_REPORT_SCHEMA_VERSION)
        self.assertEqual([shot["shot_id"] for shot in report["shots"]], SHOT_IDS)
        self.assertEqual(
            [shot["sz"]["record_count"] for shot in report["shots"]],
            EXPECTED_RECORD_COUNTS,
        )
        self.assertIn("archive", report["provenance"])
        self.assertIn("openflight", report["provenance"])
        self.assertIn("generator", report["provenance"])
        self.assertIn("adapter", report["provenance"])
        for shot in report["shots"]:
            self.assertIn("provenance", shot)
            self.assertIn("validity", shot)
            self.assertIn("timing", shot)
            self.assertIn("iq", shot["stages"])
            self.assertIn("standard_fft", shot["stages"]["iq"])
            self.assertIn("overlapping_fft", shot["stages"]["iq"])
            self.assertIn("processed_capture", shot["stages"]["iq"])
            self.assertTrue(shot["sz"]["candidate_peaks"])
            self.assertTrue(shot["discrepancies"])
            self.assertIn("absolute_difference", shot["discrepancies"][0])
            self.assertIn("relative_difference", shot["discrepancies"][0])

    def test_report_validator_rejects_missing_shot_or_wrong_record_count(self) -> None:
        report = compare_sz_iq.build_comparison_report(GOLDEN_ROOT)

        missing = copy.deepcopy(report)
        missing["shots"] = missing["shots"][:-1]
        with self.assertRaises(compare_sz_iq.CorpusValidationError):
            compare_sz_iq.validate_comparison_report(missing)

        wrong_order = copy.deepcopy(report)
        wrong_order["shots"][0], wrong_order["shots"][1] = (
            wrong_order["shots"][1],
            wrong_order["shots"][0],
        )
        with self.assertRaises(compare_sz_iq.CorpusValidationError):
            compare_sz_iq.validate_comparison_report(wrong_order)

        wrong_count = copy.deepcopy(report)
        wrong_count["shots"][0]["sz"]["record_count"] = 71
        with self.assertRaises(compare_sz_iq.CorpusValidationError):
            compare_sz_iq.validate_comparison_report(wrong_count)

    def test_report_validator_rejects_missing_provenance_stages_validity_or_discrepancy(self) -> None:
        report = compare_sz_iq.build_comparison_report(GOLDEN_ROOT)
        mutations = []

        missing_provenance = copy.deepcopy(report)
        del missing_provenance["provenance"]["adapter"]
        mutations.append(missing_provenance)

        missing_stage = copy.deepcopy(report)
        del missing_stage["shots"][0]["stages"]["iq"]["standard_fft"]
        mutations.append(missing_stage)

        missing_validity = copy.deepcopy(report)
        del missing_validity["shots"][0]["validity"]
        mutations.append(missing_validity)

        missing_discrepancy = copy.deepcopy(report)
        del missing_discrepancy["shots"][0]["discrepancies"]
        mutations.append(missing_discrepancy)

        for mutation in mutations:
            with self.subTest(mutation=mutation.keys()):
                with self.assertRaises(compare_sz_iq.CorpusValidationError):
                    compare_sz_iq.validate_comparison_report(mutation)

    def test_report_validator_rejects_nonfinite_and_ambiguous_missing_values(self) -> None:
        report = compare_sz_iq.build_comparison_report(GOLDEN_ROOT)

        nonfinite = copy.deepcopy(report)
        nonfinite["shots"][0]["timing"]["sample_time_s"] = math.nan
        with self.assertRaises(compare_sz_iq.CorpusValidationError):
            compare_sz_iq.validate_comparison_report(nonfinite)

        ambiguous = copy.deepcopy(report)
        field = ambiguous["shots"][0]["result"]["club_speed_mph"]
        field["present"] = False
        field["value"] = 0
        field["validity"] = "VALID"
        field["reason"] = ""
        with self.assertRaises(compare_sz_iq.CorpusValidationError):
            compare_sz_iq.validate_comparison_report(ambiguous)

    def test_shot_two_preserves_severe_clipping_and_marks_result_invalid(self) -> None:
        report = compare_sz_iq.build_comparison_report(GOLDEN_ROOT)
        shot_two = report["shots"][1]

        self.assertEqual(shot_two["validity"]["clipping"], "severely_clipped")
        self.assertTrue(shot_two["validity"]["clipped"])
        self.assertEqual(shot_two["iq_quality"]["status"], "severely_clipped")
        self.assertEqual(shot_two["sz"]["record_count"], 109)
        self.assertEqual(shot_two["result"]["ball_speed_mph"]["validity"], "CLIPPED_INPUT")
        self.assertNotEqual(shot_two["reference_output"]["ball_speed_mph"], None)

    def test_raw_sz_peaks_are_diagnostic_until_a_validated_selector_exists(self) -> None:
        report = compare_sz_iq.build_comparison_report(GOLDEN_ROOT)

        for shot in report["shots"]:
            with self.subTest(shot=shot["shot_id"]):
                ball = shot["result"]["ball_speed_mph"]
                self.assertFalse(ball["present"])
                self.assertNotIn("value", ball)
                self.assertEqual(ball["source"], "OPS243_SZ")
                self.assertNotEqual(ball["validity"], "VALID")
                expected_validity = "CLIPPED_INPUT" if shot["validity"]["clipped"] else "INSUFFICIENT_DATA"
                self.assertEqual(ball["validity"], expected_validity)

                by_metric = {item["metric"]: item for item in shot["discrepancies"]}
                for metric in ("speed_peak_mph", "ball_timestamp_ms"):
                    discrepancy = by_metric[metric]
                    self.assertFalse(discrepancy["comparable"])
                    self.assertFalse(discrepancy["tolerance"]["applies"])
                    self.assertIsNotNone(discrepancy["diagnostic_absolute_difference"])

    def test_report_generation_is_byte_identical_and_matches_committed_artifact(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            first = Path(directory) / "first.json"
            second = Path(directory) / "second.json"
            compare_sz_iq.write_comparison_report(GOLDEN_ROOT, first)
            compare_sz_iq.write_comparison_report(GOLDEN_ROOT, second)
            self.assertEqual(first.read_bytes(), second.read_bytes())
            self.assertEqual(first.read_bytes(), REPORT_PATH.read_bytes())
            compare_sz_iq.validate_comparison_report(json.loads(first.read_text(encoding="utf-8")))

    def test_report_cli_defaults_to_product_golden_root(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "report.json"
            self.assertEqual(compare_sz_iq.main(["--generate-report", str(output)]), 0)
            self.assertEqual([shot["shot_id"] for shot in json.loads(output.read_text())["shots"]], SHOT_IDS)


if __name__ == "__main__":
    unittest.main()
