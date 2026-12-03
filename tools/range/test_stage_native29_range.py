#!/usr/bin/env python3
"""Small fail-closed/transactional tests for stage_native29_range.py.

These fixtures deliberately use injected manifest/physics pins.  Production
invocation keeps the immutable v58 pins; the injection lets the tests exercise
the copy/rollback boundary without creating a large asset payload.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path


MODULE_PATH = Path(__file__).with_name("stage_native29_range.py")
SPEC = importlib.util.spec_from_file_location("stage_native29_range", MODULE_PATH)
assert SPEC and SPEC.loader
stage_native29_range = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(stage_native29_range)


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


class Native29StageTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="native29-stage-test-")
        self.root = Path(self.temp.name)
        self.source = self.root / "source"
        self.package = self.source / "package"
        self.package.mkdir(parents=True)
        self.physics = b'{"schemaVersion":2,"physics":"fixture"}\n'
        self.mesh = b"small fixture mesh\n"
        self._write_fixture()

    def tearDown(self) -> None:
        self.temp.cleanup()

    def _write_fixture(self, *, resource_path: str = "models/fixture.usdz", resource_bytes: bytes | None = None, resource_sha: str | None = None, global_appearance_admitted: bool = True, turf: dict | None = None) -> None:
        self.resource_path = resource_path
        payload = self.mesh if resource_bytes is None else resource_bytes
        self.package.joinpath("physics").mkdir(exist_ok=True)
        self.package.joinpath("models").mkdir(exist_ok=True)
        (self.package / "physics" / "range_scene_native29.json").write_bytes(self.physics)
        if resource_path.startswith("models/"):
            self.package.joinpath(resource_path).write_bytes(payload)
        resource = {
            "id": "fixture-model",
            "candidateOnly": False,
            "path": resource_path,
            "sha256": resource_sha or digest(payload),
        }
        if turf is not None:
            resource["turfSpatial"] = turf
        manifest = {
            "schemaVersion": 1,
            "physicsScenePath": "physics/range_scene_native29.json",
            "resources": [resource],
            "prototypes": [],
            "wholeCandidateReconciliationV28": {
                "appearanceConformanceAdmitted": global_appearance_admitted,
            },
        }
        self.manifest_bytes = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode() + b"\n"
        (self.package / "mobile_manifest.json").write_bytes(self.manifest_bytes)

    @staticmethod
    def _valid_sparse_row(*, appearance: bool = True, resource_id: str = "fixture-row") -> dict:
        return {
            "resourceID": resource_id,
            "runtimeLoadable": True,
            "candidateOnly": False,
            "attributesComplete": True,
            "appearanceConformanceAdmitted": appearance,
            "heightToneUV1": True,
            "runtimeModelSHA256": "a" * 64,
            "sourceMeshbinSHA256": "b" * 64,
            "sourceAttributesSHA256": "c" * 64,
            "sourceAttributeSidecar": "attrs.bin",
            "sourceInstanceIDAttribute": "instance_id",
            "normalBaked": True,
            "runtimeRootNormalMix": "default-up",
            "posePreserved": True,
            "posePreservedFrom": "source-pass29",
            "sourceEdgeEvidence": {
                "id": "pass29-edge-grass-default-up-v1",
                "sourceMeshbinSHA256": "b" * 64,
                "sourceAttributesSHA256": "c" * 64,
                "sourceAttributeSidecar": "attrs.bin",
                "sourceClumpIDAttribute": "clump_id",
                "sourceBaseCenterAttribute": "base_center",
                "sourceBladeShiftAttribute": "blade_shift",
                "heightAttribute": "height",
                "toneAttribute": "tone",
                "normalPolicy": "source-corner-normal-plus-default-up-root-v1",
                "outputSpace": "realityKitYUp",
                "posePreservedFrom": "source-pass29",
            },
        }

    def _stage(self, destination: Path, receipt: Path | None = None):
        receipt = receipt or self.root / "receipt.json"
        return stage_native29_range.stage(
            self.source,
            destination,
            receipt,
            expected_manifest_sha256=digest(self.manifest_bytes),
            expected_physics_sha256=digest(self.physics),
        )

    def _receipt(self, path: Path) -> dict:
        return json.loads(path.read_text())

    def test_missing_declared_file_fails_before_output(self) -> None:
        (self.package / self.resource_path).unlink()
        destination = self.root / "app" / "RangeAssets" / "Native29" / "package"
        receipt = self.root / "missing-receipt.json"
        with self.assertRaises(stage_native29_range.StageFailure):
            self._stage(destination, receipt)
        self.assertFalse(destination.exists())
        self.assertEqual(self._receipt(receipt)["status"], "blocked")
        self.assertEqual(list(destination.parent.glob(".package.staging-*")), [])

    def test_existing_destination_survives_missing_preflight(self) -> None:
        destination = self.root / "existing" / "package"
        destination.mkdir(parents=True)
        marker = destination / "old.marker"
        marker.write_text("keep")
        (self.package / self.resource_path).unlink()
        with self.assertRaises(stage_native29_range.StageFailure):
            self._stage(destination)
        self.assertEqual(marker.read_text(), "keep")
        self.assertFalse((destination / "fixture.usdz").exists())

    def test_resource_hash_mismatch_fails_without_output(self) -> None:
        wrong = "0" * 64
        self._write_fixture(resource_sha=wrong)
        destination = self.root / "hash-mismatch" / "package"
        with self.assertRaises(stage_native29_range.StageFailure) as raised:
            self._stage(destination)
        self.assertIn("hash validation", str(raised.exception))
        self.assertFalse(destination.exists())

    def test_success_replaces_existing_destination_atomically(self) -> None:
        destination = self.root / "success" / "package"
        destination.mkdir(parents=True)
        (destination / "old.marker").write_text("replace")
        def synthetic_exchange(staging, target):
            # The production implementation uses Darwin RENAME_SWAP. This
            # small injected exchange keeps the test portable while still
            # exercising the commit path and its post-exchange cleanup.
            old = target.with_name(f".{target.name}.old")
            stage_native29_range.os.replace(target, old)
            try:
                stage_native29_range.os.replace(staging, target)
                stage_native29_range.os.replace(old, staging)
            except Exception:
                if not target.exists() and old.exists():
                    stage_native29_range.os.replace(old, target)
                raise

        with patch.object(stage_native29_range, "_atomic_exchange", side_effect=synthetic_exchange):
            result = self._stage(destination)
        self.assertEqual(result["status"], "committed")
        self.assertEqual((destination / "models" / "fixture.usdz").read_bytes(), self.mesh)
        self.assertFalse((destination / "old.marker").exists())
        self.assertEqual(list(destination.parent.glob(".package.*")), [])

    def test_failed_atomic_replacement_restores_existing_destination(self) -> None:
        destination = self.root / "rollback" / "package"
        destination.mkdir(parents=True)
        marker = destination / "old.marker"
        marker.write_text("keep")
        with patch.object(stage_native29_range, "_atomic_exchange", side_effect=stage_native29_range.StageFailure("synthetic exchange interruption")):
            with self.assertRaises(stage_native29_range.StageFailure):
                self._stage(destination)
        self.assertEqual(marker.read_text(), "keep")
        self.assertFalse((destination / "models" / "fixture.usdz").exists())
        self.assertEqual(list(destination.parent.glob(".package.staging-*")), [])
        self.assertEqual(list(destination.parent.glob(".package.backup-*")), [])

    def test_interruption_before_exchange_leaves_pending_receipt_and_valid_destination(self) -> None:
        destination = self.root / "interrupted" / "package"
        destination.mkdir(parents=True)
        marker = destination / "old.marker"
        marker.write_text("keep")
        receipt = self.root / "interrupted-receipt.json"
        with patch.object(stage_native29_range, "_atomic_exchange", side_effect=KeyboardInterrupt):
            with self.assertRaises(KeyboardInterrupt):
                self._stage(destination, receipt)
        self.assertEqual(marker.read_text(), "keep")
        self.assertEqual(self._receipt(receipt)["status"], "pending")
        self.assertTrue(list(destination.parent.glob(".package.staging-*")))

    def test_cleanup_failure_after_exchange_reports_committed_recovery_artifact(self) -> None:
        destination = self.root / "cleanup-failure" / "package"
        destination.mkdir(parents=True)
        (destination / "old.marker").write_text("old")
        receipt = self.root / "cleanup-failure-receipt.json"
        original_rmtree = stage_native29_range.shutil.rmtree

        def fail_old_tree(path, *args, **kwargs):
            if Path(path).name.startswith(".package.staging-"):
                raise OSError("synthetic post-exchange cleanup failure")
            return original_rmtree(path, *args, **kwargs)

        with patch.object(stage_native29_range.shutil, "rmtree", side_effect=fail_old_tree):
            with self.assertRaises(stage_native29_range.StageCommitCleanupFailure):
                self._stage(destination, receipt)
        report = self._receipt(receipt)
        self.assertEqual(report["status"], "committedWithRecoveryArtifact")
        self.assertTrue(report["transaction"]["committed"])
        self.assertTrue((destination / "models" / "fixture.usdz").exists())
        recovery = Path(report["transaction"]["recoveryArtifact"])
        self.assertTrue(recovery.exists())

    def test_final_receipt_failure_reports_committed_destination(self) -> None:
        destination = self.root / "receipt-failure" / "package"
        destination.mkdir(parents=True)
        (destination / "old.marker").write_text("old")
        receipt = self.root / "receipt-failure.json"

        def synthetic_exchange(staging, target):
            old = target.with_name(f".{target.name}.old")
            stage_native29_range.os.replace(target, old)
            stage_native29_range.os.replace(staging, target)
            stage_native29_range.os.replace(old, staging)

        original_write = stage_native29_range._write_json_atomic
        failed = False

        def fail_final_receipt(path, value):
            nonlocal failed
            if value.get("status") == "committed" and not failed:
                failed = True
                raise OSError("synthetic committed receipt write failure")
            return original_write(path, value)

        with patch.object(stage_native29_range, "_atomic_exchange", side_effect=synthetic_exchange), \
             patch.object(stage_native29_range, "_write_json_atomic", side_effect=fail_final_receipt):
            with self.assertRaises(stage_native29_range.StageFailure):
                self._stage(destination, receipt)
        report = self._receipt(receipt)
        self.assertEqual(report["status"], "committedWithReceiptError")
        self.assertTrue(report["transaction"]["committed"])
        self.assertFalse(report["destinationPreserved"])
        self.assertTrue((destination / "models" / "fixture.usdz").exists())
        self.assertFalse((destination / "old.marker").exists())

    def test_recovery_receipt_failure_keeps_committed_destination_and_sibling(self) -> None:
        destination = self.root / "recovery-receipt-failure" / "package"
        destination.mkdir(parents=True)
        (destination / "old.marker").write_text("old")
        receipt = self.root / "recovery-receipt-failure.json"
        original_rmtree = stage_native29_range.shutil.rmtree
        original_write = stage_native29_range._write_json_atomic
        failed = False

        def fail_old_tree(path, *args, **kwargs):
            if Path(path).name.startswith(".package.staging-"):
                raise OSError("synthetic post-exchange cleanup failure")
            return original_rmtree(path, *args, **kwargs)

        def fail_recovery_receipt(path, value):
            nonlocal failed
            if value.get("status") == "committedWithRecoveryArtifact" and not failed:
                failed = True
                raise OSError("synthetic recovery receipt write failure")
            return original_write(path, value)

        with patch.object(stage_native29_range.shutil, "rmtree", side_effect=fail_old_tree), \
             patch.object(stage_native29_range, "_write_json_atomic", side_effect=fail_recovery_receipt):
            with self.assertRaises(stage_native29_range.StageFailure):
                self._stage(destination, receipt)
        report = self._receipt(receipt)
        self.assertEqual(report["status"], "committedWithRecoveryArtifact")
        self.assertTrue(report["transaction"]["committed"])
        recovery = Path(report["transaction"]["recoveryArtifact"])
        self.assertTrue(recovery.exists())
        self.assertTrue((destination / "models" / "fixture.usdz").exists())

    def test_global_whole_candidate_gate_blocks_even_when_payload_is_valid(self) -> None:
        self._write_fixture(global_appearance_admitted=False)
        destination = self.root / "global-gate" / "package"
        with self.assertRaises(stage_native29_range.StageFailure) as raised:
            self._stage(destination)
        self.assertTrue(any(
            "wholeCandidateReconciliationV28.appearanceConformanceAdmitted" in issue
            for issue in raised.exception.details["sourceAdmissionIssues"]
        ))
        self.assertFalse(destination.exists())

    def test_non_green_edge_sparse_row_requires_positive_runtime_proof(self) -> None:
        row = self._valid_sparse_row(appearance=False, resource_id="brown-edge-row")
        manifest = {
            "wholeCandidateReconciliationV28": {"appearanceConformanceAdmitted": True},
            "resources": [{"id": "brown-turf", "turfSpatial": {
                "meshOnlySparse": True,
                "sparseLODResources": [row],
            }}],
        }
        issues = stage_native29_range.source_admission_issues(manifest)
        self.assertTrue(any("brown-edge-row" in issue for issue in issues))

    def test_whole_candidate_approval_cannot_override_invalid_sparse_row(self) -> None:
        row = self._valid_sparse_row(appearance=True)
        row["runtimeLoadable"] = False
        manifest = {
            "wholeCandidateReconciliationV28": {"appearanceConformanceAdmitted": True},
            "resources": [{"id": "invalid-turf", "turfSpatial": {
                "meshOnlySparse": True,
                "sparseLODResources": [row],
            }}],
        }
        issues = stage_native29_range.source_admission_issues(manifest)
        self.assertTrue(any("fixture-row" in issue for issue in issues))

    def test_positive_sparse_row_matches_runtime_source_policy(self) -> None:
        row = self._valid_sparse_row()
        manifest = {
            "wholeCandidateReconciliationV28": {"appearanceConformanceAdmitted": True},
            "resources": [{"id": "valid-turf", "turfSpatial": {
                "meshOnlySparse": True,
                "sparseLODResources": [row],
            }}],
        }
        self.assertEqual(stage_native29_range.source_admission_issues(manifest), [])

    def test_point_turf_descriptor_requires_final_instance_operation(self) -> None:
        manifest = {
            "wholeCandidateReconciliationV28": {"appearanceConformanceAdmitted": True},
            "resources": [{"id": "point-turf", "turfSpatial": {
                "meshOnlySparse": False,
                "operation": {
                    "admitted": False,
                    "stage": "point-diagnostic-operation-v1",
                    "representation": "point-diagnostic-v1",
                },
            }}],
        }
        issues = stage_native29_range.source_admission_issues(manifest)
        self.assertTrue(any("point-turf" in issue for issue in issues))

    def test_existing_destination_fails_closed_when_exchange_is_unsupported(self) -> None:
        destination = self.root / "unsupported" / "package"
        destination.mkdir(parents=True)
        marker = destination / "old.marker"
        marker.write_text("keep")
        with patch.object(stage_native29_range, "sys") as mocked_sys:
            mocked_sys.platform = "linux"
            with self.assertRaises(stage_native29_range.StageFailure):
                self._stage(destination)
        self.assertEqual(marker.read_text(), "keep")

    def test_unsafe_container_path_fails_and_preserves_destination(self) -> None:
        self._write_fixture(resource_path="../escape.usdz")
        destination = self.root / "unsafe" / "package"
        destination.mkdir(parents=True)
        marker = destination / "old.marker"
        marker.write_text("keep")
        with self.assertRaises(stage_native29_range.StageFailure):
            self._stage(destination)
        self.assertEqual(marker.read_text(), "keep")


if __name__ == "__main__":
    unittest.main()
