#!/usr/bin/env python3
"""
Voltaire standalone SMT-LIB2 verification suite.

Generates one self-contained, human-readable `.smt2` file per theorem into
`verify/smt/proofs/` and solves each with Z3 (required) or Bitwuzla (optional,
auto-detected). The theorems transcribe real production code from three
languages: Zig (`packages/voltaire-zig/src`), Rust FFI wrappers
(`packages/voltaire-zig/src/crypto/*.rs`) and TypeScript/JavaScript
(`packages/voltaire-ts/src`).

Every theorem file asserts its hypotheses and the NEGATION of its claim, so the
expected answer is `unsat` (no counterexample exists over the full bit-precise
input space). Every theorem with hypotheses also gets a vacuity file in
`proofs/vacuity/` that asserts only the hypotheses; its expected answer is
`sat`, which proves the hypotheses are not contradictory (a contradictory
hypothesis set would make any claim vacuously `unsat`).

Replay any proof by hand:
    z3 verify/smt/proofs/rlp_get_item_length_no_overflow_u64.smt2

Model drift guard: the exact source text of every modelled function (Zig `fn`,
Rust `fn`, TS/JS `function`) is hashed and compared with
`verify/smt/model_pins.json`. A changed function fails until its pin is refreshed.
Have an independent reviewer, including an AI reviewer such as Fable, check
the model against the changed source. Resolve findings before running
`--update-pins`. A missing pin file also fails. Only `--update-pins` creates it.
Literal constants the models embed
(curve orders, size limits) are re-read from the sources and compared by value.
`--check-pins` additionally requires every committed `.smt2` file to be
byte-identical to what this generator emits, so stale or hand-edited proofs
fail without running a solver.

Dependencies: Python 3 standard library, `z3` on PATH (`bitwuzla` optional).
"""

from __future__ import annotations

import argparse
import concurrent.futures
import dataclasses
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
PROOFS = HERE / "proofs"
PINS_FILE = HERE / "model_pins.json"

Z = "packages/voltaire-zig/src/"
SECP = Z + "crypto/secp256k1.zig"
CT = Z + "crypto/constant_time.zig"
MODEXP = Z + "crypto/modexp.zig"
KECCAK_RS = Z + "crypto/keccak_wrapper.rs"
BN254_RS = Z + "crypto/bn254_wrapper.rs"
RLP = Z + "primitives/Rlp/Rlp.zig"
ABI = Z + "primitives/Abi/abi_encoding.zig"
NUMERIC = Z + "primitives/Uint/numeric.zig"
HEX = Z + "primitives/Hex/Hex.zig"
GAS = Z + "primitives/GasConstants/gas_constants.zig"
FEE = Z + "primitives/FeeMarket/fee_market.zig"
BLOB = Z + "primitives/Blob/blob.zig"
TS = "packages/voltaire-ts/src/"
TS_SIG_CANON = TS + "primitives/Signature/isCanonical.js"
TS_SIG_NORM = TS + "primitives/Signature/normalize.js"
TS_K1_VALID = TS + "crypto/Secp256k1/isValidSignature.js"
TS_K1_CONST = TS + "crypto/Secp256k1/constants.js"
TS_P256_CONST = TS + "crypto/P256/constants.js"
TS_RLP_CANON = TS + "primitives/Rlp/isCanonical.js"
TS_RLP_ITEM = TS + "primitives/Rlp/getRlpItemLength.js"
TS_ABI_DECODE = TS + "primitives/Abi/decodeValue.js"

N_K1 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
N_P256 = 0xFFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551
MAX_ABI_LENGTH = 10 * 1024 * 1024
BLOB_GAS_PER_BLOB = 131072
BLOB_BASE_COST = 8192

# ---------------------------------------------------------------------------
# Source extraction (read-only): Zig, Rust and TS/JS functions
# ---------------------------------------------------------------------------

LANGS = {".zig": "zig", ".rs": "rust", ".js": "ts", ".mjs": "ts", ".ts": "ts"}


def lang_of(path: str) -> str:
    suffix = Path(path).suffix
    if suffix not in LANGS:
        raise LookupError(f"{path}: unsupported source language `{suffix}`")
    return LANGS[suffix]


@dataclasses.dataclass(frozen=True)
class SourceRef:
    """One modelled production function.

    `container` names the enclosing Zig `const X = struct {`, Rust `impl X {`/`mod X {`
    or TS `class X {` (methods). `occurrence` picks the n-th (0-based) definition when
    a name is defined more than once in the searched span; without it a duplicate
    name is an error, never a silent first match.
    """

    path: str
    fn: str
    container: str = ""
    occurrence: Optional[int] = None

    @property
    def lang(self) -> str:
        return lang_of(self.path)

    @property
    def key(self) -> str:
        name = f"{self.container}.{self.fn}" if self.container else self.fn
        if self.occurrence is not None:
            name += f"#{self.occurrence}"
        return f"{self.path}::{name}"


_source_cache: Dict[str, str] = {}


def read_source(rel: str) -> str:
    if rel not in _source_cache:
        _source_cache[rel] = (REPO / rel).read_text()
    return _source_cache[rel]


_RUST_CHAR = re.compile(r"'(?:\\(?:x[0-9a-fA-F]{2}|u\{[0-9a-fA-F]{1,6}\}|.)|[^\\'\n])'")
_RUST_RAW = re.compile(r'b?r(#*)"')
_REGEX_PRECEDERS = set("(,=:[!&|?{};+-*%<>~^")
_REGEX_KEYWORDS = {"return", "typeof", "case", "in", "of", "delete", "void", "throw", "new", "else", "do", "yield", "await"}
_CLOSE = {"(": ")", "{": "}", "[": "]"}


def _skip_quoted(text: str, i: int, quote: str) -> int:
    """`i` is at an opening quote; return the index just past the closing quote."""
    j = i + 1
    while j < len(text):
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == quote:
            return j + 1
        j += 1
    raise LookupError(f"unterminated {quote} literal at offset {i}")


def _skip_template(text: str, i: int) -> int:
    j = i + 1
    while j < len(text):
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == "`":
            return j + 1
        if c == "$" and text[j + 1 : j + 2] == "{":
            j = match_bracket(text, j + 1, "ts") + 1
            continue
        j += 1
    raise LookupError(f"unterminated template literal at offset {i}")


def _regex_allowed(text: str, i: int) -> bool:
    k = i - 1
    while k >= 0 and text[k] in " \t\r\n":
        k -= 1
    if k < 0:
        return True
    c = text[k]
    if c in _REGEX_PRECEDERS:
        return True
    if c.isalnum() or c in "_$":
        e = k + 1
        while k >= 0 and (text[k].isalnum() or text[k] in "_$"):
            k -= 1
        return text[k + 1 : e] in _REGEX_KEYWORDS
    return False


def _skip_regex(text: str, i: int) -> int:
    j = i + 1
    in_class = False
    while j < len(text):
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == "\n":
            raise LookupError(f"unterminated regex literal at offset {i}")
        if in_class:
            if c == "]":
                in_class = False
        elif c == "[":
            in_class = True
        elif c == "/":
            j += 1
            while j < len(text) and text[j].isalpha():
                j += 1
            return j
        j += 1
    raise LookupError(f"unterminated regex literal at offset {i}")


def _noncode_end(text: str, i: int, lang: str) -> Optional[int]:
    """If a comment or literal starts at `i`, return the index just past it."""
    c = text[i]
    nxt = text[i + 1 : i + 2]
    if c == "/" and nxt == "/":
        j = text.find("\n", i)
        return len(text) if j < 0 else j
    if c == "/" and nxt == "*" and lang != "zig":
        j = text.find("*/", i + 2)
        if j < 0:
            raise LookupError(f"unterminated block comment at offset {i}")
        return j + 2
    if lang == "zig" and c == "\\" and nxt == "\\":  # multiline string line
        j = text.find("\n", i)
        return len(text) if j < 0 else j
    if lang == "rust" and c in "rb" and (i == 0 or not (text[i - 1].isalnum() or text[i - 1] == "_")):
        m = _RUST_RAW.match(text, i)
        if m:
            close = '"' + m.group(1)
            j = text.find(close, m.end())
            if j < 0:
                raise LookupError(f"unterminated raw string at offset {i}")
            return j + len(close)
    if c == '"':
        return _skip_quoted(text, i, '"')
    if c == "'":
        if lang == "rust":
            m = _RUST_CHAR.match(text, i)
            return m.end() if m else i + 1  # otherwise a lifetime such as 'a
        return _skip_quoted(text, i, "'")
    if lang == "ts":
        if c == "`":
            return _skip_template(text, i)
        if c == "/" and _regex_allowed(text, i):
            return _skip_regex(text, i)
    return None


def match_bracket(text: str, open_idx: int, lang: str) -> int:
    """Index of the bracket closing `text[open_idx]`, skipping comments and literals."""
    o = text[open_idx]
    cl = _CLOSE[o]
    depth = 0
    i = open_idx
    while i < len(text):
        end = _noncode_end(text, i, lang)
        if end is not None:
            i = end
            continue
        c = text[i]
        if c == o:
            depth += 1
        elif c == cl:
            depth -= 1
            if depth == 0:
                return i
        i += 1
    raise LookupError(f"unbalanced `{o}` at offset {open_idx}")


_DECL = {
    "zig": r"^[ \t]*(?:pub[ \t]+)?(?:export[ \t]+|extern[ \t]+)?(?:inline[ \t]+|noinline[ \t]+)?fn[ \t]+NAME[ \t]*\(",
    "rust": r'^[ \t]*(?:pub(?:\([^)\n]*\))?[ \t]+)?(?:const[ \t]+)?(?:async[ \t]+)?(?:unsafe[ \t]+)?'
    r'(?:extern[ \t]+"C"[ \t]+)?fn[ \t]+NAME[ \t]*[<(]',
    "ts": r"^[ \t]*(?:export[ \t]+)?(?:default[ \t]+)?(?:async[ \t]+)?function[ \t]*\*?[ \t]*NAME[ \t]*\(",
}
_CONTAINER = {
    "zig": r"\bconst[ \t]+NAME[ \t]*=[ \t]*(?:extern[ \t]+|packed[ \t]+)?(?:struct|union|enum|opaque)\b[^{;]*\{",
    "rust": r"^[ \t]*(?:pub[ \t]+)?(?:impl(?:<[^>\n]*>)?[ \t]+(?:[\w:<>]+[ \t]+for[ \t]+)?NAME\b[^{;\n]*|mod[ \t]+NAME[ \t]*)\{",
    "ts": r"^[ \t]*(?:export[ \t]+)?(?:default[ \t]+)?class[ \t]+NAME\b[^{]*\{",
}


def _params_open(text: str, i: int) -> int:
    """`i` is at `(` or at the `<` of Rust generics; return the parameter list `(`."""
    if text[i] == "(":
        return i
    depth = 0
    while i < len(text):
        c = text[i]
        if c == "<":
            depth += 1
        elif c == ">" and text[i - 1] != "-":
            depth -= 1
        elif c == "(" and depth == 0:
            return i
        i += 1
    raise LookupError("parameter list not found")


def _body_open(text: str, i: int, lang: str) -> int:
    """First `{` after the parameter list that opens the body, not a type.

    A brace block followed on the same line by `{`, `!` or an identifier (Zig
    `error{A}!T`, `struct { ... } {`) is part of the return type.
    """
    depth = 0
    while i < len(text):
        end = _noncode_end(text, i, lang)
        if end is not None:
            i = end
            continue
        c = text[i]
        if c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
        elif c == "{" and depth == 0:
            close = match_bracket(text, i, lang)
            j = close + 1
            while j < len(text) and text[j] in " \t":
                j += 1
            if j < len(text) and (text[j] in "{!" or text[j].isalnum() or text[j] == "_"):
                i = j
                continue
            return i
        elif c == ";" and depth == 0:
            raise LookupError("declaration without a body")
        i += 1
    raise LookupError("function body not found")


def extract_fn(ref: SourceRef) -> Tuple[int, str]:
    """Return (1-based line, exact source text) of the function `ref` names."""
    text = read_source(ref.path)
    lang = ref.lang
    lo, hi = 0, len(text)
    if ref.container:
        pat = _CONTAINER[lang].replace("NAME", re.escape(ref.container))
        found = list(re.finditer(pat, text, re.M))
        if len(found) != 1:
            raise LookupError(f"{ref.key}: container `{ref.container}` found {len(found)} times")
        lo = found[0].end() - 1
        hi = match_bracket(text, lo, lang)
    pat = _DECL[lang].replace("NAME", re.escape(ref.fn))
    decls = [m for m in re.finditer(pat, text, re.M) if lo <= m.start() < hi]
    if not decls:
        raise LookupError(f"{ref.key}: function not found (model is stale)")
    if ref.occurrence is None:
        if len(decls) > 1:
            raise LookupError(f"{ref.key}: {len(decls)} definitions; set container= or occurrence=")
        m = decls[0]
    else:
        if ref.occurrence >= len(decls):
            raise LookupError(f"{ref.key}: only {len(decls)} definitions")
        m = decls[ref.occurrence]
    start = m.start()
    paren = _params_open(text, m.end() - 1)
    close = match_bracket(text, paren, lang)
    body = _body_open(text, close + 1, lang)
    end = match_bracket(text, body, lang)
    line = text.count("\n", 0, start) + 1
    return line, text[start : end + 1]


def fn_hash(ref: SourceRef) -> str:
    _, body = extract_fn(ref)
    normalized = "\n".join(l.rstrip() for l in body.strip().splitlines())
    return hashlib.sha256(normalized.encode()).hexdigest()[:16]


@dataclasses.dataclass(frozen=True)
class ConstPin:
    """A literal a model embeds, re-read from source and compared by value."""

    path: str
    pattern: str  # regex; group 1 is an integer literal or a `*` product of literals
    value: int

    def check(self) -> str:
        text = read_source(self.path)
        found = re.findall(self.pattern, text, re.M)
        if len(found) != 1:
            return f"{self.path}: constant /{self.pattern}/ matched {len(found)} times"
        got = 1
        for factor in found[0].split("*"):
            got *= int(factor.strip().replace("_", "").rstrip("n"), 0)
        if got != self.value:
            return f"{self.path}: constant /{self.pattern}/ is {got:#x}, model assumes {self.value:#x}"
        return ""


def u8_tables(ref: SourceRef, name: str = "") -> List[List[int]]:
    """Byte tables `new Uint8Array([..])` in a TS function, optionally `const name = ...`."""
    _, body = extract_fn(ref)
    prefix = rf"const\s+{re.escape(name)}\s*=\s*" if name else ""
    out = []
    for m in re.finditer(prefix + r"new\s+Uint8Array\(\s*\[([^\]]*)\]", body):
        out.append([int(x, 0) for x in m.group(1).replace("\n", " ").split(",") if x.strip()])
    return out


# ---------------------------------------------------------------------------
# SMT-LIB2 text helpers
# ---------------------------------------------------------------------------


