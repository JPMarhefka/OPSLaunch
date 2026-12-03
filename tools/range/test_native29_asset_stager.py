#!/usr/bin/env python3
"""Small fail-closed tests for the primary-build Native29 stager."""

from __future__ import annotations

import errno
import hashlib
import importlib.util
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


MODULE_PATH = Path(__file__).parents[2] / "mobile/ios/Native29DiagnosticAssetStager.py"
SPEC = importlib.util.spec_from_file_location("native29_asset_stager_under_test", MODULE_PATH)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
import sys
sys.modules[SPEC.name] = MODULE
SPEC.loader.exec_module(MODULE)


def _sha(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


class Native29AssetStagerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="native29-asset-stager-")
        self.root = Path(self.temp.name)
        self.package = self.root / "source" / "package"
        self.contract = self.root / "source" / "closure_contract.json"
        self.package.mkdir(parents=True)
        self.physics = b"native29-physics-fixture\n"
        self.hero = b"native29-hero-fixture\n"
        (self.package / "physics.json").write_bytes(self.physics)
        (self.package / "models").mkdir()
        (self.package / "models/hero.bin").write_bytes(self.hero)
        closure_id = "hero-fixture"
        closure_digest = MODULE._closure_digest([closure_id])
        self.pins = MODULE.ValidationPins(
            manifest_sha256="", physics_sha256=_sha(self.physics),
            geometry_sha256="geometry-fixture", camera_sha256="camera-fixture",
            closure_count=1, closure_sha256=closure_digest,
            contract_schema=MODULE.CONTRACT_SCHEMA)
        manifest = {
            "physicsScenePath": "physics.json",
            "source": {"blendSHA256": self.pins.geometry_sha256},
            "resources": [{
                "id": closure_id,
                "path": "models/hero.bin",
                "sha256": _sha(self.hero),
            }],
        }
        manifest_bytes = json.dumps(manifest, sort_keys=True).encode()
        (self.package / "mobile_manifest.json").write_bytes(manifest_bytes)
        self.pins = MODULE.ValidationPins(
            manifest_sha256=_sha(manifest_bytes), physics_sha256=self.pins.physics_sha256,
            geometry_sha256=self.pins.geometry_sha256, camera_sha256=self.pins.camera_sha256,
            closure_count=1, closure_sha256=closure_digest,
            contract_schema=MODULE.CONTRACT_SCHEMA)
        permit = {
            "schema": MODULE.CONTRACT_SCHEMA, "diagnosticOnly": True,
            "productionAdmission": "BLOCKED", "pendingApprovalCount": 33,
            "pendingSparseRowIDs": [f"pending-{index}" for index in range(32)],
            "sourceMasterSHA256": self.pins.geometry_sha256,
            "approvedCSHA256": self.pins.camera_sha256,
            "defaultManifestSHA256": self.pins.manifest_sha256,
            "physicsSHA256": self.pins.physics_sha256,
            "pointIndexBindingsBound": True, "optionalV48Promoted": False,
            "appAdmissionBypass": False, "runtimeResourceIDs": [closure_id],
            "runtimeResourceCount": 1, "runtimeClosureSHA256": closure_digest,
            "sparseAttributeEvidenceRuntimeReadRequired": False,
        }
        (self.package / "diagnostic_contract.json").write_text(json.dumps(permit))
        self.contract.write_text(json.dumps({
            "diagnosticContract": {
                "schema": MODULE.CONTRACT_SCHEMA, "diagnosticOnly": True,
                "productionAdmission": "BLOCKED", "pendingApprovalCount": 33,
                "optionalV48Promoted": False, "appAdmissionBypass": False,
                "pointIndexBindingsBound": True,
                "sourceMasterSHA256": self.pins.geometry_sha256,
                "approvedCSHA256": self.pins.camera_sha256,
                "defaultManifestSHA256": self.pins.manifest_sha256,
                "physicsSHA256": self.pins.physics_sha256,
            },
            "sparseAttributeEvidence": {"runtimeReadRequired": False},
            "admissionAudit": {"productionAdmission": "BLOCKED"},
        }))
        self.destination = self.root / "build" / "OPSLaunch.app/RangeAssets/Native29Diagnostic/package"
        self.destination.parent.mkdir(parents=True)

    def tearDown(self) -> None:
        self.temp.cleanup()

    def stage(self) -> dict:
        return MODULE.stage_package(self.package, self.contract, self.destination,
                                    target_build_dir=self.root / "build", pins=self.pins)

    def test_darwin_clonefile_copy_is_independent_and_preserves_mode(self) -> None:
        if sys.platform != "darwin":
            self.skipTest("Darwin clonefile is not available")
        source = self.root / "clone-source.bin"
        target = self.root / "clone-target.bin"
        source.write_bytes(b"clonefile-fixture-v1")
        source.chmod(0o640)
        try:
            result = MODULE._copy_regular_file(source, target)
        except OSError as error:
            if error.errno in {errno.ENOTSUP, errno.EOPNOTSUPP, errno.EXDEV}:
                self.skipTest(f"clonefile unavailable for fixture filesystem: {error}")
            raise
        self.assertEqual(result, "clonefile")
        self.assertEqual(target.read_bytes(), source.read_bytes())
        self.assertEqual(target.stat().st_mode & 0o777, source.stat().st_mode & 0o777)
        target.write_bytes(b"clonefile-fixture-mutated")
        self.assertEqual(source.read_bytes(), b"clonefile-fixture-v1")
        self.assertNotEqual(target.stat().st_ino, source.stat().st_ino)

    def test_clonefile_exdev_and_enotsup_fall_back_to_copy2(self) -> None:
        for error_number in (errno.EXDEV, errno.ENOTSUP):
            source = self.root / f"fallback-source-{error_number}.bin"
            target = self.root / f"fallback-target-{error_number}.bin"
            source.write_bytes(b"clonefile-fallback-fixture")

            class FailingClonefile:
                def __init__(self) -> None:
                    self.argtypes = None
                    self.restype = None

                def __call__(self, *_arguments):
                    MODULE.ctypes.set_errno(error_number)
                    return -1

            class FailingLibrary:
                def __init__(self) -> None:
                    self.clonefile = FailingClonefile()

            with patch.object(MODULE.sys, "platform", "darwin"), patch.object(
                MODULE.ctypes, "CDLL", return_value=FailingLibrary()
            ):
                self.assertEqual(MODULE._copy_regular_file(source, target), "copy2-fallback")
            self.assertEqual(target.read_bytes(), source.read_bytes())

    def test_missing_clonefile_symbol_falls_back_to_copy2(self) -> None:
        source = self.root / "missing-symbol-source.bin"
        target = self.root / "missing-symbol-target.bin"
        source.write_bytes(b"clonefile-symbol-fixture")
        with patch.object(MODULE.sys, "platform", "darwin"), patch.object(
            MODULE.ctypes, "CDLL", return_value=object()
        ):
            self.assertEqual(MODULE._copy_regular_file(source, target), "copy2-fallback")
        self.assertEqual(target.read_bytes(), source.read_bytes())

    def test_unexpected_clonefile_error_preserves_existing_destination(self) -> None:
        self.destination.mkdir(parents=True)
        marker = self.destination / "keep.txt"
        marker.write_text("keep")

        class FailingClonefile:
            def __init__(self) -> None:
                self.argtypes = None
                self.restype = None

            def __call__(self, *_arguments):
                MODULE.ctypes.set_errno(errno.EIO)
                return -1

        class FailingLibrary:
            def __init__(self) -> None:
                self.clonefile = FailingClonefile()

        with patch.object(MODULE.sys, "platform", "darwin"), patch.object(
            MODULE.ctypes, "CDLL", return_value=FailingLibrary()
        ):
            with self.assertRaises(OSError) as raised:
                self.stage()
        self.assertEqual(raised.exception.errno, errno.EIO)
        self.assertEqual(marker.read_text(), "keep")
        self.assertEqual(list(self.destination.parent.glob(".package-staging-*")), [])

    def test_corrupt_staged_target_keeps_existing_destination(self) -> None:
        self.destination.mkdir(parents=True)
        marker = self.destination / "keep.txt"
        marker.write_text("keep")

        def corrupt_copy(source: Path, target: Path) -> str:
            target.write_bytes(b"corrupted-target")
            return "test-corruption"

        with patch.object(MODULE, "_copy_regular_file", side_effect=corrupt_copy):
            with self.assertRaises(MODULE.StageFailure):
                self.stage()
        self.assertEqual(marker.read_text(), "keep")
        self.assertEqual(list(self.destination.parent.glob(".package-staging-*")), [])

    def test_valid_package_replaces_existing_destination_atomically(self) -> None:
        self.destination.mkdir(parents=True)
        (self.destination / "stale.txt").write_text("stale")
        result = self.stage()
        self.assertEqual(result["status"], "committed")
        self.assertEqual((self.destination / "models/hero.bin").read_bytes(), self.hero)
        self.assertFalse((self.destination / "stale.txt").exists())

    def test_invalid_hash_keeps_existing_destination(self) -> None:
        self.destination.mkdir(parents=True)
        marker = self.destination / "keep.txt"
        marker.write_text("keep")
        (self.package / "models/hero.bin").write_bytes(b"corrupt")
        with self.assertRaises(MODULE.StageFailure):
            self.stage()
        self.assertEqual(marker.read_text(), "keep")

    def test_source_mutation_after_preflight_fails_staged_validation(self) -> None:
        self.destination.mkdir(parents=True)
        marker = self.destination / "keep.txt"
        marker.write_text("keep")
        original_validate = MODULE.validate_package
        validation_attempts = 0

        def validate_then_mutate(package: Path, contract: Path,
                                 pins: MODULE.ValidationPins = MODULE.PRODUCTION_PINS):
            nonlocal validation_attempts
            validation_attempts += 1
            result = original_validate(package, contract, pins)
            if validation_attempts == 1:
                # The first real preflight has passed, but the source resource
                # changes before the copy. The staged revalidation must catch
                # the stale manifest hash before the directory exchange.
                (self.package / "models/hero.bin").write_bytes(b"mutated-after-preflight")
            return result

        with patch.object(MODULE, "validate_package", side_effect=validate_then_mutate):
            with self.assertRaises(MODULE.StageFailure):
                self.stage()

        self.assertEqual(validation_attempts, 2)
        self.assertTrue(self.destination.is_dir())
        self.assertEqual(marker.read_text(), "keep")
        self.assertEqual(list(self.destination.parent.glob(".package-staging-*")), [])

    def test_symlink_input_is_rejected_before_output(self) -> None:
        linked = self.root / "linked-package"
        linked.symlink_to(self.package, target_is_directory=True)
        with self.assertRaises(MODULE.StageFailure):
            MODULE.stage_package(linked, self.contract, self.destination,
                                 target_build_dir=self.root / "build")
        self.assertFalse(self.destination.exists())

    def test_symlinked_intermediate_directory_is_rejected(self) -> None:
        linked_parent = self.root / "source/linked-parent"
        linked_parent.symlink_to(self.root / "source", target_is_directory=True)
        with self.assertRaises(MODULE.StageFailure):
            MODULE.stage_package(linked_parent / "package", self.contract,
                                 self.destination, target_build_dir=self.root / "build")
        self.assertFalse(self.destination.exists())

    def test_casefold_collision_in_directory_namespace_is_rejected(self) -> None:
        with self.assertRaises(MODULE.StageFailure):
            with patch.object(MODULE.os, "walk", return_value=[
                (str(MODULE._canonical(self.package)), ["Foo", "foo"], []),
            ]):
                MODULE._tree_paths(self.package)
        self.assertFalse(self.destination.exists())

    def test_package_and_contract_must_be_configured_together(self) -> None:
        with self.assertRaises(MODULE.StageFailure):
            MODULE.stage_package(self.package, None, self.destination,
                                 target_build_dir=self.root / "build", pins=self.pins)
        self.assertFalse(self.destination.exists())

    def test_package_output_overlap_is_rejected(self) -> None:
        with self.assertRaises(MODULE.StageFailure):
            MODULE.stage_package(self.package, self.contract,
                                 self.package / "RangeAssets/Native29Diagnostic/package",
                                 target_build_dir=self.root)
        self.assertFalse((self.package / "RangeAssets").exists())

    def test_empty_configuration_clears_stale_namespace(self) -> None:
        self.destination.mkdir(parents=True)
        (self.destination / "stale.txt").write_text("stale")
        result = MODULE.stage_package(None, None, self.destination,
                                     target_build_dir=self.root / "build")
        self.assertEqual(result["status"], "cleared")
        self.assertFalse(self.destination.parent.exists())

    def test_texture_pilot_absent_or_release_clears_only_pilot(self) -> None:
        output = self.destination.parent.parent / MODULE.TEXTURE_PILOT_NAMESPACE
        self.destination.mkdir(parents=True)
        for configuration, source in [("Debug", None), ("Release", self.root / "missing")]:
            output.mkdir(parents=True)
            (output / "stale").write_bytes(b"stale")
            MODULE.stage_texture_pilot(source, output, configuration=configuration, target_build_dir=self.root / "build")
            self.assertFalse(output.exists())
            self.assertTrue(self.destination.exists())

    def test_raw_camera_sky_release_clears_only_owned_namespace(self) -> None:
        output = self.destination.parent.parent / MODULE.RAW_CAMERA_SKY_NAMESPACE
        self.destination.mkdir(parents=True)
        output.mkdir(parents=True)
        (output / "stale").write_bytes(b"stale")
        result = MODULE.stage_raw_camera_sky(
            None, output, configuration="Release", target_build_dir=self.root / "build")
        self.assertEqual(result["status"], "cleared")
        self.assertFalse(output.exists())
        self.assertTrue(self.destination.exists())

    def test_authenticated_raw_camera_sky_is_staged_without_touching_package(self) -> None:
        source = Path(os.environ.get(
            "OPSLAUNCH_NATIVE29_RAW_SOURCE",
            "/private/var/empty/OPSLaunch/native29-raw-source"))
        if not source.is_dir():
            self.skipTest("Requires authenticated external raw camera sky courier")
        output = self.destination.parent.parent / MODULE.RAW_CAMERA_SKY_NAMESPACE
        self.destination.mkdir(parents=True)
        marker = self.destination / "sealed-package-marker"
        marker.write_bytes(b"preserve")
        result = MODULE.stage_raw_camera_sky(
            source, output, configuration="Debug", target_build_dir=self.root / "build")
        self.assertEqual(result["status"], "committed")
        self.assertEqual((output / MODULE.RAW_CAMERA_SKY_CONTEXT).read_bytes(),
                         (source / MODULE.RAW_CAMERA_SKY_CONTEXT).read_bytes())
        self.assertEqual((output / MODULE.RAW_CAMERA_SKY_SOURCE).stat().st_size,
                         MODULE.RAW_CAMERA_SKY_SOURCE_BYTES)
        self.assertEqual(
            sorted(path.relative_to(output).as_posix() for path in output.rglob("*")),
            sorted([MODULE.RAW_CAMERA_SKY_CONTEXT, MODULE.RAW_CAMERA_SKY_SOURCE]))
        for courier in (MODULE.RAW_CAMERA_SKY_MAPPING_MEMBER,
                        MODULE.RAW_CAMERA_SKY_TERMINAL_MEMBER,
                        MODULE.RAW_CAMERA_SKY_WORKER_MEMBER):
            self.assertFalse((output / courier).exists())
        self.assertEqual(marker.read_bytes(), b"preserve")

    def test_raw_camera_sky_invalid_context_keeps_previous_output(self) -> None:
        source = self.root / "raw-sky"
        source.mkdir()
        (source / MODULE.RAW_CAMERA_SKY_CONTEXT).write_text("{}")
        output = self.destination.parent.parent / MODULE.RAW_CAMERA_SKY_NAMESPACE
        output.mkdir(parents=True)
        marker = output / "keep"
        marker.write_bytes(b"keep")
        with self.assertRaises(MODULE.StageFailure):
            MODULE.stage_raw_camera_sky(source, output, configuration="Debug",
                                        target_build_dir=self.root / "build")
        self.assertEqual(marker.read_bytes(), b"keep")

    def test_texture_pilot_missing_or_wrong_bytes_preserves_existing_output(self) -> None:
        output = self.destination.parent.parent / MODULE.TEXTURE_PILOT_NAMESPACE
        output.mkdir(parents=True)
        (output / "retained").write_bytes(b"previous")
        source = self.root / "pilot"
        for contents in [None, b"wrong", bytes(MODULE.TEXTURE_PILOT_BYTES)]:
            if contents is not None:
                member = source / MODULE.TEXTURE_PILOT_MEMBER
                member.parent.mkdir(parents=True, exist_ok=True)
                member.write_bytes(contents)
            with self.assertRaises(MODULE.StageFailure):
                MODULE.stage_texture_pilot(source, output, configuration="Debug", target_build_dir=self.root / "build")
            self.assertEqual((output / "retained").read_bytes(), b"previous")

    def test_actual_texture_pilot_is_staged_with_pinned_context(self) -> None:
        source = os.environ.get("NATIVE29_SOURCE_BASELINE_TEXTURE_PILOT_ROOT")
        if not source:
            self.skipTest("Requires authenticated external texture pilot")
        output = self.destination.parent.parent / MODULE.TEXTURE_PILOT_NAMESPACE
        result = MODULE.stage_texture_pilot(Path(source), output, configuration="Debug", target_build_dir=self.root / "build")
        self.assertEqual(result["status"], "committed")
        self.assertEqual(MODULE.digest_file(output / MODULE.TEXTURE_PILOT_MEMBER), MODULE.TEXTURE_PILOT_SHA256)
        self.assertEqual(MODULE.digest_file(output / MODULE.TEXTURE_PILOT_CONTEXT), MODULE.TEXTURE_PILOT_CONTEXT_SHA256)


if __name__ == "__main__":
    unittest.main()
