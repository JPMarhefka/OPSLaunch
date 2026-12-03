"""Standard-library tests for SZ/IQ corpus comparison."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from tools.reference import compare_sz_iq


class CompareSzIqTests(unittest.TestCase):
    def test_identical_shot_artifacts_compare_cleanly(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            shot = Path(directory)
            (shot / "input.json").write_text(
                json.dumps(
                    {
                        "schema_version": compare_sz_iq.INPUT_SCHEMA_VERSION,
                        "shot_id": "shot-01",
                        "archive_sha256": compare_sz_iq.AUTHORITATIVE_ARCHIVE_SHA256,
                        "openflight_archive_sha256": compare_sz_iq.OPENFLIGHT_ARCHIVE_SHA256,
                        "generator_version": compare_sz_iq.GENERATOR_VERSION,
                        "provenance": {
                            "generator": {"version": compare_sz_iq.GENERATOR_VERSION},
                            "archive": {
                                "sha256": compare_sz_iq.AUTHORITATIVE_ARCHIVE_SHA256
                            },
                            "openflight": {
                                "archive_sha256": compare_sz_iq.OPENFLIGHT_ARCHIVE_SHA256
                            },
                            "adapter": {
                                "version": compare_sz_iq.ADAPTER_VERSION,
                                "license": compare_sz_iq.ADAPTER_LICENSE,
                                "adapter_sha256": "0" * 64,
                                "source_sha256": "1" * 64,
                                "source_paths": ["src/openflight/rolling_buffer/processor.py"],
                            },
                        },
                        "source": {"archive_sha256": "a"},
                        "sample_time": 1.0,
                        "trigger_time": 1.1,
                        "sample_count": 1,
                        "i_samples": [1],
                        "q_samples": [2],
                        "iq_quality": {"status": "clean"},
                        "validity": {
                            "status": "valid",
                            "clipping": "clean",
                            "missing_fields": [],
                            "invalid_fields": [],
                        },
                    }
                ),
                encoding="utf-8",
            )
            (shot / "sz.jsonl").write_text(
                json.dumps(
                    {
                        "archive_sha256": compare_sz_iq.AUTHORITATIVE_ARCHIVE_SHA256,
                        "openflight_archive_sha256": compare_sz_iq.OPENFLIGHT_ARCHIVE_SHA256,
                        "generator_version": compare_sz_iq.GENERATOR_VERSION,
                        "provenance": {
                            "archive_sha256": compare_sz_iq.AUTHORITATIVE_ARCHIVE_SHA256,
                            "openflight_archive_sha256": compare_sz_iq.OPENFLIGHT_ARCHIVE_SHA256,
                            "generator_version": compare_sz_iq.GENERATOR_VERSION,
                        },
                        "validity": {
                            "status": "valid",
                            "clipping": "clean",
                            "missing_fields": [],
                            "invalid_fields": [],
                        },
                        "kind": "header",
                        "record_count": 0,
                    }
                )
                + "\n",
                encoding="utf-8",
            )

            report = compare_sz_iq.compare_shot(shot, shot)

            self.assertTrue(report["match"])
            self.assertEqual(report["differences"], [])

    def test_compare_rejects_missing_required_input_field(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            shot = Path(directory)
            (shot / "input.json").write_text(
                json.dumps({"schema_version": compare_sz_iq.INPUT_SCHEMA_VERSION}),
                encoding="utf-8",
            )
            (shot / "sz.jsonl").write_text("", encoding="utf-8")

            with self.assertRaises(compare_sz_iq.CorpusValidationError):
                compare_sz_iq.load_shot_input(shot)

    def test_compare_corpus_rejects_missing_root(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            missing = Path(directory) / "missing"

            with self.assertRaises(compare_sz_iq.CorpusValidationError):
                compare_sz_iq.compare_corpus(missing, missing)

    def test_compare_corpus_rejects_empty_or_incomplete_root(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "corpus"
            root.mkdir()

            with self.assertRaises(compare_sz_iq.CorpusValidationError):
                compare_sz_iq.compare_corpus(root, root)

            (root / "shot-01").mkdir()
            with self.assertRaises(compare_sz_iq.CorpusValidationError):
                compare_sz_iq.compare_corpus(root, root)


if __name__ == "__main__":
    unittest.main()
