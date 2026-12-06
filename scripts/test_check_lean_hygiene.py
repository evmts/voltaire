#!/usr/bin/env python3
"""Regression tests (including negative proofs) for scripts/check-lean-hygiene.py.

Run from the repository root: python3 scripts/test_check_lean_hygiene.py
"""

import importlib.util
import pathlib
import sys
import tempfile
import unittest

SCRIPT_PATH = pathlib.Path(__file__).resolve().parent / "check-lean-hygiene.py"
SPEC = importlib.util.spec_from_file_location("check_lean_hygiene", SCRIPT_PATH)
assert SPEC and SPEC.loader
MOD = importlib.util.module_from_spec(SPEC)
sys.modules["check_lean_hygiene"] = MOD
SPEC.loader.exec_module(MOD)

PROOF = "verify/lean/VoltaireVerify/Test.lean"
SPECF = "verify/lean/VoltaireSpec/Test.lean"


class TestCheckLeanHygiene(unittest.TestCase):
    def rules(self, path: str, src: str):
        return sorted(f.rule for f in MOD.scan_lean_text(path, src))

    def test_ignores_doc_comments_nested_comments_strings_and_char_literals(self):
        src = """
/-!
Zero sorry, zero admit, zero axiom, zero native_decide, zero unsafe, zero partial def!
/- nested comment with sorry and axiom bad : False -/
-/
-- line comment mentioning sorry, implemented_by and debug.skipKernelTC
def note : String := "zero sorry and native_decide, \\" admit \\" unsafe"
def q : Char := '"'
def e : Char := '\\"'
def afterChar : String := "sorry inside a string after char literals"
theorem ok : 1 + 1 = 2 := by decide
"""
        self.assertEqual(MOD.scan_lean_text(PROOF, src), [])

    def test_catches_every_proof_bypass(self):
        src = """
axiom badAxiom : False
private axiom hidden : False
theorem t1 : True := by sorry
theorem t2 : True := by admit
theorem t3 : 1 = 1 := by native_decide
@[implemented_by fooImpl] opaque foo : Nat
@[extern "c_bar"] opaque bar : Nat
unsafe def baz : Nat := 0
set_option debug.skipKernelTC true in
theorem t4 : True := trivial
"""
        self.assertEqual(
            self.rules(PROOF, src),
            ["admit", "axiom", "axiom", "extern", "implemented_by", "native_decide",
             "skipKernelTC", "sorry", "unsafe"],
        )

    def test_partial_forbidden_only_in_proof_library(self):
        src = "partial def loop : IO Unit := loop\n"
        self.assertEqual(self.rules(PROOF, src), ["partial"])
        self.assertEqual(self.rules(SPECF, src), [])

    def test_code_after_char_literal_quote_is_still_scanned(self):
        # A naive scanner would treat '"' as opening a string and miss the sorry.
        src = "def q : Char := '\"'\ntheorem bad : True := by sorry\n"
        self.assertEqual(self.rules(PROOF, src), ["sorry"])

    def test_theorem_counting(self):
        src = """
theorem a : True := trivial
private theorem b : True := trivial
theorem a_witness : True := trivial
-- theorem commented : True := trivial
"""
        self.assertEqual(MOD.count_theorems(src), (3, 1))

    def test_empty_tree_fails(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(MOD.main(["--root", d]), 1)

    def test_seeded_violation_fails_main(self):
        with tempfile.TemporaryDirectory() as d:
            p = pathlib.Path(d) / "verify" / "lean" / "VoltaireVerify"
            p.mkdir(parents=True)
            (p / "Ok.lean").write_text("theorem ok : True := trivial\n")
            self.assertEqual(MOD.main(["--root", d]), 0)
            (p / "Bad.lean").write_text("theorem bad : False := by sorry\n")
            self.assertEqual(MOD.main(["--root", d]), 1)

    def test_repo_passes(self):
        scanned, findings, theorems, witnesses = MOD.scan_repo(MOD.REPO_ROOT)
        self.assertGreaterEqual(scanned, 12)
        self.assertEqual(findings, [])
        self.assertGreaterEqual(theorems - witnesses, 150)
        self.assertGreater(witnesses, 0)


if __name__ == "__main__":
    unittest.main()
