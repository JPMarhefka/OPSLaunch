import json
import tempfile
import unittest
from pathlib import Path

from tools.diagnostics.reliability import analyze_monitor, render_report


OLD_LAGGED = """rst:0x1 (POWERON_RESET)\nI (100) app_init: ELF file SHA256:  abc123\nI (1000) opslaunch: capture[first-rx] state=1 sequence=1\nI (1100) opslaunch: capture[complete] state=2 sequence=0\nI (1200) opslaunch: rearm sequence=1\nE (1300) task_wdt: Task watchdog got triggered. The following tasks/users did not reset the watchdog in time:\n"""


class ReliabilityTests(unittest.TestCase):
    def test_timestamped_monitor_markers_are_parsed_without_merging_time_domains(self):
        monitor = (
            b"2026-10-06 22:45:40 \x1b[0;32mrst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\x1b[0m\r\n"
            b"2026-10-06 22:45:41 \x1b[0;31m***ERROR*** A stack overflow in task uart has been detected\x1b[0m\r\n"
            b"2026-10-06 22:45:42 I (22) brownout detector was triggered.\r\n"
        )
        result = analyze_monitor([("timestamped.txt", monitor)])
        self.assertEqual(result.summary["resets"], 1)
        self.assertEqual(result.summary["stack_overflows"], 1)
        self.assertEqual(result.summary["brownout_confirmed"], 1)
        self.assertEqual(result.sessions[0]["timestamp_domain"], "esp_uptime_ms")
        reset = next(item for item in result.evidence if item["kind"] == "reset")
        self.assertEqual(reset["line"], 1)
        self.assertIn("2026-10-06 22:45:40", reset["text"])
        self.assertIn("\x1b[0;32m", reset["raw_text"])
        self.assertEqual(reset["wall_timestamp"], "2026-10-06 22:45:40")
        self.assertIsNone(reset["timestamp_ms"])
        overflow = next(item for item in result.evidence if item["kind"] == "stack_overflow")
        self.assertIsNone(overflow["timestamp_ms"])

    def test_reset_prose_malformed_dates_and_control_corruption_stay_uncertain(self):
        monitor = (
            b'2026-10-06 22:45:40 "rst:0x1 (POWERON_RESET)"\n'
            b"2026-99-99 22:45:40 rst:0x1 (POWERON_RESET)\n"
            b"2026-10-06 22:45:40 rst:0x1 (POWERON_RESET)\x01\n"
            b"2026-10-06 22:45:40 rst:0x1 (POWERON_RESET)\x00\n"
            b"2026-10-06 22:45:40 rst:0x1 (POWERON_RESET\xef\xbf\xbd)\n"
            b"2026-10-06 22:45:40 I (4) brownout detection enabled\n"
        )
        result = analyze_monitor([("corrupt.txt", monitor)])
        self.assertEqual(result.summary["resets"], 0)
        self.assertEqual(result.summary["partial_reset_markers"], 3)
        self.assertEqual(result.summary["brownout_confirmed"], 0)
        self.assertEqual(result.summary["brownout_partial"], 0)
        self.assertTrue(all(item["kind"] != "reset" for item in result.evidence))

    def test_iq_and_signed_capture_observations_preserve_boundaries_and_unknowns(self):
        monitor = (
            b"rst:0x1 (POWERON_RESET)\n"
            b"I (100) processing[iq-observed] capture=1 overall=1 i_validity=1 i_count=4096 min=3 max=4090 zero=0 rail4095=0 outside12=0 i_band0_8=1491/299 i_band0_16=1494/299 i_band4087_4095=1344/268 i_band4079_4095=1346/273 i_min_pop=7/1 i_max_pop=24/1 q_validity=1 q_count=4096 min=3 max=4089 zero=0 rail4095=0 outside12=0 q_band0_8=1436/159 q_band0_16=1441/159 q_band4087_4095=999/27 q_band4079_4095=1312/273 q_min_pop=347/6 q_max_pop=2/1\n"
            b"I (110) processing[sz-observed] capture=1 validity=1 records=116 positive=0 negative=159 zero=0 strongest_positive_valid=0 speed=0.000 magnitude=0.000 strongest_negative_valid=1 speed=-25.100 magnitude=181.400\n"
            b"I (120) processing[near-trigger] capture=1 valid=1 records=50 scanned=50 omitted=0 first_offset_us=12000 last_offset_us=39000 positive=0 negative=59 zero=0 strongest_positive_valid=0 speed=0.000 magnitude=0.000 strongest_negative_valid=1 speed=-25.400 magnitude=133.800\n"
            b"I (130) processing[iq-observed] capture=2 overall=1 i_validity=1 i_count=4096 min=3 max=4090 zero=bad rail4095=0 outside12=0 i_band0_8=bad q_validity=1 q_count=4096 min=3 max=4089\n"
        )
        result = analyze_monitor([("iq.txt", monitor)])
        self.assertEqual(len(result.capture_observations), 4)
        iq = result.capture_observations[0]
        channel_i = iq["channels"]["i"]
        self.assertEqual(channel_i["count"], 4096)
        self.assertEqual(channel_i["bands"]["0..16"]["population"], 1494)
        self.assertEqual(channel_i["bands"]["0..16"]["longest_run"], 299)
        self.assertEqual(channel_i["edge16"]["population"], 2840)
        self.assertEqual(channel_i["edge16"]["fraction"], 2840 / 4096)
        self.assertEqual(channel_i["observed_min"]["population"], 7)
        self.assertEqual(channel_i["observed_max"]["longest_run"], 1)
        self.assertIsNone(channel_i["sample_rate_hz"])
        sz = result.capture_observations[1]
        self.assertEqual(sz["kind"], "sz")
        self.assertEqual(sz["negative_count"], 159)
        self.assertEqual(sz["strongest"]["negative"]["speed"], -25.1)
        self.assertTrue(sz["strongest"]["negative"]["valid"])
        self.assertIsNone(sz["physical_trigger_direction"])
        near = result.capture_observations[2]
        self.assertEqual(near["kind"], "near_trigger")
        self.assertEqual(near["negative_count"], 59)
        invalid = result.capture_observations[3]
        self.assertFalse(invalid["valid"])
        self.assertIsNone(invalid["channels"]["i"]["count"])
        self.assertTrue(invalid["warnings"])

    def test_channel_four_transfer_evidence_is_grouped_conservatively(self):
        monitor = (
            b"rst:0x1 (POWERON_RESET)\n"
            b"I (100) shot_result_publish channel=4 transfer_id=9 packet_length=124 publish_return=1 transport_state=stored_offline transport_receipt=unknown client_receipt=unknown\n"
            b"I (101) result_fragment_attempt channel=4 transfer_id=9 offset=0 chunk=12 notify_rc=0 status=initiated\n"
            b"I (102) result_fragment_attempt channel=4 transfer_id=9 offset=12 chunk=12 notify_rc=5 status=failed\n"
            b"I (103) result_notify_tx_event channel=4 transfer_id=9 offset=0 chunk=12 status=complete\n"
            b"I (104) result_transfer_terminal channel=4 transfer_id=9 outcome=complete status=complete\n"
            b"I (200) result_fragment_attempt channel=4 transfer_id=9 offset=0 chunk=12 notify_rc=0 status=initiated\n"
            b"I (300) shot_result_publish channel=4 transfer_id=10 packet_length=124 publish_return=1 transport_state=stored_offline\n"
            b"I (301) shot_result_publish channel=4 transfer_id=10 packet_length=124 publish_return=1 transport_state=stored_offline\n"
        )
        result = analyze_monitor([("ble.txt", monitor)])
        self.assertEqual(len(result.transfer_observations), 4)
        complete = result.transfer_observations[0]
        self.assertEqual(complete["transfer_id"], 9)
        self.assertEqual(complete["terminal_outcome"], "complete")
        self.assertEqual(complete["client_receipt"], "unknown")
        self.assertEqual(complete["fragment_attempts"][0]["notify_return"], 0)
        self.assertEqual(complete["fragment_attempts"][1]["notify_return"], 5)
        self.assertTrue(complete["notify_failures"])
        stalled = result.transfer_observations[1]
        self.assertEqual(stalled["terminal_outcome"], "unknown")
        self.assertEqual(stalled["transfer_state"], "pending")
        self.assertEqual(stalled["client_receipt"], "unknown")
        stored = result.transfer_observations[2]
        self.assertEqual(stored["publication_state"], "stored_offline")
        self.assertEqual(stored["terminal_outcome"], "unknown")
        self.assertFalse(stored["notify_failed"])
        self.assertEqual(result.transfer_observations[3]["transfer_id"], 10)

    def test_exact_launch_ble_complete_transfer_uses_terminal_state_and_offsets(self):
        lines = [
            b"rst:0x1 (POWERON_RESET)\n",
            b"I (10) shot_result_publish channel=4 encode_status=0 packet_length=124 publish_return=1 transport_state=queued transport_receipt=unknown client_receipt=unknown\n",
        ]
        chunks = [12] * 10 + [4]
        offset = 0
        for index, chunk in enumerate(chunks):
            lines.append(
                f"I ({20 + index}) BLE result_fragment_attempt channel=4 transfer=7 offset={offset} chunk={chunk} frame_len={chunk + 8} notify_rc=0 client_receipt=unknown\n".encode()
            )
            lines.append(
                f"I ({40 + index}) BLE result_notify_tx_observed channel=4 status=0 transfer=7 attempt_offset={offset} attempt_chunk={chunk} current_offset={offset + chunk} client_receipt=unknown\n".encode()
            )
            offset += chunk
        lines.append(
            b"I (70) BLE result_transfer_terminal channel=4 state=complete transfer=7 notify_status=0 current_offset=124 length=124 continuation=0 client_receipt=unknown\n"
        )
        result = analyze_monitor([("exact-complete.txt", b"".join(lines))])
        transfer = next(item for item in result.transfer_observations if item["transfer_id"] == 7)
        self.assertEqual(transfer["terminal_outcome"], "complete")
        self.assertEqual(transfer["transfer_state"], "complete")
        self.assertEqual(len(transfer["fragment_attempts"]), 11)
        self.assertEqual(transfer["fragment_attempts"][-1]["frame_len"], 12)
        self.assertEqual(len(transfer["notify_tx_events"]), 11)
        self.assertEqual(transfer["notify_tx_events"][-1]["attempt_offset"], 120)
        self.assertEqual(transfer["notify_tx_events"][-1]["attempt_chunk"], 4)
        self.assertEqual(transfer["notify_tx_events"][-1]["current_offset"], 124)
        self.assertEqual(transfer["terminal"]["notify_status"], 0)
        self.assertEqual(transfer["terminal"]["current_offset"], 124)
        self.assertEqual(transfer["terminal"]["length"], 124)
        self.assertEqual(transfer["terminal"]["continuation"], 0)
        self.assertFalse(transfer["notify_failed"])

    def test_real_pre_notify_mbuf_failure_is_one_failed_transfer(self):
        source = Path("test-logs/hardware/20261013-215103-v25-uart-drain/monitor.txt")
        result = analyze_monitor([(str(source), source.read_bytes())])
        failed = [item for item in result.transfer_observations
                   if item.get("transfer_id") == 2]
        self.assertEqual(len(failed), 1)
        self.assertEqual(failed[0]["terminal_outcome"], "failed")
        self.assertEqual(failed[0]["transfer_state"], "failed")
        self.assertEqual(failed[0]["terminal"]["notify_status"], -2147483648)
        self.assertTrue(failed[0]["notify_failed"])
        self.assertEqual(result.summary["transfer_complete"], 4)
        self.assertEqual(result.summary["transfer_failed"], 1)

    def test_exact_launch_ble_callback_failure_continuation_failure_and_stall(self):
        monitor = b"".join([
            b"rst:0x1 (POWERON_RESET)\n",
            b"I (10) BLE result_notify_tx_event channel=4 conn=1 attr=2 status=5 correlation=pump client_receipt=unknown\n",
            b"I (11) BLE result_notify_tx_observed channel=4 status=7 transfer=9 attempt_offset=0 attempt_chunk=12 current_offset=0 client_receipt=unknown\n",
            b"I (12) BLE result_transfer_terminal channel=4 state=failed transfer=9 notify_status=7 current_offset=12 length=124 continuation=1 client_receipt=unknown\n",
            b"I (13) BLE result_fragment_attempt channel=4 transfer=10 offset=0 chunk=12 frame_len=20 notify_rc=0 client_receipt=unknown\n",
        ])
        result = analyze_monitor([("exact-failures.txt", monitor)])
        failed = next(item for item in result.transfer_observations if item["transfer_id"] == 9)
        self.assertEqual(failed["terminal_outcome"], "failed")
        self.assertEqual(failed["transfer_state"], "failed")
        self.assertTrue(failed["notify_failed"])
        self.assertEqual(failed["notify_tx_events"][0]["status"], 7)
        self.assertEqual(failed["notify_tx_events"][0]["attempt_offset"], 0)
        self.assertEqual(failed["notify_tx_events"][0]["attempt_chunk"], 12)
        self.assertEqual(failed["notify_tx_events"][0]["current_offset"], 0)
        self.assertEqual(failed["terminal"]["continuation"], 1)
        stalled = next(item for item in result.transfer_observations if item["transfer_id"] == 10)
        self.assertEqual(stalled["terminal_outcome"], "unknown")
        self.assertEqual(stalled["transfer_state"], "pending")
        self.assertFalse(stalled["notify_failed"])

    def test_invalid_terminal_state_cannot_invent_completion(self):
        monitor = b"".join([
            b"rst:0x1 (POWERON_RESET)\n",
            b"I (10) BLE result_transfer_terminal channel=4 state=complete transfer=1 notify_status=5 current_offset=124 length=124 continuation=0 client_receipt=unknown\n",
            b"I (11) BLE result_transfer_terminal channel=4 state=complete transfer=2 notify_status=0 current_offset=12 length=124 continuation=0 client_receipt=unknown\n",
            b"I (12) BLE result_transfer_terminal channel=4 state=complete transfer=3 notify_status=0 current_offset=124 length=124 continuation=1 client_receipt=unknown\n",
            b"I (13) BLE result_transfer_terminal channel=4 state=complete transfer=4 notify_status=bad current_offset=124 length=124 continuation=0 client_receipt=unknown\n",
        ])
        result = analyze_monitor([("invalid-terminal.txt", monitor)])
        self.assertEqual(len(result.transfer_observations), 4)
        for transfer in result.transfer_observations:
            self.assertEqual(transfer["terminal_outcome"], "unknown")
            self.assertNotEqual(transfer["transfer_state"], "complete")
            self.assertTrue(transfer["warnings"])
            self.assertFalse(transfer["terminal"]["valid"])

    def test_prepublication_evidence_is_not_joined_by_proximity(self):
        monitor = b"".join([
            b"rst:0x1 (POWERON_RESET)\n",
            b"I (10) BLE result_notify_tx_observed channel=4 status=0 transfer=42 attempt_offset=0 attempt_chunk=12 current_offset=12 client_receipt=unknown\n",
            b"I (11) shot_result_publish channel=4 encode_status=0 packet_length=124 publish_return=1 transport_state=queued transport_receipt=unknown client_receipt=unknown\n",
        ])
        result = analyze_monitor([("ordering.txt", monitor)])
        self.assertEqual(len(result.transfer_observations), 2)
        observed, publication = result.transfer_observations
        self.assertFalse(observed["associated"])
        self.assertEqual(observed["transfer_id"], 42)
        self.assertTrue(publication["associated"])
        self.assertIsNone(publication["transfer_id"])
        self.assertFalse(any(ev["kind"] == "shot_result_publish" for ev in observed["evidence"]))

    def test_signed_extrema_keep_each_repeated_signed_pair_together(self):
        monitor = (
            b"rst:0x1 (POWERON_RESET)\n"
            b"I (1) processing[sz-observed] capture=1 validity=1 records=2 positive=1 negative=1 zero=0 strongest_positive_valid=1 speed=12.500 magnitude=3.000 strongest_negative_valid=1 speed=-15.500 magnitude=9.000\n"
        )
        result = analyze_monitor([("signed.txt", monitor)])
        strongest = result.capture_observations[0]["strongest"]
        self.assertEqual(strongest["positive"]["speed"], 12.5)
        self.assertEqual(strongest["positive"]["magnitude"], 3.0)
        self.assertEqual(strongest["negative"]["speed"], -15.5)
        self.assertEqual(strongest["negative"]["magnitude"], 9.0)

    def test_iq_and_signed_native_bounds_and_segment_local_fields(self):
        monitor = (
            b"rst:0x1 (POWERON_RESET)\n"
            b"I (1) processing[iq-observed] capture=1 overall=1 i_validity=1 i_count=4096 max=4090 zero=0 rail4095=0 outside12=0 i_band0_8=1/1 i_band0_16=1/1 i_band4087_4095=1/1 i_band4079_4095=1/1 i_min_pop=1/1 i_max_pop=1/1 q_validity=1 q_count=4096 min=3 max=4089 zero=0 rail4095=0 outside12=0 q_band0_8=1/1 q_band0_16=1/1 q_band4087_4095=1/1 q_band4079_4095=1/1 q_min_pop=1/1 q_max_pop=1/1\n"
            b"I (2) processing[sz-observed] capture=1 validity=1 records=3 positive=1 negative=1 zero=0 strongest_positive_valid=1 magnitude=3.000 strongest_negative_valid=1 speed=-2.000 magnitude=9.000\n"
            b"I (3) processing[near-trigger] capture=1 valid=1 records=321 scanned=321 omitted=0 positive=1 negative=1 zero=0 strongest_positive_valid=1 speed=2.000 magnitude=3.000 strongest_negative_valid=1 speed=-2.000 magnitude=9.000\n"
            b"I (4) processing[iq-observed] capture=2 overall=1 i_validity=1 i_count=4097 min=3 max=4090 zero=0 rail4095=0 outside12=0 i_band0_8=1/1 i_band0_16=1/1 i_band4087_4095=1/1 i_band4079_4095=1/1 i_min_pop=1/1 i_max_pop=1/1 q_validity=1 q_count=4096 min=3 max=4089 zero=0 rail4095=0 outside12=0 q_band0_8=1/1 q_band0_16=1/1 q_band4087_4095=1/1 q_band4079_4095=1/1 q_min_pop=1/1 q_max_pop=1/1\n"
            b"I (5) processing[sz-observed] capture=2 validity=1 records=321 positive=1 negative=1 zero=319 strongest_positive_valid=1 speed=2.000 magnitude=3.000 strongest_negative_valid=1 speed=-2.000 magnitude=9.000\n"
        )
        result = analyze_monitor([("bounds.txt", monitor)])
        missing_i, malformed_sz, malformed_near, oversized_iq, oversized_sz = result.capture_observations
        self.assertFalse(missing_i["valid"])
        self.assertIsNone(missing_i["channels"]["i"]["min"])
        self.assertEqual(missing_i["channels"]["q"]["min"], 3)
        self.assertFalse(malformed_sz["valid"])
        self.assertIsNone(malformed_sz["strongest"]["positive"]["speed"])
        self.assertTrue(any("count" in warning for warning in malformed_sz["warnings"]))
        self.assertFalse(malformed_near["valid"])
        self.assertFalse(oversized_iq["valid"])
        self.assertIsNone(oversized_iq["channels"]["i"]["count"])
        self.assertFalse(oversized_sz["valid"])

    def test_visible_capture_report_includes_iq_runs_and_signed_evidence(self):
        monitor = (
            b"rst:0x1 (POWERON_RESET)\n"
            b"I (1) processing[iq-observed] capture=1 overall=1 i_validity=1 i_count=4096 min=3 max=4090 zero=0 rail4095=0 outside12=0 i_band0_8=1491/299 i_band0_16=1494/299 i_band4087_4095=1344/268 i_band4079_4095=1346/268 i_min_pop=7/1 i_max_pop=24/1 q_validity=1 q_count=4096 min=3 max=4089 zero=0 rail4095=0 outside12=0 q_band0_8=1436/159 q_band0_16=1441/159 q_band4087_4095=999/27 q_band4079_4095=1312/273 q_min_pop=347/6 q_max_pop=2/1\n"
            b"I (2) processing[sz-observed] capture=1 validity=1 records=2 positive=1 negative=1 zero=0 strongest_positive_valid=1 speed=2.000 magnitude=3.000 strongest_negative_valid=1 speed=-2.000 magnitude=9.000\n"
        )
        result = analyze_monitor([("portable/source.txt", monitor)])
        with tempfile.TemporaryDirectory() as tmp:
            report = render_report(result, Path(tmp)).read_text(encoding="utf-8")
        self.assertIn("69.3359%", report)
        self.assertIn("299 samples", report)
        self.assertIn("observed min", report)
        self.assertIn("strongest negative", report)
        self.assertIn("portable/source.txt:2", report)
        self.assertNotIn("ADC clipping", report)

    def test_transfer_html_contains_escaped_provenance_and_unknown_states(self):
        monitor = b"rst:0x1 (POWERON_RESET)\nI (2) shot_result_publish channel=4 transfer_id=1 transport_state=stored_offline source=<bad>\n"
        result = analyze_monitor([("</script>.txt", monitor)])
        with tempfile.TemporaryDirectory() as tmp:
            output = render_report(result, Path(tmp))
            report = output.read_text(encoding="utf-8")
        self.assertIn("Channel 4 transfer evidence", report)
        self.assertIn("stored_offline", report)
        self.assertIn("unknown", report)
        self.assertNotIn("</script>.txt", report)

    def test_old_lagged_snapshot_is_retained_without_sequence_join(self):
        result = analyze_monitor([("old.txt", OLD_LAGGED.encode())])
        self.assertEqual(len(result.sessions), 1)
        self.assertEqual(len(result.attempts), 1)
        self.assertEqual(result.attempts[0]["classification"], "ambiguous")
        self.assertEqual(result.sessions[0]["firmware_sha256"], "abc123")
        self.assertEqual(result.summary["wdt_warnings"], 1)
        self.assertEqual(result.summary["resets"], 1)

    def test_bare_watchdog_reset_helper_text_is_not_a_watchdog_report(self):
        result = analyze_monitor([("bare.txt", b"rst:0x1 (POWERON_RESET)\nI (2) esp_task_wdt_reset helper\n")])
        self.assertEqual(result.summary["wdt_warnings"], 0)

    def test_missing_phone_record_is_unobserved_and_duplicate_delivery_is_resync(self):
        monitor = b"rst:0x1 (POWERON_RESET)\nI (100) opslaunch: capture[complete] sequence=7\n"
        phone = {
            "latest_shot": {"sequence": 7, "timestamp_us": 100000},
            "shots": [{"sequence": 7, "timestamp_us": 100000}],
            "counters": {"accepted_shots": 1},
        }
        result = analyze_monitor([("m.txt", monitor)], phone_exports=[("phone.json", json.dumps(phone).encode())])
        self.assertEqual(result.correlations[0]["classification"], "ambiguous")
        self.assertEqual(result.summary["phone_duplicate_deliveries"], 0)
        result2 = analyze_monitor([("m.txt", monitor)])
        self.assertEqual(result2.correlations[0]["classification"], "unobserved")

    def test_report_escapes_source_names(self):
        result = analyze_monitor([("</script>.txt", OLD_LAGGED.encode())])
        with tempfile.TemporaryDirectory() as tmp:
            output = render_report(result, Path(tmp))
            html = output.read_text(encoding="utf-8")
        self.assertNotIn("</script>.txt", html)
        self.assertIn("OPSLaunch host diagnostics", html)

    def test_current_diagnostic_log_array_counts_only_complete_rx_shot(self):
        monitor = b"rst:0x1 (POWERON_RESET)\nI (100) opslaunch: capture[complete] sequence=3 device_id=dev1 boot_id=boot1\n"
        payload = bytearray()
        payload.extend(bytes([1, 4, 8, 0]) + (0).to_bytes(8, "little"))
        payload.extend(bytes([2, 3, 4, 0]) + (0).to_bytes(4, "little"))
        for metric in range(1, 6):
            value = metric.to_bytes(2, "little") + bytes(6)
            payload.extend(bytes([0x20, 13, len(value), 0]) + value)
        frame = (b"OP\x01\x00\x08\x00" + (3).to_bytes(4, "little") + len(payload).to_bytes(2, "little") + payload).hex()
        phone = [{"timestampUS": 100000, "direction": "tx", "purpose": "shot_result", "summary": "sequence=3", "id": "tx"},
                 {"timestampUS": 100001, "direction": "rx", "purpose": "shot_result", "payloadHex": frame, "device_id": "dev1", "boot_id": "boot1", "id": "rx"},
                 {"timestampUS": 100002, "direction": "rx", "purpose": "shot_result", "payloadHex": frame, "device_id": "dev1", "boot_id": "boot1", "id": "rx-redacted"}]
        result = analyze_monitor([("m.txt", monitor)], phone_exports=[("diagnostics.json", json.dumps(phone).encode())])
        self.assertEqual(len(result.phone_events), 2)
        self.assertEqual(result.correlations[0]["classification"], "definite")

    def test_sequence_reuse_across_boots_is_ambiguous(self):
        monitor = (b"rst:0x1 (POWERON_RESET)\nI (100) opslaunch: capture[complete] sequence=2\n"
                   b"rst:0xc (SW_CPU_RESET)\nI (100) opslaunch: capture[complete] sequence=2\n")
        phone = {"shots": [{"sequence": 2, "timestamp_us": 1}]}
        result = analyze_monitor([("m.txt", monitor)], phone_exports=[("phone.json", json.dumps(phone).encode())])
        self.assertEqual([c["classification"] for c in result.correlations], ["ambiguous", "ambiguous"])

    def test_fragment_reassembly_requires_order_and_complete_shot_frame(self):
        payload = bytearray()
        payload.extend(bytes([1, 4, 8, 0]) + (0).to_bytes(8, "little"))
        payload.extend(bytes([2, 3, 4, 0]) + (0).to_bytes(4, "little"))
        for metric in range(1, 6):
            value = metric.to_bytes(2, "little") + bytes(6)
            payload.extend(bytes([0x20, 13, len(value), 0]) + value)
        frame = b"OP\x01\x00\x08\x00" + (9).to_bytes(4, "little") + len(payload).to_bytes(2, "little") + payload
        chunks = [frame[:20], frame[20:50], frame[50:]]
        def fragment(index, body, flags, time):
            raw = bytes([0xA5, flags]) + (77).to_bytes(2, "little") + len(frame).to_bytes(2, "little") + sum(len(c) for c in chunks[:index]).to_bytes(2, "little") + body
            return {"timestampUS": time, "direction": "rx", "purpose": "shot_result", "channel": 4,
                    "fragmentIndex": index, "fragmentCount": 3, "payloadHex": raw.hex(), "id": str(index)}
        records = [fragment(0, chunks[0], 1, 100_000), fragment(1, chunks[1], 0, 100_100), fragment(2, chunks[2], 2, 100_200)]
        monitor = b"rst:0x1 (POWERON_RESET)\nI (100) opslaunch: capture[complete] sequence=9 device_id=dev boot_id=boot\n"
        phone = [{**record, "device_id": "dev", "boot_id": "boot"} for record in records]
        # Correctly ordered complete transfer is observable but sequence-only
        # still remains ambiguous when identity is not in the monitor boundary.
        result = analyze_monitor([("m.txt", monitor.replace(b"device_id=dev", b"device_id=dev"))], phone_exports=[("p.json", json.dumps(phone).encode())])
        self.assertEqual(result.phone_events[0]["decoded_type"], 8)
        self.assertEqual(result.correlations[0]["classification"], "definite")
        reordered = [phone[1], phone[0], phone[2]]
        result2 = analyze_monitor([("m.txt", monitor)], phone_exports=[("p.json", json.dumps(reordered).encode())])
        self.assertEqual(result2.phone_events[0]["classification"], "unobservable")


if __name__ == "__main__":
    unittest.main()
