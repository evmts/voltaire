"""Exercise the harness without building Lean, Zig or the TypeScript package."""

import contextlib
import io
import json
import pathlib
import tempfile
import unittest
from unittest.mock import patch

import run_lean_diff as diff


class FixtureOracle:
    def __init__(self, overrides):
        self.overrides = overrides

    def ask(self, req):
        response = self.overrides.get(req, dict(diff.ANCHORS).get(req, "agreed"))
        if isinstance(response, Exception):
            raise response
        return response

    def close(self):
        return 0


class ReportTest(unittest.TestCase):
    def exercise(self, requests, overrides, *extra):
        oracles = {name: FixtureOracle(overrides.get(name, {})) for name in diff.ORACLES}
        with tempfile.TemporaryDirectory() as tmp:
            output = pathlib.Path(tmp) / "report.json"
            with patch.object(diff, "start_oracles", return_value=oracles), \
                    patch.object(diff, "generate", return_value=requests), \
                    contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                status = diff.main(["--report", str(output), "--seed", "17", "--max-print", "0",
                                    "--count", str(len(requests)), *extra])
            return status, json.loads(output.read_text())

    def test_shortest_observed_request_and_untruncated_responses_survive_log_limit(self):
        short = "HEX_ENC 01"
        inputs = ["HEX_ENC " + "03" * 500, short, "HEX_ENC 02"]
        status, report = self.exercise(inputs, {"ts": {req: "a" * 600 for req in inputs}})
        self.assertEqual(status, 1)
        self.assertEqual(report["seed"], 17)
        self.assertEqual(report["vectors"], 3)
        self.assertEqual(report["mismatches"], 3)
        error = report["shortest_mismatch"]
        self.assertEqual(error["request"], short)
        self.assertEqual(error["index"], 1)
        self.assertEqual(error["reason"], "responses differ")
        self.assertEqual(error["responses"], {"lean": "agreed", "zig": "agreed", "ts": "a" * 600})

    def test_anchor_disagreement_includes_expected_value_and_all_answers(self):
        status, report = self.exercise(["HEX_ENC 00"], {"zig": {"PING": "oops"}})
        self.assertEqual(status, 1)
        self.assertEqual(report["anchors_failed"], 1)
        self.assertEqual(report["shortest_mismatch"]["expected"], "PONG")
        self.assertEqual(report["shortest_mismatch"]["responses"],
                         {"lean": "PONG", "zig": "oops", "ts": "PONG"})

    def test_clean_run_and_intentional_self_test_corruption_are_distinct(self):
        for extra in ([], ["--self-test"]):
            status, report = self.exercise(["HEX_ENC 01"] * 300, {}, *extra)
            self.assertEqual(status, 0)
            self.assertIsNone(report["shortest_mismatch"])
            self.assertEqual(report["mismatches"], 0)

    def test_crash_after_mismatch_preserves_partial_evidence(self):
        inputs = ["HEX_ENC 01", "HEX_ENC 02"]
        status, report = self.exercise(inputs, {"zig": {inputs[0]: "wrong", inputs[1]: diff.OracleError("short read")}})
        self.assertEqual(status, 1)
        self.assertTrue(report["incomplete"])
        self.assertEqual(report["error"], "short read")
        self.assertEqual(report["shortest_mismatch"]["request"], inputs[0])

    def test_empty_and_unknown_selections_fail_before_startup(self):
        for args in (["--count", "0"], ["--count", "-1"], ["--ops", "HEX_ENC,typo"],
                     ["--ops", ""], ["--skip", "typo"], ["--skip", "ts,zig"]):
            with self.subTest(args=args), patch.object(diff, "start_oracles") as start, \
                    contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as exit_:
                diff.main(args)
            self.assertEqual(exit_.exception.code, 2)
            start.assert_not_called()


if __name__ == "__main__":
    unittest.main()
