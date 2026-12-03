"""Bounded real-corpus integration coverage for the reference generator."""

from __future__ import annotations

import hashlib
import json
import math
import os
import tempfile
import unittest
from pathlib import Path

from tools.reference import generate_golden


def _tree_hashes(root: Path) -> dict[str, str]:
    return {
        path.relative_to(root).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in sorted(root.rglob("*"))
        if path.is_file()
    }


@unittest.skipUnless(
    os.environ.get("OPS243_RUN_REFERENCE_INTEGRATION") == "1",
    "set OPS243_RUN_REFERENCE_INTEGRATION=1 for the bounded canonical-oracle run",
)
class ReferenceIntegrationTests(unittest.TestCase):
    def test_authoritative_six_shot_generation_is_traceable_and_deterministic(self) -> None:
        archive = generate_golden.default_archive_path()
        before_archive_hash = generate_golden.sha256_file(archive)
        with tempfile.TemporaryDirectory(prefix="ops243-reference-integration-") as directory:
            root = Path(directory)
            first = root / "first"
            second = root / "second"
            first_manifest = generate_golden.generate_corpus(output_dir=first)
            generate_golden.generate_corpus(output_dir=second)

            self.assertEqual(_tree_hashes(first), _tree_hashes(second))
            self.assertEqual(before_archive_hash, generate_golden.sha256_file(archive))
            self.assertEqual([shot["shot_id"] for shot in first_manifest["shots"]],
                             [f"shot-{number:02d}" for number in range(1, 7)])
            self.assertEqual(first_manifest["shots"][1]["validity"]["clipping"],
                             "severely_clipped")

            for shot in first_manifest["shots"]:
                shot_dir = first / shot["shot_id"]
                input_payload = json.loads((shot_dir / "input.json").read_text(encoding="utf-8"))
                self.assertEqual(input_payload["provenance"], first_manifest["provenance"])
                self.assertEqual(input_payload["validity"], shot["validity"])
                self.assertEqual(input_payload["source"]["archive_member"].split("/")[0],
                                 "session-20260813T004127Z")
                self.assertFalse(input_payload["source"]["combined_uart_capture"])
                self.assertEqual(input_payload["archive_sha256"],
                                 generate_golden.AUTHORITATIVE_ARCHIVE_SHA256)
                self.assertEqual(input_payload["openflight_archive_sha256"],
                                 generate_golden.OPENFLIGHT_ARCHIVE_SHA256)
                self.assertEqual(input_payload["generator_version"],
                                 generate_golden.GENERATOR_VERSION)
                sz_lines = (shot_dir / "sz.jsonl").read_text(encoding="utf-8").splitlines()
                self.assertTrue(sz_lines)
                for line in sz_lines:
                    sz_payload = json.loads(line)
                    self.assertEqual(sz_payload["archive_sha256"],
                                     generate_golden.AUTHORITATIVE_ARCHIVE_SHA256)
                    self.assertEqual(sz_payload["openflight_archive_sha256"],
                                     generate_golden.OPENFLIGHT_ARCHIVE_SHA256)
                    self.assertEqual(sz_payload["generator_version"],
                                     generate_golden.GENERATOR_VERSION)
                    self.assertEqual(sz_payload["validity"], shot["validity"])
                for filename in ("stages.json", "output.json", "record.json"):
                    payload = json.loads((shot_dir / filename).read_text(encoding="utf-8"))
                    self.assertEqual(payload["archive_sha256"],
                                     generate_golden.AUTHORITATIVE_ARCHIVE_SHA256)
                    self.assertEqual(payload["openflight_archive_sha256"],
                                     generate_golden.OPENFLIGHT_ARCHIVE_SHA256)
                    self.assertEqual(payload["generator_version"],
                                     generate_golden.GENERATOR_VERSION)
                    self.assertEqual(payload["provenance"], first_manifest["provenance"])
                    self.assertEqual(payload["validity"], shot["validity"])

                stages = json.loads((shot_dir / "stages.json").read_text(encoding="utf-8"))
                adapter = stages["adapter"]
                self.assertEqual(adapter["license"], "AGPL-3.0-or-later")
                self.assertEqual(adapter["source_paths"], list(generate_golden.ADAPTER_SOURCE_PATHS))
                self.assertEqual(
                    adapter["source_sha256"],
                    "4ac07da4542c9826573d5181f1fcb46a725dc5f5e5440ae1e8156ab095b9e829",
                )
                self.assertEqual(
                    adapter["adapter_sha256"],
                    generate_golden.sha256_file(generate_golden.adapter_path()),
                )
                self.assertRegex(adapter["version"], r"^openflight-rolling-buffer-adapter-v\d+$")
                for stage_name in ("standard_fft", "overlapping_fft"):
                    stage = stages["intermediate"][stage_name]
                    readings = stage["readings"]
                    self.assertGreater(stage["reading_count"], 0)
                    self.assertEqual(stage["reading_count"], len(readings))
                    self.assertGreater(stage["sample_rate_hz"], 0)
                    self.assertGreater(len(stage["speeds_mph"]), 0)
                    self.assertEqual(len(stage["speeds_mph"]), len(readings))
                    self.assertTrue(
                        all(math.isfinite(float(value)) for value in stage["speeds_mph"])
                    )
                    self.assertTrue(
                        any(float(reading["magnitude"]) > 0 for reading in readings)
                    )
                    self.assertTrue(
                        all(
                            {"speed_mph", "magnitude", "timestamp_ms", "direction"}
                            <= reading.keys()
                            for reading in readings
                        )
                    )
                processed = stages["intermediate"]["processed_capture"]
                self.assertIsInstance(processed["ball_speed_mph"], (int, float))
                self.assertGreater(processed["standard_reading_count"], 0)
                self.assertGreater(processed["overlapping_reading_count"], 0)
                self.assertEqual(
                    processed["overlapping_reading_count"],
                    stages["intermediate"]["overlapping_fft"]["reading_count"],
                )
