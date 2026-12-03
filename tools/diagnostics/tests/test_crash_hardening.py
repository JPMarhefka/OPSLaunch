import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from tools.diagnostics.reliability import analyze_monitor, render_report


FIXTURES = Path(__file__).parent / "fixtures"


class CrashHardeningTests(unittest.TestCase):
    def test_complete_and_partial_reset_markers_are_separate_with_crash_outcomes(self):
        data = (FIXTURES / "crash-hardening-a.txt").read_bytes()
        result = analyze_monitor([("crash-hardening-a.txt", data)])
        self.assertEqual(result.summary["confirmed_boots"], 2)
        self.assertEqual(result.summary["partial_reset_markers"], 2)
        self.assertEqual(result.summary["stack_overflows"], 1)
        self.assertEqual(result.summary["brownout_confirmed"], 0)
        self.assertEqual(result.summary["brownout_partial"], 1)
        self.assertEqual(result.attempts[0]["outcome"], "interrupted")
        self.assertEqual(result.attempts[1]["outcome"], "unknown")

    def test_transcribed_crash_excerpt_has_expected_health_evidence(self):
        result = analyze_monitor([("crash-hardening-real-a.txt",
                                   (FIXTURES / "crash-hardening-real-a.txt").read_bytes())])
        self.assertEqual(result.summary["confirmed_boots"], 2)
        self.assertEqual(result.summary["partial_reset_markers"], 0)
        self.assertEqual(result.summary["attempts"], 2)
        self.assertEqual(result.summary["complete_attempts"], 1)
        self.assertEqual(result.summary["wdt_warnings"], 1)
        self.assertEqual(result.summary["stack_overflows"], 1)
        self.assertEqual(result.summary["brownout_confirmed"], 0)
        self.assertEqual(result.summary["brownout_partial"], 1)

    def test_watchdog_after_rearm_does_not_retroactively_fail_and_complete_brownout_is_distinct(self):
        result = analyze_monitor([("crash-hardening-b.txt", (FIXTURES / "crash-hardening-b.txt").read_bytes())])
        self.assertEqual(result.summary["wdt_warnings"], 1)
        self.assertEqual(result.summary["brownout_confirmed"], 1)
        self.assertEqual(result.attempts[0]["outcome"], "rearmed")

    def test_rearm_start_is_not_success_and_fatal_after_it_is_interrupted(self):
        text = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                b"I (10) opslaunch: capture[first-rx] sequence=1\n"
                b"I (20) opslaunch: capture[complete] sequence=1\n"
                b"I (21) opslaunch: capture[rearm-start] sequence=1\n"
                b"***ERROR*** A stack overflow in task main has been detected.\n")
        result = analyze_monitor([("rearm-start.txt", text)])
        self.assertEqual(result.summary["rearm_successes"], 0)
        self.assertEqual(result.attempts[0]["outcome"], "interrupted")

    def test_successful_rearm_is_not_retroactively_failed_and_failure_stays_failed(self):
        recovered = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                     b"I (10) opslaunch: capture[first-rx] sequence=1\n"
                     b"I (20) opslaunch: capture[complete] sequence=1\n"
                     b"I (21) opslaunch: capture[rearm-success] sequence=1\n"
                     b"***ERROR*** A stack overflow in task main has been detected.\n")
        failed = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                  b"I (10) opslaunch: capture[first-rx] sequence=1\n"
                  b"I (20) opslaunch: capture[failed] reason=parser\n"
                  b"I (21) opslaunch: capture[rearm-success] sequence=1\n")
        recovered_result = analyze_monitor([("recovered.txt", recovered)])
        failed_result = analyze_monitor([("failed.txt", failed)])
        self.assertEqual(recovered_result.attempts[0]["outcome"], "rearmed")
        self.assertEqual(failed_result.attempts[0]["outcome"], "failed")

    def test_partial_reset_does_not_erase_confirmed_fatal_outcome(self):
        text = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                b"I (10) opslaunch: capture[first-rx] sequence=1\n"
                b"I (20) opslaunch: capture[complete] sequence=1\n"
                b"***ERROR*** A stack overflow in task main has been detected.\n"
                b"rst:0x1 (POWERON_RESET\n")
        result = analyze_monitor([("partial-after-fatal.txt", text)])
        self.assertEqual(result.attempts[0]["outcome"], "interrupted")

    def test_reset_boundary_interrupts_unresolved_attempt_and_failure_stays_failed(self):
        text = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                b"I (10) opslaunch: capture[first-rx] sequence=1\n"
                b"I (20) opslaunch: capture[complete] sequence=1\n"
                b"rst:0xc (SW_CPU_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                b"I (30) opslaunch: capture[failed] reason=parser\n"
                b"I (31) opslaunch: capture[rearm-success] sequence=1\n")
        result = analyze_monitor([("reset-boundary.txt", text)])
        self.assertEqual(result.attempts[0]["outcome"], "interrupted")
        self.assertEqual(result.attempts[1]["outcome"], "failed")

    def test_marker_anchor_task_extraction_and_brownout_helper_filter(self):
        text = (b"I (1) helper says rst:0x1 (POWERON_RESET)\n"
                b"I (2) brownout_handler helper symbol\n"
                b"E (3) ***ERROR*** A stack overflow in task main has been detected.\n")
        result = analyze_monitor([("helpers.txt", text)])
        self.assertEqual(result.summary["confirmed_boots"], 0)
        self.assertEqual(result.summary["brownout_partial"], 0)
        overflow = [item for item in result.evidence if item["kind"] == "stack_overflow"]
        self.assertEqual(overflow[0]["fields"]["task"], "main")

    def test_crlf_artifact_keeps_physical_line_numbers(self):
        text = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\r\r\n"
                b"\x1b[31mE (2) ***ERROR*** A stack overflow in task main has been detected.\x1b[0m\r\r\n")
        result = analyze_monitor([("crlf.txt", text)])
        evidence = [item for item in result.evidence if item["kind"] == "stack_overflow"]
        self.assertEqual(evidence[0]["line"], 2)

    def test_eof_is_unknown_for_each_monitor_input_without_a_following_reset(self):
        first = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                 b"I (10) opslaunch: capture[first-rx] sequence=1\n"
                 b"I (20) opslaunch: capture[complete] sequence=1\n")
        second = (b"rst:0xc (SW_CPU_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                  b"I (30) opslaunch: capture[first-rx] sequence=2\n")
        result = analyze_monitor([("same-label.txt", first), ("same-label.txt", second)])
        self.assertEqual([attempt["outcome"] for attempt in result.attempts], ["unknown", "unknown"])

    def test_idf_bod_banner_is_confirmed_and_corrupt_bod_is_partial(self):
        text = (b"E BOD: Brownout detector was triggered\n"
                b"E (10) BOD: Brownout detector was triggered\n"
                b"E BOD: Brownout dE...\n"
                b"I (20) brownout_handler helper symbol\n")
        result = analyze_monitor([("bod.txt", text)])
        self.assertEqual(result.summary["brownout_confirmed"], 2)
        self.assertEqual(result.summary["brownout_partial"], 1)

    def test_bare_brownout_prose_after_banner_phrase_is_not_confirmed(self):
        text = b"Brownout detector was triggered while explaining a helper\n"
        result = analyze_monitor([("brownout-prose.txt", text)])
        self.assertEqual(result.summary["brownout_confirmed"], 0)

    def test_transcribed_old_log_has_four_rearms_and_unknown_fifth_attempt(self):
        result = analyze_monitor([("crash-hardening-real-b.txt",
                                   (FIXTURES / "crash-hardening-real-b.txt").read_bytes())])
        self.assertEqual(result.summary["confirmed_boots"], 1)
        self.assertEqual(result.summary["partial_reset_markers"], 0)
        self.assertEqual(result.summary["attempts"], 5)
        self.assertEqual(result.summary["complete_attempts"], 4)
        self.assertEqual(result.summary["rearm_successes"], 4)
        self.assertEqual(result.summary["wdt_warnings"], 2)
        self.assertEqual(result.summary["brownout_confirmed"], 0)
        self.assertEqual(result.attempts[-1]["outcome"], "unknown")

    def test_helpers_and_prose_do_not_create_fatal_evidence(self):
        text = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                b"I (10) stack_overflow_symbol helper; brownout detection enabled\n"
                b"I (11) esp_task_wdt_reset helper\n")
        result = analyze_monitor([("helpers.txt", text)])
        self.assertEqual(result.summary["stack_overflows"], 0)
        self.assertEqual(result.summary["brownout_confirmed"], 0)
        self.assertEqual(result.summary["wdt_warnings"], 0)

    def test_explicit_failure_and_partial_reset_do_not_join_attempts(self):
        text = (b"I (1) ***ERROR*** A stack overflow in task main has been detected.\n"
                b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                b"I (10) opslaunch: capture[first-rx] sequence=1\n"
                b"rst:0x1 (POWERON_RESET\n"
                b"I (20) opslaunch: capture[complete] sequence=1\n"
                b"I (21) opslaunch: capture[failed] reason=parser\n")
        result = analyze_monitor([("barrier.txt", text)])
        self.assertEqual(result.summary["stack_overflows"], 1)
        self.assertEqual(result.summary["partial_reset_markers"], 1)
        self.assertTrue(any(item["kind"] == "stack_overflow" for item in result.evidence))
        self.assertFalse(any(item["kind"] == "stack_overflow" for item in result.sessions[0]["events"]))
        self.assertEqual(result.attempts[0]["outcome"], "unknown")
        self.assertEqual(result.attempts[1]["outcome"], "failed")
        self.assertIsNone(result.attempts[1]["start"])
        self.assertNotIn("timing_ms", result.attempts[0])

    def test_html_shows_escaped_fatal_evidence(self):
        text = b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\nE (1) ***ERROR*** A stack overflow in task main has been detected. payload=</script>\n"
        result = analyze_monitor([("<img src=x onerror=1>.txt", text)])
        with tempfile.TemporaryDirectory() as tmp:
            html = render_report(result, Path(tmp)).read_text(encoding="utf-8")
        visible = html.split("<script>", 1)[0]
        self.assertIn("stack overflow", visible)
        self.assertIn("main", visible)
        self.assertIn("payload=&lt;/script&gt;", visible)
        self.assertNotIn("</script> has been", html)
        self.assertIn("Crash and reset evidence", html)

    def test_html_shows_reset_watchdog_and_explicit_failure_evidence(self):
        text = (b"rst:0x1 (POWERON_RESET),boot:0x13 (SPI_FAST_FLASH_BOOT)\n"
                b"E (2) task_wdt: Task watchdog got triggered.\n"
                b"I (3) opslaunch: capture[failed] reason=parser\n")
        result = analyze_monitor([("health.txt", text)])
        with tempfile.TemporaryDirectory() as tmp:
            html = render_report(result, Path(tmp)).read_text(encoding="utf-8")
        visible = html.split("<script>", 1)[0]
        self.assertIn("confirmed</strong> <code>reset", visible)
        self.assertIn("warning</strong> <code>wdt_warning", visible)
        self.assertIn("confirmed</strong> <code>capture_failed", visible)

    def test_cli_regression_runs_fixture_without_external_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / "out"
            monitor = FIXTURES / "crash-hardening-a.txt"
            completed = subprocess.run([sys.executable, "-m", "tools.diagnostics", "analyze",
                                        "--monitor", str(monitor), "--output-dir", str(output)],
                                       cwd=Path(__file__).parents[3], text=True, capture_output=True)
            self.assertEqual(completed.returncode, 0, completed.stderr)
            report = json.loads((output / "host-diagnostics.json").read_text())
            self.assertEqual(report["summary"]["confirmed_boots"], 2)


if __name__ == "__main__":
    unittest.main()
