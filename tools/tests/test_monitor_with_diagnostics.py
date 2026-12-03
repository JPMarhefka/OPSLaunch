import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).parents[2]
SCRIPT = ROOT / "tools" / "monitor-with-diagnostics.zsh"


class MonitorWithDiagnosticsTests(unittest.TestCase):
    def _run(self, root: Path, *, monitor_status: int = 0, analysis_status: int = 0,
             timestamp: str = "20261006-180000") -> subprocess.CompletedProcess[str]:
        fake_bin = root / "fake bin"
        fake_bin.mkdir()
        script_log = root / "script-args.txt"
        fake_script = fake_bin / "script"
        fake_script.write_text(
            "#!/bin/zsh\n"
            "print -r -- \"$*\" > \"$OPS_SCRIPT_ARGS\"\n"
            "output=\"$2\"\n"
            "print -r -- 'I (1) monitor: mocked capture' > \"$output\"\n"
            "exit \"${OPS_FAKE_MONITOR_STATUS:-0}\"\n"
        )
        fake_script.chmod(0o755)
        idf = root / "idf"
        idf.mkdir()
        (idf / "export.sh").write_text("export IDF_EXPORT_MOCK=1\n")
        fake_python = fake_bin / "fake-python"
        fake_python.write_text(
            "#!/bin/zsh\n"
            "print -r -- \"$*\" > \"$OPS_PYTHON_ARGS\"\n"
            "if [[ \"${OPS_FAKE_ANALYSIS_STATUS:-0}\" != 0 ]]; then exit \"$OPS_FAKE_ANALYSIS_STATUS\"; fi\n"
            "typeset output=''\n"
            "typeset -a args=(\"$@\")\n"
            "for ((i=1; i <= $#args; i++)); do\n"
            "  if [[ \"$args[i]\" == --output-dir ]]; then output=\"$args[i+1]\"; fi\n"
            "done\n"
            "mkdir -p \"$output\"\n"
            "print -r -- '{}' > \"$output/manifest.json\"\n"
            "print -r -- '<html></html>' > \"$output/index.html\"\n"
        )
        fake_python.chmod(0o755)
        env = os.environ.copy()
        env.update({
            "PATH": f"{fake_bin}:{env.get('PATH', '')}",
            "OPS_PRODUCT_ROOT": str(root / "product with spaces"),
            "OPS_IDF_PATH": str(idf),
            "OPS_BUILD_DIR": str(root / "frozen build"),
            "OPS_RUN_ROOT": str(root / "runs with spaces"),
            "OPS_RUN_LABEL": "v18-diagnostics",
            "OPS_RUN_TIMESTAMP": timestamp,
            "OPS_SCRIPT_ARGS": str(script_log),
            "OPS_PYTHON_ARGS": str(root / "python-args.txt"),
            "OPS_PYTHON": str(fake_python),
            "OPS_FAKE_MONITOR_STATUS": str(monitor_status),
            "OPS_FAKE_ANALYSIS_STATUS": str(analysis_status),
            "OPS_MONITOR_SOURCE_ONLY": "1",
        })
        Path(env["OPS_PRODUCT_ROOT"]).mkdir(parents=True)
        command = (
            f'source "{SCRIPT}"; '
            'opslaunch_resolve_port() { print -r -- "mock port"; return 0; }; '
            'opslaunch_v18_diagnostics_monitor'
        )
        return subprocess.run(["/bin/zsh", "-f", "-c", command], cwd=ROOT,
                              env=env, text=True, capture_output=True)

    def test_success_finalizes_closed_monitor_and_analysis_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            result = self._run(root)
            self.assertEqual(result.returncode, 0, result.stderr)
            run_dir = root / "runs with spaces" / "20261006-180000-v18-diagnostics"
            self.assertTrue((run_dir / "monitor.txt").exists())
            self.assertTrue((run_dir / "diagnostics/manifest.json").exists())
            self.assertIn(str(run_dir / "diagnostics/manifest.json"), result.stdout)
            self.assertIn(str(run_dir / "diagnostics/index.html"), result.stdout)
            self.assertIn("-B", (root / "script-args.txt").read_text())
            self.assertIn("frozen build", (root / "script-args.txt").read_text())

    def test_monitor_failure_wins_over_analysis_failure_and_collision_gets_unique_dir(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            existing = root / "runs with spaces" / "20261006-180000-v18-diagnostics"
            existing.mkdir(parents=True)
            result = self._run(root, monitor_status=17, analysis_status=9)
            self.assertEqual(result.returncode, 17)
            run_dir = root / "runs with spaces" / "20261006-180000-v18-diagnostics-2"
            self.assertTrue((run_dir / "monitor.txt").exists())
            self.assertIn("monitor exited with status 17", result.stderr)

    def test_analysis_failure_is_returned_after_successful_monitor(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            result = self._run(root, analysis_status=9)
            self.assertEqual(result.returncode, 9)
            self.assertIn("diagnostics analysis exited with status 9", result.stderr)


if __name__ == "__main__":
    unittest.main()
