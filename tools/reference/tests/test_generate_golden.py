"""Standard-library tests for the traceable golden corpus generator."""

from __future__ import annotations

import ast
import copy
import json
import tempfile
import unittest
from pathlib import Path

from tools.reference import generate_golden


class GenerateGoldenTests(unittest.TestCase):
    def test_public_checkout_defaults_to_bundled_archive_location(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        self.assertEqual(
            generate_golden.default_archive_path(),
            product_root / "docs" / "session-20260813T004127Z.zip",
        )

    def test_public_checkout_defaults_to_bundled_openflight_snapshot(self) -> None:
        product_root = Path(__file__).resolve().parents[3]
        self.assertEqual(
            generate_golden.default_reference_root(),
            product_root / "reference" / "openflight",
        )

    def test_canonical_json_is_byte_for_byte_deterministic(self) -> None:
        value = {"z": 1, "nested": {"b": 2, "a": [3, 4]}}

        first = generate_golden.canonical_json_bytes(value)
        second = generate_golden.canonical_json_bytes(value)

        self.assertEqual(first, second)
        self.assertNotIn(b"generated_at", first)

    def test_public_input_omits_workstation_capture_directory_without_mutating_metadata(self) -> None:
        source_metadata = {
            "core:sample_start": "2026-08-13T00:41:27Z",
            "openflight:configuration": {
                "session_location": "range",
                "sigmf_capture_dir": "/workstation/openflight_sessions/range-sigmf",
                "trigger": "speed",
            },
        }
        original = copy.deepcopy(source_metadata)
        shot = {
            "iq": {
                "source_format": "native_split_iq",
                "combined_uart_capture": False,
                "sample_time": 1.25,
                "trigger_time": 2.5,
                "i_samples": [1, 2],
                "q_samples": [3, 4],
            },
            "source_member": "session/session/hit-01/capture.sigmf-meta",
            "source_hashes": {"capture.sigmf-meta": "a" * 64},
            "iq_quality": {"status": "clean"},
            "validity": {"status": "valid"},
            "source_metadata": source_metadata,
        }
        provenance = {"openflight": {"archive_sha256": "b" * 64}}

        with tempfile.TemporaryDirectory() as directory:
            payload = generate_golden._stage_input(
                Path(directory), shot, "shot-01", provenance
            )
            serialized = json.loads((Path(directory) / "input.json").read_text())

        for public_payload in (payload, serialized):
            configuration = public_payload["source_metadata"]["openflight:configuration"]
            self.assertNotIn("sigmf_capture_dir", configuration)
            self.assertEqual(configuration["session_location"], "range")
            self.assertEqual(configuration["trigger"], "speed")
        self.assertEqual(source_metadata, original)
        self.assertIn(
            "sigmf_capture_dir",
            source_metadata["openflight:configuration"],
        )

    def test_manifest_requires_all_six_shots_and_artifacts(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            manifest = {
                "schema_version": generate_golden.SCHEMA_VERSION,
                "generator": {"version": generate_golden.GENERATOR_VERSION},
                "provenance": {"archive_sha256": "a", "openflight_commit": "b"},
                "shots": [],
            }

            with self.assertRaises(generate_golden.CorpusValidationError):
                generate_golden.validate_manifest(manifest, root)

    def test_manifest_rejects_missing_required_field(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            shot = root / "shot-01"
            shot.mkdir()
            for filename in generate_golden.REQUIRED_SHOT_FILES:
                (shot / filename).write_bytes(b"{}\n")
            manifest = {
                "schema_version": generate_golden.SCHEMA_VERSION,
                "generator": {"version": generate_golden.GENERATOR_VERSION},
                "provenance": {"archive_sha256": "a", "openflight_commit": "b"},
                "shots": [
                    {
                        "shot_id": "shot-01",
                        "artifacts": {
                            filename: "hash"
                            for filename in generate_golden.REQUIRED_SHOT_FILES
                        },
                    }
                ],
            }

            with self.assertRaises(generate_golden.CorpusValidationError):
                generate_golden.validate_manifest(manifest, root)

    def test_generator_has_no_openflight_imports(self) -> None:
        source = Path(generate_golden.__file__).read_text(encoding="utf-8")
        tree = ast.parse(source)

        imports = [
            node for node in ast.walk(tree) if isinstance(node, (ast.Import, ast.ImportFrom))
        ]
        imported_names = []
        for node in imports:
            if isinstance(node, ast.Import):
                imported_names.extend(alias.name for alias in node.names)
            elif node.module:
                imported_names.append(node.module)
        self.assertFalse(
            any(name == "openflight" or name.startswith("openflight.") for name in imported_names)
        )
        self.assertNotIn("_STAGE_BRIDGE", source)
        self.assertNotIn("import_module(\"openflight", source)

    def test_reference_identity_rejects_unverified_root(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(generate_golden.CorpusValidationError):
                generate_golden._verify_reference_identity(Path(directory))

    def test_input_snapshot_check_rejects_changed_archive(self) -> None:
        with tempfile.NamedTemporaryFile() as archive:
            archive.write(b"immutable source")
            archive.flush()
            expected = generate_golden.sha256_file(Path(archive.name))
            archive.seek(0)
            archive.write(b"mutated source")
            archive.flush()

            with self.assertRaises(generate_golden.InputMutationError):
                generate_golden.assert_file_unchanged(Path(archive.name), expected)


if __name__ == "__main__":
    unittest.main()
