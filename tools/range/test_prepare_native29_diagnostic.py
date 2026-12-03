from __future__ import annotations

import importlib.util
import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


MODULE = Path(__file__).with_name("prepare_native29_diagnostic.py")
SPEC = importlib.util.spec_from_file_location("prepare_native29_diagnostic", MODULE)
assert SPEC and SPEC.loader
stage = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(stage)


class DiagnosticPreparationTests(unittest.TestCase):
    def _report(self) -> dict:
        return {
            "diagnosticAdmission": {
                "schema": "Native29.source-completion-diagnostic-contract.v59r2",
                "diagnosticOnly": True,
                "productionAdmission": "BLOCKED",
                "pendingApprovalCount": 33,
                "optionalV48Promoted": False,
                "appAdmissionBypass": False,
                "pointIndexBindingsBound": True,
                "sourceMasterSHA256": stage.GEOMETRY_SHA256,
                "approvedCSHA256": stage.CAMERA_SHA256,
                "defaultManifestSHA256": stage.MANIFEST_SHA256,
                "physicsSHA256": stage.PHYSICS_SHA256,
            },
            "sparseAttributeEvidence": {"declaredRows": 116, "runtimeReadRequired": False},
        }

    def test_runtime_paths_reject_traversal(self):
        with self.assertRaises(stage.DiagnosticStageFailure):
            stage.runtime_paths({"physicsScenePath": "../physics.json", "resources": []})

    def test_pending_rows_are_derived_from_manifest_rows(self):
        manifest = {"resources": [{"turfSpatial": {
            "meshOnlySparse": True,
            "sparseLODResources": [
                {"resourceID": "pending", "runtimeLoadable": True, "candidateOnly": False,
                 "attributesComplete": True, "appearanceConformanceAdmitted": False,
                 "heightToneUV1": True, "runtimeModelSHA256": "a" * 64,
                 "sourceMeshbinSHA256": "b" * 64, "sourceAttributesSHA256": "c" * 64},
                {"resourceID": "final", "runtimeLoadable": True, "candidateOnly": False,
                 "attributesComplete": True, "appearanceConformanceAdmitted": True,
                 "heightToneUV1": True, "runtimeModelSHA256": "a" * 64,
                 "sourceMeshbinSHA256": "b" * 64, "sourceAttributesSHA256": "c" * 64},
            ]
        }}]}
        self.assertEqual(stage.pending_row_ids(manifest), ["pending"])

    def test_runtime_closure_keeps_planner_source_candidates_but_omits_optional_banks_and_sidecars(self):
        manifest = {
            "physicsScenePath": "physics.json",
            "resources": [
                {"id": "base", "candidateOnly": False, "path": "models/base.usdz"},
                {"id": "candidate-source", "candidateOnly": True, "path": "models/source-hero.usdz"},
                {"id": "candidate-optional", "candidateOnly": True, "path": "models/optional.usdz"},
                {"id": "turf", "candidateOnly": False, "path": "turf/stream.json", "turfSpatial": {
                    "streamPath": "turf/points.p29points",
                    "sparseLODResources": [{
                        "resourceID": "candidate-source",
                        "runtimeModelPath": "turf/source-hero.usdz",
                        "sourceAttributeSidecar": "evidence/source-attributes.bin",
                    }],
                }},
            ],
        }
        with patch.object(stage, "production_candidate_resource_ids", return_value={"candidate-source"}):
            selected = stage.selected_resource_ids(manifest)
            paths = stage.runtime_paths(manifest, selected)
        self.assertEqual(selected, {"base", "candidate-source", "turf"})
        self.assertIn("models/source-hero.usdz", paths)
        self.assertIn("turf/source-hero.usdz", paths)
        self.assertNotIn("models/optional.usdz", paths)
        self.assertNotIn("evidence/source-attributes.bin", paths)

    def test_stage_requires_fresh_destination_and_does_not_touch_existing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            package = root / "package"
            package.mkdir()
            (package / "mobile_manifest.json").write_text("unused")
            destination = root / "existing"
            destination.mkdir()
            marker = destination / "keep"
            marker.write_text("old")
            with self.assertRaises(stage.DiagnosticStageFailure):
                stage.stage_package(package, destination, root / "contract.json")
            self.assertEqual(marker.read_text(), "old")

    def test_stage_omits_evidence_sidecars_and_records_contract(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            package = root / "source"
            package.mkdir()
            (package / "mobile_manifest.json").write_bytes(b"manifest")
            (package / "physics.json").write_bytes(b"physics")
            report = self._report()
            manifest = {"resources": [], "physicsScenePath": "physics.json",
                        "source": {"blendSHA256": stage.GEOMETRY_SHA256}}
            pending = [f"row-{index:02d}" for index in range(32)]
            destination = root / "destination"
            with patch.object(stage, "verify_package", return_value=(manifest, report, pending)):
                receipt = stage.stage_package(package, destination, root / "report.json")
            self.assertTrue((destination / "diagnostic_contract.json").exists())
            permit = json.loads((destination / "diagnostic_contract.json").read_text())
            self.assertEqual(permit["pendingSparseRowIDs"], pending)
            self.assertTrue(receipt["evidenceOnlySidecars"]["omittedFromPhonePackage"])
            self.assertEqual(receipt["evidenceOnlySidecars"]["count"], 116)

    def test_pinned_runtime_closure_rejects_omitted_or_added_ids(self):
        omitted_ids = {f"resource-{index:04d}" for index in range(stage.RUNTIME_CLOSURE_COUNT - 1)}
        added_ids = set(omitted_ids) | {"resource-added"}
        self.assertNotEqual(len(omitted_ids), stage.RUNTIME_CLOSURE_COUNT)
        self.assertNotEqual(stage.runtime_closure_digest(omitted_ids), stage.RUNTIME_CLOSURE_SHA256)
        self.assertNotEqual(stage.runtime_closure_digest(added_ids), stage.RUNTIME_CLOSURE_SHA256)
        # The production manifest is checked against the immutable count/digest
        # pin in verify_package; this synthetic assertion ensures the helper
        # cannot be mistaken for a self-declared permit digest.
        self.assertEqual(stage.runtime_closure_digest(["b", "a"]),
                         stage.runtime_closure_digest(["a", "b"]))

    def test_diagnostic_source_policy_relaxes_only_known_pending_appearance(self):
        row = {
            "resourceID": "pending-row",
            "runtimeLoadable": True,
            "candidateOnly": False,
            "attributesComplete": True,
            "appearanceConformanceAdmitted": False,
            "heightToneUV1": True,
            "runtimeModelSHA256": "a" * 64,
            "sourceMeshbinSHA256": "b" * 64,
            "sourceAttributesSHA256": "c" * 64,
            "sourceAttributeSidecar": "evidence/pending.bin",
            "sourceInstanceIDAttribute": "sourceInstanceID",
            "normalBaked": True,
            "runtimeRootNormalMix": "source-corner-plus-default-up-v1",
            "posePreserved": True,
            "posePreservedFrom": "blender-source",
            "sourceEdgeEvidence": {
                "id": "pass29-edge-grass-default-up-v1",
                "sourceMeshbinSHA256": "b" * 64,
                "sourceAttributesSHA256": "c" * 64,
                "sourceAttributeSidecar": "evidence/pending.bin",
                "normalPolicy": "source-corner-normal-plus-default-up-root-v1",
                "outputSpace": "realityKitYUp",
                "sourceClumpIDAttribute": "clumpID",
                "sourceBaseCenterAttribute": "baseCenter",
                "sourceBladeShiftAttribute": "bladeShift",
                "heightAttribute": "height",
                "toneAttribute": "tone",
                "posePreservedFrom": "blender-source",
            },
        }
        manifest = {
            "wholeCandidateReconciliationV28": {"appearanceConformanceAdmitted": False},
            "resources": [{"id": "pending-turf", "turfSpatial": {
                "meshOnlySparse": True,
                "sparseLODResources": [row],
            }}],
        }
        self.assertEqual(stage.diagnostic_source_admission_issues(manifest, {"pending-row"}), [])
        self.assertTrue(stage.diagnostic_source_admission_issues(manifest, set()))
        malformed = json.loads(json.dumps(manifest))
        del malformed["resources"][0]["turfSpatial"]["sparseLODResources"][0]["sourceEdgeEvidence"]
        self.assertTrue(stage.diagnostic_source_admission_issues(malformed, {"pending-row"}))

    def test_package_preflight_rejects_linked_parent_and_case_collision(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            package = root / "package"
            package.mkdir()
            (package / "mobile_manifest.json").write_bytes(b"manifest")
            (package / "physics.json").write_bytes(b"physics")
            target = package / "target"
            target.mkdir()
            (target / "payload").write_bytes(b"payload")
            os.symlink(target, package / "linked")
            with self.assertRaises(stage.DiagnosticStageFailure):
                stage.verify_package(package, root / "contract.json")

            (package / "linked").unlink()
            (package / "A").write_bytes(b"a")
            (package / "a").write_bytes(b"b")
            with self.assertRaises(stage.DiagnosticStageFailure):
                stage.verify_package(package, root / "contract.json")

    def test_mirror_rejects_nested_output_before_creation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / "project"
            package = root / "package"
            project.mkdir()
            package.mkdir()
            (project / "OPSLaunchApp.xcodeproj").mkdir()
            (project / "OPSLaunchApp.xcodeproj/project.pbxproj").write_text("project")
            (project / "Version.xcconfig").write_text("CURRENT_PROJECT_VERSION = 1\n")
            output = project / "nested-output"
            with self.assertRaises(stage.DiagnosticStageFailure):
                stage.mirror_project(project, package, output, root / "contract.json")
            self.assertFalse(output.exists())

    def test_mirror_receipt_requires_equal_primary_and_copy(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / "project"
            package = root / "package"
            project.mkdir()
            package.mkdir()
            (project / "OPSLaunchApp.xcodeproj").mkdir()
            (project / "OPSLaunchApp.xcodeproj/project.pbxproj").write_text("project")
            (project / "Version.xcconfig").write_text("CURRENT_PROJECT_VERSION = 1\n")
            (package / "mobile_manifest.json").write_bytes(b"manifest")
            (package / "physics.json").write_bytes(b"physics")
            output = root / "output"
            real_copytree = shutil.copytree

            def tampered_copytree(source, destination, *args, **kwargs):
                result = real_copytree(source, destination, *args, **kwargs)
                result = Path(result)
                (result / "changed-after-copy").write_text("corruption")
                return result

            manifest = {"resources": [], "physicsScenePath": "physics.json",
                        "source": {"blendSHA256": stage.GEOMETRY_SHA256}}
            with patch.object(stage, "verify_package", return_value=(manifest, self._report(), [f"row-{i}" for i in range(32)])), \
                 patch.object(stage.shutil, "copytree", side_effect=tampered_copytree):
                with self.assertRaises(stage.DiagnosticStageFailure):
                    stage.mirror_project(project, package, output, root / "contract.json")
            self.assertFalse(output.exists())

    def test_mirror_post_commit_receipt_failure_keeps_committed_destination(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / "project"
            package = root / "package"
            project.mkdir()
            package.mkdir()
            (project / "OPSLaunchApp.xcodeproj").mkdir()
            (project / "OPSLaunchApp.xcodeproj/project.pbxproj").write_text("project")
            (project / "Version.xcconfig").write_text("CURRENT_PROJECT_VERSION = 1\n")
            (package / "mobile_manifest.json").write_bytes(b"manifest")
            (package / "physics.json").write_bytes(b"physics")
            output = root / "output"
            manifest = {"resources": [], "physicsScenePath": "physics.json",
                        "source": {"blendSHA256": stage.GEOMETRY_SHA256}}
            with patch.object(stage, "verify_package", return_value=(manifest, self._report(), [f"row-{i}" for i in range(32)])), \
                 patch.object(stage, "_write_json_atomic", side_effect=[None, OSError("receipt write"), None]):
                with self.assertRaises(stage.DiagnosticStageFailure) as failure:
                    stage.mirror_project(project, package, output, root / "contract.json")
            self.assertTrue(output.exists())
            self.assertTrue((output / "mobile/ios/Version.xcconfig").exists())
            self.assertIn("committed", str(failure.exception).lower())

    def test_mirror_receipt_uses_committed_mirror_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / "project"
            package = root / "package"
            project.mkdir()
            package.mkdir()
            (project / "OPSLaunchApp.xcodeproj").mkdir()
            (project / "OPSLaunchApp.xcodeproj/project.pbxproj").write_text("project")
            (project / "Version.xcconfig").write_text("CURRENT_PROJECT_VERSION = 1\n")
            (package / "mobile_manifest.json").write_bytes(b"manifest")
            (package / "physics.json").write_bytes(b"physics")
            manifest = {"resources": [], "physicsScenePath": "physics.json",
                        "source": {"blendSHA256": stage.GEOMETRY_SHA256}}
            with patch.object(stage, "verify_package", return_value=(manifest, self._report(), [f"row-{i}" for i in range(32)])):
                receipt = stage.mirror_project(project, package, root / "output", root / "contract.json")
            mirror_version = Path(receipt["mirrorVersionFile"]["path"])
            self.assertTrue(mirror_version.exists())
            self.assertEqual(mirror_version.read_text(), "CURRENT_PROJECT_VERSION = 1\n")


if __name__ == "__main__":
    unittest.main()
