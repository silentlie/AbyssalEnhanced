import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock

from tools.native_ci import run_audit as audit


def report(token="fresh"):
    return {
        "ciRunId": token, "ciWorkshopVerified": True, "schema": 1,
        "source": "UE4SS loaded-object scan; metadata only", "metadataOnly": True,
        "mutations": 0, "widgetInstantiation": 0, "visited": 100,
        "widgets": [{"name": "Widget"}], "candidates": [{"name": "Asset"}],
        "summary": {"widgetBlueprints": 1, "candidateAssets": 1},
    }


class AuditTests(unittest.TestCase):
    def test_report_rejects_stale_failed_empty_and_inconsistent_output(self):
        self.assertEqual(audit.validate_report(report(), "fresh")["widgetBlueprints"], 1)
        for patch in ({"ciRunId": "stale"}, {"ciWorkshopVerified": False}, {"visited": 0},
                      {"widgets": []}, {"scanError": "failed"}, {"mutations": 1},
                      {"summary": {"widgetBlueprints": 2}}, {"widgetInstantiation": 1}):
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                audit.validate_report({**report(), **patch}, "fresh")

    def test_game_install_requires_marker_and_refuses_existing_mod(self):
        with tempfile.TemporaryDirectory() as tmp:
            win64 = Path(tmp) / "GCMC" / "Binaries" / "Win64"
            mods = win64 / "ue4ss" / "Mods"
            mods.mkdir(parents=True)
            exe = win64 / "GCMC-Win64-Shipping.exe"
            exe.touch()
            with self.assertRaises(ValueError):
                audit.game_install(exe)
            (win64 / ".ale-ci-test-install").write_text(audit.MARKER, encoding="utf-8")
            self.assertEqual(audit.game_install(exe), (exe.resolve(), mods.resolve() / "AbyssalEnhanced"))
            (mods / "AbyssalEnhanced").mkdir()
            with self.assertRaisesRegex(ValueError, "overwrite"):
                audit.game_install(exe)

    def test_install_changes_only_temporary_copy(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "source"
            (source / "Scripts").mkdir(parents=True)
            main = source / "Scripts" / "main.lua"
            original = "print('normal')\n"
            main.write_text(original, encoding="utf-8")
            (source / "enabled.txt").touch()
            mod = root / "mod"
            mod.mkdir()
            audit.install_mod(mod, source)
            self.assertEqual(main.read_text(), original)
            self.assertIn("require('ale_ci_native').run()", (mod / "Scripts" / "main.lua").read_text())
            self.assertTrue((mod / "Scripts" / "ale_ci_native.lua").is_file())

    def test_wait_for_report_never_accepts_stale_or_simulated_results(self):
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp)
            process = Mock()
            process.poll.return_value = 9
            process.returncode = 9
            (output / "runtime-ui-audit-old.json").write_text(json.dumps(report("old")))
            with self.assertRaisesRegex(RuntimeError, "exited"):
                audit.wait_for_report(process, output, "fresh", timeout=1)
            (output / "runtime-ui-audit-fresh.json").write_text(json.dumps(report()))
            self.assertEqual(audit.wait_for_report(process, output, "fresh", timeout=1)["candidateAssets"], 1)
            (output / "ci-error-fresh.json").write_text(json.dumps({"error": "not ready"}))
            with self.assertRaisesRegex(RuntimeError, "not ready"):
                audit.wait_for_report(process, output, "fresh", timeout=1)

    def test_argument_validation(self):
        self.assertEqual(audit.arguments('["-windowed", "-ResX=1280"]'), ["-windowed", "-ResX=1280"])
        with self.assertRaises(ValueError):
            audit.arguments('{"args": ["-windowed"]}')


if __name__ == "__main__":
    unittest.main()
