"""Actual pinned R15 staging; all mutations happen in task-owned temporary copies."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

path = Path(__file__).parents[2]/'mobile/ios/Native29DiagnosticAssetStager.py'
spec = importlib.util.spec_from_file_location('raw_geometry_stager', path)
m = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = m
spec.loader.exec_module(m)

class RawGeometryStageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='native29-raw-stage-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.dest = self.root/'build/app/RangeAssets/Native29RawGeometry'
        self.dest.mkdir(parents=True)
        (self.dest/'previous').write_text('retained')

    def stage(self, source=None, config='Debug'):
        return m.stage_raw_geometry(source, self.dest, configuration=config, target_build_dir=self.root/'build')

    def source(self):
        source = os.environ.get('NATIVE29_RAW_GEOMETRY_ROOT')
        if not source:
            self.skipTest('Set authenticated external R15 geometry root')
        return Path(source)

    def test_actual_models_and_context_stage(self):
        self.assertEqual(self.stage(self.source())['status'], 'committed')
        context = json.loads((self.dest/m.RAW_GEOMETRY_CONTEXT).read_text())
        self.assertFalse((self.dest/'previous').exists())
        for model in context['models']:
            self.assertEqual(m.digest_file(self.dest/model['member']), model['sha256'])

    def test_release_and_absent_input_clear_only_diagnostic_namespace(self):
        sibling = self.dest.parent/'Native29Diagnostic'
        sibling.mkdir(); (sibling/'keep').write_text('source')
        self.assertEqual(self.stage(self.source(), 'Release')['status'], 'cleared')
        self.assertFalse(self.dest.exists())
        self.dest.mkdir()
        self.stage(None)
        self.assertFalse(self.dest.exists())
        self.assertEqual((sibling/'keep').read_text(), 'source')

    def test_missing_or_changed_input_keeps_prior_destination(self):
        with self.assertRaises(m.StageFailure): self.stage(self.root/'absent')
        source = self.root/'source'
        shutil.copytree(self.source()/'candidate/usdz', source/'candidate/usdz')
        (source/'candidate/usdz/leaf.usdz').write_bytes(b'wrong')
        with self.assertRaises(m.StageFailure): self.stage(source)
        self.assertEqual((self.dest/'previous').read_text(), 'retained')

    def test_mutation_during_copy_fails_without_replacing_destination(self):
        copy = m.shutil.copyfile
        def corrupt_copy(source, target):
            result = copy(source, target)
            if str(target).endswith('leaf.usdz'): Path(target).write_bytes(b'changed after validation')
            return result
        with patch.object(m.shutil, 'copyfile', side_effect=corrupt_copy):
            with self.assertRaises(m.StageFailure): self.stage(self.source())
        self.assertEqual((self.dest/'previous').read_text(), 'retained')
        self.assertEqual(list(self.dest.parent.glob('.raw-geometry-staging-*')), [])

    def test_wrong_output_namespace_is_rejected(self):
        with self.assertRaises(m.StageFailure):
            m.stage_raw_geometry(None, self.dest.parent/'Native29Diagnostic', configuration='Debug', target_build_dir=self.root/'build')

if __name__ == '__main__': unittest.main(verbosity=2)