def bv(value: int, width: int) -> str:
    """Bit-vector literal: hex when width is a multiple of 4, else decimal `(_ bvN w)`."""
    value &= (1 << width) - 1
    if width % 4 == 0:
        return "#x" + format(value, "0" + str(width // 4) + "x")
    return f"(_ bv{value} {width})"


def w(value: int) -> str:
    return bv(value, 256)


def zx(term: str, by: int) -> str:
    return term if by == 0 else f"((_ zero_extend {by}) {term})"


def conj(terms: Sequence[str]) -> str:
    if not terms:
        return "true"
    if len(terms) == 1:
        return terms[0]
    return "(and\n    " + "\n    ".join(terms) + ")"


def be_fold(byte_terms: Sequence[str], width: int) -> str:
    """`acc = (acc << 8) | byte` over the bytes, as TS `bytes32ToBigInt` writes it."""
    acc = bv(0, width)
    for b in byte_terms:
        acc = f"(bvor (bvshl {acc} {bv(8, width)}) {zx(b, width - 8)})"
    return acc


def concat(terms: Sequence[str]) -> str:
    return terms[0] if len(terms) == 1 else "(concat " + " ".join(terms) + ")"


def byte_decls(prefix: str, n: int, start: int = 0) -> str:
    return "\n".join(f"(declare-const {prefix}{i} (_ BitVec 8))" for i in range(start, n))


COMMON_DEFS = "(define-sort Word () (_ BitVec 256))"

# ---------------------------------------------------------------------------
# Theorem model
# ---------------------------------------------------------------------------


@dataclasses.dataclass
class Theorem:
    name: str
    claim: str
    logic: str
    decls: str  # declare-const / define-fun block
    hyps: List[Tuple[str, str]]  # (label, term)
    goal: str
    sources: List[SourceRef]
    notes: str = ""
    consts: List[ConstPin] = dataclasses.field(default_factory=list)
    structural_error: str = ""
    timeout: int = 0  # minimum per-query budget in seconds
    solver: str = ""  # forced solver (floating-point theorems run on z3)

    def render(self, vacuity: bool) -> str:
        status = "sat" if vacuity else "unsat"
        out: List[str] = []
        out.append(";; " + "=" * 74)
        out.append(f";; Theorem : {self.name}" + ("  [VACUITY CHECK]" if vacuity else ""))
        out.append(";; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)")
        out.append(";; Claim   :")
        for l in self.claim.strip().splitlines():
            out.append(";;   " + l)
        if self.notes:
            out.append(";; Notes   :")
            for l in self.notes.strip().splitlines():
                out.append(";;   " + l)
        if vacuity:
            out.append(";; This file asserts ONLY the hypotheses. Expected `sat`: the hypotheses")
            out.append(";; are consistent, so the companion `unsat` proof is not vacuous.")
        else:
            out.append(";; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no")
            out.append(";;           counterexample exists over the whole input space.")
        out.append(";; Modelled production source (pinned in verify/smt/model_pins.json):")
        for ref in self.sources:
            line, body = extract_fn(ref)
            out.append(f";; --- [{ref.lang}] {ref.path}:{line} ({ref.key.split('::', 1)[1]})")
            for l in body.splitlines():
                out.append(";;   | " + l.rstrip())
        out.append(";; " + "=" * 74)
        out.append("(set-info :smt-lib-version 2.6)")
        out.append(f"(set-info :status {status})")
        out.append(f"(set-logic {self.logic})")
        if "BV" in self.logic:
            out.append(COMMON_DEFS)
        out.append("")
        out.append(self.decls.strip())
        out.append("")
        if self.hyps:
            out.append(";; ---- Hypotheses")
            for label, term in self.hyps:
                out.append(f"; {label}")
                out.append(f"(assert {term})")
            out.append("")
        if not vacuity:
            out.append(";; ---- Negated claim (a model would be a counterexample)")
            out.append(f"(assert (not {self.goal}))")
        out.append("(check-sat)")
        out.append("(exit)")
        return "\n".join(out) + "\n"


THEOREMS: List[Theorem] = []


def theorem(t: Theorem) -> None:
    if any(o.name == t.name for o in THEOREMS):
        raise ValueError(f"duplicate theorem name {t.name}")
    THEOREMS.append(t)


def src(path: str, *fns: str, container: str = "") -> List[SourceRef]:
    return [SourceRef(path, f, container) for f in fns]


def guarded(build: Callable[[], Theorem], name: str) -> None:
    """Register a theorem; a builder that cannot read its source fails closed."""
    try:
        theorem(build())
    except (LookupError, OSError, ValueError) as e:
        theorem(Theorem(name, "(model could not be built)", "QF_BV", "", [], "true", [], structural_error=str(e)))


# ===========================================================================
# 1. Constant-time comparison and selection (crypto/constant_time.zig)
# ===========================================================================

CT_DEFS = f"""; ---- crypto/constant_time.zig transcribed (non-wasm branch of constantTimeEqU256)
(define-fun ctEqU64 ((a (_ BitVec 64)) (b (_ BitVec 64))) (_ BitVec 8)
  (let ((diff (bvxor a b)))
  (let ((r32 ((_ extract 31 0) (bvor diff (bvlshr diff {bv(32, 64)})))))
  (let ((r16 ((_ extract 15 0) (bvor r32 (bvlshr r32 {bv(16, 32)})))))
  (let ((r8 ((_ extract 7 0) (bvor r16 (bvlshr r16 {bv(8, 16)})))))
  (ite (= r8 #x00) #x01 #x00))))))
; borrow = (~a & b) | (~(a ^ b) & (a -% b)); return @truncate(borrow >> 63)
(define-fun ctLtU64 ((a (_ BitVec 64)) (b (_ BitVec 64))) (_ BitVec 8)
  (let ((diff (bvsub a b)) (not_a (bvnot a)))
  (let ((term1 (bvand not_a b)) (term2 (bvand (bvnot (bvxor a b)) diff)))
  ((_ extract 7 0) (bvlshr (bvor term1 term2) {bv(63, 64)})))))
; 1 - constantTimeLtU64(b, a)   (u8 subtraction; Zig traps if it underflows)
(define-fun ctLteU64 ((a (_ BitVec 64)) (b (_ BitVec 64))) (_ BitVec 8)
  (bvsub #x01 (ctLtU64 b a)))
(define-fun ctEqU128 ((a (_ BitVec 128)) (b (_ BitVec 128))) (_ BitVec 8)
  (let ((diff (bvxor a b)))
  (let ((folded ((_ extract 63 0) (bvor diff (bvlshr diff {bv(64, 128)})))))
  (let ((r32 ((_ extract 31 0) (bvor folded (bvlshr folded {bv(32, 64)})))))
  (let ((r16 ((_ extract 15 0) (bvor r32 (bvlshr r32 {bv(16, 32)})))))
  (let ((r8 ((_ extract 7 0) (bvor r16 (bvlshr r16 {bv(8, 16)})))))
  (ite (= r8 #x00) #x01 #x00)))))))
(define-fun ctLtU128 ((a (_ BitVec 128)) (b (_ BitVec 128))) (_ BitVec 8)
  (let ((a_hi ((_ extract 63 0) (bvlshr a {bv(64, 128)}))) (a_lo ((_ extract 63 0) a))
        (b_hi ((_ extract 63 0) (bvlshr b {bv(64, 128)}))) (b_lo ((_ extract 63 0) b)))
  (bvor (ctLtU64 a_hi b_hi) (bvand (ctEqU64 a_hi b_hi) (ctLtU64 a_lo b_lo)))))
(define-fun ctLteU128 ((a (_ BitVec 128)) (b (_ BitVec 128))) (_ BitVec 8)
  (let ((a_hi ((_ extract 63 0) (bvlshr a {bv(64, 128)}))) (a_lo ((_ extract 63 0) a))
        (b_hi ((_ extract 63 0) (bvlshr b {bv(64, 128)}))) (b_lo ((_ extract 63 0) b)))
  (bvor (ctLtU64 a_hi b_hi) (bvand (ctEqU64 a_hi b_hi) (ctLteU64 a_lo b_lo)))))
(define-fun ctEqU256 ((a Word) (b Word)) (_ BitVec 8)
  (let ((diff (bvxor a b)))
  (let ((folded (bvor (bvor (bvor ((_ extract 63 0) diff) ((_ extract 63 0) (bvlshr diff {w(64)})))
                            ((_ extract 63 0) (bvlshr diff {w(128)})))
                      ((_ extract 63 0) (bvlshr diff {w(192)})))))
  (let ((r32 ((_ extract 31 0) (bvor folded (bvlshr folded {bv(32, 64)})))))
  (let ((r16 ((_ extract 15 0) (bvor r32 (bvlshr r32 {bv(16, 32)})))))
  (let ((r8 ((_ extract 7 0) (bvor r16 (bvlshr r16 {bv(8, 16)})))))
  (ite (= r8 #x00) #x01 #x00)))))))
(define-fun ctLteU256 ((a Word) (b Word)) (_ BitVec 8)
  (let ((a_hi ((_ extract 127 0) (bvlshr a {w(128)}))) (a_lo ((_ extract 127 0) a))
        (b_hi ((_ extract 127 0) (bvlshr b {w(128)}))) (b_lo ((_ extract 127 0) b)))
  (bvor (ctLtU128 a_hi b_hi) (bvand (ctEqU128 a_hi b_hi) (ctLteU128 a_lo b_lo)))))
(define-fun ctLtU256 ((a Word) (b Word)) (_ BitVec 8) (bvsub #x01 (ctLteU256 b a)))
(define-fun ctGteU256 ((a Word) (b Word)) (_ BitVec 8) (ctLteU256 b a))
(define-fun ctGtU256 ((a Word) (b Word)) (_ BitVec 8) (ctLtU256 b a))
(define-fun ctIsZeroU256 ((a Word)) (_ BitVec 8) (ctEqU256 a {w(0)}))
(define-fun ctMask ((c (_ BitVec 8))) Word (bvsub {w(0)} ((_ zero_extend 248) c)))
(define-fun ctSelectU256 ((c (_ BitVec 8)) (x Word) (y Word)) Word
  (bvor (bvand x (ctMask c)) (bvand y (bvnot (ctMask c)))))"""

CT_CMP_FNS = [
    "constantTimeEqU64",
    "constantTimeLtU64",
    "constantTimeLteU64",
    "constantTimeEqU128",
    "constantTimeLtU128",
    "constantTimeLteU128",
    "constantTimeEqU256",
    "constantTimeLteU256",
    "constantTimeLtU256",
    "constantTimeGteU256",
    "constantTimeGtU256",
    "constantTimeIsZeroU256",
]


def b01(term: str) -> str:
    return f"(ite {term} #x01 #x00)"


theorem(
    Theorem(
        name="ct_lt_u64_borrow_equiv",
        claim="""For ALL u64 a, b: the BearSSL-style borrow formula of constantTimeLtU64 returns
exactly 1 when a < b and 0 otherwise, constantTimeLteU64 returns exactly [a <= b],
and the operand of its u8 subtraction `1 - constantTimeLtU64(b, a)` is at most 1,
so the subtraction can never trap.""",
        logic="QF_BV",
        decls="(declare-const a (_ BitVec 64))\n(declare-const b (_ BitVec 64))\n" + CT_DEFS,
        hyps=[],
        goal=conj(
            [
                f"(= (ctLtU64 a b) {b01('(bvult a b)')})",
                f"(= (ctLteU64 a b) {b01('(bvule a b)')})",
                "(bvule (ctLtU64 b a) #x01)",
            ]
        ),
        sources=src(CT, "constantTimeLtU64", "constantTimeLteU64"),
    )
)

theorem(
    Theorem(
        name="ct_eq_fold_equiv",
        claim="""For ALL u64, u128 and u256 pairs: the XOR-and-OR-fold equality tests
constantTimeEqU64, constantTimeEqU128 and (non-wasm) constantTimeEqU256 return exactly
1 when the operands are equal and 0 otherwise, and constantTimeIsZeroU256(x) = [x == 0].
Every truncation in the fold keeps every difference bit.""",
        logic="QF_BV",
        decls="""(declare-const a64 (_ BitVec 64))
(declare-const b64 (_ BitVec 64))
(declare-const a128 (_ BitVec 128))
(declare-const b128 (_ BitVec 128))
(declare-const a256 Word)
(declare-const b256 Word)
"""
        + CT_DEFS,
        hyps=[],
        goal=conj(
            [
                f"(= (ctEqU64 a64 b64) {b01('(= a64 b64)')})",
                f"(= (ctEqU128 a128 b128) {b01('(= a128 b128)')})",
                f"(= (ctEqU256 a256 b256) {b01('(= a256 b256)')})",
                f"(= (ctIsZeroU256 a256) {b01('(= a256 ' + w(0) + ')')})",
            ]
        ),
        sources=src(CT, "constantTimeEqU64", "constantTimeEqU128", "constantTimeEqU256", "constantTimeIsZeroU256"),
        notes="""On wasm32/wasm64 constantTimeEqU256 instead compares big-endian bytes with
constantTimeEqBytes; that branch is pinned with the function but not modelled.""",
    )
)

theorem(
    Theorem(
        name="ct_lt_lte_u128_equiv",
        claim="""For ALL u128 a, b: constantTimeLtU128 (hi/lo split over the u64 primitives)
returns exactly [a < b] and constantTimeLteU128 returns exactly [a <= b].""",
        logic="QF_BV",
        decls="(declare-const a (_ BitVec 128))\n(declare-const b (_ BitVec 128))\n" + CT_DEFS,
        hyps=[],
        goal=conj(
            [
                f"(= (ctLtU128 a b) {b01('(bvult a b)')})",
                f"(= (ctLteU128 a b) {b01('(bvule a b)')})",
            ]
        ),
        sources=src(CT, *CT_CMP_FNS[:6]),
    )
)

theorem(
    Theorem(
        name="ct_u256_compare_chain_equiv",
        claim="""For ALL u256 a, b: the full constant-time comparison stack used by secp256k1
(constantTimeLteU256 over the u128 and u64 helpers, and LtU256 / GteU256 / GtU256
derived from it) returns exactly the unsigned comparison as 0/1. Every u8
subtraction `1 - x` in the stack receives x <= 1, so none can trap.""",
        logic="QF_BV",
        decls="(declare-const a Word)\n(declare-const b Word)\n" + CT_DEFS,
        hyps=[],
        goal=conj(
            [
                f"(= (ctLteU256 a b) {b01('(bvule a b)')})",
                f"(= (ctLtU256 a b) {b01('(bvult a b)')})",
                f"(= (ctGteU256 a b) {b01('(bvuge a b)')})",
                f"(= (ctGtU256 a b) {b01('(bvugt a b)')})",
                "(bvule (ctLteU256 b a) #x01)",
            ]
        ),
        sources=src(CT, *CT_CMP_FNS),
        timeout=120,
    )
)

theorem(
    Theorem(
        name="ct_select_add_sub_swap_masks",
        claim="""For ALL u256 x, y and conditions c in {0, 1} (the only values the comparison
helpers return, by ct_u256_compare_chain_equiv): the mask `0 -% c` is all-ones or
all-zeros, so constantTimeSelectU256(c, x, y) = (c == 1 ? x : y),
constantTimeAddU256(c, x, y) = x +% (c == 1 ? y : 0),
constantTimeSubU256(c, x, y) = x -% (c == 1 ? y : 0), and constantTimeSwapU256
exchanges x and y exactly when c == 1.""",
        logic="QF_BV",
        decls="""(declare-const c (_ BitVec 8))
(declare-const x Word)
(declare-const y Word)
"""
        + CT_DEFS
        + """
; constantTimeAddU256 / SubU256: masked_b = b & (0 -% condition)
(define-fun ctAdd () Word (bvadd x (bvand y (ctMask c))))
(define-fun ctSub () Word (bvsub x (bvand y (ctMask c))))
; constantTimeSwapU256: diff = (a ^ b) & mask; a ^= diff; b ^= diff
(define-fun swapDiff () Word (bvand (bvxor x y) (ctMask c)))
(define-fun swappedA () Word (bvxor x swapDiff))
(define-fun swappedB () Word (bvxor y swapDiff))""",
        hyps=[("condition is a comparison result: c in {0, 1}", "(or (= c #x00) (= c #x01))")],
        goal=conj(
            [
                "(= (ctSelectU256 c x y) (ite (= c #x01) x y))",
                f"(= ctAdd (ite (= c #x01) (bvadd x y) x))",
                f"(= ctSub (ite (= c #x01) (bvsub x y) x))",
                "(= swappedA (ite (= c #x01) y x))",
                "(= swappedB (ite (= c #x01) x y))",
            ]
        ),
        sources=src(CT, "constantTimeSelectU256", "constantTimeAddU256", "constantTimeSubU256", "constantTimeSwapU256"),
    )
)

# ===========================================================================
# 2. secp256k1 signatures: range checks, EIP-2 low-s, recovery id (Zig + TS)
# ===========================================================================

K1_CONSTS = [
    ConstPin(SECP, r"^pub const SECP256K1_N: u256 = (0x[0-9A-Fa-f]+);", N_K1),
    ConstPin(TS_K1_CONST, r"^export const CURVE_ORDER =\s*(0x[0-9a-fA-F]+n);", N_K1),
]
P256_CONSTS = [ConstPin(TS_P256_CONST, r"^export const CURVE_ORDER =\s*(0x[0-9a-fA-F]+n);", N_P256)]

VALIDATE_SIG_DEFS = f"""(define-fun N () Word {w(N_K1)})
; secp256k1.zig validateSignature: OR of the constant-time range flags
(define-fun validateSignature ((r Word) (s Word) (enforce Bool)) Bool
  (let ((r_is_zero (ctIsZeroU256 r)) (r_gte_n (ctGteU256 r N))
        (s_is_zero (ctIsZeroU256 s)) (s_gte_n (ctGteU256 s N))
        (half_n (bvlshr N {w(1)})))
  (let ((s_gt_half_n (ctLtU256 half_n s)))
  (= (bvor (bvor (bvor (bvor r_is_zero r_gte_n) s_is_zero) s_gte_n) (ite enforce s_gt_half_n #x00)) #x00))))"""

theorem(
    Theorem(
        name="secp256k1_validate_signature_ct_equiv",
        claim="""For ALL 32-byte big-endian r and s:
  (1) Zig std.mem.readInt(u256, .big) and TS bytes32ToBigInt (acc << 8n | byte) read the
      same integers;
  (2) Zig validateSignature(r, s, enforce_low_s = true) (unauditedValidateSignature,
      recoverPubkey) == TS isValidSignature's r/s checks
      (r != 0, r < n, s != 0, s < n, s <= n / 2n);
  (3) validateSignature(r, s, false) (recoverPubkeyAllowHighS) == 1 <= r, s <= n - 1;
  (4) Zig `SECP256K1_N >> 1` == TS `CURVE_ORDER / 2n` == (n - 1) / 2.""",
        logic="QF_BV",
        decls=byte_decls("r", 32) + "\n" + byte_decls("s", 32) + "\n" + CT_DEFS + "\n" + VALIDATE_SIG_DEFS + f"""
(define-fun rZig () Word {concat([f"r{i}" for i in range(32)])})
(define-fun sZig () Word {concat([f"s{i}" for i in range(32)])})
(define-fun rTs () Word {be_fold([f"r{i}" for i in range(32)], 256)})
(define-fun sTs () Word {be_fold([f"s{i}" for i in range(32)], 256)})
; isValidSignature.js: r === 0n || r >= CURVE_ORDER, s === 0n || s >= CURVE_ORDER, s > CURVE_ORDER / 2n
(define-fun tsValidRS () Bool
  (and (not (= rTs {w(0)})) (bvult rTs N) (not (= sTs {w(0)})) (bvult sTs N)
       (not (bvugt sTs (bvudiv N {w(2)})))))
(define-fun inRange ((x Word)) Bool (and (bvuge x {w(1)}) (bvult x N)))""",
        hyps=[],
        goal=conj(
            [
                "(= rZig rTs)",
                "(= sZig sTs)",
                "(= (validateSignature rZig sZig true) tsValidRS)",
                "(= (validateSignature rZig sZig false) (and (inRange rZig) (inRange sZig)))",
                f"(= (bvlshr N {w(1)}) (bvudiv N {w(2)}))",
                f"(= (bvlshr N {w(1)}) {w((N_K1 - 1) // 2)})",
            ]
        ),
        sources=src(SECP, "unauditedValidateSignature", "validateSignature")
        + src(CT, "constantTimeIsZeroU256", "constantTimeGteU256", "constantTimeLtU256")
        + src(TS_K1_VALID, "bytes32ToBigInt", "isValidSignature"),
        consts=K1_CONSTS,
        timeout=180,
    )
)

theorem(
    Theorem(
        name="secp256k1_eip2_low_s_unique",
        claim="""For ALL s that recoverPubkeyAllowHighS accepts (1 <= s <= n - 1) with the real
secp256k1 group order n (odd): t = n - s is also in [1, n - 1], EXACTLY ONE of s and t
is <= n >> 1 (the EIP-2 bound recoverPubkey enforces), s != t, and n - t = s, so
s -> n - s is an involution that maps every high-s signature to the unique low-s one.""",
        logic="QF_BV",
        decls=f"""(declare-const s Word)
(define-fun N () Word {w(N_K1)})
(define-fun half () Word (bvlshr N {w(1)}))
(define-fun t () Word (bvsub N s))""",
        hyps=[("validateSignature range check: 1 <= s and s < n", f"(and (bvuge s {w(1)}) (bvult s N))")],
        goal=conj(
            [
                f"(and (bvuge t {w(1)}) (bvult t N))",
                "(xor (bvule s half) (bvule t half))",
                "(not (= s t))",
                "(= (bvsub N t) s)",
            ]
        ),
        sources=src(SECP, "validateSignature", "recoverPubkey", "recoverPubkeyAllowHighS"),
        consts=K1_CONSTS[:1],
    )
)

theorem(
    Theorem(
        name="secp256k1_recovery_id_mapping",
        claim="""For ALL u8 v: recoverPubkeyWithOptions accepts v exactly when TS isValidSignature's
v check accepts it (v in {0, 1, 27, 28}); for every accepted v the recovery id is in
{0, 1} (27 -> 0 and 28 -> 1, the same ids as 0 and 1, so the legacy and yParity forms of
one signature recover the same key).""",
        logic="QF_BV",
        decls="""(declare-const v (_ BitVec 8))
; if (v >= 27 and v <= 28) recoveryId = v - 27 else if (v <= 1) recoveryId = v else error
(define-fun legacy () Bool (and (bvuge v #x1b) (bvule v #x1c)))
(define-fun zigAccepts () Bool (or legacy (bvule v #x01)))
(define-fun recoveryId () (_ BitVec 8) (ite legacy (bvsub v #x1b) v))
; isValidSignature.js: v !== 0 && v !== 1 && v !== 27 && v !== 28 -> false
(define-fun tsAccepts () Bool (or (= v #x00) (= v #x01) (= v #x1b) (= v #x1c)))""",
        hyps=[],
        goal=conj(
            [
                "(= zigAccepts tsAccepts)",
                "(=> zigAccepts (bvule recoveryId #x01))",
                "(=> zigAccepts (= recoveryId (ite legacy (bvxor (bvand v #x01) #x01) v)))",
            ]
        ),
        sources=src(SECP, "recoverPubkeyWithOptions") + src(TS_K1_VALID, "isValidSignature"),
    )
)


def _sig_canonical_theorem() -> Theorem:
    canon = SourceRef(TS_SIG_CANON, "isCanonical")
    k1 = u8_tables(canon, "SECP256K1_N_DIV_2")
    p256 = u8_tables(canon, "P256_N_DIV_2")
    if len(k1) != 1 or len(p256) != 1 or len(k1[0]) != 32 or len(p256[0]) != 32:
        raise LookupError(f"{canon.key}: expected two 32-byte threshold tables")

    def lex_le(table: List[int]) -> str:
        # for i in 0..32: if (s[i] < t[i]) return true; if (s[i] > t[i]) return false; ... return true
        out = "true"
        for i in reversed(range(32)):
            t = bv(table[i], 8)
            out = f"(ite (bvult s{i} {t}) true (ite (bvugt s{i} {t}) false {out}))"
        return out

    return Theorem(
        name="ts_signature_is_canonical_equiv",
        claim="""For ALL 32-byte s: TS Signature.isCanonical's byte-by-byte comparison against its
hard-coded threshold tables decides exactly s <= floor(n / 2) for the curve:
  secp256k1: tsCanonical(s) == !(SECP256K1_N >> 1 < s), Zig validateSignature's
             s_gt_half_n test, with the real secp256k1 n;
  P-256:     tsCanonical(s) == s <= floor(n_P256 / 2).
The tables are parsed from the pinned source, so a wrong table byte is a counterexample.""",
        logic="QF_BV",
        decls=byte_decls("s", 32)
        + f"""
(define-fun sWord () Word {concat([f"s{i}" for i in range(32)])})
(define-fun tsCanonicalK1 () Bool {lex_le(k1[0])})
(define-fun tsCanonicalP256 () Bool {lex_le(p256[0])})""",
        hyps=[],
        goal=conj(
            [
                f"(= tsCanonicalK1 (not (bvult (bvlshr {w(N_K1)} {w(1)}) sWord)))",
                f"(= tsCanonicalP256 (bvule sWord (bvudiv {w(N_P256)} {w(2)})))",
            ]
        ),
        sources=[canon, SourceRef(SECP, "validateSignature")],
        consts=K1_CONSTS + P256_CONSTS,
        notes="""Found a real bug: the P-256 table was 0x7fffffff000000007fff...fc632551, not
floor(n / 2) = 0x7fffffff800000007fff...7e3192a8, so isCanonical rejected valid low-s
P-256 signatures and normalize turned them into high-s ones. Fixed in isCanonical.js
(regression test isCanonical.test.ts).""",
    )


guarded(_sig_canonical_theorem, "ts_signature_is_canonical_equiv")


def _sig_normalize_theorem() -> Theorem:
    norm = SourceRef(TS_SIG_NORM, "normalize")
    tables = u8_tables(norm)
    if len(tables) != 2 or any(len(t) != 32 for t in tables):
        raise LookupError(f"{norm.key}: expected two 32-byte curve order tables")
    defs = []
    for tag, table in (("K1", tables[0]), ("P", tables[1])):
        defs.append(f"(define-fun order{tag} () Word {concat([bv(b, 8) for b in table])})")
        borrow = bv(0, 16)
        outs = [""] * 32
        # for (i = 31; i >= 0; i--): diff = order[i] - s[i] - borrow; out[i] = diff & 0xff; borrow = diff < 0
        for i in reversed(range(32)):
            diff = f"d{tag}{i}"
            defs.append(
                f"(define-fun {diff} () (_ BitVec 16) (bvsub (bvsub {bv(table[i], 16)} {zx(f's{i}', 8)}) {borrow}))"
            )
            outs[i] = f"((_ extract 7 0) {diff})"
            borrow = f"(ite (bvslt {diff} {bv(0, 16)}) {bv(1, 16)} {bv(0, 16)})"
        defs.append(f"(define-fun out{tag} () Word {concat(outs)})")
        defs.append(f"(define-fun borrowOut{tag} () Bool (= {borrow} {bv(1, 16)}))")
    return Theorem(
        name="ts_signature_normalize_sub_equiv",
        claim="""For ALL 32-byte s: TS Signature.normalize's byte-wise borrow subtraction
(diff = order[i] - s[i] - borrow; out[i] = diff & 0xff; borrow = diff < 0) computes
exactly the 256-bit n - s for both curve-order tables, which equal the real secp256k1
and P-256 orders, and the final borrow is set iff s > n. Hence for every in-range
high-s value (n >> 1 < s < n) the result is in [1, n >> 1]: canonical and nonzero.""",
        logic="QF_BV",
        decls=byte_decls("s", 32)
        + f"""
(define-fun sWord () Word {concat([f"s{i}" for i in range(32)])})
"""
        + "\n".join(defs),
        hyps=[],
        goal=conj(
            [
                f"(= orderK1 {w(N_K1)})",
                f"(= orderP {w(N_P256)})",
                "(= outK1 (bvsub orderK1 sWord))",
                "(= outP (bvsub orderP sWord))",
                "(= borrowOutK1 (bvugt sWord orderK1))",
                "(= borrowOutP (bvugt sWord orderP))",
                f"(=> (and (bvult (bvlshr orderK1 {w(1)}) sWord) (bvult sWord orderK1)) "
                f"(and (bvuge outK1 {w(1)}) (bvule outK1 (bvlshr orderK1 {w(1)}))))",
                f"(=> (and (bvult (bvlshr orderP {w(1)}) sWord) (bvult sWord orderP)) "
                f"(and (bvuge outP {w(1)}) (bvule outP (bvlshr orderP {w(1)}))))",
            ]
        ),
        sources=[norm],
        consts=K1_CONSTS + P256_CONSTS,
        notes="""JS `diff & 0xff` takes the low 8 bits of the int32 two's complement of diff in
[-256, 255]; the 16-bit two's-complement model has the same low byte.""",
    )


guarded(_sig_normalize_theorem, "ts_signature_normalize_sub_equiv")

theorem(
    Theorem(
        name="ts_signature_normalize_v_flip",
        claim="""For ALL non-negative safe-integer v (v <= 2^53 - 1), TS Signature.normalize's v update
flips the y-parity and keeps everything else:
  yParity form v in {0, 1}:      v' = 1 - v;
  legacy v in {27, 28}:          v' = 55 - v;
  EIP-155 v = 2*chainId + 35 + p: v' = 2*chainId + 35 + (1 - p) (same chain id);
  any other v:                   unchanged;
and v' <= 2^53, so the new value is an exactly representable JS number.""",
        logic="QF_BV",
        decls=f"""(declare-const v (_ BitVec 64))
; if (v === 0 || v === 1) v = 1 - v
; else if (v === 27 || v === 28) v = v === 27 ? 28 : 27
; else if (v >= 35) v = v % 2 === 0 ? v - 1 : v + 1
(define-fun vNew () (_ BitVec 64)
  (ite (or (= v {bv(0, 64)}) (= v {bv(1, 64)})) (bvsub {bv(1, 64)} v)
  (ite (or (= v {bv(27, 64)}) (= v {bv(28, 64)})) (ite (= v {bv(27, 64)}) {bv(28, 64)} {bv(27, 64)})
  (ite (bvuge v {bv(35, 64)})
       (ite (= (bvurem v {bv(2, 64)}) {bv(0, 64)}) (bvsub v {bv(1, 64)}) (bvadd v {bv(1, 64)}))
       v))))
(define-fun eip155 ((x (_ BitVec 64))) Bool (bvuge x {bv(35, 64)}))
(define-fun chainId ((x (_ BitVec 64))) (_ BitVec 64) (bvudiv (bvsub x {bv(35, 64)}) {bv(2, 64)}))
(define-fun parity ((x (_ BitVec 64))) (_ BitVec 64) (bvurem (bvsub x {bv(35, 64)}) {bv(2, 64)}))""",
        hyps=[("v is a non-negative safe integer", f"(bvule v {bv(2**53 - 1, 64)})")],
        goal=conj(
            [
                f"(=> (bvule v {bv(1, 64)}) (= vNew (bvsub {bv(1, 64)} v)))",
                f"(=> (or (= v {bv(27, 64)}) (= v {bv(28, 64)})) (= vNew (bvsub {bv(55, 64)} v)))",
                "(=> (eip155 v) (and (eip155 vNew) (= (chainId vNew) (chainId v))"
                f" (= (parity vNew) (bvsub {bv(1, 64)} (parity v)))))",
                f"(=> (and (bvuge v {bv(2, 64)}) (bvule v {bv(34, 64)}) (not (= v {bv(27, 64)})) (not (= v {bv(28, 64)}))) (= vNew v))",
                f"(bvule vNew {bv(2**53, 64)})",
            ]
        ),
        sources=src(TS_SIG_NORM, "normalize"),
    )
)

# ===========================================================================
# 3. secp256k1 modular arithmetic (addmod / submod / ctMulmod)
# ===========================================================================

ADDMOD_CORE = """; secp256k1.zig addmod / submod after `a % m`, `b % m` (x = a_mod, y = b_mod).
; constantTimeGteU256 / constantTimeSelectU256 are replaced by bvuge / ite; the
; ct_u256_compare_chain_equiv and ct_select_add_sub_swap_masks theorems prove them equal.
(define-fun m_minus_b () Word (bvsub m y))
(define-fun addmodR () Word (ite (bvuge x m_minus_b) (bvsub x m_minus_b) (bvadd x y)))
(define-fun submodR () Word (ite (bvuge x y) (bvsub x y) (bvsub m (bvsub y x))))
(define-fun wide ((v Word)) (_ BitVec 258) ((_ zero_extend 2) v))"""

ADDMOD_CORE_128 = (
    ADDMOD_CORE.replace("Word", "W128").replace("(_ BitVec 258) ((_ zero_extend 2) v)", "(_ BitVec 130) ((_ zero_extend 2) v)")
)
MOD_HYPS_128 = [
    ("addmod early return: m != 0", f"(not (= m {bv(0, 128)}))"),
    ("a_mod = a % m < m", "(bvult x m)"),
    ("b_mod = b % m < m", "(bvult y m)"),
]
MOD_HYPS = [
    ("addmod/submod early return: m != 0", f"(not (= m {w(0)}))"),
    ("a_mod = a % m < m", "(bvult x m)"),
    ("b_mod = b % m < m", "(bvult y m)"),
]
MOD_NOTES = """Compositional model: the constant-time helpers are proven equal to plain comparison and
selection by ct_u256_compare_chain_equiv and ct_select_add_sub_swap_masks. The `%`
reductions are the hypotheses x < m, y < m; secp256k1_mod_ops_full_w8 checks the
functions including `%` at reduced width."""

theorem(
    Theorem(
        name="secp256k1_addmod_core_w128",
        claim="""At 128-bit width (z3 4.8.12 does not close the 256-bit query in 10 minutes; the
select-and-subtract algorithm is width-generic, and secp256k1_submod_core runs at 256),
for ALL modulus m != 0 and reduced operands x = a % m, y = b % m (x, y < m):
`m - b_mod` never underflows and addmod returns r < m with x + y = r + m on the reduced
branch (x >= m - y) and x + y = r on the summed branch, over 258 bits, i.e. exactly (a + b) mod m, including the equality case x + y == m -> 0.""",
        logic="QF_BV",
        decls="(define-sort W128 () (_ BitVec 128))\n(declare-const x W128)\n(declare-const y W128)\n(declare-const m W128)\n" + ADDMOD_CORE_128,
        hyps=MOD_HYPS_128,
        goal=conj(
            [
                "(bvule y m)",
                "(bvult addmodR m)",
                "(ite (bvuge x m_minus_b) (= (bvadd (wide x) (wide y)) (bvadd (wide addmodR) (wide m))) (= (bvadd (wide x) (wide y)) (wide addmodR)))",
            ]
        ),
        sources=src(SECP, "addmod") + src(CT, "constantTimeGteU256", "constantTimeSelectU256"),
        notes=MOD_NOTES,
        timeout=300,
    )
)

theorem(
    Theorem(
        name="secp256k1_submod_core",
        claim="""For ALL u256 modulus m != 0 and reduced operands x = a % m, y = b % m (x, y < m):
submod returns r < m with r + y = x on the direct branch (x >= y) and r + y = x + m on the
wrapped branch, over 258 bits, i.e. exactly
(a - b) mod m.""",
        logic="QF_BV",
        decls="(declare-const x Word)\n(declare-const y Word)\n(declare-const m Word)\n" + ADDMOD_CORE,
        hyps=MOD_HYPS,
        goal=conj(
            [
                "(bvult submodR m)",
                "(ite (bvuge x y) (= (bvadd (wide submodR) (wide y)) (wide x)) (= (bvadd (wide submodR) (wide y)) (bvadd (wide x) (wide m))))",
            ]
        ),
        sources=src(SECP, "submod") + src(CT, "constantTimeGteU256", "constantTimeSelectU256"),
        notes=MOD_NOTES,
        timeout=300,
    )
)


def mod_ops_w(width: int) -> str:
    """addmod / submod / ctMulmod with their `%` reductions at `width` bits.

    The constant-time Gte/Select helpers are replaced by plain comparisons and `ite`,
    which ct_u256_compare_chain_equiv and ct_select_add_sub_swap_masks prove equal.
    """
    z = bv(0, width)
    return f"""(define-fun addmodW ((a (_ BitVec {width})) (b (_ BitVec {width})) (m (_ BitVec {width}))) (_ BitVec {width})
  (ite (= m {z}) {z}
  (let ((a_mod (bvurem a m)) (b_mod (bvurem b m)))
  (let ((m_minus_b (bvsub m b_mod)))
  (ite (bvuge a_mod m_minus_b) (bvsub a_mod m_minus_b) (bvadd a_mod b_mod))))))
(define-fun submodW ((a (_ BitVec {width})) (b (_ BitVec {width})) (m (_ BitVec {width}))) (_ BitVec {width})
  (ite (= m {z}) {z}
  (let ((a_mod (bvurem a m)) (b_mod (bvurem b m)))
  (ite (bvuge a_mod b_mod) (bvsub a_mod b_mod) (bvsub m (bvsub b_mod a_mod))))))"""


W16 = 8  # reduced width for the `%`-exact model
theorem(
    Theorem(
        name="secp256k1_mod_ops_full_w8",
        claim="""At 8-bit width, for ALL a, b, m including m = 0: addmod and submod, with their
`m == 0` early return and both `%` reductions, equal the exact modular results
(a + b) mod m and (a - b) mod m (computed without wrap in 17/18 bits), return 0 for
m = 0, and execute `%` only with a nonzero divisor.""",
        logic="QF_BV",
        decls=f"""(declare-const a (_ BitVec {W16}))
(declare-const b (_ BitVec {W16}))
(declare-const m (_ BitVec {W16}))
"""
        + mod_ops_w(W16)
        + f"""
(define-fun specAdd () (_ BitVec {W16})
  ((_ extract {W16 - 1} 0) (bvurem (bvadd ((_ zero_extend 1) a) ((_ zero_extend 1) b)) ((_ zero_extend 1) m))))
(define-fun specSub () (_ BitVec {W16})
  ((_ extract {W16 - 1} 0) (bvurem (bvsub (bvadd ((_ zero_extend 2) (bvurem a m)) ((_ zero_extend 2) m)) ((_ zero_extend 2) (bvurem b m))) ((_ zero_extend 2) m))))""",
        hyps=[],
        goal=conj(
            [
                f"(=> (not (= m {bv(0, W16)})) (= (addmodW a b m) specAdd))",
                f"(=> (not (= m {bv(0, W16)})) (= (submodW a b m) specSub))",
                f"(=> (= m {bv(0, W16)}) (and (= (addmodW a b m) {bv(0, W16)}) (= (submodW a b m) {bv(0, W16)})))",
            ]
        ),
        # The symbolic remainder query can exceed 120s on CI with Z3.
        timeout=300,
        sources=src(SECP, "addmod", "submod"),
        notes="""Reduced-width model: the algorithm is width-generic; 256-bit `%` with a symbolic
divisor is not solver-feasible. Found a real bug: submod had no `m == 0` return and
computed `a % 0` (division-by-zero panic); fixed to return 0 like addmod and mulmod
(regression test "submod with modulus 0 returns 0 like addmod and mulmod").""",
    )
)

theorem(
    Theorem(
        name="secp256k1_ct_mulmod_step_invariant_w128",
        claim="""At 128-bit width (z3 4.8.12 does not close the 256-bit query in 10 minutes; the loop
body is width-generic), for ALL m != 0 and loop state result, multiplicand < m: one iteration of the
ctMulmod double-and-add loop (bit = multiplier & 1; candidate = addmod(result,
multiplicand, m); result = select(bit, candidate, result); multiplicand =
addmod(multiplicand, multiplicand, m)) keeps result < m and multiplicand < m, and
  result'       = result + bit * multiplicand - k * m,  k in {0, 1},
  multiplicand' = 2 * multiplicand - j * m,              j in {0, 1}
exactly over 130 bits. By induction over the 256 fixed iterations, result = a * b mod m.""",
        logic="QF_BV",
        decls=f"""(define-sort W128 () (_ BitVec 128))
(declare-const m W128)
(declare-const res W128)
(declare-const mc W128)
(declare-const multiplier W128)
; addmod on reduced operands, constant-time helpers as bvuge / ite (see secp256k1_addmod_core)
(define-fun addmodCore ((x W128) (y W128)) W128
  (let ((m_minus_b (bvsub m y))) (ite (bvuge x m_minus_b) (bvsub x m_minus_b) (bvadd x y))))
; const bit: u8 = @truncate(multiplier & 1); result = select(bit, candidate, result)
(define-fun bitSet () Bool (= ((_ extract 0 0) multiplier) #b1))
(define-fun res2 () W128 (ite bitSet (addmodCore res mc) res))
(define-fun mc2 () W128 (addmodCore mc mc))
(define-fun wide ((v W128)) (_ BitVec 130) ((_ zero_extend 2) v))
(define-fun added () (_ BitVec 130) (ite bitSet (bvadd (wide res) (wide mc)) (wide res)))""",
        hyps=[
            ("ctMulmod requires m > 0", f"(not (= m {bv(0, 128)}))"),
            ("loop invariant: result < m", "(bvult res m)"),
            ("loop invariant: multiplicand < m", "(bvult mc m)"),
        ],
        goal=conj(
            [
                "(bvult res2 m)",
                "(bvult mc2 m)",
                "(ite (and bitSet (bvuge res (bvsub m mc))) (= (bvadd (wide res2) (wide m)) added) (= (wide res2) added))",
                "(ite (bvuge mc (bvsub m mc)) (= (bvadd (wide mc2) (wide m)) (bvadd (wide mc) (wide mc))) (= (wide mc2) (bvadd (wide mc) (wide mc))))",
            ]
        ),
        sources=src(SECP, "ctMulmod", "addmod") + src(CT, "constantTimeGteU256", "constantTimeSelectU256"),
        notes="""addmod's `a % m` returns its operand unchanged here because both operands are
already reduced (x < m implies x % m = x); the constant-time helpers are replaced by the
plain operations the ct_* theorems prove equal. secp256k1_ct_mulmod_full_w6 runs the
whole loop with every `%` at reduced width.""",
        timeout=180,
    )
)

W8 = 6  # reduced width (and iteration count) for the full ctMulmod model


def _ct_mulmod_w8() -> str:
    lines = [mod_ops_w(W8)]
    lines.append(f"(define-fun r0 () (_ BitVec {W8}) {bv(0, W8)})")
    lines.append(f"(define-fun mc0 () (_ BitVec {W8}) (bvurem a m))")
    lines.append(f"(define-fun mp0 () (_ BitVec {W8}) (bvurem b m))")
    for i in range(W8):
        lines.append(
            f"(define-fun r{i + 1} () (_ BitVec {W8}) (ite (= ((_ extract 0 0) mp{i}) #b1) (addmodW r{i} mc{i} m) r{i}))"
        )
        lines.append(f"(define-fun mc{i + 1} () (_ BitVec {W8}) (addmodW mc{i} mc{i} m))")
        lines.append(f"(define-fun mp{i + 1} () (_ BitVec {W8}) (bvlshr mp{i} {bv(1, W8)}))")
    return "\n".join(lines)


theorem(
    Theorem(
        name="secp256k1_ct_mulmod_full_w6",
        claim="""At 6-bit width with 6 fixed iterations (the loop count equals the operand width, as
256 does at u256), for ALL a, b and m > 0: the generic ctMulmod double-and-add loop over
addmod (including every `%`) returns exactly (a * b) mod m computed in 12 bits.""",
        logic="QF_BV",
        decls=f"(declare-const a (_ BitVec {W8}))\n(declare-const b (_ BitVec {W8}))\n(declare-const m (_ BitVec {W8}))\n"
        + _ct_mulmod_w8(),
        hyps=[("ctMulmod requires m > 0", f"(not (= m {bv(0, W8)}))")],
        goal=f"(= r{W8} ((_ extract {W8 - 1} 0) (bvurem (bvmul ((_ zero_extend {W8}) a) ((_ zero_extend {W8}) b)) ((_ zero_extend {W8}) m))))",
        sources=src(SECP, "ctMulmod", "addmod"),
        notes="""Reduced-width model of the generic path. The secp256k1 P and N fast paths
(Fiat-Crypto field/scalar multiply) are not modelled.""",
    )
)

# ===========================================================================
# 4. Uint checked arithmetic (primitives/Uint/numeric.zig)
# ===========================================================================

theorem(
    Theorem(
        name="uint_safe_add_sub_exact",
        claim="""For ALL u256 a, b: safeAdd returns null exactly when a + b >= 2^256 (its
`a +% b < a` wrap test is the carry) and otherwise the exact sum; safeSub returns null
exactly when a < b and otherwise the exact difference.""",
        logic="QF_BV",
        decls="""(declare-const a Word)
(declare-const b Word)
(define-fun addRes () Word (bvadd a b))
(define-fun addNull () Bool (bvult addRes a))
(define-fun subNull () Bool (not (bvuge a b)))
(define-fun exact () (_ BitVec 257) (bvadd ((_ zero_extend 1) a) ((_ zero_extend 1) b)))""",
        hyps=[],
        goal=conj(
            [
                "(= addNull (= ((_ extract 256 256) exact) #b1))",
                "(=> (not addNull) (= ((_ zero_extend 1) addRes) exact))",
                "(= subNull (bvult a b))",
                "(=> (not subNull) (= (bvadd (bvsub a b) b) a))",
            ]
        ),
        sources=src(NUMERIC, "safeAdd", "safeSub"),
    )
)

theorem(
    Theorem(
        name="uint_safe_mul_detect_w16",
        claim="""At 16-bit width, for ALL a, b: safeMul's `(a *% b) / a != b` test returns null
exactly when the true product a * b (32 bits) exceeds the width, returns 0 for a zero
operand, and otherwise returns the exact product.""",
        logic="QF_BV",
        decls="""(declare-const a (_ BitVec 16))
(declare-const b (_ BitVec 16))
(define-fun result () (_ BitVec 16) (bvmul a b))
(define-fun isNull () Bool (and (not (or (= a #x0000) (= b #x0000))) (not (= (bvudiv result a) b))))
(define-fun prod () (_ BitVec 32) (bvmul ((_ zero_extend 16) a) ((_ zero_extend 16) b)))""",
        hyps=[],
        goal=conj(
            [
                "(= isNull (bvugt prod #x0000ffff))",
                "(=> (not isNull) (= ((_ zero_extend 16) result) prod))",
            ]
        ),
        sources=src(NUMERIC, "safeMul"),
        notes="Reduced-width model: the division test is width-generic; u256 division is not solver-feasible.",
    )
)

# ===========================================================================
# 5. RLP (Zig primitives/Rlp/Rlp.zig + TS primitives/Rlp/*.js)
# ===========================================================================

RLP_CONSTS = [ConstPin(RLP, r"^pub const MAX_RLP_DEPTH: u32 = (\d+);", 32)]

RLP_CLASSES = """(define-fun c0 () Bool (bvule p #x7f))
(define-fun c1 () Bool (and (not c0) (bvule p #xb7)))
(define-fun c2 () Bool (and (not (bvule p #xb7)) (bvule p #xbf)))
(define-fun c3 () Bool (and (not (bvule p #xbf)) (bvule p #xf7)))
(define-fun c4 () Bool (and (not (bvule p #xf7)) (bvule p #xff)))"""


def cnt(term: str) -> str:
    return f"(ite {term} #b001 #b000)"


theorem(
    Theorem(
        name="rlp_prefix_classes_partition",
        claim="""For ALL prefix bytes p, the if-chain shared by Zig _decode / isCanonicalRecursive /
getItemLength and TS validateItem / isCanonical puts p in EXACTLY ONE class
(single byte <= 0x7f, short string <= 0xb7, long string <= 0xbf, short list <= 0xf7,
long list <= 0xff), so `return RlpError.UnexpectedInput` is unreachable, and every u8
subtraction of the class base is non-negative with short lengths in [0, 55] and
length-of-length in [1, 8].""",
        logic="QF_BV",
        decls="(declare-const p (_ BitVec 8))\n" + RLP_CLASSES,
        hyps=[],
        goal=conj(
            [
                f"(= (bvadd {cnt('c0')} {cnt('c1')} {cnt('c2')} {cnt('c3')} {cnt('c4')}) #b001)",
                "(=> c1 (and (bvuge p #x80) (bvule (bvsub p #x80) #x37)))",
                "(=> c2 (and (bvuge p #xb7) (bvuge (bvsub p #xb7) #x01) (bvule (bvsub p #xb7) #x08)))",
                "(=> c3 (and (bvuge p #xc0) (bvule (bvsub p #xc0) #x37)))",
                "(=> c4 (and (bvuge p #xf7) (bvuge (bvsub p #xf7) #x01) (bvule (bvsub p #xf7) #x08)))",
            ]
        ),
        sources=src(RLP, "_decode", "isCanonicalRecursive", "getItemLength")
        + src(TS_RLP_ITEM, "validateItem")
        + src(TS_RLP_CANON, "isCanonical", "getItemLength"),
    )
)


def read_long_length_defs(prefix: str, byte_terms: Sequence[str], width: int) -> Tuple[List[str], List[str], List[str]]:
    """readLongLength(T = u<width>) over each prefix of `byte_terms`.

    Returns (define-fun lines, value names, overflow names); entry k-1 is the result for
    the first k bytes. `@shlWithOverflow(total, 8)` overflows when the top byte is set.
    """
    lines: List[str] = []
    vals: List[str] = []
    ovfs: List[str] = []
    acc, ovf = bv(0, width), "false"
    for k, b in enumerate(byte_terms, start=1):
        a, o = f"{prefix}acc{k}", f"{prefix}ovf{k}"
        lines.append(f"(define-fun {o} () Bool (or {ovf} (not (= ((_ extract {width - 1} {width - 8}) {acc}) #x00))))")
        lines.append(f"(define-fun {a} () (_ BitVec {width}) (bvor (bvshl {acc} {bv(8, width)}) {zx(b, width - 8)}))")
        acc, ovf = a, o
        vals.append(a)
        ovfs.append(o)
    return lines, vals, ovfs


def pick_by_k(k: str, kw: int, terms: Sequence[str]) -> str:
    out = terms[-1]
    for i in reversed(range(len(terms) - 1)):
        out = f"(ite (= {k} {bv(i + 1, kw)}) {terms[i]} {out})"
    return out


for W in (64, 32):
    lines, vals, ovfs = read_long_length_defs("rl", [f"b{i}" for i in range(1, 9)], W)
    exact_lines = [f"(define-fun exact{k} () (_ BitVec 64) {concat([f'b{i}' for i in range(1, k + 1)]) if k == 8 else zx(concat([f'b{i}' for i in range(1, k + 1)]), 64 - 8 * k)})" for k in range(1, 9)]
    theorem(
        Theorem(
            name=f"rlp_read_long_length_exact_u{W}",
            claim=f"""For ALL long-form length fields of k in [1, 8] bytes (the range
rlp_prefix_classes_partition proves) and a {W}-bit usize: readLongLength returns null
exactly when the big-endian value of the k bytes does not fit in {W} bits, and
otherwise returns that exact value."""
            + (
                "\nOn 64-bit targets it never returns null: 8 bytes always fit."
                if W == 64
                else "\nOn 32-bit targets (wasm32) 5..8-byte fields with a nonzero high byte are rejected."
            ),
            logic="QF_BV",
            decls=byte_decls("b", 9, start=1)
            + "\n(declare-const k (_ BitVec 8))\n"
            + "\n".join(lines + exact_lines)
            + f"""
(define-fun value () (_ BitVec {W}) {pick_by_k('k', 8, vals)})
(define-fun isNull () Bool {pick_by_k('k', 8, ovfs)})
(define-fun exact () (_ BitVec 64) {pick_by_k('k', 8, [f'exact{i}' for i in range(1, 9)])})""",
            hyps=[("length-of-length k = prefix - 0xb7 or prefix - 0xf7 is in [1, 8]", "(and (bvuge k #x01) (bvule k #x08))")],
            goal=conj(
                [
                    f"(= isNull (bvugt exact {bv((1 << W) - 1, 64)}))",
                    f"(=> (not isNull) (= {zx('value', 64 - W)} exact))",
                ]
            ),
            sources=src(RLP, "readLongLength"),
            notes=""
            if W == 64
            else """Found a real bug: the unchecked `(total_length << 8) + byte` it replaced dropped
high bytes on 32-bit usize, so wasm32 read the 5-byte length 0x01_0000_0038 as 56 and
accepted a 56-byte payload. Fixed with @shlWithOverflow (regression test
"RLP readLongLength reports lengths wider than the target integer").""",
        )
    )

ENC_LINES: List[str] = []
for _j in range(8):
    ENC_LINES.append(f"(define-fun t{_j} () (_ BitVec 64) (bvlshr len {bv(8 * _j, 64)}))")
    ENC_LINES.append(f"(define-fun e{_j} () (_ BitVec 8) ((_ extract 7 0) (bvand t{_j} {bv(0xFF, 64)})))")
ENC_LINES.append(
    "(define-fun k () (_ BitVec 8) (bvadd " + " ".join(f"(ite (= t{j} {bv(0, 64)}) #x00 #x01)" for j in range(8)) + "))"
)
_dec_vals, _dec_ovfs = [], []
for _k in range(1, 9):
    # encodeLength inserts each low byte at index 0: out = [e_{k-1}, ..., e_0]
    _l, _v, _o = read_long_length_defs(f"k{_k}", [f"e{j}" for j in reversed(range(_k))], 64)
    ENC_LINES.extend(_l)
    _dec_vals.append(_v[-1])
    _dec_ovfs.append(_o[-1])
ENC_LINES.append(f"(define-fun firstLenByte () (_ BitVec 8) {pick_by_k('k', 8, [f'e{j - 1}' for j in range(1, 9)])})")
ENC_LINES.append(f"(define-fun decoded () (_ BitVec 64) {pick_by_k('k', 8, _dec_vals)})")
ENC_LINES.append(f"(define-fun decodedNull () Bool {pick_by_k('k', 8, _dec_ovfs)})")
ENC_LINES.append("(define-fun header () (_ BitVec 8) (bvadd #xb7 k))")

theorem(
    Theorem(
        name="rlp_encode_length_roundtrip_u64",
        claim="""For ALL byte lengths len >= 56 on 64-bit usize (encodeBytes' long-form branch):
encodeLength emits k in [1, 8] bytes, big-endian, first byte nonzero; the header
0xb7 + k is in [0xb8, 0xbf] (a long-string prefix, `@intCast(len_bytes.len)` fits u8);
and _decode's long-string path reads back length-of-length k, does NOT raise
LeadingZeros (input[1] != 0) or NonCanonicalSize (len >= 56), and readLongLength over
the emitted bytes returns exactly len.""",
        logic="QF_BV",
        decls="(declare-const len (_ BitVec 64))\n"
        + "\n".join(ENC_LINES)
        + "\n(define-fun p () (_ BitVec 8) header)\n"
        + RLP_CLASSES,
        hyps=[("encodeBytes long-form branch: !(len == 1 and b < 0x80) and !(len < 56)", f"(bvuge len {bv(56, 64)})")],
        goal=conj(
            [
                "(and (bvuge k #x01) (bvule k #x08))",
                "c2",
                "(= (bvsub p #xb7) k)",
                "(not (= firstLenByte #x00))",
                "(not decodedNull)",
                "(= decoded len)",
            ]
        ),
        sources=src(RLP, "encodeBytes", "encodeLength", "_decode", "readLongLength"),
    )
)

for W in (64, 32):
    theorem(
        Theorem(
            name=f"rlp_decode_long_form_bounds_u{W}",
            claim=f"""For ALL {W}-bit input.len L, length-of-length k in [1, 8] and payload length t that
pass _decode's long-form guards (L >= 1, !(L - 1 < k), t >= 56, !(L - 1 - k < t)):
`L - 1` and `L - 1 - k` never underflow, input[1] is in bounds, and 1 + k + t neither
overflows nor exceeds L, so the slices input[1 .. 1 + k], input[1 + k .. 1 + k + t]
and the remainder input[1 + k + t ..] are all in bounds. The same guards protect
isCanonicalRecursive's long forms.""",
            logic="QF_BV",
            decls=f"""(declare-const L (_ BitVec {W}))
(declare-const k (_ BitVec {W}))
(declare-const t (_ BitVec {W}))
(define-fun one () (_ BitVec {W}) {bv(1, W)})
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 2}) ((_ zero_extend 2) x))""",
            hyps=[
                ("input.len != 0 (checked first)", f"(not (= L {bv(0, W)}))"),
                ("rlp_prefix_classes_partition: k in [1, 8]", f"(and (bvuge k one) (bvule k {bv(8, W)}))"),
                ("guard: !(input.len - 1 < length_of_length)", "(not (bvult (bvsub L one) k))"),
                ("guard: !(total_length < 56)", f"(bvuge t {bv(56, W)})"),
                ("guard: !(input.len - 1 - length_of_length < total_length)", "(not (bvult (bvsub (bvsub L one) k) t))"),
            ],
            goal=conj(
                [
                    "(bvuge L one)",
                    "(bvuge (bvsub L one) k)",
                    f"(bvuge L {bv(2, W)})",
                    f"(bvule (bvadd (bvadd (wide one) (wide k)) (wide t)) (wide L))",
                    "(bvule (bvadd one k) (bvadd (bvadd one k) t))",
                ]
            ),
            sources=src(RLP, "_decode", "isCanonicalRecursive"),
        )
    )

for W in (64, 32):
    theorem(
        Theorem(
            name=f"rlp_get_item_length_no_overflow_u{W}",
            claim=f"""For ALL {W}-bit input.len L, prefix bytes p and any readLongLength result (null or
any value t): getItemLength never evaluates an overflowing or underflowing usize
expression, and its result r is 0 or satisfies 1 <= r <= L with r equal to the exact
header + payload length. Callers slice input[offset .. offset + r] safely.""",
            logic="QF_BV",
            decls=f"""(declare-const L (_ BitVec {W}))
(declare-const p (_ BitVec 8))
(declare-const t (_ BitVec {W}))
(declare-const tNull Bool)
{RLP_CLASSES}
(define-fun u ((x (_ BitVec 8))) (_ BitVec {W}) ((_ zero_extend {W - 8}) x))
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 2}) ((_ zero_extend 2) x))
(define-fun shortLen () (_ BitVec 8) (ite c1 (bvsub p #x80) (bvsub p #xc0)))
(define-fun lol () (_ BitVec 8) (ite c2 (bvsub p #xb7) (bvsub p #xf7)))
; short forms: if (input.len < 1 + length) return 0; return 1 + length;   (u8 arithmetic)
(define-fun shortR () (_ BitVec {W}) (ite (bvult L (u (bvadd #x01 shortLen))) {bv(0, W)} (u (bvadd #x01 shortLen))))
; long forms: if (input.len < 1 + lol) return 0; total = readLongLength(...) orelse return 0;
;             if (total > input.len - 1 - lol) return 0; return 1 + lol + total;
(define-fun longFits () Bool (not (bvult L (u (bvadd #x01 lol)))))
(define-fun longPass () Bool (and longFits (not tNull) (not (bvugt t (bvsub (bvsub L {bv(1, W)}) (u lol))))))
(define-fun longSum () (_ BitVec {W + 2}) (bvadd (wide (u (bvadd #x01 lol))) (wide t)))
(define-fun longR () (_ BitVec {W}) (ite longPass (bvadd (u (bvadd #x01 lol)) t) {bv(0, W)}))
(define-fun r () (_ BitVec {W})
  (ite (= L {bv(0, W)}) {bv(0, W)} (ite c0 {bv(1, W)} (ite (or c1 c3) shortR longR))))
(define-fun exactLen () (_ BitVec {W + 2})
  (ite c0 {bv(1, W + 2)} (ite (or c1 c3) (wide (u (bvadd #x01 shortLen))) longSum)))""",
            hyps=[],
            goal=conj(
                [
                    f"(=> (and (not (= L {bv(0, W)})) (or c2 c4) longFits) (bvuge (bvsub L {bv(1, W)}) (u lol)))",
                    f"(=> (and (not (= L {bv(0, W)})) (or c2 c4) longPass) (bvule longSum {bv((1 << W) - 1, W + 2)}))",
                    f"(or (= r {bv(0, W)}) (and (bvuge r {bv(1, W)}) (bvule r L) (= (wide r) exactLen)))",
                ]
            ),
            sources=src(RLP, "getItemLength", "readLongLength"),
            notes="""Found a real bug: getItemLength tested `input.len < 1 + length_of_length +
total_length`, which overflows usize for an 8-byte length near 2^64 (an integer-overflow
panic in safe builds, a wrapped length in ReleaseFast); isCanonical reaches it for every
list child. Fixed to compare total_length with the remaining bytes (regression test
"RLP getItemLength rejects a declared length that overflows usize").""",
        )
    )

theorem(
    Theorem(
        name="rlp_is_canonical_list_walk_bounds_u64",
        claim="""For ALL 64-bit states of isCanonicalRecursive's long-list walk that pass the header
guards (as in rlp_decode_long_form_bounds_u64) and the loop condition start <= offset <
end_offset: end_offset = 1 + k + t <= input.len, input[offset ..] is a valid slice,
and for any nonzero getItemLength result `item` (which is <= the slice length by
rlp_get_item_length_no_overflow_u64) offset + item neither overflows nor exceeds
input.len and strictly advances offset, so the walk terminates in bounds.""",
        logic="QF_BV",
        decls="""(declare-const L (_ BitVec 64))
(declare-const k (_ BitVec 64))
(declare-const t (_ BitVec 64))
(declare-const off (_ BitVec 64))
(declare-const item (_ BitVec 64))
(define-fun one () (_ BitVec 64) #x0000000000000001)
(define-fun endOff () (_ BitVec 64) (bvadd (bvadd one k) t))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 66) ((_ zero_extend 2) x))""",
        hyps=[
            ("input.len != 0", "(not (= L #x0000000000000000))"),
            ("k in [1, 8]", "(and (bvuge k one) (bvule k #x0000000000000008))"),
            ("guard: !(input.len - 1 < length_of_length)", "(not (bvult (bvsub L one) k))"),
            ("guard: !(total_length < 56)", "(bvuge t #x0000000000000038)"),
            ("guard: !(input.len - 1 - length_of_length < total_length)", "(not (bvult (bvsub (bvsub L one) k) t))"),
            ("loop: offset starts at 1 + length_of_length and only grows", "(bvuge off (bvadd one k))"),
            ("loop condition: offset < end_offset", "(bvult off endOff)"),
            ("getItemLength(input[offset..]) result is nonzero (else return false)", "(not (= item #x0000000000000000))"),
            ("getItemLength postcondition: item <= input[offset..].len", "(bvule item (bvsub L off))"),
        ],
        goal=conj(
            [
                "(bvule (bvadd (bvadd (wide one) (wide k)) (wide t)) (wide L))",
                "(bvule off L)",
                "(bvule (bvadd (wide off) (wide item)) (wide L))",
                "(bvugt (bvadd off item) off)",
            ]
        ),
        sources=src(RLP, "isCanonicalRecursive", "getItemLength"),
    )
)

theorem(
    Theorem(
        name="rlp_is_canonical_header_ts_zig_agree",
        claim="""For ALL inputs of length L (a typed-array length, <= 2^53 - 1), prefix p, header bytes
b1..b8 and depth: Zig isCanonicalRecursive and TS isCanonical make the SAME decision for
the item header (depth limit 32 vs `depth > 31`, single byte, short-string bounds and
the prefixed-single-byte rule, long-form bounds, leading-zero rule, short-form rule)
before either starts walking list children.""",
        logic="QF_BV",
        decls=byte_decls("b", 9, start=1)
        + """
(declare-const L (_ BitVec 64))
(declare-const p (_ BitVec 8))
(declare-const depth (_ BitVec 32))
"""
        + RLP_CLASSES
        + "\n"
        + "\n".join(read_long_length_defs("zl", [f"b{i}" for i in range(1, 9)], 64)[0])
        + "\n"
        + "\n".join(
            f"(define-fun ts{k} () (_ BitVec 72) {zx(concat([f'b{i}' for i in range(1, k + 1)]), 72 - 8 * k)})"
            for k in range(1, 9)
        )
        + f"""
(define-fun u ((x (_ BitVec 8))) (_ BitVec 64) ((_ zero_extend 56) x))
(define-fun one () (_ BitVec 64) #x0000000000000001)
(define-fun shortLen () (_ BitVec 8) (ite c1 (bvsub p #x80) (bvsub p #xc0)))
(define-fun lol () (_ BitVec 8) (ite c2 (bvsub p #xb7) (bvsub p #xf7)))
(define-fun zigTotal () (_ BitVec 64) {pick_by_k('lol', 8, [f'zlacc{k}' for k in range(1, 9)])})
(define-fun zigNull () Bool {pick_by_k('lol', 8, [f'zlovf{k}' for k in range(1, 9)])})
(define-fun tsTotal () (_ BitVec 72) {pick_by_k('lol', 8, [f'ts{k}' for k in range(1, 9)])})
; ---- Zig isCanonicalRecursive header decision (true = accept or walk children)
(define-fun zigShortStr () Bool
  (and (not (bvult (bvsub L one) (u shortLen)))
       (not (and (= shortLen #x01) (bvugt L one) (bvult b1 #x80)))))
(define-fun zigLong () Bool
  (and (not (bvult (bvsub L one) (u lol))) (not (= b1 #x00)) (not zigNull)
       (not (bvult zigTotal #x0000000000000038))
       (not (bvult (bvsub (bvsub L one) (u lol)) zigTotal))))
(define-fun zigShortList () Bool (not (bvult (bvsub L one) (u shortLen))))
(define-fun zigAccept () Bool
  (and (not (= L #x0000000000000000)) (not (bvuge depth #x00000020))
       (ite c0 true (ite c1 zigShortStr (ite c3 zigShortList zigLong)))))
; ---- TS isCanonical header decision (exact integers; JS rounding: js_double_* theorems)
(define-fun tsL () (_ BitVec 72) ((_ zero_extend 8) L))
(define-fun tsShortStr () Bool
  (and (not (and (= shortLen #x01) (bvugt L one) (bvult b1 #x80)))
       (not (bvult tsL (bvadd #x000000000000000001 ((_ zero_extend 64) shortLen))))))
(define-fun tsLong () Bool
  (and (not (bvult tsL (bvadd #x000000000000000001 ((_ zero_extend 64) lol)))) (not (= b1 #x00))
       (not (bvult tsTotal #x000000000000000038))
       (not (bvult tsL (bvadd (bvadd #x000000000000000001 ((_ zero_extend 64) lol)) tsTotal)))))
(define-fun tsShortList () Bool (not (bvult tsL (bvadd #x000000000000000001 ((_ zero_extend 64) shortLen)))))
(define-fun tsAccept () Bool
  (and (not (= L #x0000000000000000)) (not (bvugt depth #x0000001f))
       (ite c0 true (ite c1 tsShortStr (ite c3 tsShortList tsLong)))))""",
        hyps=[("typed-array length is a safe integer: L <= 2^53 - 1", f"(bvule L {bv(2**53 - 1, 64)})")],
        goal="(= zigAccept tsAccept)",
        sources=src(RLP, "isCanonicalRecursive", "readLongLength") + src(TS_RLP_CANON, "isCanonical"),
        consts=RLP_CONSTS,
        notes="""The TS `length = length * 256 + byte` accumulation is modelled as exact integer
arithmetic; js_double_length_accum_exact_or_huge
and js_double_rlp_length_guard_exact prove IEEE-754 rounding cannot change these comparisons.""",
    )
)

theorem(
    Theorem(
        name="rlp_ts_validate_item_bounds",
        claim="""For ALL offsets 0 <= offset < end <= 2^53 - 1, prefixes p and header bytes: whenever TS
validateItem (getRlpItemLength.js) returns a length `total`, offset + total <= end and
total >= 1; readLongLength reads bytes[offset + 1 .. offset + lol] inside [offset, end);
and one child step of the list loop (child < payloadEnd, child item 1 <= c <=
payloadEnd - child by the same postcondition) advances child strictly and stays
<= payloadEnd = offset + total <= end, so the loop ends exactly at payloadEnd.""",
        logic="QF_BV",
        decls=byte_decls("b", 9, start=1)
        + """
(declare-const off (_ BitVec 72))
(declare-const end (_ BitVec 72))
(declare-const p (_ BitVec 8))
(declare-const child (_ BitVec 72))
(declare-const c (_ BitVec 72))
"""
        + RLP_CLASSES
        + "\n"
        + "\n".join(
            f"(define-fun ts{k} () (_ BitVec 72) {zx(concat([f'b{i}' for i in range(1, k + 1)]), 72 - 8 * k)})"
            for k in range(1, 9)
        )
        + f"""
(define-fun u ((x (_ BitVec 8))) (_ BitVec 72) ((_ zero_extend 64) x))
(define-fun one () (_ BitVec 72) {bv(1, 72)})
(define-fun available () (_ BitVec 72) (bvsub end off))
(define-fun lol () (_ BitVec 8) (ite c2 (bvsub p #xb7) (bvsub p #xf7)))
(define-fun length () (_ BitVec 72) {pick_by_k('lol', 8, [f'ts{k}' for k in range(1, 9)])})
; readLongLength throws unless available >= 1 + lol, bytes[offset+1] != 0 and length >= 56
(define-fun longOk () Bool (and (bvuge available (bvadd one (u lol))) (not (= b1 #x00)) (bvuge length {bv(56, 72)})))
(define-fun headerLength () (_ BitVec 72) (ite (or c1 c3) one (bvadd one (u lol))))
(define-fun payloadLength () (_ BitVec 72)
  (ite c1 (u (bvsub p #x80)) (ite c3 (u (bvsub p #xc0)) length)))
(define-fun total () (_ BitVec 72) (ite c0 one (bvadd headerLength payloadLength)))
; the prefixed-single-byte check only throws; it does not change total
(define-fun returns () Bool (and (ite (or c2 c4) longOk true) (not (bvult available total))))
(define-fun payloadEnd () (_ BitVec 72) (bvadd off total))""",
        hyps=[
            ("indices are safe integers", f"(bvule end {bv(2**53 - 1, 72)})"),
            ("available = end - offset > 0 (else throws)", "(bvult off end)"),
        ],
        goal=conj(
            [
                "(=> returns (and (bvuge total one) (bvule (bvadd off total) end)))",
                "(=> (and (or c2 c4) longOk) (bvult (bvadd off (u lol)) end))",
                "(=> (and returns (bvuge p #xc0) (bvuge child (bvadd off headerLength)) (bvult child payloadEnd)"
                " (bvuge c one) (bvule c (bvsub payloadEnd child)))"
                " (and (bvugt (bvadd child c) child) (bvule (bvadd child c) end)))",
            ]
        ),
        sources=src(TS_RLP_ITEM, "readLongLength", "validateItem", "getRlpItemLength"),
        notes="Exact-integer model of JS numbers; see js_double_* for the IEEE-754 justification.",
    )
)

# ===========================================================================
# 6. JS number (IEEE-754 binary64) soundness of TS length arithmetic
# ===========================================================================

FP_DEFS = """(define-fun fpZero () Float64 (_ +zero 11 53))
(define-fun isNatural ((x Float64)) Bool
  (and (not (fp.isNaN x)) (not (fp.isInfinite x)) (fp.leq fpZero x) (fp.eq (fp.roundToIntegral RTZ x) x)))
(define-fun fromU ((x (_ BitVec 64))) Float64 ((_ to_fp_unsigned 11 53) RNE x))"""

theorem(
    Theorem(
        name="js_double_length_accum_exact_or_huge",
        claim="""For ALL non-negative integer JS numbers x and bytes b, one step of the TS long-length
accumulation `length = length * 256 + byte` (RLP isCanonical / getItemLength /
readLongLength, IEEE-754 round-to-nearest-even) is
  exact when x < 2^45 (so the result is < 2^53), and
  >= 2^53 when x >= 2^45.
By induction over the <= 8 length bytes the JS value equals the exact value whenever
that is < 2^53, and is otherwise >= 2^53, larger than any typed-array length, so every
`< 56` and `bytes.length < ...` comparison decides as with exact integers.""",
        logic="QF_FPBV",
        decls="""(declare-const x Float64)
(declare-const b (_ BitVec 8))
"""
        + FP_DEFS
        + f"""
(define-fun y () Float64 (fp.add RNE (fp.mul RNE x (fromU {bv(256, 64)})) (fromU ((_ zero_extend 56) b))))
(define-fun two45 () Float64 (fromU {bv(2**45, 64)}))
(define-fun two53 () Float64 (fromU {bv(2**53, 64)}))""",
        hyps=[("x is a finite non-negative integer (accumulated length)", "(isNatural x)")],
        goal=conj(
            [
                f"(=> (fp.lt x two45) (= ((_ fp.to_ubv 64) RTZ y) (bvadd (bvmul ((_ fp.to_ubv 64) RTZ x) {bv(256, 64)}) ((_ zero_extend 56) b))))",
                "(=> (fp.lt x two45) (fp.lt y two53))",
                "(=> (fp.geq x two45) (fp.geq y two53))",
            ]
        ),
        sources=src(TS_RLP_CANON, "isCanonical", "getItemLength") + src(TS_RLP_ITEM, "readLongLength"),
        solver="z3",
        timeout=120,
    )
)

theorem(
    Theorem(
        name="js_double_abi_offset_plus_32",
        claim="""For ALL safe integers a = dataOffset / offset (<= 2^53 - 1) and typed-array lengths
L <= 2^53 - 1, the binary64 sum s = a + 32 used by TS decodeValue and decodeUint256 is the
exact integer a + 32 whenever that is <= 2^53, and otherwise s > 2^53 - 1 >= L. Hence
decodeUint256's `offset + 32 > data.length` decides exactly as the integer comparison.""",
        logic="QF_FPBV",
        decls="""(declare-const ab (_ BitVec 64))
(declare-const lb (_ BitVec 64))
"""
        + FP_DEFS
        + f"""
(define-fun s () Float64 (fp.add RNE (fromU ab) (fromU {bv(32, 64)})))
(define-fun exact () (_ BitVec 64) (bvadd ab {bv(32, 64)}))""",
        hyps=[
            ("offset is a safe integer (safeToNumber)", f"(bvule ab {bv(2**53 - 1, 64)})"),
            ("data.length is a typed-array length", f"(bvule lb {bv(2**53 - 1, 64)})"),
        ],
        goal=conj(
            [
                f"(=> (bvule exact {bv(2**53, 64)}) (= ((_ fp.to_ubv 64) RTZ s) exact))",
                f"(=> (bvugt exact {bv(2**53, 64)}) (fp.gt s (fromU lb)))",
                "(= (fp.gt s (fromU lb)) (bvugt exact lb))",
            ]
        ),
        sources=src(TS_ABI_DECODE, "decodeUint256", "safeToNumber", "decodeValue"),
        notes="Safe integers convert to binary64 exactly, so the operands are built from bit-vectors.",
        solver="z3",
        timeout=300,
    )
)

theorem(
    Theorem(
        name="js_double_abi_tail_exact_region",
        claim="""For ALL integer binary64 values s <= 2^53 + 32 (dataOffset + 32) and safe-integer
lengths c whose exact sum s + c is <= 2^53: TS decodeValue's binary64 sum s + length is
exact, so `s + length > data.length` decides exactly as the integer comparison.""",
        logic="QF_FPBV",
        decls="""(declare-const sb (_ BitVec 64))
(declare-const cb (_ BitVec 64))
(declare-const lb (_ BitVec 64))
"""
        + FP_DEFS
        + f"""
(define-fun s () Float64 (fromU sb))
(define-fun sum () Float64 (fp.add RNE s (fromU cb)))
(define-fun exact () (_ BitVec 72) (bvadd ((_ zero_extend 8) sb) ((_ zero_extend 8) cb)))""",
        hyps=[
            ("s = dataOffset + 32: an integer <= 2^53 + 32 (js_double_abi_offset_plus_32)", f"(bvule sb {bv(2**53 + 32, 64)})"),
            ("length is a safe integer", f"(bvule cb {bv(2**53 - 1, 64)})"),
            ("data.length is a typed-array length", f"(bvule lb {bv(2**53 - 1, 64)})"),
            ("exact region: s + c <= 2^53", f"(bvule exact {bv(2**53, 72)})"),
        ],
        goal="(and (= ((_ fp.to_ubv 72) RTZ sum) exact) (= (fp.gt sum (fromU lb)) (bvugt exact ((_ zero_extend 8) lb))))",
        sources=src(TS_ABI_DECODE, "decodeValue"),
        solver="z3",
        timeout=900,
    )
)

theorem(
    Theorem(
        name="js_double_abi_tail_overflow_region",
        claim="""For ALL integer binary64 values s <= 2^53 + 32 (dataOffset + 32) and safe-integer
lengths c whose exact sum s + c exceeds 2^53: the binary64 sum is >= 2^53 > data.length, so
TS decodeValue's `dataOffset + 32 + length > data.length` rejects, as the exact comparison
does. With js_double_abi_tail_exact_region and js_double_abi_offset_plus_32 the bytes /
string tail guard can never be fooled by rounding into an out-of-bounds subarray.""",
        logic="QF_FPBV",
        decls="""(declare-const sb (_ BitVec 64))
(declare-const cb (_ BitVec 64))
(declare-const lb (_ BitVec 64))
"""
        + FP_DEFS
        + f"""
(define-fun s () Float64 (fromU sb))
(define-fun sum () Float64 (fp.add RNE s (fromU cb)))
(define-fun exact () (_ BitVec 72) (bvadd ((_ zero_extend 8) sb) ((_ zero_extend 8) cb)))""",
        hyps=[
            ("s = dataOffset + 32: an integer <= 2^53 + 32 (js_double_abi_offset_plus_32)", f"(bvule sb {bv(2**53 + 32, 64)})"),
            ("length is a safe integer", f"(bvule cb {bv(2**53 - 1, 64)})"),
            ("data.length is a typed-array length", f"(bvule lb {bv(2**53 - 1, 64)})"),
            ("overflow region: s + c > 2^53", f"(bvugt exact {bv(2**53, 72)})"),
        ],
        goal=f"(and (fp.geq sum (fromU {bv(2**53, 64)})) (fp.gt sum (fromU lb)))",
        sources=src(TS_ABI_DECODE, "decodeValue"),
        solver="z3",
        timeout=300,
    )
)

theorem(
    Theorem(
        name="js_double_rlp_length_guard_exact",
        claim="""For ALL length-of-length values k in [1, 8], accumulated JS lengths c (any binary64
value rounded from an integer < 2^64, see js_double_length_accum_exact_or_huge) and
typed-array lengths L <= 2^53 - 1: TS RLP isCanonical's `bytes.length < 1 + lengthOfLength
+ length` and `length < 56` decide exactly as the integer comparisons on c's value.""",
        logic="QF_FPBV",
        decls="""(declare-const k (_ BitVec 64))
(declare-const raw (_ BitVec 64))
(declare-const lb (_ BitVec 64))
"""
        + FP_DEFS
        + f"""
(define-fun c () Float64 (fromU raw))
(define-fun cNat () (_ BitVec 72) ((_ fp.to_ubv 72) RTZ c))
(define-fun jsShort () Bool (fp.lt (fromU lb) (fp.add RNE (fp.add RNE (fromU {bv(1, 64)}) (fromU k)) c)))
(define-fun exactShort () Bool (bvult ((_ zero_extend 8) lb) (bvadd (bvadd {bv(1, 72)} ((_ zero_extend 8) k)) cNat)))""",
        hyps=[
            ("k = prefix - 0xb7 or prefix - 0xf7 in [1, 8]", f"(and (bvuge k {bv(1, 64)}) (bvule k {bv(8, 64)}))"),
            ("bytes.length is a typed-array length", f"(bvule lb {bv(2**53 - 1, 64)})"),
        ],
        goal=f"(and (= jsShort exactShort) (= (fp.lt c (fromU {bv(56, 64)})) (bvult cNat {bv(56, 72)})))",
        sources=src(TS_RLP_CANON, "isCanonical"),
        solver="z3",
        timeout=300,
    )
)

# ===========================================================================
# 7. ABI head/tail bounds (Zig primitives/Abi/abi_encoding.zig)
# ===========================================================================

# Caller-owned buffers in the ERC bindings. Widen before multiplying to
# distinguish the mathematical length from a wrapped machine calculation.
ERC_ABI = Z + "primitives/Standards/abi.zig"
for W in (64, 32):
    theorem(
        Theorem(
            name=f"erc_dynamic_tail_capacity_u{W}",
            claim=f"""For {W}-bit byte counts with end <= out.len, the guard for one
dynamic tail accepts exactly when a length word and tailWords payload words
fit. In that case the updated end is representable and equals the exact end.""",
            logic="QF_BV",
            decls=f"""(declare-const end (_ BitVec {W}))
(declare-const capacity (_ BitVec {W}))
(declare-const words (_ BitVec {W}))
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 6}) ((_ zero_extend 6) x))
(define-fun fits () Bool (bvult words (bvudiv (bvsub capacity end) {bv(32, W)})))
(define-fun next () (_ BitVec {W}) (bvadd end (bvmul {bv(32, W)} (bvadd words {bv(1, W)}))))
(define-fun exact () (_ BitVec {W + 6}) (bvadd (wide end) (bvmul {bv(32, W+6)} (bvadd (wide words) {bv(1, W+6)}))))""",
            hyps=[("The head and preceding tails fit.", "(bvule end capacity)")],
            goal=conj(["(= fits (bvule exact (wide capacity)))", "(=> fits (= (wide next) exact))"]),
            sources=src(ERC_ABI, "call"),
        )
    )
    theorem(
        Theorem(
            name=f"erc_batch_result_length_u{W}",
            claim=f"""For a {W}-bit tail length of at least 32 bytes, a uint256 count
passes readNumbers exactly when its length word and all elements fit.
An accepted count survives narrowing and multiplying by 32 in usize.""",
            logic="QF_BV",
            decls=f"""(declare-const len (_ BitVec {W}))
(declare-const count (_ BitVec 256))
(define-fun slots () (_ BitVec {W}) (bvudiv (bvsub len {bv(32, W)}) {bv(32, W)}))
(define-fun fits () Bool (bvule count ((_ zero_extend {256-W}) slots)))
(define-fun payload () (_ BitVec 262) (bvmul {bv(32, 262)} ((_ zero_extend 6) count)))
(define-fun narrow () (_ BitVec {W}) (bvmul {bv(32, W)} ((_ extract {W-1} 0) count)))""",
            hyps=[("The length word is available.", f"(bvuge len {bv(32, W)})")],
            goal=conj([
                f"(= fits (bvule (bvadd payload {bv(32, 262)}) ((_ zero_extend {262-W}) len)))",
                f"(=> fits (= ((_ zero_extend {262-W}) narrow) payload))",
            ]),
            sources=src(ERC_ABI, "readNumbers"),
        )
    )

ABI_CONSTS = [ConstPin(ABI, r"^pub const MAX_ABI_LENGTH: usize = ([0-9_ *]+);", MAX_ABI_LENGTH)]

for W in (64, 32):
    theorem(
        Theorem(
            name=f"abi_cursor_read_bytes_guard_exact_u{W}",
            claim=f"""For ALL {W}-bit len, position and data.len: Cursor.readBytes' guard
`len > data.len or position > data.len - len` (short-circuit, so `data.len - len` never
underflows) passes EXACTLY when position + len <= data.len over exact integers; when it
passes, position + len does not overflow and the new position stays <= data.len.""",
            logic="QF_BV",
            decls=f"""(declare-const len (_ BitVec {W}))
(declare-const pos (_ BitVec {W}))
(declare-const dlen (_ BitVec {W}))
(define-fun fails () Bool (or (bvugt len dlen) (bvugt pos (bvsub dlen len))))
(define-fun exactEnd () (_ BitVec {W + 1}) (bvadd ((_ zero_extend 1) pos) ((_ zero_extend 1) len)))""",
            hyps=[],
            goal=conj(
                [
                    f"(= (not fails) (bvule exactEnd ((_ zero_extend 1) dlen)))",
                    f"(=> (not fails) (and (= ((_ zero_extend 1) (bvadd pos len)) exactEnd) (bvule (bvadd pos len) dlen)))",
                ]
            ),
            sources=src(ABI, "readBytes", container="Cursor"),
        )
    )
    theorem(
        Theorem(
            name=f"abi_follow_offset_guard_exact_u{W}",
            claim=f"""For ALL u256 offset words, {W}-bit base and data.len: Cursor.followOffset
(std.math.cast to usize, checked add, `target > data.len`) succeeds EXACTLY when
base + offset <= data.len over exact 258-bit integers, and then the new cursor position
is exactly base + offset.""",
            logic="QF_BV",
            decls=f"""(declare-const off Word)
(declare-const base (_ BitVec {W}))
(declare-const dlen (_ BitVec {W}))
(define-fun castOk () Bool (bvule off {w((1 << W) - 1)}))
(define-fun offU () (_ BitVec {W}) ((_ extract {W - 1} 0) off))
(define-fun addOk () Bool (bvule ((_ zero_extend 1) base) (bvsub {bv((1 << W) - 1, W + 1)} ((_ zero_extend 1) offU))))
(define-fun target () (_ BitVec {W}) (bvadd base offU))
(define-fun ok () Bool (and castOk addOk (not (bvugt target dlen))))
(define-fun exact () (_ BitVec 258) (bvadd ((_ zero_extend {258 - W}) base) ((_ zero_extend 2) off)))""",
            hyps=[],
            goal=conj(
                [
                    f"(= ok (bvule exact ((_ zero_extend {258 - W}) dlen)))",
                    f"(=> ok (= ((_ zero_extend {258 - W}) target) exact))",
                ]
            ),
            sources=src(ABI, "followOffset", "readU256Word", "atPosition", container="Cursor"),
        )
    )
    theorem(
        Theorem(
            name=f"abi_decode_bytes_dynamic_bounds_u{W}",
            claim=f"""For ALL {W}-bit cursor positions p <= data.len and u256 length words that pass
decode_bytes_dynamic's guards (cast to usize, validateAllocationSize, length <= data.len - p,
length != 0, readBytes(padded_length) succeeds): `length + 31` never overflows (the
checked add cannot fail), padded_length is a multiple of 32 with
length <= padded_length <= length + 31 and <= MAX_ABI_LENGTH (the second
validateAllocationSize can never fail), p + padded_length <= data.len, and the
returned data[0 .. length] lies inside the padded slice.""",
            logic="QF_BV",
            decls=f"""(declare-const p (_ BitVec {W}))
(declare-const dlen (_ BitVec {W}))
(declare-const lenWord Word)
(define-fun len () (_ BitVec {W}) ((_ extract {W - 1} 0) lenWord))
(define-fun MAX () (_ BitVec {W}) {bv(MAX_ABI_LENGTH, W)})
(define-fun padded () (_ BitVec {W}) (bvmul (bvudiv (bvadd len {bv(31, W)}) {bv(32, W)}) {bv(32, W)}))
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 1}) ((_ zero_extend 1) x))""",
            hyps=[
                ("cursor invariant after a successful readU256Word: position <= data.len", "(bvule p dlen)"),
                ("std.math.cast(usize, length) succeeded", f"(bvule lenWord {w((1 << W) - 1)})"),
                ("validateAllocationSize(length_usize)", "(bvule len MAX)"),
                ("guard: !(length_usize > data.len - position)", "(bvule len (bvsub dlen p))"),
                ("length_usize != 0", f"(not (= len {bv(0, W)}))"),
                ("readBytes(padded_length) passed its guard", "(not (or (bvugt padded dlen) (bvugt p (bvsub dlen padded))))"),
            ],
            goal=conj(
                [
                    f"(bvule (bvadd (wide len) {bv(31, W + 1)}) {bv((1 << W) - 1, W + 1)})",
                    f"(= (bvurem padded {bv(32, W)}) {bv(0, W)})",
                    "(bvule len padded)",
                    f"(bvule (bvsub padded len) {bv(31, W)})",
                    "(bvule padded MAX)",
                    "(bvule (bvadd (wide p) (wide padded)) (wide dlen))",
                ]
            ),
            sources=src(ABI, "decode_bytes_dynamic", "validateAllocationSize") + src(ABI, "readBytes", container="Cursor"),
            consts=ABI_CONSTS,
        )
    )
    theorem(
        Theorem(
            name=f"abi_decode_array_head_bound_u{W}",
            claim=f"""For ALL {W}-bit element positions ep <= data.len and lengths passing decode_array's
`length > (data.len - elements_position) / 32` rejection: the 32-byte head words of all
elements fit, ep + 32 * length <= data.len, with no overflow in 32 * length.""",
            logic="QF_BV",
            decls=f"""(declare-const ep (_ BitVec {W}))
(declare-const dlen (_ BitVec {W}))
(declare-const len (_ BitVec {W}))
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 6}) ((_ zero_extend 6) x))""",
            hyps=[
                ("cursor invariant: elements_position <= data.len", "(bvule ep dlen)"),
                ("guard: !(length > (data.len - elements_position) / 32)", f"(bvule len (bvudiv (bvsub dlen ep) {bv(32, W)}))"),
            ],
            goal=conj(
                [
                    f"(bvule (bvmul (wide len) {bv(32, W + 6)}) {bv((1 << W) - 1, W + 6)})",
                    f"(bvule (bvadd (wide ep) (bvmul (wide len) {bv(32, W + 6)})) (wide dlen))",
                ]
            ),
            sources=src(ABI, "decode_array"),
        )
    )
    theorem(
        Theorem(
            name=f"abi_encode_dynamic_size_no_overflow_u{W}",
            claim=f"""For ALL {W}-bit slice lengths (a Zig slice is at most maxInt(isize) bytes):
encode_dynamic_parameter's `(length + 31) / 32 * 32` and `32 + padded_length` never
overflow, padded_length >= length so the copy into result[32 .. 32 + length] is in
bounds, and when validateAllocationSize(total_size) passes, length <= MAX_ABI_LENGTH - 32,
so safeIntCast(u64, length) cannot fail.""",
            logic="QF_BV",
            decls=f"""(declare-const len (_ BitVec {W}))
(define-fun padded () (_ BitVec {W}) (bvmul (bvudiv (bvadd len {bv(31, W)}) {bv(32, W)}) {bv(32, W)}))
(define-fun total () (_ BitVec {W}) (bvadd {bv(32, W)} padded))
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 1}) ((_ zero_extend 1) x))""",
            hyps=[("slice length <= maxInt(isize)", f"(bvule len {bv((1 << (W - 1)) - 1, W)})")],
            goal=conj(
                [
                    f"(bvule (bvadd (wide len) {bv(31, W + 1)}) {bv((1 << W) - 1, W + 1)})",
                    f"(bvule (bvmul (wide (bvudiv (bvadd len {bv(31, W)}) {bv(32, W)})) {bv(32, W + 1)}) {bv((1 << W) - 1, W + 1)})",
                    f"(bvule (bvadd {bv(32, W + 1)} (wide padded)) {bv((1 << W) - 1, W + 1)})",
                    "(bvuge padded len)",
                    f"(bvule (bvadd (wide len) {bv(32, W + 1)}) (wide total))",
                    f"(=> (bvule total {bv(MAX_ABI_LENGTH, W)}) (bvule len {bv(MAX_ABI_LENGTH - 32, W)}))",
                ]
            ),
            sources=src(ABI, "encode_dynamic_parameter", "validateAllocationSize", "safeIntCast"),
            consts=ABI_CONSTS,
        )
    )

# ===========================================================================
# 8. Rust FFI bounds (bn254_wrapper.rs, keccak_wrapper.rs)
# ===========================================================================

for W in (64, 32):
    theorem(
        Theorem(
            name=f"rust_bn254_ffi_bounds_u{W}",
            claim=f"""For ALL c_uint input_len / output_len on a {W}-bit usize:
  bn254_ecmul: `input_len as usize` is lossless; copy_len = min(len, 96) <= 96 and
    <= len, so padded_input[..copy_len] and input_slice[..copy_len] are in bounds.
  bn254_ecpairing / bn254_ecpairing_validate_input: when len % 192 == 0,
    num_pairs * 192 == len (chunks_exact leaves no remainder) and every chunk k < num_pairs
    spans [192k, 192k + 192) <= len without usize overflow.""",
            logic="QF_BV",
            decls=f"""(declare-const len (_ BitVec 32))
(declare-const k (_ BitVec {W}))
(define-fun lenU () (_ BitVec {W}) {zx('len', W - 32)})
(define-fun copyLen () (_ BitVec {W}) (ite (bvult lenU {bv(96, W)}) lenU {bv(96, W)}))
(define-fun numPairs () (_ BitVec {W}) (bvudiv lenU {bv(192, W)}))
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 9}) ((_ zero_extend 9) x))""",
            hyps=[],
            goal=conj(
                [
                    f"(= ((_ extract 31 0) lenU) len)",
                    f"(and (bvule copyLen {bv(96, W)}) (bvule copyLen lenU))",
                    f"(=> (= (bvurem lenU {bv(192, W)}) {bv(0, W)}) (= (bvmul numPairs {bv(192, W)}) lenU))",
                    f"(=> (and (= (bvurem lenU {bv(192, W)}) {bv(0, W)}) (bvult k numPairs))"
                    f" (bvule (bvadd (bvmul (wide k) {bv(192, W + 9)}) {bv(192, W + 9)}) (wide lenU)))",
                ]
            ),
            sources=src(BN254_RS, "input_bytes", "bn254_ecmul", "bn254_ecpairing", "bn254_ecpairing_validate_input", "bn254_g1", "bn254_g2"),
        )
    )

BLS_CONSTS = [
    ConstPin(BN254_RS, r"^const BLS_G1_LEN: usize = (\d+);", 128),
    ConstPin(BN254_RS, r"^const BLS_G2_LEN: usize = (\d+);", 256),
    ConstPin(BN254_RS, r"^const BLS_SCALAR_LEN: usize = (\d+);", 32),
]


def bls_pair_claims(pair: int, W: int) -> List[str]:
    return [
        f"(=> (and (not (= lenU {bv(0, W)})) (= (bvurem lenU {bv(pair, W)}) {bv(0, W)}))"
        f" (and (bvuge (bvudiv lenU {bv(pair, W)}) {bv(1, W)}) (= (bvmul (bvudiv lenU {bv(pair, W)}) {bv(pair, W)}) lenU)))",
        f"(=> (and (= (bvurem lenU {bv(pair, W)}) {bv(0, W)}) (bvult k (bvudiv lenU {bv(pair, W)})))"
        f" (bvule (bvadd (bvmul (wide k) {bv(pair, W + 10)}) {bv(pair, W + 10)}) (wide lenU)))",
    ]


for W in (64, 32):
    theorem(
        Theorem(
            name=f"rust_bls12_381_ffi_bounds_u{W}",
            claim=f"""For ALL c_uint input_len on a {W}-bit usize, with EIP-2537 sizes G1 = 128, G2 = 256,
scalar = 32 (constants pinned from source):
  g1_mul (len == 160) and g2_mul (len == 288) always reach their multiexp with exactly
    one pair; g1_add / g2_add (len == 256 / 512) split into two in-bounds points;
  g1_multiexp (pair 160), g2_multiexp (pair 288), pairing (pair 384): a non-empty
    multiple of the pair size has num_pairs >= 1, num_pairs * pair == len, and every
    chunk [pair*k, pair*k + pair) lies within len without usize overflow;
  bls_fp's value bytes [16..64] are exactly 6 limbs (48 == 6 * 8, the
    limbs_from_be::<6> debug_assert) and bn254_fq's 32 bytes are 4 limbs.""",
            logic="QF_BV",
            decls=f"""(declare-const len (_ BitVec 32))
(declare-const k (_ BitVec {W}))
(define-fun lenU () (_ BitVec {W}) {zx('len', W - 32)})
(define-fun wide ((x (_ BitVec {W}))) (_ BitVec {W + 10}) ((_ zero_extend 10) x))""",
            hyps=[],
            goal=conj(
                [
                    f"(=> (= lenU {bv(160, W)}) (and (= (bvurem lenU {bv(160, W)}) {bv(0, W)}) (= (bvudiv lenU {bv(160, W)}) {bv(1, W)})))",
                    f"(=> (= lenU {bv(288, W)}) (and (= (bvurem lenU {bv(288, W)}) {bv(0, W)}) (= (bvudiv lenU {bv(288, W)}) {bv(1, W)})))",
                    f"(=> (= lenU {bv(256, W)}) (= (bvadd {bv(128, W)} {bv(128, W)}) lenU))",
                    f"(=> (= lenU {bv(512, W)}) (= (bvadd {bv(256, W)} {bv(256, W)}) lenU))",
                    f"(= (bvsub {bv(64, W)} {bv(16, W)}) (bvmul {bv(6, W)} {bv(8, W)}))",
                    f"(= {bv(32, W)} (bvmul {bv(4, W)} {bv(8, W)}))",
                ]
                + bls_pair_claims(160, W)
                + bls_pair_claims(288, W)
                + bls_pair_claims(384, W)
            ),
            sources=src(
                BN254_RS,
                "bls12_381_g1_add",
                "bls12_381_g1_mul",
                "bls12_381_g1_multiexp",
                "bls12_381_g2_add",
                "bls12_381_g2_mul",
                "bls12_381_g2_multiexp",
                "bls12_381_pairing",
                "bls_fp",
                "limbs_from_be",
                "bn254_fq",
            ),
            consts=BLS_CONSTS,
        )
    )

theorem(
    Theorem(
        name="rust_keccak_ffi_return_codes",
        claim="""For ALL pointer nullness flags, lengths, output sizes, batch counts and indices on a
64-bit usize, keccak256 / keccak256_batch / input_bytes (keccak and bn254 wrappers):
  keccak256 returns Success EXACTLY when output is non-null, output_len >= 32 and the
    input is (null, 0), (non-null, 0) or (non-null, len > 0); on Success the 32-byte
    output slice fits in output_len, and slice::from_raw_parts was only called with a
    non-null pointer and len > 0 (zero length never touches the pointer);
  InvalidInput and InvalidOutputSize are returned exactly in the complementary cases;
  keccak256_batch builds its three `count`-element slices only when count > 0 and all
    three pointers are non-null, and returns Success without touching any pointer when
    count == 0; each index i < count is in bounds and i + 1 cannot overflow.""",
        logic="QF_BV",
        decls="""(declare-const inNull Bool)
(declare-const outNull Bool)
(declare-const len (_ BitVec 64))
(declare-const outLen (_ BitVec 64))
(declare-const count (_ BitVec 64))
(declare-const i (_ BitVec 64))
(declare-const insNull Bool)
(declare-const lensNull Bool)
(declare-const outsNull Bool)
; input_bytes: len == 0 -> Some(&[]); ptr.is_null() -> None; else Some(from_raw_parts(ptr, len))
(define-fun ibNone () Bool (and (not (= len #x0000000000000000)) inNull))
(define-fun ibCallsRaw () Bool (and (not (= len #x0000000000000000)) (not inNull)))
; keccak256 result codes: 0 Success, 1 InvalidInput, 2 InvalidOutputSize
(define-fun code () (_ BitVec 8)
  (ite outNull #x01 (ite (bvult outLen #x0000000000000020) #x02 (ite ibNone #x01 #x00))))
(define-fun rawReached () Bool (and (not outNull) (not (bvult outLen #x0000000000000020)) ibCallsRaw))
; keccak256_batch: count == 0 -> Success; any null -> InvalidInput; else three from_raw_parts
(define-fun bSlices () Bool (and (not (= count #x0000000000000000)) (not (or insNull lensNull outsNull))))
(define-fun bCode () (_ BitVec 8)
  (ite (= count #x0000000000000000) #x00 (ite (or insNull lensNull outsNull) #x01 #x00)))""",
        hyps=[],
        goal=conj(
            [
                "(= (= code #x00) (and (not outNull) (bvuge outLen #x0000000000000020) (or (= len #x0000000000000000) (not inNull))))",
                "(= (= code #x02) (and (not outNull) (bvult outLen #x0000000000000020)))",
                "(= (= code #x01) (or outNull (and (bvuge outLen #x0000000000000020) inNull (not (= len #x0000000000000000)))))",
                "(=> (= code #x00) (bvule #x0000000000000020 outLen))",
                "(=> rawReached (and (not inNull) (bvugt len #x0000000000000000) (= code #x00)))",
                "(=> (= count #x0000000000000000) (and (= bCode #x00) (not bSlices)))",
                "(=> bSlices (and (not insNull) (not lensNull) (not outsNull)))",
                "(=> (and bSlices (bvult i count)) (and (bvule (bvadd i #x0000000000000001) count) (bvugt (bvadd i #x0000000000000001) i)))",
            ]
        ),
        sources=src(KECCAK_RS, "input_bytes", "keccak256", "keccak256_batch") + src(BN254_RS, "input_bytes"),
        notes="""Pointer validity for the stated lengths (hence len * size_of::<T>() <= isize::MAX)
is the documented caller contract of every extern "C" function; the model checks the
null/length guard order the code itself enforces.""",
    )
)

# ===========================================================================
# 9. Gas, fee market, blob gas, modexp, hex
# ===========================================================================

for W in (64, 32):
    theorem(
        Theorem(
            name=f"word_count_exact_ceiling_u{W}",
            claim=f"""For ALL {W}-bit byte counts b: wordCount(b) = b / 32 + (b % 32 != 0) equals the exact
ceil(b / 32) computed without wrap in {W + 1} bits, for every b including the top 31
values, and never overflows.""",
            logic="QF_BV",
            decls=f"""(declare-const b (_ BitVec {W}))
(define-fun wc () (_ BitVec {W}) (bvadd (bvudiv b {bv(32, W)}) (ite (not (= (bvurem b {bv(32, W)}) {bv(0, W)})) {bv(1, W)} {bv(0, W)})))
(define-fun ceilExact () (_ BitVec {W + 1}) (bvudiv (bvadd ((_ zero_extend 1) b) {bv(31, W + 1)}) {bv(32, W + 1)}))""",
            hyps=[],
            goal=f"(= ((_ zero_extend 1) wc) ceilExact)",
            sources=src(GAS, "wordCount"),
            notes="""Found a real bug: the old overflow guard returned maxInt(usize) / 32 for every
b > maxInt(usize) - 31, one word less than ceil(b / 32). Fixed to the exact
division-and-remainder form (regression test "wordCount is the exact ceiling for the
top 64 usize values").""",
        )
    )

theorem(
    Theorem(
        name="memory_gas_cost_monotone_w16",
        claim="""At reduced width (16-bit usize/u64 sizes, 32-bit stand-in for the u128 intermediates),
for ALL current_size < new_size: wordCount is monotone, memoryWordsCost(w) = 3w + w^2/512
does not overflow its intermediate, new_cost >= current_cost so `new_cost - current_cost`
cannot underflow, and the result is that difference (saturated to the u64 stand-in).""",
        logic="QF_BV",
        decls="""(declare-const cur (_ BitVec 16))
(declare-const nw (_ BitVec 16))
(define-fun wc ((b (_ BitVec 16))) (_ BitVec 16)
  (bvadd (bvudiv b #x0020) (ite (not (= (bvurem b #x0020) #x0000)) #x0001 #x0000)))
(define-fun cost ((x (_ BitVec 16))) (_ BitVec 32)
  (let ((v ((_ zero_extend 16) x))) (bvadd (bvmul #x00000003 v) (bvudiv (bvmul v v) #x00000200))))
(define-fun costWide ((x (_ BitVec 16))) (_ BitVec 34)
  (let ((v ((_ zero_extend 18) x))) (bvadd (bvmul (_ bv3 34) v) (bvudiv (bvmul v v) (_ bv512 34)))))""",
        hyps=[("memoryGasCost proceeds only when new_size > current_size", "(bvugt nw cur)")],
        goal=conj(
            [
                "(bvuge (wc nw) (wc cur))",
                "(= ((_ zero_extend 2) (cost (wc nw))) (costWide (wc nw)))",
                "(bvuge (cost (wc nw)) (cost (wc cur)))",
            ]
        ),
        sources=src(GAS, "memoryGasCost", "memoryWordsCost", "wordCount"),
        consts=[ConstPin(GAS, r"^pub const MemoryGas: u64 = (\d+);", 3), ConstPin(GAS, r"^pub const QuadCoeffDiv: u64 = (\d+);", 512)],
        notes="Reduced-width model: squaring monotonicity at 64 bits is not solver-feasible.",
    )
)

FEE_DEFS = """; fee_market.zig calculateFeeDelta: min(maxInt(u64), fee * delta / max(1, target * denominator)) in u128
(define-fun feeDelta ((fee (_ BitVec 64)) (gd (_ BitVec 64)) (gt (_ BitVec 64))) (_ BitVec 64)
  (let ((inter (bvmul ((_ zero_extend 64) fee) ((_ zero_extend 64) gd)))
        (div0 (bvmul ((_ zero_extend 64) gt) #x00000000000000000000000000000008)))
  (let ((divisor (ite (bvult div0 #x00000000000000000000000000000001) #x00000000000000000000000000000001 div0)))
  (let ((q (bvudiv inter divisor)))
  ((_ extract 63 0) (ite (bvult #x0000000000000000ffffffffffffffff q) #x0000000000000000ffffffffffffffff q))))))
(define-fun MAXU64 () (_ BitVec 64) #xffffffffffffffff)
(define-fun upDelta () (_ BitVec 64)
  (let ((d (feeDelta parent (bvsub used target) target))) (ite (bvult #x0000000000000001 d) d #x0000000000000001)))
(define-fun raised () (_ BitVec 128) (bvadd ((_ zero_extend 64) parent) ((_ zero_extend 64) upDelta)))
(define-fun downDelta () (_ BitVec 64) (feeDelta parent (bvsub target used) target))
(define-fun nextBaseFee () (_ BitVec 64)
  (ite (= used target) parent
  (ite (bvugt used target)
       ((_ extract 63 0) (ite (bvult raised #x0000000000000000ffffffffffffffff) raised #x0000000000000000ffffffffffffffff))
       (ite (bvuge parent downDelta) (bvsub parent downDelta) #x0000000000000000))))"""

theorem(
    Theorem(
        name="eip1559_next_base_fee_direction",
        claim="""For ALL u64 parent base fee, gas used and gas target (no clamp assumed): nextBaseFee
leaves the fee unchanged at target; above target returns exactly
min(parent + max(1, delta), maxInt(u64)), which is strictly greater than parent unless
parent is already maxInt(u64) (never frozen); below target returns parent -| delta <= parent.
The u128 sum and the saturating cast cannot overflow.""",
        logic="QF_BV",
        decls="(declare-const parent (_ BitVec 64))\n(declare-const used (_ BitVec 64))\n(declare-const target (_ BitVec 64))\n"
        + FEE_DEFS,
        hyps=[],
        goal=conj(
            [
                "(=> (= used target) (= nextBaseFee parent))",
                "(=> (bvugt used target) (bvult raised #x00000000000000020000000000000000))",
                "(=> (bvugt used target) (or (bvugt nextBaseFee parent) (= parent MAXU64)))",
                "(=> (and (bvugt used target) (= parent MAXU64)) (= nextBaseFee MAXU64))",
                "(=> (bvult used target) (bvule nextBaseFee parent))",
            ]
        ),
        sources=src(FEE, "nextBaseFee", "calculateFeeDelta"),
        consts=[ConstPin(FEE, r"^pub const BASE_FEE_CHANGE_DENOMINATOR: u64 = (\d+);", 8)],
        timeout=300,
    )
)

theorem(
    Theorem(
        name="eip1559_fee_delta_bound_w8",
        claim="""At reduced width (8-bit u64 stand-ins, 16-bit stand-in for u128), for ALL fee, target
> 0 and gas deltas <= target (the EIP-1559 elasticity bound: gas used <= 2 * target):
calculateFeeDelta(fee, delta, target, 8) <= fee / 8, so one block moves the base fee by at
most 12.5% and the below-target `parent -| delta` never actually saturates.""",
        logic="QF_BV",
        decls="""(declare-const fee (_ BitVec 8))
(declare-const gd (_ BitVec 8))
(declare-const gt (_ BitVec 8))
(define-fun delta () (_ BitVec 8)
  (let ((inter (bvmul ((_ zero_extend 8) fee) ((_ zero_extend 8) gd)))
        (div0 (bvmul ((_ zero_extend 8) gt) #x0008)))
  (let ((divisor (ite (bvult div0 #x0001) #x0001 div0)))
  (let ((q (bvudiv inter divisor)))
  ((_ extract 7 0) (ite (bvult #x00ff q) #x00ff q))))))""",
        hyps=[("gas target > 0", "(not (= gt #x00))"), ("|gas used - target| <= target", "(bvule gd gt)")],
        goal="(and (bvule delta (bvudiv fee #x08)) (bvule delta fee))",
        sources=src(FEE, "calculateFeeDelta", "nextBaseFee"),
        notes="""Reduced-width model: division by a symbolic divisor of a symbolic product times out
at 16 bits; the formula is width-generic (u64 operands, u128 intermediate).""",
    )
)

theorem(
    Theorem(
        name="eip1559_effective_gas_price_bounds",
        claim="""For ALL u64 base fee, max fee and max priority fee: getEffectiveGasPrice never overflows
(`max_fee - base` runs only when max_fee >= base, and base + priority <= max_fee), the
effective price is between base and max_fee, the miner fee is
min(max_priority, max_fee - base) <= max_priority, and effective = base + miner fee.""",
        logic="QF_BV",
        decls="""(declare-const base (_ BitVec 64))
(declare-const maxFee (_ BitVec 64))
(declare-const maxPrio (_ BitVec 64))
(define-fun prio () (_ BitVec 64) (ite (bvult maxPrio (bvsub maxFee base)) maxPrio (bvsub maxFee base)))
(define-fun eff () (_ BitVec 64) (bvadd base prio))""",
        hyps=[("the normal path: max_fee_per_gas >= base_fee_per_gas", "(bvuge maxFee base)")],
        goal=conj(
            [
                "(bvule (bvadd ((_ zero_extend 1) base) ((_ zero_extend 1) prio)) ((_ zero_extend 1) maxFee))",
                "(and (bvuge eff base) (bvule eff maxFee))",
                "(bvule prio maxPrio)",
                "(= eff (bvadd base prio))",
            ]
        ),
        sources=src(FEE, "getEffectiveGasPrice"),
    )
)

BLOB_CONSTS = [
    ConstPin(BLOB, r"^pub const BLOB_GAS_PER_BLOB = (\d+);", BLOB_GAS_PER_BLOB),
    ConstPin(BLOB, r"^pub const BLOB_BASE_COST: u64 = (\d+);", BLOB_BASE_COST),
]

theorem(
    Theorem(
        name="blob_excess_gas_schedule_exact",
        claim="""For ALL u64 parent excess blob gas, parent blob gas used and schedule targets:
calculateExcessBlobGasForSchedule's u128 sums cannot overflow and the result equals the
EIP-4844 / EIP-7691 excess max(0, excess + used - GAS_PER_BLOB * target), saturated to
maxInt(u64).""",
        logic="QF_BV",
        decls=f"""(declare-const excess (_ BitVec 64))
(declare-const used (_ BitVec 64))
(declare-const target (_ BitVec 64))
(define-fun parentGas () (_ BitVec 128) (bvadd ((_ zero_extend 64) excess) ((_ zero_extend 64) used)))
(define-fun targetGas () (_ BitVec 128) (bvmul {bv(BLOB_GAS_PER_BLOB, 128)} ((_ zero_extend 64) target)))
(define-fun result () (_ BitVec 64)
  (ite (bvult parentGas targetGas) #x0000000000000000
  (let ((d (bvsub parentGas targetGas)))
    (ite (bvule d #x0000000000000000ffffffffffffffff) ((_ extract 63 0) d) #xffffffffffffffff))))
(define-fun exactPos () (_ BitVec 200)
  (bvsub (bvadd ((_ zero_extend 136) excess) ((_ zero_extend 136) used)) (bvmul {bv(BLOB_GAS_PER_BLOB, 200)} ((_ zero_extend 136) target))))
(define-fun exactNeg () Bool
  (bvult (bvadd ((_ zero_extend 136) excess) ((_ zero_extend 136) used)) (bvmul {bv(BLOB_GAS_PER_BLOB, 200)} ((_ zero_extend 136) target))))""",
        hyps=[],
        goal=conj(
            [
                "(= ((_ zero_extend 72) parentGas) (bvadd ((_ zero_extend 136) excess) ((_ zero_extend 136) used)))",
                f"(= ((_ zero_extend 72) targetGas) (bvmul {bv(BLOB_GAS_PER_BLOB, 200)} ((_ zero_extend 136) target)))",
                "(= result (ite exactNeg #x0000000000000000 (ite (bvule exactPos ((_ zero_extend 136) #xffffffffffffffff)) ((_ extract 63 0) exactPos) #xffffffffffffffff)))",
            ]
        ),
        sources=src(BLOB, "calculateExcessBlobGasForSchedule", "calculateExcessBlobGas"),
        consts=BLOB_CONSTS,
    )
)

theorem(
    Theorem(
        name="blob_eip7918_reserve_ceiling_equiv",
        claim="""For ALL u256 parent base fees > 0 and true blob base fees (u256): the u512 ceiling
reserve = (BLOB_BASE_COST * base + GAS_PER_BLOB - 1) / GAS_PER_BLOB is <= 2^252 (its
@intCast to u256 cannot fail; the bound is attained at base = 2^256 - 15, so the source
comment's strict `< 2^252` is off by one but harmless), and with fee = min(true_fee, reserve) (the
fakeExponentialCapped cap contract) the test `fee < reserve` is EXACTLY the EELS
reserve-price condition BLOB_BASE_COST * base > GAS_PER_BLOB * true_fee.""",
        logic="QF_BV",
        decls=f"""(declare-const base Word)
(declare-const trueFee Word)
(define-fun w512 ((x Word)) (_ BitVec 512) ((_ zero_extend 256) x))
(define-fun reserve512 () (_ BitVec 512)
  (bvudiv (bvadd (bvmul {bv(BLOB_BASE_COST, 512)} (w512 base)) {bv(BLOB_GAS_PER_BLOB - 1, 512)}) {bv(BLOB_GAS_PER_BLOB, 512)}))
(define-fun reserve () Word ((_ extract 255 0) reserve512))
(define-fun fee () Word (ite (bvuge trueFee reserve) reserve trueFee))
(define-fun eels () Bool (bvugt (bvmul {bv(BLOB_BASE_COST, 512)} (w512 base)) (bvmul {bv(BLOB_GAS_PER_BLOB, 512)} (w512 trueFee))))""",
        hyps=[("branch guard: parent_base_fee_per_gas > 0", f"(bvugt base {w(0)})")],
        goal=conj([f"(bvule reserve512 {bv(1 << 252, 512)})", "(= (bvult fee reserve) eels)"]),
        sources=src(BLOB, "calculateExcessBlobGasEip7918", "fakeExponentialCapped"),
        consts=BLOB_CONSTS,
        timeout=180,
    )
)

theorem(
    Theorem(
        name="blob_mul_div_u128_step_invariant",
        claim="""For ALL u128 divisors c != 0 and remainders rem < c (established by mulDivU128's
`hi >= c -> null` guard and preserved by the loop): one restoring-division step
(shift in the top bit of lo, track the shifted-out rem bit rem_msb, subtract c when
rem_msb != 0 or rem >= c) keeps rem' < c and satisfies the exact 130-bit identity
2 * rem + top_bit = q_bit * c + rem', so after 128 steps q = floor(prod / c).""",
        logic="QF_BV",
        decls="""(declare-const lo (_ BitVec 128))
(declare-const rem (_ BitVec 128))
(declare-const c (_ BitVec 128))
(define-fun topBit () (_ BitVec 128) (bvlshr lo #x0000000000000000000000000000007f))
(define-fun remMsb () (_ BitVec 128) (bvlshr rem #x0000000000000000000000000000007f))
(define-fun rem1 () (_ BitVec 128) (bvor (bvshl rem #x00000000000000000000000000000001) topBit))
(define-fun sub () Bool (or (not (= remMsb #x00000000000000000000000000000000)) (bvuge rem1 c)))
(define-fun rem2 () (_ BitVec 128) (ite sub (bvsub rem1 c) rem1))
(define-fun wide ((x (_ BitVec 128))) (_ BitVec 130) ((_ zero_extend 2) x))""",
        hyps=[("divisor nonzero (std.debug.assert(c != 0))", "(not (= c #x00000000000000000000000000000000))"), ("invariant rem < c", "(bvult rem c)")],
        goal=conj(
            [
                "(bvult rem2 c)",
                "(= (bvadd (bvmul (wide rem) (_ bv2 130)) (wide topBit)) (bvadd (ite sub (wide c) (_ bv0 130)) (wide rem2)))",
            ]
        ),
        sources=src(BLOB, "mulDivU128"),
    )
)


def _clz8(x: str) -> str:
    out = bv(8, 64)
    for bit in range(8):
        out = f"(ite (= ((_ extract {bit} {bit}) {x}) #b1) {bv(7 - bit, 64)} {out})"
    return out


def _clz256(x: str) -> str:
    out = w(256)
    for bit in range(256):
        out = f"(ite (= ((_ extract {bit} {bit}) {x}) #b1) {w(255 - bit)} {out})"
    return out


def _modexp_head() -> str:
    lines = [byte_decls("e", 32)]
    lines.append("(declare-const expLen (_ BitVec 64))")
    lines.append("(declare-const expBytesLen (_ BitVec 64))")
    lines.append("(declare-const cost (_ BitVec 64))")
    lines.append(
        "(define-fun headLen () (_ BitVec 64) (ite (bvult expLen #x0000000000000020) expLen #x0000000000000020))"
    )
    lines.append(
        "(define-fun present () (_ BitVec 64) (ite (bvult expBytesLen headLen) expBytesLen headLen))"
    )
    # leading_zeros: first i < present with e_i != 0, else present
    lz = "present"
    for i in reversed(range(32)):
        lz = f"(ite (and (bvult {bv(i, 64)} present) (not (= e{i} #x00))) {bv(i, 64)} {lz})"
    lines.append(f"(define-fun lz () (_ BitVec 64) {lz})")
    first = "#x00"
    for i in reversed(range(32)):
        first = f"(ite (= lz {bv(i, 64)}) e{i} {first})"
    lines.append(f"(define-fun firstNz () (_ BitVec 8) {first})")
    lines.append(f"(define-fun firstBits () (_ BitVec 64) (bvsub {bv(8, 64)} {_clz8('firstNz')}))")
    lines.append(
        "(define-fun headBits () (_ BitVec 64) (ite (= lz present) #x0000000000000000"
        " (bvadd (bvmul (bvsub (bvsub headLen lz) #x0000000000000001) #x0000000000000008) firstBits)))"
    )
    hv = concat([f"(ite (bvult {bv(i, 64)} present) e{i} #x00)" for i in range(32)])
    lines.append(
        f"(define-fun headValue () Word (bvlshr {hv} ((_ zero_extend 192) (bvmul (bvsub #x0000000000000020 headLen) #x0000000000000008))))"
    )
    lines.append(f"(define-fun specBits () Word (bvsub {w(256)} {_clz256('headValue')}))")
    lines.append(
        "(define-fun headIter () (_ BitVec 64) (ite (= headBits #x0000000000000000) #x0000000000000000 (bvsub headBits #x0000000000000001)))"
    )
    lines.append(
        "(define-fun longTerm () (_ BitVec 128) (bvadd (bvmul ((_ zero_extend 64) (bvsub expLen #x0000000000000020)) ((_ zero_extend 64) cost)) ((_ zero_extend 64) headIter)))"
    )
    lines.append(
        "(define-fun adjusted () (_ BitVec 64) (ite (bvule expLen #x0000000000000020) headIter"
        " (ite (bvugt longTerm #x0000000000000000ffffffffffffffff) #xffffffffffffffff ((_ extract 63 0) longTerm))))"
    )
    lines.append(
        "(define-fun iterations () (_ BitVec 64) (ite (bvult adjusted #x0000000000000001) #x0000000000000001 adjusted))"
    )
    return "\n".join(lines)


theorem(
    Theorem(
        name="modexp_exponent_head_bitlength_exact",
        claim="""For ALL declared exponent lengths exp_len, provided exponent byte counts and exponent
bytes (64-bit usize): exponentHeadBitLength(exp_bytes, min(exp_len, 32)) equals the bit
length of the EIP-198 exponent head (its first min(exp_len, 32) bytes, right-padded with
zeros when call data ends early), every subtraction in it and in
calculateModexpIterations is non-negative, the u128 long-exponent term
(exp_len - 32) * cost + head_iterations cannot overflow (cost in {8, 16}), and the
iteration count is >= 1.""",
        logic="QF_BV",
        decls=_modexp_head(),
        hyps=[("calculateGas passes long_byte_cost 16 (Osaka) or 8", "(or (= cost #x0000000000000008) (= cost #x0000000000000010))")],
        goal=conj(
            [
                "(=> (not (= lz present)) (bvuge (bvsub headLen lz) #x0000000000000001))",
                "(= ((_ zero_extend 192) headBits) specBits)",
                f"(bvule headBits {bv(256, 64)})",
                "(=> (bvugt expLen #x0000000000000020) (bvule ((_ zero_extend 1) longTerm)"
                " (bvadd (bvmul ((_ zero_extend 65) (bvsub expLen #x0000000000000020)) ((_ zero_extend 65) cost)) ((_ zero_extend 65) headIter))))",
                "(bvuge iterations #x0000000000000001)",
            ]
        ),
        sources=src(MODEXP, "exponentHeadBitLength", "calculateModexpIterations"),
        timeout=300,
    )
)

for W in (64, 32):
    theorem(
        Theorem(
            name=f"hex_to_bytes_index_bounds_u{W}",
            claim=f"""For ALL {W}-bit hex string lengths and loop indices of hexToBytes past its guards
(len >= 2, even digit count), hex_digits[i] and hex_digits[i + 1] are in bounds,
bytes[i / 2] is inside the `digits / 2` allocation and `i += 2` cannot overflow; and for
ALL hex-digit bytes c, hexCharToValue returns the digit value (<= 15, and c is recovered
from it), so `high * 16 + low` fits u8 without wrapping.""",
            logic="QF_BV",
            decls=f"""(declare-const L (_ BitVec {W}))
(declare-const i (_ BitVec {W}))
(declare-const c (_ BitVec 8))
(declare-const hi (_ BitVec 8))
(declare-const lo (_ BitVec 8))
(define-fun D () (_ BitVec {W}) (bvsub L {bv(2, W)}))
(define-fun isDigit () Bool (and (bvuge c #x30) (bvule c #x39)))
(define-fun isLower () Bool (and (bvuge c #x61) (bvule c #x66)))
(define-fun isUpper () Bool (and (bvuge c #x41) (bvule c #x46)))
(define-fun hexVal () (_ BitVec 8)
  (ite isDigit (bvsub c #x30) (ite isLower (bvadd (bvsub c #x61) #x0a) (bvadd (bvsub c #x41) #x0a))))""",
            hyps=[
                ("guard: hex.len >= 2 (`0x` prefix)", f"(bvuge L {bv(2, W)})"),
                ("guard: hex_digits.len % 2 == 0", f"(= (bvurem D {bv(2, W)}) {bv(0, W)})"),
                ("loop condition: i < hex_digits.len", "(bvult i D)"),
                ("loop invariant: i is even (i = 0, i += 2)", f"(= (bvurem i {bv(2, W)}) {bv(0, W)})"),
            ],
            goal=conj(
                [
                    "(bvult (bvadd i " + bv(1, W) + ") D)",
                    f"(bvult (bvudiv i {bv(2, W)}) (bvudiv D {bv(2, W)}))",
                    f"(bvule (bvadd i {bv(2, W)}) D)",
                    f"(bvugt (bvadd i {bv(2, W)}) i)",
                    "(=> (or isDigit isLower isUpper) (bvule hexVal #x0f))",
                    "(=> (or isDigit isLower isUpper) (= (bvadd (ite isDigit #x30 (ite isLower #x57 #x37)) hexVal) c))",
                    "(=> (and (bvule hi #x0f) (bvule lo #x0f)) (bvule (bvadd ((_ zero_extend 8) (bvmul hi #x10)) ((_ zero_extend 8) lo)) #x00ff))",
                    "(=> (bvule hi #x0f) (= ((_ zero_extend 8) (bvmul hi #x10)) (bvmul ((_ zero_extend 8) hi) #x0010)))",
                ]
            ),
            sources=src(HEX, "hexToBytes", "hexCharToValue"),
        )
    )

# ---------------------------------------------------------------------------
# Solving
# ---------------------------------------------------------------------------


@dataclasses.dataclass
class Job:
    theorem: str
    kind: str  # "proof" or "vacuity"
    path: Path
    expected: str
    timeout: int = 0
    solver: str = ""


@dataclasses.dataclass
class Outcome:
    job: Job
    solver: str
    answer: str
    seconds: float
    detail: str = ""


def solver_cmd(solver: str, path: Path, timeout: int) -> List[str]:
    if solver == "bitwuzla":
        return ["bitwuzla", f"--time-limit={timeout * 1000}", str(path)]
    return ["z3", f"-T:{timeout}", str(path)]


def run_solver(solver: str, job: Job, timeout: int) -> Outcome:
    t0 = time.monotonic()
    try:
        proc = subprocess.run(solver_cmd(solver, job.path, timeout), capture_output=True, text=True, timeout=timeout + 5)
    except subprocess.TimeoutExpired:
        return Outcome(job, solver, "timeout", time.monotonic() - t0)
    dt = time.monotonic() - t0
    lines = [l.strip() for l in proc.stdout.splitlines() if l.strip()]
    answer = lines[0] if lines else "error"
    if answer == "timeout":  # z3 -T prints `timeout`
        return Outcome(job, solver, "timeout", dt)
    if answer not in ("sat", "unsat", "unknown"):
        return Outcome(job, solver, "error", dt, (proc.stdout + proc.stderr).strip()[:2000])
    detail = ""
    if answer != job.expected and answer == "sat":
        detail = counterexample(solver, job.path, timeout)
    return Outcome(job, solver, answer, dt, detail)


def counterexample(solver: str, path: Path, timeout: int) -> str:
    text = path.read_text().replace("(check-sat)\n(exit)", "(check-sat)\n(get-model)\n(exit)")
    text = text.replace("(set-logic", "(set-option :produce-models true)\n(set-logic", 1)
    cex = path.with_suffix(".cex.smt2")
    cex.write_text(text)
    try:
        proc = subprocess.run(solver_cmd(solver, cex, timeout), capture_output=True, text=True, timeout=timeout + 5)
        return proc.stdout.strip()[:4000]
    except subprocess.TimeoutExpired:
        return "(counterexample extraction timed out)"
    finally:
        cex.unlink()


def evaluate(selected: Sequence[Theorem], outcomes: Sequence[Outcome]) -> Tuple[List[str], List[str]]:
    """Fail-closed verdicts. Returns (table rows, failures)."""
    by_theorem: Dict[str, List[Outcome]] = {}
    for o in outcomes:
        by_theorem.setdefault(o.job.theorem, []).append(o)
    rows: List[str] = []
    failures: List[str] = []
    for t in selected:
        os_ = by_theorem.get(t.name, [])
        proof = [o for o in os_ if o.job.kind == "proof"]
        vac = [o for o in os_ if o.job.kind == "vacuity"]
        ok_proof = bool(proof) and all(o.answer == "unsat" for o in proof) and not t.structural_error
        ok_vac = all(o.answer == "sat" for o in vac)
        res = "unsat" if ok_proof else ("/".join(sorted({o.answer for o in proof})) or "missing")
        if t.structural_error:
            res = "STRUCT"
        vres = "n/a" if not vac else ("sat" if ok_vac else "/".join(sorted({o.answer for o in vac})))
        secs = max((o.seconds for o in os_), default=0.0)
        rows.append(f"{t.name:44s} {res:8s} {vres:8s} {secs:7.2f}s  {'PASS' if ok_proof and ok_vac else 'FAIL'}")
        if t.structural_error:
            failures.append(f"{t.name}: {t.structural_error}")
        if not proof:
            failures.append(f"{t.name}: no proof query was solved")
        for o in proof:
            if o.answer != "unsat":
                failures.append(f"{t.name} [{o.solver}]: expected unsat, got {o.answer}")
                if o.detail:
                    failures.append("  counterexample / output:\n    " + o.detail.replace("\n", "\n    "))
        for o in vac:
            if o.answer != "sat":
                failures.append(f"{t.name} vacuity [{o.solver}]: hypotheses gave {o.answer}, expected sat")
                if o.detail:
                    failures.append("  output:\n    " + o.detail.replace("\n", "\n    "))
    return rows, failures


# ---------------------------------------------------------------------------
# Model pins (drift guard) and committed-proof freshness
# ---------------------------------------------------------------------------


def all_sources(theorems: Optional[Sequence[Theorem]] = None) -> List[SourceRef]:
    seen: Dict[str, SourceRef] = {}
    for t in THEOREMS if theorems is None else theorems:
        for ref in t.sources:
            seen[ref.key] = ref
    return sorted(seen.values(), key=lambda r: r.key)


def pin_counts(refs: Sequence[SourceRef]) -> Dict[str, int]:
    out = {"zig": 0, "rust": 0, "ts": 0}
    for r in refs:
        out[r.lang] += 1
    return out


def check_pins(update: bool) -> List[str]:
    errs: List[str] = []
    current: Dict[str, str] = {}
    for ref in all_sources():
        try:
            current[ref.key] = fn_hash(ref)
        except (LookupError, OSError) as e:
            errs.append(f"{ref.key}: {e}")
    if errs:
        return errs  # never write pins for sources that cannot be read
    if update:
        PINS_FILE.write_text(json.dumps(current, indent=2, sort_keys=True) + "\n")
        return []
    # Fail closed: a missing pin file must never be regenerated silently, or
    # unreviewed source drift would pass as "proved".
    if not PINS_FILE.exists():
        return [f"{PINS_FILE.name} is missing; review the SMT models and run --update-pins"]
    pinned = json.loads(PINS_FILE.read_text())
    for key, h in current.items():
        if key not in pinned:
            errs.append(f"{key}: no pin; review the model and run --update-pins")
        elif pinned[key] != h:
            errs.append(f"{key}: source changed since the SMT model was reviewed (pin {pinned[key]}, now {h})")
    for key in sorted(set(pinned) - set(current)):
        errs.append(f"{key}: stale pin for a function no theorem models; run --update-pins")
    return errs


def check_consts(theorems: Sequence[Theorem]) -> List[str]:
    errs: List[str] = []
    seen = set()
    for t in theorems:
        for c in t.consts:
            if (c.path, c.pattern) in seen:
                continue
            seen.add((c.path, c.pattern))
            try:
                e = c.check()
            except (LookupError, OSError) as ex:
                e = f"{c.path}: {ex}"
            if e:
                errs.append(f"{t.name}: {e}")
    return errs


def render_all(theorems: Sequence[Theorem], no_vacuity: bool) -> Tuple[Dict[Path, str], List[str]]:
    out: Dict[Path, str] = {}
    errs: List[str] = []
    for t in theorems:
        if t.structural_error:
            errs.append(f"{t.name}: {t.structural_error}")
            continue
        try:
            out[PROOFS / f"{t.name}.smt2"] = t.render(vacuity=False)
            if t.hyps and not no_vacuity:
                out[PROOFS / "vacuity" / f"{t.name}.smt2"] = t.render(vacuity=True)
        except (LookupError, OSError) as e:
            errs.append(f"{t.name}: {e}")
    return out, errs


def check_proof_files(theorems: Sequence[Theorem], full: bool) -> List[str]:
    """Committed `.smt2` files must be byte-identical to the generator's output."""
    expected, errs = render_all(theorems, no_vacuity=False)
    for path, text in sorted(expected.items()):
        rel = path.relative_to(HERE)
        if not path.exists():
            errs.append(f"{rel}: missing; regenerate with --emit-only")
        elif path.read_text() != text:
            errs.append(f"{rel}: differs from the generator (stale or hand-edited); regenerate with --emit-only")
    if full:
        present = set(PROOFS.glob("*.smt2")) | set((PROOFS / "vacuity").glob("*.smt2"))
        for path in sorted(present - set(expected)):
            errs.append(f"{path.relative_to(HERE)}: no theorem generates this file; delete it")
    return errs


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def main(argv: Optional[Sequence[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--solver", choices=["auto", "bitwuzla", "z3", "both"], default="auto")
    ap.add_argument("--only", default="", help="regex; run only matching theorems")
    ap.add_argument("--timeout", type=int, default=120, help="per-query solver timeout in seconds")
    ap.add_argument("--jobs", type=int, default=0, help="parallel solver processes (default: CPU count)")
    ap.add_argument("--no-vacuity", action="store_true", help="skip hypothesis consistency checks")
    ap.add_argument("--update-pins", action="store_true", help="re-pin modelled sources after review")
    ap.add_argument(
        "--check-pins",
        action="store_true",
        help="verify model pins, constants and committed .smt2 freshness without a solver or writing files",
    )
    ap.add_argument("--emit-only", action="store_true", help="write .smt2 files without solving")
    ap.add_argument("--list", action="store_true", help="list theorems and exit")
    args = ap.parse_args(argv)

    if args.list:
        for t in THEOREMS:
            print(f"{t.name:44s} {t.logic}" + (f"  [{t.solver}]" if t.solver else ""))
        return 0

    t_start = time.monotonic()
    selected = [t for t in THEOREMS if re.search(args.only, t.name)]
    if not selected:
        print(f"error: no theorem matches --only {args.only!r}", file=sys.stderr)
        return 2
    refs = all_sources()
    counts = pin_counts(refs)

    if args.check_pins:
        failures = [f"model pin: {e}" for e in check_pins(False)]
        failures += [f"constant: {e}" for e in check_consts(selected)]
        failures += [f"proof file: {e}" for e in check_proof_files(selected, full=not args.only)]
        total = time.monotonic() - t_start
        if failures:
            print(f"SMT pin check FAILED ({len(failures)} problem(s)) in {total:.2f}s", file=sys.stderr)
            for f in failures:
                print(f"  - {f}", file=sys.stderr)
            return 1
        print(
            f"SMT pin check OK: {len(selected)} theorems, {len(refs)} source pins verified "
            f"(zig={counts['zig']} rust={counts['rust']} ts={counts['ts']}), committed proofs fresh, in {total:.2f}s"
        )
        return 0

    solvers: List[str] = []
    fallback: Optional[str] = None
    if not args.emit_only:
        if args.solver == "auto":
            solvers = ["bitwuzla"] if shutil.which("bitwuzla") else ["z3"] if shutil.which("z3") else []
            if solvers == ["bitwuzla"] and shutil.which("z3"):
                fallback = "z3"
        elif args.solver == "both":
            solvers = ["bitwuzla", "z3"]
        else:
            solvers = [args.solver]
        forced = sorted({t.solver for t in selected if t.solver})
        missing = [s for s in list(solvers) + forced if not shutil.which(s)]
        if not solvers or missing:
            print(f"error: solver not found on PATH: {missing or 'z3/bitwuzla'}", file=sys.stderr)
            return 2

    failures: List[str] = []
    rendered, errs = render_all(selected, args.no_vacuity)
    failures += errs
    PROOFS.mkdir(exist_ok=True)
    (PROOFS / "vacuity").mkdir(exist_ok=True)
    # Purge stale proofs only on a full run; `--only` leaves other committed files intact.
    if not args.only:
        for stale in list(PROOFS.glob("*.smt2")) + list((PROOFS / "vacuity").glob("*.smt2")):
            if stale not in rendered:
                stale.unlink()
    jobs: List[Job] = []
    for t in selected:
        p = PROOFS / f"{t.name}.smt2"
        if p not in rendered:
            continue
        p.write_text(rendered[p])
        jobs.append(Job(t.name, "proof", p, "unsat", t.timeout, t.solver))
        v = PROOFS / "vacuity" / f"{t.name}.smt2"
        if v in rendered:
            v.write_text(rendered[v])
            jobs.append(Job(t.name, "vacuity", v, "sat", t.timeout, t.solver))

    failures += [f"model pin: {e}" for e in check_pins(args.update_pins)]
    failures += [f"constant: {e}" for e in check_consts(selected)]

    solver_desc = ", ".join(solvers) if solvers else "none (--emit-only)"
    print(f"Voltaire SMT suite: {len(selected)} theorems, {len(jobs)} queries, solver(s): {solver_desc}")
    print(f"proof files: {PROOFS.relative_to(REPO)}/")
    if args.emit_only:
        if failures:
            for f in failures:
                print(f"  - {f}", file=sys.stderr)
            return 1
        return 0

    outcomes: List[Outcome] = []
    workers = args.jobs or max(2, os.cpu_count() or 4)
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        futs = [
            pool.submit(run_solver, s, j, max(args.timeout, j.timeout)) for j in jobs for s in ([j.solver] if j.solver else solvers)
        ]
        outcomes = [f.result() for f in futs]
        if fallback:
            retry = [i for i, o in enumerate(outcomes) if o.answer not in ("sat", "unsat") and not o.job.solver]
            again = [pool.submit(run_solver, fallback, outcomes[i].job, max(args.timeout, outcomes[i].job.timeout)) for i in retry]
            for i, fut in zip(retry, again):
                outcomes[i] = fut.result()

    rows, verdicts = evaluate(selected, outcomes)
    failures += verdicts
    print()
    print(f"{'theorem':44s} {'result':8s} {'vacuity':8s} {'time':>8s}")
    print("-" * 76)
    for r in rows:
        print(r)
    total = time.monotonic() - t_start
    solve_secs = sum(o.seconds for o in outcomes)
    n_vac = sum(1 for j in jobs if j.kind == "vacuity")
    ok_vac = sum(1 for o in outcomes if o.job.kind == "vacuity" and o.answer == "sat")
    ok_proof = sum(1 for o in outcomes if o.job.kind == "proof" and o.answer == "unsat")
    print("-" * 76)
    print(
        f"SMT summary: theorems={len(selected)} proved_unsat={ok_proof} vacuity_sat={ok_vac}/{n_vac} "
        f"pins={len(refs)} (zig={counts['zig']} rust={counts['rust']} ts={counts['ts']}) "
        f"solver_cpu={solve_secs:.2f}s wall={total:.2f}s"
    )
    if failures:
        print(f"FAILED ({len(failures)} problem(s)) in {total:.2f}s")
        for f in failures:
            print(f"  - {f}")
        return 1
    print(f"ALL {len(selected)} THEOREMS PROVED (unsat), all vacuity checks sat, pins OK in {total:.2f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
