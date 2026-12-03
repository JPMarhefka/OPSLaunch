"""Tests for direct deterministic spin-golden tooling."""

from __future__ import annotations

import hashlib
import json
import shutil
import tempfile
import unittest
from pathlib import Path

from tools.reference import generate_spin_c_fixture
from tools.reference import generate_spin_golden


PRODUCT_ROOT = Path(__file__).resolve().parents[3]


class GenerateSpinGoldenTests(unittest.TestCase):
    def test_default_reference_root_prefers_bundled_checkout_and_supports_legacy_layout(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        self.assertEqual(
            generate_spin_c_fixture.default_reference_root(product_root),
            product_root / "reference" / "openflight",
        )
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            legacy_reference = root / "reference" / "openflight"
            legacy_reference.mkdir(parents=True)
            self.assertEqual(
                generate_spin_c_fixture.default_reference_root(root / "product"),
                legacy_reference.resolve(),
            )

    def test_canonical_json_is_stable_and_finite(self) -> None:
        value = {"z": 1, "a": [2, 3], "nested": {"b": True}}
        self.assertEqual(
            generate_spin_golden.canonical_json_bytes(value),
            generate_spin_golden.canonical_json_bytes(value),
        )
        with self.assertRaises(ValueError):
            generate_spin_golden.canonical_json_bytes({"bad": float("nan")})

    def test_manifest_generator_does_not_mutate_existing_six_shot_inputs(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        reference_root = generate_spin_c_fixture.default_reference_root(product_root)
        input_path = product_root / "testdata" / "golden" / "shot-01" / "input.json"
        before = hashlib.sha256(input_path.read_bytes()).hexdigest()
        with tempfile.TemporaryDirectory() as directory:
            manifest = generate_spin_golden.generate_corpus(
                product_root=product_root,
                reference_root=reference_root,
                golden_root=Path(directory),
            )
            self.assertEqual(len(manifest["shots"]), 6)
            self.assertEqual(before, hashlib.sha256(input_path.read_bytes()).hexdigest())
            first = json.loads((Path(directory) / "spin" / "shot-01.json").read_text())
            self.assertEqual(first["source"]["input_sha256"], before)
            self.assertEqual(first["provenance"]["license"], "AGPL-3.0-or-later")
            self.assertEqual(first["provenance"]["reference_root"], "reference/openflight")
            self.assertNotIn("_trace_stages", dir(generate_spin_golden))
            self.assertEqual(
                first["stages"]["trace"]["execution"], "actual_detect_spin"
            )
            self.assertEqual(
                first["provenance"]["instrumentation"]["name"],
                "spin_trace_adapter.py",
            )
            self.assertTrue(first["provenance"]["instrumentation"]["sha256"])
            self.assertIsNone(first["stages"]["fft"]["selected_bin"])
            self.assertIsNone(first["result"]["selected_bin"])
            self.assertEqual(
                set(first["stages"]),
                {
                    "autocorrelation",
                    "candidates",
                    "decision",
                    "detrend",
                    "fft",
                    "filter",
                    "filtered_iq",
                    "modulation",
                    "noise",
                    "phase",
                    "signal_loss",
                    "trace",
                    "window",
                },
            )
            self.assertEqual(len(first["stages"]["filtered_iq"]["i"]), 4096)
            self.assertEqual(len(first["stages"]["filtered_iq"]["q"]), 4096)

    def _copy_lineage_inputs(self, product_root: Path, destination: Path) -> None:
        for shot_number in range(1, 7):
            shot_id = f"shot-{shot_number:02d}"
            source = product_root / "testdata" / "golden" / shot_id
            target = destination / shot_id
            target.mkdir(parents=True)
            for name in ("input.json", "output.json"):
                shutil.copy2(source / name, target / name)

    def _copy_spin_artifacts(self, product_root: Path, destination: Path) -> None:
        shutil.copytree(
            product_root / "testdata" / "golden" / "spin",
            destination / "spin",
        )

    def test_lineage_rejects_manifest_tamper(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        with tempfile.TemporaryDirectory() as directory:
            golden_root = Path(directory)
            self._copy_spin_artifacts(product_root, golden_root)
            manifest_path = golden_root / "spin" / "manifest.json"
            manifest = json.loads(manifest_path.read_text())
            manifest["provenance"]["instrumentation"]["sha256"] = "0" * 64
            manifest_path.write_bytes(generate_spin_golden.canonical_json_bytes(manifest))
            with self.assertRaises(ValueError):
                generate_spin_c_fixture.verify_lineage(
                    product_root, golden_root=golden_root
                )

    def test_lineage_rejects_artifact_tamper(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        with tempfile.TemporaryDirectory() as directory:
            golden_root = Path(directory)
            self._copy_spin_artifacts(product_root, golden_root)
            artifact_path = golden_root / "spin" / "shot-01.json"
            artifact_path.write_bytes(artifact_path.read_bytes() + b"\n")
            with self.assertRaises(ValueError):
                generate_spin_c_fixture.verify_lineage(
                    product_root, golden_root=golden_root
                )

    def test_lineage_rejects_input_tamper(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            golden_root = root / "golden"
            corpus_root = root / "corpus"
            self._copy_spin_artifacts(product_root, golden_root)
            self._copy_lineage_inputs(product_root, corpus_root)
            input_path = corpus_root / "shot-01" / "input.json"
            input_path.write_bytes(input_path.read_bytes() + b"\n")
            with self.assertRaises(ValueError):
                generate_spin_c_fixture.verify_lineage(
                    product_root,
                    golden_root=golden_root,
                    corpus_root=corpus_root,
                )

    def test_lineage_rejects_authoritative_source_tamper(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        reference_root = generate_spin_c_fixture.default_reference_root(product_root)
        with tempfile.TemporaryDirectory() as directory:
            golden_root = Path(directory) / "golden"
            tampered_reference = Path(directory) / "reference"
            self._copy_spin_artifacts(product_root, golden_root)
            source_path = tampered_reference / "src/openflight/rolling_buffer/processor.py"
            source_path.parent.mkdir(parents=True)
            shutil.copy2(
                reference_root / "src/openflight/rolling_buffer/processor.py", source_path
            )
            for relative in (
                "src/openflight/rolling_buffer/types.py",
                "pyproject.toml",
                "uv.lock",
            ):
                target = tampered_reference / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(reference_root / relative, target)
            source_path.write_bytes(source_path.read_bytes() + b"\n")
            with self.assertRaises(ValueError):
                generate_spin_c_fixture.verify_lineage(
                    product_root,
                    golden_root=golden_root,
                    reference_root=tampered_reference,
                )

    def test_c_fixture_regeneration_is_byte_identical(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        checked_in = product_root / "host_tests" / "spin_pipeline_golden_fixture.h"
        with tempfile.TemporaryDirectory() as directory:
            generated = Path(directory) / checked_in.name
            generate_spin_c_fixture.generate(product_root, generated)
            self.assertEqual(generated.read_bytes(), checked_in.read_bytes())


if __name__ == "__main__":
    unittest.main()
