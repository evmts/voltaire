#!/usr/bin/env python3
"""Comment- and string-aware Lean 4 proof hygiene linter for verify/lean/.

Run from the repository root:

    python3 scripts/check-lean-hygiene.py
    python3 scripts/check-lean-hygiene.py --stats

Blocks proof-soundness bypasses in every tracked Lean module (ignoring comments and string
literals, so doc comments may mention the words): `sorry`, `admit`, `axiom` declarations,
`native_decide`, `implemented_by`, `extern`, `unsafe`, and `set_option debug.skipKernelTC`.
`partial` is additionally forbidden in the proof library `verify/lean/VoltaireVerify/` (it is
allowed only in the executable oracle `VoltaireSpec`, whose IO loop is not proof-relevant).
The kernel-level complement is `#voltaire_audit` in `verify/lean/VoltaireVerify/Audit.lean`.
"""

from __future__ import annotations

import argparse
import dataclasses
import pathlib
import re
import sys
from typing import List, Sequence, Tuple

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
LEAN_DIR = pathlib.Path("verify") / "lean"
PROOF_LIB = "VoltaireVerify"

RULES: Sequence[Tuple[str, re.Pattern[str], str]] = (
    ("sorry", re.compile(r"\bsorry\b"), "close the proof; `sorry` is forbidden"),
    ("admit", re.compile(r"\badmit\b"), "close the proof; `admit` is forbidden"),
    (
        "axiom",
        re.compile(r"^\s*(?:@\[[^\]]*\]\s*)?(?:private\s+|protected\s+|noncomputable\s+)*axiom\b"),
        "prove the claim instead of declaring an unproved `axiom`",
    ),
    (
        "native_decide",
        re.compile(r"\bnative_decide\b"),
        "use kernel-checked `decide` instead of trusting compiled code via `native_decide`",
    ),
    ("implemented_by", re.compile(r"\bimplemented_by\b"), "remove the `@[implemented_by]` override"),
    ("extern", re.compile(r"@\[\s*extern\b"), "remove the `@[extern]` override"),
    ("unsafe", re.compile(r"\bunsafe\b"), "`unsafe` definitions bypass the kernel"),
    (
        "skipKernelTC",
        re.compile(r"\bdebug\.skipKernelTC\b"),
        "never disable kernel type checking",
    ),
)

PROOF_LIB_RULES: Sequence[Tuple[str, re.Pattern[str], str]] = (
    (
        "partial",
        re.compile(r"\bpartial\s+def\b"),
        "`partial def` is opaque to proofs; use structural recursion or fuel in the proof library",
    ),
)

THEOREM_RE = re.compile(r"^\s*(?:@\[[^\]]*\]\s*)?(?:private\s+|protected\s+)*theorem\s+(\S+)")


@dataclasses.dataclass(frozen=True)
class Finding:
    path: str
    line: int
    rule: str
    message: str


def strip_lean_comments_and_strings(text: str) -> str:
    """Blank nested `/- ... -/` block comments, `--` line comments and strings, keeping newlines."""
    out: List[str] = []
    i = 0
    n = len(text)
    depth = 0
    while i < n:
        c = text[i]
        two = text[i : i + 2]
        if depth == 0 and two == "--":
            end = text.find("\n", i)
            end = n if end == -1 else end
            out.append(" " * (end - i))
            i = end
        elif two == "/-":
            depth += 1
            out.append("  ")
            i += 2
        elif depth > 0 and two == "-/":
            depth -= 1
            out.append("  ")
            i += 2
        elif depth > 0:
            out.append("\n" if c == "\n" else " ")
            i += 1
        elif c == '"':
            out.append('"')
            i += 1
            while i < n and text[i] != '"':
                if text[i] == "\\" and i + 1 < n:
                    out.append("  ")
                    i += 2
                else:
                    out.append("\n" if text[i] == "\n" else " ")
                    i += 1
            if i < n:
                out.append('"')
                i += 1
        elif c == "'" and i + 3 < n and text[i + 1] == "\\" and text[i + 3] == "'":
            out.append("'  '")  # escaped character literal such as '\"'
            i += 4
        elif c == "'" and i + 2 < n and text[i + 2] == "'" and text[i + 1] != "\\":
            out.append("' '")  # character literal such as '"' or '-'
            i += 3
        else:
            out.append(c)
            i += 1
    return "".join(out)


def scan_lean_text(rel_posix: str, raw: str) -> List[Finding]:
    clean = strip_lean_comments_and_strings(raw)
    rules = list(RULES)
    if f"/{PROOF_LIB}/" in f"/{rel_posix}":
        rules += list(PROOF_LIB_RULES)
    findings: List[Finding] = []
    for line_no, line in enumerate(clean.splitlines(), 1):
        for rule, pat, advice in rules:
            if pat.search(line):
                findings.append(
                    Finding(rel_posix, line_no, rule, f"{advice} (line: `{line.strip()}`)")
                )
    return findings


def count_theorems(raw: str) -> Tuple[int, int]:
    """Return (theorems, of which `_witness` non-vacuity theorems)."""
    clean = strip_lean_comments_and_strings(raw)
    names = [m.group(1) for m in map(THEOREM_RE.match, clean.splitlines()) if m]
    return len(names), sum(1 for n in names if n.endswith("_witness"))


def lean_files(repo_root: pathlib.Path) -> List[pathlib.Path]:
    root = repo_root / LEAN_DIR
    return [p for p in sorted(root.rglob("*.lean")) if ".lake" not in p.parts]


def scan_repo(repo_root: pathlib.Path = REPO_ROOT) -> Tuple[int, List[Finding], int, int]:
    findings: List[Finding] = []
    theorems = witnesses = 0
    files = lean_files(repo_root)
    for path in files:
        raw = path.read_text(encoding="utf-8")
        findings.extend(scan_lean_text(path.relative_to(repo_root).as_posix(), raw))
        t, w = count_theorems(raw)
        theorems += t
        witnesses += w
    return len(files), findings, theorems, witnesses


def main(argv: Sequence[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Comment-aware Lean 4 proof hygiene linter")
    ap.add_argument("--stats", action="store_true", help="Print scan statistics")
    ap.add_argument("--root", type=pathlib.Path, default=REPO_ROOT, help="Repository root")
    args = ap.parse_args(argv)

    scanned, findings, theorems, witnesses = scan_repo(args.root)
    if scanned == 0:
        print(f"lean-hygiene: FAILED (no Lean files under {LEAN_DIR})", file=sys.stderr)
        return 1
    if findings:
        for f in findings:
            print(f"{f.path}:{f.line}: [{f.rule}] {f.message}", file=sys.stderr)
        print(
            f"lean-hygiene: FAILED ({len(findings)} violation(s) across {scanned} Lean files)",
            file=sys.stderr,
        )
        return 1
    if args.stats:
        print(
            f"lean-hygiene: OK ({scanned} Lean files, {theorems} theorems of which {witnesses} "
            "non-vacuity witnesses; 0 sorry/admit/axiom/native_decide/implemented_by/extern/"
            "unsafe/skipKernelTC, 0 partial in VoltaireVerify)"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
