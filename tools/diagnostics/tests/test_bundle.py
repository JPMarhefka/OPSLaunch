import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path
import shutil

from tools.diagnostics.bundle import create_bundle


ROOT = Path(__file__).parents[3]


class BundleTests(unittest.TestCase):
    def test_phone_structured_diagnostics_surface_typed_identity_config_and_ack_provenance(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            phone = root / "phone.json"
            phone.write_text(json.dumps({
                "device_info": {
                    "model": "OPSLaunch-ESP32", "esp_firmware": "0.1.0",
                    "xmc_firmware": "1.3.2", "advertised_protocol": "OP/1.0",
                    "advertised_capabilities": 63,
                    "advertised_stable_identifier": "246f28123456",
                    "core_bluetooth_identifier": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
                    "Version": "must-not-be-promoted",
                },
                "configuration": {
                    "connection_id": "app-connection-1",
                    "confirmed": {
                        "applied_revision": 41, "pending_revision": 0,
                        "values": {"threshold_tenths_mph": 375, "magnitude": 62,
                                   "power_reduction": 3},
                    },
                    "local_proposal": None,
                    "acknowledgements": [{
                        "receipt_timestamp_us": 123456,
                        "envelope_sequence": 9,
                        "status": 0,
                        "status_description": "success",
                        "applied_revision": 41,
                        "pending_revision": 0,
                        "values": {"threshold_tenths_mph": 375, "magnitude": 62,
                                   "power_reduction": 3},
                        "request_operation": "config_get",
                        "application_outcome": "accepted",
                        "connection_id": "app-connection-1",
                    }],
                },
                "app_version": "0.1.3", "app_build": "4",
                "Version": "phone-only-extra",
            }))
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle",
                 "--monitor", str(monitor), "--phone", str(phone),
                 "--output-dir", str(output)],
                cwd=ROOT, text=True, capture_output=True,
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest = json.loads((output / "manifest.json").read_text())
            structured = manifest["phone_structured_diagnostics"]
            self.assertEqual(structured["observations"][0]["source"], "phone-1")
            self.assertEqual(structured["observations"][0]["path"], "inputs/phone-001.json")
            values = {item["key"]: item["value"] for item in structured["observations"]}
            self.assertEqual(values["device_info"], {
                "model": "OPSLaunch-ESP32", "esp_firmware": "0.1.0",
                "xmc_firmware": "1.3.2", "advertised_protocol": "OP/1.0",
                "advertised_capabilities": 63,
                "advertised_stable_identifier": "246f28123456",
                "core_bluetooth_identifier": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
            })
            self.assertEqual(values["configuration"]["confirmed"]["values"]["threshold_tenths_mph"], 375)
            self.assertEqual(values["app_version"], "0.1.3")
            self.assertNotIn("Version", json.dumps(structured))
            index = (output / "index.html").read_text()
            self.assertIn("246f28123456", index)
            self.assertIn("inputs/phone-001.json:1", index)

    def test_phone_structured_invalid_types_are_unknown_and_raw_input_stays_exact(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            phone = root / "phone.json"
            raw = json.dumps({
                "device_info": {"model": 42, "advertised_capabilities": "63"},
                "configuration": {
                    "confirmed": {"applied_revision": "41", "values": {
                        "threshold_tenths_mph": 0, "magnitude": 62, "power_reduction": 3}},
                    "acknowledgements": [{
                        "receipt_timestamp_us": -1, "status": "0",
                        "request_operation": ["config_get"],
                        "application_outcome": {"value": "accepted"}}],
                },
                "app_version": 1,
            }).encode()
            phone.write_bytes(raw)
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle",
                 "--monitor", str(monitor), "--phone", str(phone),
                 "--output-dir", str(output)],
                cwd=ROOT, text=True, capture_output=True,
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest = json.loads((output / "manifest.json").read_text())
            structured = manifest["phone_structured_diagnostics"]
            text = json.dumps(structured)
            self.assertNotIn('"model": 42', text)
            self.assertNotIn('"advertised_capabilities": "63"', text)
            self.assertNotIn('"applied_revision": "41"', text)
            self.assertNotIn('"threshold_tenths_mph": 0', text)
            self.assertNotIn('"request_operation": ["config_get"]', text)
            self.assertNotIn('"application_outcome": {"value": "accepted"}', text)
            self.assertTrue(any("invalid phone" in warning for warning in structured["warnings"]))
            self.assertEqual((output / "inputs/phone-001.json").read_bytes(), raw)

    def test_snapshot_rejects_source_replaced_between_stat_and_open(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "monitor.txt"
            source.write_bytes(b"original")
            from tools.diagnostics import bundle as bundle_module
            original_open = Path.open

            def replace_before_open(path, *args, **kwargs):
                if path == source:
                    # Use the OS boundary so this test's Path.open shim does
                    # not recursively intercept the deliberate replacement.
                    fd = os.open(os.fspath(path), os.O_WRONLY | os.O_TRUNC)
                    with os.fdopen(fd, "wb") as stream:
                        stream.write(b"replacement")
                return original_open(path, *args, **kwargs)

            with patch.object(Path, "open", replace_before_open):
                with self.assertRaisesRegex(ValueError, "changed while being snapshotted"):
                    bundle_module._snapshot(source, 1024, "monitor")

    def test_broken_output_symlink_is_preserved(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            output = root / "bundle-link"
            os.symlink(root / "missing-target", output)
            with self.assertRaisesRegex(ValueError, "output directory already exists"):
                create_bundle([monitor], [], [], output)
            self.assertTrue(output.is_symlink())
            self.assertEqual(os.readlink(output), str(root / "missing-target"))

    def test_bundle_command_smoke(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle",
                 "--monitor", str(monitor), "--output-dir", str(root / "out")],
                cwd=ROOT, text=True, capture_output=True,
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)

    def test_bundle_copies_distinct_same_basename_inputs_and_relative_reports(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "m" / "shot.txt"
            phone = root / "p" / "shot.txt"
            sz = root / "s" / "shot.txt"
            monitor.parent.mkdir(); phone.parent.mkdir(); sz.parent.mkdir()
            monitor_bytes = (b"rst:0x1 (POWERON_RESET)\n"
                             b"I (1) app_init: App version: abc-dirty\n"
                             b"I (2) app_init: ELF file SHA256: abc123\n"
                             b"I (3) launch_uart: UART1 TX=17 RX=16 baud=19200\n"
                             b"I (4) probe baud=2000000 timeout\n"
                             b"I (5) opslaunch: uart-recovery result=1 baud=230400\n"
                             b'{"UartBaudRate":19200,"Version":"1.3.1","processing_enabled":null}\n'
                             b"I (10) opslaunch: capture[complete] sequence=1\n")
            monitor.write_bytes(monitor_bytes)
            phone_bytes = json.dumps([
                {"timestampUS": 1, "direction": "tx", "purpose": "shot_result", "payloadHex": "00"},
                {"timestampUS": 2, "direction": "rx", "purpose": "shot_result", "payloadHex": "00"},
            ]).encode()
            phone.write_bytes(phone_bytes)
            sz_bytes = (b'{"type":"ops243_board_speed_magnitude","sample_time":1,"unit":"mph",'
                        b'"trigger_direction":"toward"}\n'
                        b'{"type":"speed_magnitude","time":1,"time_offset_ms":0,"unit":"mph",'
                        b'"speed":[-2],"magnitude":[3]}\n')
            sz.write_bytes(sz_bytes)
            output = root / "bundle"
            command = [sys.executable, "-m", "tools.diagnostics", "bundle",
                       "--monitor", str(monitor), "--phone", str(phone), "--sz", str(sz),
                       "--output-dir", str(output)]
            completed = subprocess.run(command, cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            result = json.loads(completed.stdout)
            manifest = json.loads((output / "manifest.json").read_text())
            self.assertEqual(len(manifest["inputs"]), 3)
            self.assertEqual(len({item["bundle_path"] for item in manifest["inputs"]}), 3)
            for item, original in zip(manifest["inputs"], (monitor_bytes, phone_bytes, sz_bytes)):
                copied = output / item["bundle_path"]
                self.assertEqual(copied.read_bytes(), original)
                self.assertEqual(item["sha256"], hashlib.sha256(original).hexdigest())
            self.assertTrue((output / "reports/reliability.json").exists())
            self.assertTrue((output / "reports/reliability.html").exists())
            self.assertTrue((output / "reports/sz-001/normalized.json").exists())
            self.assertTrue((output / "reports/sz-001/viewer.html").exists())
            self.assertIn("uart_probe_baud", {item["key"] for item in manifest["metadata"]["observations"]})
            self.assertIn("processing_enabled", {item["key"] for item in manifest["metadata"]["observations"]})
            elf = [item for item in manifest["metadata"]["observations"] if item["key"] == "esp_elf_hash"]
            self.assertIn("prefix", elf[0]["context"])
            reliability = json.loads((output / "reports/reliability.json").read_text())
            self.assertEqual(reliability["evidence"][0]["source"], "inputs/monitor-001.txt")
            self.assertEqual(len(manifest["phone_observations"]), 1)
            self.assertEqual(manifest["phone_observations"][0]["raw"]["direction"], "rx")
            self.assertEqual(manifest["phone_observations"][0]["classification"], "unobservable")
            index = (output / "index.html").read_text()
            self.assertIn("Operator-selected evidence grouping", index)
            self.assertNotIn("file://", index)
            self.assertEqual(result["manifest"], str(output / "manifest.json"))

    def test_bundle_rejects_existing_output_directories_bad_inputs_and_oversize(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            output = root / "existing"
            output.mkdir()
            sentinel = output / "keep.txt"
            sentinel.write_text("keep")
            base = [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor), "--output-dir"]
            existing = subprocess.run(base + [str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertNotEqual(existing.returncode, 0)
            self.assertEqual(sentinel.read_text(), "keep")
            broken = root / "broken-output"
            os.symlink(root / "does-not-exist", broken)
            broken_result = subprocess.run(base + [str(broken)], cwd=ROOT, text=True, capture_output=True)
            self.assertNotEqual(broken_result.returncode, 0)
            self.assertTrue(broken.is_symlink())
            bad = subprocess.run(base + [str(root / "new"), "--phone", str(root)], cwd=ROOT, text=True, capture_output=True)
            self.assertNotEqual(bad.returncode, 0)
            oversized = subprocess.run(base + [str(root / "large"), "--max-bytes", "4"], cwd=ROOT, text=True, capture_output=True)
            self.assertNotEqual(oversized.returncode, 0)
            self.assertFalse((root / "large").exists())

    def test_bundle_null_metadata_is_explicitly_unknown(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b'{"UartBaudRate":null,"Version":null,"unit":null,"processing_enabled":null}\n')
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest = json.loads((output / "manifest.json").read_text())
            self.assertTrue({"sensor_uart_baud", "sensor_version", "sz_unit", "processing_enabled"}
                            <= set(manifest["unknowns"]))
            null_observations = [item for item in manifest["metadata"]["observations"]
                                 if item["value"] == "unknown (null)"]
            self.assertGreaterEqual(len(null_observations), 4)

    def test_manifest_is_not_published_when_index_write_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            output = root / "bundle"
            from tools.diagnostics import bundle as bundle_module
            original_write = bundle_module._write_new

            def fail_index(path, data):
                if path.name == "index.html":
                    raise OSError("injected index failure")
                return original_write(path, data)

            with patch.object(bundle_module, "_write_new", side_effect=fail_index):
                with self.assertRaises(OSError):
                    create_bundle([monitor], [], [], output)
            self.assertFalse((output / "manifest.json").exists())

    def test_index_does_not_call_startup_timeout_processing_failure_or_legacy_shot_validated_rx(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\nI (1) launch_uart: probe timeout\n")
            phone = root / "phone.json"
            phone.write_text('{"shots":[{"sequence":1,"timestamp_us":2}]}')
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--phone", str(phone), "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            index = (output / "index.html").read_text()
            self.assertIn("explicit processing-failure evidence: 0", index)
            self.assertIn("legacy_ambiguous", index)
            self.assertNotIn("validated_rx 1", index)

    def test_processing_failure_requires_actual_failed_marker(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\nI (1) opslaunch: processing[end] failure=0\n")
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest = json.loads((output / "manifest.json").read_text())
            self.assertEqual(manifest["processing_summary"]["explicit_failures"], 0)
            self.assertIn("unobserved", (output / "index.html").read_text())

    def test_failed_uart_recovery_is_not_successful_recovered_baud(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"I (1) opslaunch: uart-recovery result=0 baud=115200\n")
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            metadata = json.loads((output / "manifest.json").read_text())["metadata"]
            keys = {item["key"] for item in metadata["observations"]}
            self.assertNotIn("uart_recovery_baud", keys)
            self.assertIn("uart_recovery_failure", keys)
            self.assertIn("uart_recovery_baud", metadata["unknown_categories"])

    def test_null_app_version_and_nonfinite_json_are_unknown_and_valid_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"I (1) app_init: App version: null\n{" +
                                b'"processing_enabled":NaN,"trigger_velocity_threshold_mph":Infinity}\n')
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            raw_manifest = (output / "manifest.json").read_text()
            manifest = json.loads(raw_manifest, parse_constant=lambda value: (_ for _ in ()).throw(ValueError(value)))
            metadata = manifest["metadata"]
            self.assertIn("esp_app_version", metadata["unknown_categories"])
            self.assertIn("processing_enabled", metadata["unknown_categories"])
            self.assertIn("trigger_velocity_threshold_mph", metadata["unknown_categories"])
            self.assertTrue(any("non-finite" in warning for warning in metadata["warnings"]))

    def test_literal_hash_is_immutable_and_bundle_links_survive_relocation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"abc")
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest = json.loads((output / "manifest.json").read_text())
            self.assertEqual(manifest["inputs"][0]["sha256"],
                             "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            moved = root / "moved"
            shutil.copytree(output, moved)
            for path in (moved / "index.html", moved / "manifest.json"):
                self.assertNotIn("file://", path.read_text())
            report = json.loads((moved / "reports/reliability.json").read_text())
            self.assertTrue(all(not item["source"].startswith("/") for item in report["evidence"]))

    def test_hostile_metadata_is_escaped_in_visible_index(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "<script>.txt"
            monitor.write_bytes(b"App version: </script><img src=x onerror=1>\n")
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            visible = (output / "index.html").read_text().split("</html>", 1)[0]
            self.assertNotIn("</script><img", visible)
            self.assertIn("&lt;/script&gt;", visible)

    def test_phone_projection_duplicate_is_not_counted_as_legacy_observation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            phone = root / "phone.json"
            shot = {"sequence": 1, "timestamp_us": 2}
            phone.write_text(json.dumps({"shots": [shot], "latest_shot": shot}))
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--phone", str(phone), "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            summary = json.loads((output / "manifest.json").read_text())["phone_summary"]
            self.assertEqual(summary["legacy_ambiguous"], 1)
            self.assertEqual(summary["duplicate_export_projection"], 1)

    def test_phone_json_keys_do_not_become_sensor_or_sz_metadata(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            phone = root / "phone.json"
            phone.write_text(json.dumps([{"Version": "phone-not-sensor", "unit": "phoneUnit",
                                          "processing_enabled": True}]))
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--phone", str(phone), "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            metadata = json.loads((output / "manifest.json").read_text())["metadata"]
            self.assertTrue({"sensor_version", "sz_unit", "processing_enabled"}
                            <= set(metadata["unknown_categories"]))
            self.assertFalse(any(item["source"] == "phone-1" for item in metadata["observations"]))

    def test_nonfinite_phone_fields_are_unknown_in_derived_json_but_raw_copy_is_exact(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n")
            phone = root / "phone.json"
            phone_bytes = b'{"shots":[{"sequence":1,"timestamp_us":NaN}]}'
            phone.write_bytes(phone_bytes)
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--phone", str(phone), "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest_text = (output / "manifest.json").read_text()
            reliability_text = (output / "reports/reliability.json").read_text()
            strict = lambda value: (_ for _ in ()).throw(ValueError(value))
            json.loads(manifest_text, parse_constant=strict)
            json.loads(reliability_text, parse_constant=strict)
            manifest = json.loads(manifest_text)
            self.assertEqual((output / "inputs/phone-001.json").read_bytes(), phone_bytes)
            self.assertEqual(manifest["phone_summary"]["unobservable"], 1)
            self.assertTrue(any("non-finite phone" in warning for warning in manifest["metadata"]["warnings"]))

    def test_bundle_malformed_json_is_safe_and_unknowns_are_explicit(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(b"rst:0x1 (POWERON_RESET)\n{\"unterminated\n")
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest = json.loads((output / "manifest.json").read_text())
            self.assertTrue(any("uart_active_baud" in item for item in manifest["unknowns"]))
            self.assertTrue(any("incomplete JSON" in warning for warning in manifest["metadata"]["warnings"]))

    def test_bundle_publishes_capture_and_transfer_observations_additively(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_bytes(
                b"2026-10-06 22:45:40 rst:0x1 (POWERON_RESET)\n"
                b"2026-10-06 22:45:41 I (10) processing[iq-observed] capture=1 overall=1 i_validity=1 i_count=4 min=0 max=4095 zero=1 rail4095=1 outside12=0 i_band0_8=1/1 i_band0_16=1/1 i_band4087_4095=1/1 i_band4079_4095=1/1 i_min_pop=1/1 i_max_pop=1/1 q_validity=1 q_count=4 min=1 max=4094 zero=0 rail4095=0 outside12=0 q_band0_8=1/1 q_band0_16=1/1 q_band4087_4095=1/1 q_band4079_4095=1/1 q_min_pop=1/1 q_max_pop=1/1\n"
                b"2026-10-06 22:45:41 I (11) shot_result_publish channel=4 transfer_id=5 packet_length=124 publish_return=1 transport_state=stored_offline\n"
            )
            output = root / "bundle"
            completed = subprocess.run(
                [sys.executable, "-m", "tools.diagnostics", "bundle", "--monitor", str(monitor),
                 "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            manifest = json.loads((output / "manifest.json").read_text())
            reliability = json.loads((output / "reports/reliability.json").read_text())
            self.assertEqual(manifest["capture_observations"][0]["kind"], "iq")
            self.assertEqual(manifest["transfer_observations"][0]["publication_state"], "stored_offline")
            self.assertEqual(reliability["capture_observations"][0]["channels"]["i"]["exact_4095"], 1)
            report = (output / "reports/reliability.html").read_text()
            self.assertIn("Channel 4 transfer evidence", report)
            self.assertIn("stored_offline", report)


if __name__ == "__main__":
    unittest.main()
