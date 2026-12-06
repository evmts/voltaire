#!/usr/bin/env python3
"""Unit tests for verify/smt/run_smt_suite.py: extractor, pins, proof freshness, verdicts.

Run: python3 -m unittest scripts/test_smt_suite.py   (needs `z3` on PATH)
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parent.parent
SUITE_PATH = REPO / "verify" / "smt" / "run_smt_suite.py"


def load_suite():
    spec = importlib.util.spec_from_file_location("run_smt_suite_under_test", SUITE_PATH)
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    sys.modules[spec.name] = mod  # dataclasses resolve annotations through sys.modules
    spec.loader.exec_module(mod)
    return mod


S = load_suite()

ZIG_SRC = r"""const std = @import("std");

pub fn plain(a: u8) u8 {
    const s = "}{ not a brace";
    const c = '{';
    // } comment brace
    const m =
        \\ multiline } string
    ;
    _ = .{ s, c, m };
    return a +% 1;
}

pub fn retStruct(a: u64) struct { x: u64, y: u64 } {
    return .{ .x = a, .y = a };
}

fn errSet(a: u8) error{Overflow}!u8 {
    if (a == 255) return error.Overflow;
    return a + 1;
}

const Cursor = struct {
    pos: usize,
    pub fn step(self: *Cursor) void {
        self.pos += 1;
    }
};

const Other = struct {
    pub fn step(self: *Other) void {
        _ = self;
    }
};
"""

RUST_SRC = r"""unsafe fn borrow<'a>(ptr: *const u8, len: usize) -> Option<&'a [u8]> {
    let open = '{';
    let raw = r#"}}} "quoted" }"#;
    /* } block comment */
    let _ = (open, raw);
    if len == 0 {
        return Some(&[]);
    }
    Some(std::slice::from_raw_parts(ptr, len))
}

#[no_mangle]
pub unsafe extern "C" fn exported(len: u32) -> i32 {
    if len % 192 != 0 {
        return 1;
    }
    0
}

struct W;
impl W {
    fn exported(&self) -> u8 {
        7
    }
}
"""

TS_SRC = r"""/**
 * @param {number} n
 */
export function withLiterals(n) {
	const t = `a ${ { x: "}" }.x } b ${n}`;
	const r = /[{]+\}/g;
	const q = "}";
	/* } */
	return t.length + q.length + (r.test("{}") ? 1 : 0) + n / 2;
}

