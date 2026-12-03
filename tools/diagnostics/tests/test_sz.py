import json
import tempfile
import unittest
from pathlib import Path

from tools.diagnostics.sz import load_sz, render_viewer


class SzTests(unittest.TestCase):
    def test_pairs_speed_and_magnitude_by_original_index_and_keeps_signed_values(self):
        data = (
            '{"type":"speed_magnitude","time":12.5,"time_offset_ms":0,'
            '"unit":"mph","speed":[-29.7,4.2],"magnitude":[85.7,56.2]}\n'
            '{"type":"speed_magnitude","time":12.75,"time_offset_ms":250,'
            '"unit":"mph","speed":[-20.0],"magnitude":[90.0]}\n'
        )
        loaded = load_sz(data.encode(), source="fixture.jsonl")
        self.assertEqual(loaded.sample_time, None)
        self.assertEqual(loaded.points[0].speed, -29.7)
        self.assertEqual(loaded.points[0].rank, 1)
        self.assertEqual(loaded.points[1].speed, 4.2)
        self.assertEqual(loaded.points[1].magnitude, 56.2)
        self.assertTrue(any("sample_time" in warning for warning in loaded.warnings))

    def test_mismatched_arrays_warn_without_fabricating_values(self):
        loaded = load_sz(
            b'{"type":"speed_magnitude","time":3,"speed":[1,2],"magnitude":[8]}\n',
            source="bad.jsonl",
        )
        self.assertEqual(len(loaded.points), 1)
        self.assertTrue(any("mismatched" in warning for warning in loaded.warnings))

    def test_html_is_standalone_and_escapes_script_payload(self):
        loaded = load_sz(
            ('{"sample_time":1,"type":"speed_magnitude","time":2,"unit":"mph",'
             '"speed":[-1],"magnitude":[3],"text":"</script><script>alert(1)</script>"}\n').encode(),
            source="</script>.jsonl",
        )
        with tempfile.TemporaryDirectory() as tmp:
            output = render_viewer(loaded, Path(tmp))
            html = output.read_text(encoding="utf-8")
        self.assertIn("OPSLaunch SZ", html)
        self.assertNotIn("</script><script>alert(1)</script>", html)
        self.assertIn("\\u003c/script", html)

    def test_sample_time_markers_split_captures_and_keep_units_separate(self):
        stream = b"".join([
            b'{"sample_time":10,"trigger_time":10.1,"type":"ops243_board_speed_magnitude","unit":"mph"}\n',
            b'{"type":"speed_magnitude","time":10,"unit":"mph","speed":[-1],"magnitude":[2]}\n',
            b'{"sample_time":20,"trigger_time":20.2,"type":"ops243_board_speed_magnitude","unit":"kph"}\n',
            b'{"type":"speed_magnitude","time":20,"unit":"kph","speed":[3],"magnitude":[4]}\n',
        ])
        loaded = load_sz(stream, source="multi.jsonl")
        self.assertEqual(loaded.captures, 2)
        self.assertEqual([point.capture for point in loaded.points], [0, 1])
        self.assertEqual([point.relative_ms for point in loaded.points], [0.0, 0.0])
        self.assertEqual(loaded.units, ["mph", "kph"])
        self.assertTrue(any("mixed units" in warning for warning in loaded.warnings))

    def test_mixed_unit_viewer_never_offers_overlay_and_csv_keeps_numbers_numeric(self):
        loaded = load_sz(
            b'{"sample_time":1,"type":"ops243_board_speed_magnitude","unit":"mph"}\n'
            b'{"type":"speed_magnitude","time":1,"unit":"mph","speed":[-2],"magnitude":[3]}\n'
            b'{"sample_time":2,"type":"ops243_board_speed_magnitude","unit":"m/s"}\n'
            b'{"type":"speed_magnitude","time":2,"unit":"m/s","speed":[4],"magnitude":[5]}\n',
            source="mixed.jsonl",
        )
        with tempfile.TemporaryDirectory() as tmp:
            html = render_viewer(loaded, Path(tmp)).read_text(encoding="utf-8")
        self.assertNotIn('value="all">choose unit', html)
        self.assertIn("typeof v !== 'number'", html)

    def test_capture_trigger_offsets_are_per_capture_and_leading_stream_is_excluded_by_position(self):
        stream = b"".join([
            # Numerically later than the first sample, but physically before its header.
            b'{"time":99,"unit":"mph","speed":[8],"magnitude":[9]}\n',
            b'{"sample_time":10,"type":"ops243_board_speed_magnitude"}\n',
            b'{"trigger_time":10.01}\n',
            b'{"type":"speed_magnitude","time":10.02,"unit":"mph","speed":[-1],"magnitude":[2]}\n',
            b'{"sample_time":20,"type":"ops243_board_speed_magnitude"}\n',
            b'{"trigger_time":20.2}\n',
            b'{"type":"speed_magnitude","time":20.25,"unit":"mph","speed":[3],"magnitude":[4]}\n',
        ])
        loaded = load_sz(stream, source="ordered.jsonl")
        self.assertEqual(loaded.captures, 2)
        self.assertEqual(len(loaded.points), 2)
        self.assertAlmostEqual(loaded.points[0].trigger_relative_ms, 10.0, places=6)
        self.assertAlmostEqual(loaded.points[1].trigger_relative_ms, 50.0, places=6)
        self.assertEqual(len(loaded.excluded_records or []), 1)


if __name__ == "__main__":
    unittest.main()
