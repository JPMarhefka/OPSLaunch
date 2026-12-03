import json
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path


ROOT = Path(__file__).parents[3]


class CLITests(unittest.TestCase):
    def test_analyze_and_sz_commands_write_distinct_json_and_html_outputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            monitor = root / "monitor.txt"
            monitor.write_text("rst:0x1 (POWERON_RESET)\nI (100) opslaunch: capture[complete] sequence=1\n", encoding="utf-8")
            sz = root / "board.jsonl"
            sz.write_text('{"sample_time":1,"trigger_time":1.01,"type":"ops243_board_speed_magnitude","unit":"mph"}\n{"type":"speed_magnitude","time":1,"time_offset_ms":0,"unit":"mph","speed":[-2],"magnitude":[3]}\n', encoding="utf-8")
            output = root / "out"
            analyze = subprocess.run([sys.executable, "-m", "tools.diagnostics", "analyze", "--monitor", str(monitor), "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(analyze.returncode, 0, analyze.stderr)
            sz_run = subprocess.run([sys.executable, "-m", "tools.diagnostics", "sz", "--input", str(sz), "--output-dir", str(output)], cwd=ROOT, text=True, capture_output=True)
            self.assertEqual(sz_run.returncode, 0, sz_run.stderr)
            self.assertTrue((output / "host-diagnostics.json").exists())
            self.assertTrue((output / "host-diagnostics.html").exists())
            self.assertTrue((output / "sz-normalized.json").exists())
            self.assertTrue((output / "sz-viewer.html").exists())
            self.assertEqual(json.loads(analyze.stdout)["summary"]["attempts"], 1)

    def test_follow_preserves_reserved_outputs_and_reports_rotation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            growing = root / "growing.txt"
            growing.write_text('{"type":"speed_magnitude","time":1,"speed":[-1],"magnitude":[2]}', encoding="utf-8")
            output = root / "out"
            (output).mkdir()
            (output / "sz-normalized.json").write_text("user file", encoding="utf-8")
            args = __import__("tools.diagnostics.cli", fromlist=["build_parser"]).build_parser().parse_args([
                "sz", "--follow", "--input", str(growing), "--output-dir", str(output)
            ])
            calls = [0]
            def fake_sleep(_seconds):
                calls[0] += 1
                if calls[0] == 1:
                    with growing.open("a", encoding="utf-8") as stream:
                        stream.write('}')
                elif calls[0] == 2:
                    growing.write_text('{"type":"speed_magnitude",', encoding="utf-8")
                elif calls[0] == 3:
                    raise KeyboardInterrupt
            import io
            with patch("sys.stdout", new_callable=io.StringIO):
                __import__("tools.diagnostics.cli", fromlist=["_sz"])._sz(args, sleep=fake_sleep)
            self.assertEqual((output / "sz-normalized.json").read_text(), "user file")
            generated = sorted(output.glob("sz-normalized-*.json"))
            self.assertEqual(len(generated), 1)
            report = json.loads(generated[0].read_text())
            self.assertTrue(any("rotated or truncated" in warning for warning in report["warnings"]))


if __name__ == "__main__":
    unittest.main()