function helper(x) {
	return { y: x };
}
"""


class Env:
    """A temporary repository the suite module is pointed at."""

    def __init__(self, tmp: Path):
        self.root = tmp
        self.here = tmp / "verify" / "smt"
        self.proofs = self.here / "proofs"
        (self.proofs / "vacuity").mkdir(parents=True)
        (tmp / "z").mkdir()
        (tmp / "z" / "a.zig").write_text(ZIG_SRC)
        (tmp / "z" / "b.rs").write_text(RUST_SRC)
        (tmp / "z" / "c.js").write_text(TS_SRC)

    def patchers(self, theorems):
        return [
            mock.patch.object(S, "REPO", self.root),
            mock.patch.object(S, "HERE", self.here),
            mock.patch.object(S, "PROOFS", self.proofs),
            mock.patch.object(S, "PINS_FILE", self.here / "model_pins.json"),
            mock.patch.object(S, "THEOREMS", theorems),
            mock.patch.object(S, "_source_cache", {}),
        ]


def true_theorem(sources, name="t_true", hyps=True):
    return S.Theorem(
        name=name,
        claim="x + 0 = x",
        logic="QF_BV",
        decls="(declare-const x (_ BitVec 8))",
        hyps=[("x is small", "(bvult x #x10)")] if hyps else [],
        goal="(= (bvadd x #x00) x)",
        sources=sources,
    )


ALL_REFS = [
    S.SourceRef("z/a.zig", "plain"),
    S.SourceRef("z/a.zig", "step", "Cursor"),
    S.SourceRef("z/b.rs", "borrow"),
    S.SourceRef("z/b.rs", "exported", occurrence=0),
    S.SourceRef("z/c.js", "withLiterals"),
]


class SuiteTestCase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.env = Env(Path(self._tmp.name))
        self.theorems = [true_theorem(ALL_REFS)]
        self.stack = contextlib.ExitStack()
        for p in self.env.patchers(self.theorems):
            self.stack.enter_context(p)

    def tearDown(self):
        self.stack.close()
        self._tmp.cleanup()

    def run_main(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = S.main(list(argv))
        return code, out.getvalue() + err.getvalue()

    def mutate(self, rel, old, new):
        path = self.env.root / rel
        text = path.read_text()
        self.assertEqual(text.count(old), 1, old)
        path.write_text(text.replace(old, new))
        S._source_cache.clear()
        return lambda: (path.write_text(text), S._source_cache.clear())


class ExtractorTests(SuiteTestCase):
    def extract(self, *args, **kw):
        return S.extract_fn(S.SourceRef(*args, **kw))

    def test_zig_skips_strings_chars_comments_multiline(self):
        line, body = self.extract("z/a.zig", "plain")
        self.assertEqual(line, 3)
        self.assertTrue(body.startswith("pub fn plain("))
        self.assertTrue(body.rstrip().endswith("return a +% 1;\n}"))

    def test_zig_struct_and_error_set_return_types(self):
        _, body = self.extract("z/a.zig", "retStruct")
        self.assertIn("return .{ .x = a, .y = a };", body)
        self.assertTrue(body.endswith("}"))
        _, body = self.extract("z/a.zig", "errSet")
        self.assertIn("return a + 1;", body)

    def test_zig_duplicate_method_needs_container(self):
        with self.assertRaisesRegex(LookupError, "2 definitions"):
            self.extract("z/a.zig", "step")
        _, body = self.extract("z/a.zig", "step", "Cursor")
        self.assertIn("self.pos += 1;", body)
        _, body = self.extract("z/a.zig", "step", "Other")
        self.assertIn("_ = self;", body)

    def test_rust_lifetimes_chars_raw_strings_block_comments(self):
        _, body = self.extract("z/b.rs", "borrow")
        self.assertTrue(body.startswith("unsafe fn borrow<'a>("))
        self.assertTrue(body.rstrip().endswith("Some(std::slice::from_raw_parts(ptr, len))\n}"))

    def test_rust_occurrence_and_impl_container(self):
        with self.assertRaisesRegex(LookupError, "2 definitions"):
            self.extract("z/b.rs", "exported")
        _, body = self.extract("z/b.rs", "exported", occurrence=0)
        self.assertIn("len % 192", body)
        _, body = self.extract("z/b.rs", "exported", "W")
        self.assertIn("7", body)

    def test_ts_template_regex_and_comment_braces(self):
        _, body = self.extract("z/c.js", "withLiterals")
        self.assertTrue(body.startswith("export function withLiterals(n) {"))
        self.assertTrue(body.rstrip().endswith("n / 2;\n}"))
        _, body = self.extract("z/c.js", "helper")
        self.assertIn("return { y: x };", body)

    def test_missing_function_is_an_error(self):
        with self.assertRaisesRegex(LookupError, "not found"):
            self.extract("z/a.zig", "nope")

    def test_hash_ignores_trailing_whitespace_only(self):
        ref = S.SourceRef("z/a.zig", "plain")
        h = S.fn_hash(ref)
        restore = self.mutate("z/a.zig", "return a +% 1;", "return a +% 1;   ")
        self.assertEqual(S.fn_hash(ref), h)
        restore()
        self.mutate("z/a.zig", "return a +% 1;", "return a +% 2;")
        self.assertNotEqual(S.fn_hash(ref), h)

    def test_real_sources_cover_three_languages(self):
        self.stack.close()  # use the real repository
        counts = S.pin_counts(S.all_sources())
        self.assertGreater(counts["zig"], 0)
        self.assertGreater(counts["rust"], 0)
        self.assertGreater(counts["ts"], 0)
        self.assertGreaterEqual(len(S.THEOREMS), 30)
        self.assertEqual([t.name for t in S.THEOREMS if t.structural_error], [])


class PinTests(SuiteTestCase):
    def test_missing_pin_file_fails_closed(self):
        errs = S.check_pins(update=False)
        self.assertEqual(len(errs), 1)
        self.assertIn("missing", errs[0])
        self.assertFalse(S.PINS_FILE.exists())

    def test_drift_in_each_language_names_the_function(self):
        self.assertEqual(S.check_pins(update=True), [])
        self.assertEqual(S.check_pins(update=False), [])
        cases = [
            ("z/a.zig", "self.pos += 1;", "self.pos += 1;\n        self.pos -= 0;", "z/a.zig::Cursor.step"),
            ("z/b.rs", "Some(std::slice::from_raw_parts(ptr, len))", "Some(std::slice::from_raw_parts(ptr, len.min(len)))", "z/b.rs::borrow"),
            ("z/c.js", "n / 2;", "n / 2 + 0;", "z/c.js::withLiterals"),
        ]
        for rel, old, new, key in cases:
            with self.subTest(key=key):
                restore = self.mutate(rel, old, new)
                errs = S.check_pins(update=False)
                self.assertEqual(len(errs), 1, errs)
                self.assertIn(key, errs[0])
                self.assertIn("source changed", errs[0])
                restore()
                self.assertEqual(S.check_pins(update=False), [])

    def test_unpinned_and_stale_keys_fail(self):
        S.check_pins(update=True)
        self.theorems.append(true_theorem([S.SourceRef("z/c.js", "helper")], name="t_new"))
        errs = S.check_pins(update=False)
        self.assertTrue(any("z/c.js::helper: no pin" in e for e in errs), errs)
        self.theorems.pop()
        self.theorems[0].sources = ALL_REFS[:-1]
        errs = S.check_pins(update=False)
        self.assertTrue(any("stale pin" in e and "withLiterals" in e for e in errs), errs)

    def test_unreadable_source_never_writes_pins(self):
        self.theorems[0].sources = [S.SourceRef("z/a.zig", "nope")]
        errs = S.check_pins(update=True)
        self.assertTrue(errs)
        self.assertFalse(S.PINS_FILE.exists())

    def test_const_pin_mismatch(self):
        ok = S.ConstPin("z/b.rs", r"if len % (\d+) != 0", 192)
        bad = S.ConstPin("z/b.rs", r"if len % (\d+) != 0", 384)
        self.theorems[0].consts = [ok]
        self.assertEqual(S.check_consts(self.theorems), [])
        self.theorems[0].consts = [bad]
        self.assertTrue(S.check_consts(self.theorems))


class CheckPinsCliTests(SuiteTestCase):
    def emit(self):
        code, out = self.run_main("--emit-only", "--update-pins")
        self.assertEqual(code, 0, out)

    def test_check_pins_ok_without_solver_or_writes(self):
        self.emit()
        before = {p: p.read_bytes() for p in self.env.here.rglob("*") if p.is_file()}
        with mock.patch.object(subprocess, "run", side_effect=AssertionError("solver invoked")):
            code, out = self.run_main("--check-pins")
        self.assertEqual(code, 0, out)
        self.assertIn("SMT pin check OK", out)
        after = {p: p.read_bytes() for p in self.env.here.rglob("*") if p.is_file()}
        self.assertEqual(before, after)

    def test_check_pins_rejects_drift_in_each_language(self):
        self.emit()
        for rel, old, new, key in [
            ("z/a.zig", "return a +% 1;", "return a +% 1; // drift", "z/a.zig::plain"),
            ("z/b.rs", "return 1;", "return 2;", "z/b.rs::exported#0"),
            ("z/c.js", "n / 2;", "n / 3;", "z/c.js::withLiterals"),
        ]:
            with self.subTest(key=key):
                restore = self.mutate(rel, old, new)
                code, out = self.run_main("--check-pins")
                self.assertEqual(code, 1, out)
                self.assertIn(key, out)
                restore()
                self.assertEqual(self.run_main("--check-pins")[0], 0)

    def test_check_pins_rejects_edited_missing_and_extra_proofs(self):
        self.emit()
        proof = self.env.proofs / "t_true.smt2"
        text = proof.read_text()
        proof.write_text(text.replace("(check-sat)", "(assert false)\n(check-sat)"))
        code, out = self.run_main("--check-pins")
        self.assertEqual(code, 1)
        self.assertIn("t_true.smt2: differs from the generator", out)
        proof.write_text(text)
        vac = self.env.proofs / "vacuity" / "t_true.smt2"
        vac.unlink()
        code, out = self.run_main("--check-pins")
        self.assertEqual(code, 1)
        self.assertIn("missing", out)
        self.emit()
        (self.env.proofs / "orphan.smt2").write_text("(check-sat)\n")
        code, out = self.run_main("--check-pins")
        self.assertEqual(code, 1)
        self.assertIn("orphan.smt2: no theorem generates this file", out)

    def test_missing_pin_file_fails_check_pins(self):
        self.emit()
        S.PINS_FILE.unlink()
        code, out = self.run_main("--check-pins")
        self.assertEqual(code, 1)
        self.assertIn("missing", out)


def fake_solver(answers):
    def run(solver, job, timeout):
        return S.Outcome(job, solver, answers[job.kind], 0.01)

    return run


class VerdictTests(SuiteTestCase):
    def setUp(self):
        super().setUp()
        code, out = self.run_main("--emit-only", "--update-pins")
        self.assertEqual(code, 0, out)

    def test_all_expected_answers_pass(self):
        with mock.patch.object(S, "run_solver", fake_solver({"proof": "unsat", "vacuity": "sat"})):
            code, out = self.run_main("--solver", "z3")
        self.assertEqual(code, 0, out)
        self.assertIn("proved_unsat=1 vacuity_sat=1/1", out)

    def test_injected_sat_unknown_timeout_fail(self):
        for answer in ("sat", "unknown", "timeout", "error"):
            with self.subTest(answer=answer):
                with mock.patch.object(S, "run_solver", fake_solver({"proof": answer, "vacuity": "sat"})):
                    code, out = self.run_main("--solver", "z3")
                self.assertEqual(code, 1, out)
                self.assertIn(f"expected unsat, got {answer}", out)

    def test_vacuous_hypotheses_fail(self):
        for answer in ("unsat", "unknown", "timeout"):
            with self.subTest(answer=answer):
                with mock.patch.object(S, "run_solver", fake_solver({"proof": "unsat", "vacuity": answer})):
                    code, out = self.run_main("--solver", "z3")
                self.assertEqual(code, 1, out)
                self.assertIn(f"hypotheses gave {answer}, expected sat", out)

    def test_structural_error_fails(self):
        self.theorems.append(S.Theorem("t_broken", "c", "QF_BV", "", [], "true", [], structural_error="table missing"))
        with mock.patch.object(S, "run_solver", fake_solver({"proof": "unsat", "vacuity": "sat"})):
            code, out = self.run_main("--solver", "z3")
        self.assertEqual(code, 1)
        self.assertIn("t_broken: table missing", out)


class RealZ3Tests(SuiteTestCase):
    """End-to-end with the real solver: a false claim and vacuous hypotheses are rejected."""

    def setUp(self):
        super().setUp()
        self.assertIsNotNone(shutil.which("z3"), "z3 must be on PATH (run in the --smt container)")

    def test_real_z3_proves_true_rejects_false_and_vacuous(self):
        false_thm = S.Theorem(
            name="t_false",
            claim="x + 1 > x (false at x = 0xff)",
            logic="QF_BV",
            decls="(declare-const x (_ BitVec 8))",
            hyps=[],
            goal="(bvugt (bvadd x #x01) x)",
            sources=[ALL_REFS[0]],
        )
        vacuous = S.Theorem(
            name="t_vacuous",
            claim="anything under contradictory hypotheses",
            logic="QF_BV",
            decls="(declare-const x (_ BitVec 8))",
            hyps=[("x < 1", "(bvult x #x01)"), ("x > 1", "(bvugt x #x01)")],
            goal="(= x #x05)",
            sources=[ALL_REFS[0]],
        )
        code, out = self.run_main("--solver", "z3", "--update-pins")
        self.assertEqual(code, 0, out)
        self.theorems.extend([false_thm, vacuous])
        code, out = self.run_main("--solver", "z3", "--update-pins")
        self.assertEqual(code, 1, out)
        self.assertIn("t_false [z3]: expected unsat, got sat", out)
        self.assertIn("counterexample", out)
        self.assertIn("t_vacuous vacuity [z3]: hypotheses gave unsat, expected sat", out)
        self.assertNotIn("t_true [z3]", out)


if __name__ == "__main__":
    unittest.main()
