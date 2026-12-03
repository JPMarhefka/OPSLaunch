import unittest

from tools.diagnostics.json_stream import extract_json_objects


class JsonStreamTests(unittest.TestCase):
    def test_extracts_interleaved_objects_and_preserves_provenance(self):
        raw = b"noise {\"type\":\"speed_magnitude\",\"speed\":[-2]}\r\n"
        raw += b"{bad}\n{\"type\":\"marker\",\"text\":\"</script>\"} trailing"
        records = list(extract_json_objects(raw, source="capture.bin"))
        self.assertEqual([r.value["type"] for r in records], ["speed_magnitude", "marker"])
        self.assertEqual(records[0].source, "capture.bin")
        self.assertGreaterEqual(records[0].offset, 0)
        self.assertEqual(records[1].value["text"], "</script>")
        self.assertTrue(any("malformed" in warning for warning in records[1].warnings))

    def test_incomplete_trailing_object_is_warning(self):
        records = list(extract_json_objects(b'{"type":"speed_magnitude",', source="tail"))
        self.assertEqual(records, [])
        # The iterator exposes truncation through its final warning record.
        self.assertTrue(any("incomplete" in w for w in extract_json_objects.warnings))


if __name__ == "__main__":
    unittest.main()
