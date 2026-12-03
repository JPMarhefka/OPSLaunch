import unittest
import json
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from tools.diagnostics.capture import capture_from_serial, capture_port


class FakeSerial:
    def __init__(self):
        self.writes = []
        self.break_calls = 0
        self.flush_calls = 0
        self.dtr = None
        self.rts = None
        self.closed = False
        self.parts = [b"abc", b"def"]

    def read(self, size):
        return self.parts.pop(0) if self.parts else b""

    def write(self, data):
        self.writes.append(data)
        return len(data)

    def send_break(self, *args):
        self.break_calls += 1

    def flush(self):
        self.flush_calls += 1

    def close(self):
        self.closed = True


class QuietThenData(FakeSerial):
    def __init__(self):
        super().__init__()
        self.parts = [b"", b"abc"]


class CaptureTests(unittest.TestCase):
    def test_capture_is_passive_bounded_and_disables_modem_lines(self):
        serial = FakeSerial()
        result = capture_from_serial(serial, port="fake", baud=230400, max_bytes=4)
        self.assertEqual(result.data, b"abcd")
        self.assertEqual(result.port, "fake")
        self.assertEqual(result.baud, 230400)
        self.assertEqual(serial.writes, [])
        self.assertEqual(serial.break_calls, 0)
        self.assertEqual(serial.flush_calls, 0)
        self.assertTrue(serial.closed)

    def test_capture_waits_through_quiet_read_when_duration_is_bounded(self):
        serial = QuietThenData()
        result = capture_from_serial(serial, port="fake", baud=230400, max_bytes=3, duration=None)
        self.assertEqual(result.data, b"abc")
        self.assertTrue(serial.closed)

    def test_capture_port_configures_before_open_reserves_and_persists_interrupt(self):
        events = []
        class PortSerial:
            def __init__(self, **kwargs):
                events.append(("construct", kwargs))
                self.parts = [b"partial"]
            def __setattr__(self, name, value):
                if name in ("dtr", "rts"):
                    events.append((name, value))
                object.__setattr__(self, name, value)
            def open(self): events.append("open")
            def read(self, size):
                if self.parts:
                    return self.parts.pop(0)
                raise KeyboardInterrupt
            def close(self): events.append("close")
        fake_module = SimpleNamespace(Serial=PortSerial)
        with tempfile.TemporaryDirectory() as tmp:
            requested = Path(tmp) / "capture"
            requested.mkdir()
            (requested / "rx.bin").write_bytes(b"old")
            with patch.dict(sys.modules, {"serial": fake_module}):
                result = capture_port("/dev/explicit", 230400, requested, max_bytes=100, duration=10)
            self.assertEqual(result.output_dir, Path(tmp) / "capture-2")
            self.assertEqual((result.output_dir / "rx.bin").read_bytes(), b"partial")
            self.assertEqual(json.loads((result.output_dir / "capture.json").read_text())["termination_reason"], "keyboard_interrupt")
        self.assertLess(events.index(("dtr", False)), events.index("open"))
        self.assertLess(events.index(("rts", False)), events.index("open"))
        self.assertEqual(events[0][1]["port"], None)
        self.assertEqual(events[0][1]["baudrate"], 230400)

    def test_capture_port_persists_partial_read_error(self):
        class ErrorSerial(QuietThenData):
            def open(self):
                pass
            def read(self, size):
                if self.parts:
                    return self.parts.pop(0)
                raise OSError("gone")
        fake_module = SimpleNamespace(Serial=lambda **kwargs: ErrorSerial())
        with tempfile.TemporaryDirectory() as tmp:
            with patch.dict(sys.modules, {"serial": fake_module}):
                result = capture_port("fake", 1, Path(tmp) / "capture", max_bytes=100, duration=1)
            self.assertTrue((result.output_dir / "rx.bin").exists())
            self.assertTrue((result.output_dir / "chunks.jsonl").exists())
            self.assertTrue(result.termination_reason.startswith("read_error"))


if __name__ == "__main__":
    unittest.main()
