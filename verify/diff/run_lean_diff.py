#!/usr/bin/env python3
"""Three-way differential fuzzer: Lean executable spec vs production Zig vs production TypeScript.

Run from the repository root after building the three oracles:

    (cd verify/lean && lake build)                 # verify/lean/.lake/build/bin/voltaire-lean-ref
    zig build lean-diff-oracle                     # zig-out/bin/voltaire-oracle-zig
    pnpm install --frozen-lockfile                 # TS oracle imports packages/voltaire-ts/src
    python3 verify/diff/run_lean_diff.py --seed 1 --count 20000 --report differential.json
    python3 verify/diff/run_lean_diff.py --self-test

Every generated request is a line of the protocol documented in `verify/lean/VoltaireSpec/Main.lean`.
The same line goes to every oracle that implements the op; responses must match byte-for-byte.
The run fails (exit 1) on any mismatch, any oracle crash or short read, any `ERR bad-request`
(the generator only emits well-formed requests), any `NA` outside (zig, RLP_ENC), or any wrong
answer to the fixed known-answer anchors. Stdlib only; deterministic for a given --seed.

--report records the shortest failing line observed, with all participating responses.
Equal lengths keep the first failure. The console limit never truncates the saved example.
The self-test report excludes intentional corruption.
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import random
import shlex
import subprocess
import sys
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
P = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F
MAX = (1 << 256) - 1
HALF_N = N >> 1

ORACLES = ("lean", "zig", "ts")
TS_UNSUPPORTED = {"SUBMOD", "POWMOD"}
NA_ALLOWED = {("zig", "RLP_ENC")}

# Fixed known answers: a run where all three oracles agree on garbage still fails here.
ANCHORS: Sequence[Tuple[str, str]] = (
    ("PING", "PONG"),
    ("KECCAK -", "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"),
    ("KECCAK 616263", "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45"),
    ("ADDMOD 1 2 3", "0"),
    ("ADDMOD 5 6 0", "0"),
    ("MULMOD %x %x 7" % (MAX, MAX), "1"),
    ("U256_WRAP %x 1" % MAX, "0 %x %x" % (MAX - 1, MAX)),
    ("RLP_ENC [636174,646f67]", "c88363617483646f67"),
    ("RLP_ENC -", "80"),
    ("RLP_ENC []", "c0"),
    ("RLP_DEC 8100", "ERR"),
    ("RLP_DEC c88363617483646f67", "OK [636174,646f67]"),
    ("HEX_ENC 0aff", "0x0aff"),
    ("HEX_DEC 0xDeAd", "OK dead"),
    ("HEX_DEC 0xabc", "ERR"),
    ("ADDR_FROMABI 01" + "00" * 31, "ERR"),
    ("SIG_CHECK 1 0", "0 1"),  # Zero is below the bound but invalid.
    ("SIG_CHECK 0 1", "0 1"),  # An invalid r does not change the s bound.
    ("SIG_CHECK 1 1", "1 1"),
    ("SIG_CHECK 1 %x" % HALF_N, "1 1"),
    ("SIG_CHECK 1 %x" % (HALF_N + 1), "0 0"),
    ("SIG_NORM %x 1b" % (N - 1), "1 1c"),
    ("SIG_NORM %x 0" % (N - 1), "1 1"),
    ("SIG_NORM %x 25" % (N - 1), "1 26"),
)


# --------------------------------------------------------------------------- oracles


class OracleError(RuntimeError):
    pass


class Oracle:
    """One long-lived oracle process speaking the line protocol."""

    def __init__(self, name: str, argv: List[str]) -> None:
        self.name = name
        self.argv = argv
        try:
            self.proc = subprocess.Popen(
                argv, cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=sys.stderr, text=True, bufsize=1,
            )
        except OSError as e:
            raise OracleError(f"{name}: cannot start {argv}: {e}") from e

    def ask(self, line: str) -> str:
        assert self.proc.stdin is not None and self.proc.stdout is not None
        try:
            self.proc.stdin.write(line + "\n")
            self.proc.stdin.flush()
        except (BrokenPipeError, OSError) as e:
            raise OracleError(f"{self.name}: crashed before request {line!r}: {e}") from e
        resp = self.proc.stdout.readline()
        if not resp.endswith("\n"):
            code = self.proc.poll()
            raise OracleError(f"{self.name}: short/no output for {line!r} (exit={code}, got {resp!r})")
        return resp[:-1]

    def close(self) -> int:
        if self.proc.stdin:
            self.proc.stdin.close()
        try:
            return self.proc.wait(timeout=30)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            return -9


# --------------------------------------------------------------------------- helpers


def hx(n: int) -> str:
    return format(n, "x")


def bt(b: bytes) -> str:
    return b.hex() if b else "-"


def rand_bytes(r: random.Random, n: int) -> bytes:
    return bytes(r.getrandbits(8) for _ in range(n))


EDGE_NUMS = [0, 1, 2, 3, 7, 0x7F, 0x80, 0xFF, 0x100, (1 << 64) - 1, 1 << 64, (1 << 128) - 1,
             1 << 128, 1 << 255, MAX - 1, MAX, N - 2, N - 1, N, N + 1, HALF_N - 1, HALF_N,
             HALF_N + 1, P - 1, P, P + 1]


def rand_num(r: random.Random) -> int:
    if r.random() < 0.35:
        return r.choice(EDGE_NUMS)
    bits = r.choice([8, 32, 64, 128, 160, 200, 255, 256])
    return r.getrandbits(bits)


def rand_len(r: random.Random, edges: Sequence[int], hi: int) -> int:
    return r.choice(edges) if r.random() < 0.5 else r.randint(0, hi)


# --------------------------------------------------------------------------- RLP (generator side)


def rlp_len(n: int, short: int) -> bytes:
    if n <= 55:
        return bytes([short + n])
    lb = n.to_bytes((n.bit_length() + 7) // 8, "big")
    return bytes([short + 55 + len(lb)]) + lb


def rlp_encode(item) -> bytes:
    if isinstance(item, bytes):
        if len(item) == 1 and item[0] < 0x80:
            return item
        return rlp_len(len(item), 0x80) + item
    payload = b"".join(rlp_encode(x) for x in item)
    return rlp_len(len(payload), 0xC0) + payload


def item_tok(item) -> str:
    if isinstance(item, bytes):
        return bt(item)
    return "[" + ",".join(item_tok(x) for x in item) + "]"


def rand_leaf(r: random.Random) -> bytes:
    k = r.random()
    if k < 0.2:
        return bytes([r.randint(0, 0x7F)])
    if k < 0.3:
        return bytes([r.randint(0x80, 0xFF)])
    n = rand_len(r, [0, 2, 54, 55, 56, 57, 255, 256, 1024], 80)
    return rand_bytes(r, n)


def rand_item(r: random.Random, depth: int):
    if depth >= 6 or r.random() < 0.35:
        return rand_leaf(r)
    if r.random() < 0.5:  # uniform shapes production Zig `Rlp.encode` can serve
        width = rand_len(r, [0, 1, 2, 18, 19, 20, 28], 24)
        return [rand_leaf(r) for _ in range(width)] if depth > 3 or r.random() < 0.6 else \
            [[rand_leaf(r) for _ in range(r.randint(1, 4))] for _ in range(r.randint(1, 4))]
    return [rand_item(r, depth + 1) for _ in range(r.randint(0, 5))]


def non_canonical_rlp(r: random.Random) -> bytes:
    k = r.randrange(9)
    if k == 0:
        return bytes([0x81, r.randint(0, 0x7F)])                      # single byte wrapped
    if k == 1:
        n = r.randint(0, 55)
        return bytes([0xB8, n]) + rand_bytes(r, n)                    # long form for short string
    if k == 2:
        n = r.randint(56, 255)
        return bytes([0xB9, 0x00, n]) + rand_bytes(r, n)              # leading-zero length
    if k == 3:
        return rlp_encode(rand_item(r, 0)) + bytes([r.randint(0, 255)])  # trailing byte
    if k == 4:
        enc = rlp_encode(rand_item(r, 0))
        return enc[: max(1, len(enc) - r.randint(1, 3))] if len(enc) > 1 else bytes([0xB8])
    if k == 5:
        payload = rlp_encode([rand_leaf(r) for _ in range(r.randint(0, 3))])[1:]
        n = len(payload)
        return bytes([0xF8, n]) + payload if n < 56 else bytes([0xC0 + 1]) + payload
    if k == 6:
        inner = rlp_encode(rand_bytes(r, r.randint(0, 40)))
        return bytes([0xC0 + len(inner) + 1]) + inner                 # list payload overrun
    if k == 7:
        return bytes([r.choice([0xB8, 0xBF, 0xF8, 0xFF])])            # truncated length
    return rand_bytes(r, r.randint(1, 12))                            # noise


# --------------------------------------------------------------------------- per-op generators


def gen_keccak(r: random.Random) -> str:
    return "KECCAK " + bt(rand_bytes(r, rand_len(r, [0, 1, 55, 56, 135, 136, 137, 271, 272], 600)))


def gen_hex_enc(r: random.Random) -> str:
    return "HEX_ENC " + bt(rand_bytes(r, rand_len(r, [0, 1, 20, 32], 64)))


def gen_hex_dec(r: random.Random) -> str:
    digits = rand_bytes(r, r.randint(0, 24)).hex()
    k = r.randrange(8)
    if k == 0:
        digits = digits.upper()
    elif k == 1:
        digits = "".join(c.upper() if r.random() < 0.5 else c for c in digits)
    elif k == 2:
        digits += r.choice("0123456789abcdefABCDEF")                  # odd length
    elif k == 3 and digits:
        i = r.randrange(len(digits))
        digits = digits[:i] + r.choice("gGxXzZ_:/@`") + digits[i + 1:]  # invalid char
    prefix = r.choice(["0x"] * 6 + ["0X", "", "x", "00x"])
    tok = prefix + digits
    return "HEX_DEC " + (tok if tok else "0")


def gen_addr_abi(r: random.Random) -> str:
    return "ADDR_ABI " + rand_bytes(r, 20).hex()


def gen_addr_fromabi(r: random.Random) -> str:
    pad = bytearray(12)
    if r.random() < 0.5:
        pad[r.randrange(12)] = r.randint(1, 255)
    return "ADDR_FROMABI " + (bytes(pad) + rand_bytes(r, 20)).hex()


def gen_rlp_enc(r: random.Random) -> str:
    return "RLP_ENC " + item_tok(rand_item(r, 0))


def gen_rlp_dec(r: random.Random) -> str:
    data = rlp_encode(rand_item(r, 0)) if r.random() < 0.55 else non_canonical_rlp(r)
    return "RLP_DEC " + bt(data)


ABI_TYPES = ["uint256", "address", "bool", "bytes", "string"]


def abi_value(r: random.Random, ty: str) -> str:
    if ty == "uint256":
        return hx(rand_num(r) & MAX)
    if ty == "address":
        return rand_bytes(r, 20).hex()
    if ty == "bool":
        return r.choice(["0", "1"])
    n = rand_len(r, [0, 1, 31, 32, 33, 64, 65], 100)
    if ty == "bytes":
        return bt(rand_bytes(r, n))
    return bt(bytes(r.randint(0x20, 0x7E) for _ in range(n)))


def gen_abi_enc(r: random.Random) -> str:
    types = [r.choice(ABI_TYPES) for _ in range(r.randint(1, 6))]
    return "ABI_ENC %s %s" % (",".join(types), ",".join(abi_value(r, t) for t in types))


def gen_u256_wrap(r: random.Random) -> str:
    return "U256_WRAP %s %s" % (hx(rand_num(r) & MAX), hx(rand_num(r) & MAX))


def modulus(r: random.Random, allow_zero: bool) -> int:
    m = r.choice([0, 1, 2, 3, 13, 97, 65537, N, P, MAX, 1 << 255, (1 << 128) + 1] + [None] * 6)
    if m is None:
        m = rand_num(r) & MAX
    if m == 0 and not allow_zero:
        m = 1
    return m


def mod_operands(r: random.Random, m: int) -> Tuple[int, int]:
    a, b = rand_num(r) & MAX, rand_num(r) & MAX
    if m > 1 and r.random() < 0.3:          # a mod m + b mod m == m (the addmod boundary)
        a = r.randrange(1, m)
        b = m - a + m * r.randint(0, (MAX - (m - a)) // m) if r.random() < 0.3 else m - a
    return a, b


def gen_mod(op: str, allow_zero: bool) -> Callable[[random.Random], str]:
    def g(r: random.Random) -> str:
        m = modulus(r, allow_zero)
        a, b = mod_operands(r, m)
        return "%s %s %s %s" % (op, hx(a), hx(b), hx(m))
    return g


def gen_powmod(r: random.Random) -> str:
    m = modulus(r, False)
    e = r.choice([0, 1, 2, 3, N - 2, P - 2, MAX]) if r.random() < 0.3 else rand_num(r) & MAX
    return "POWMOD %s %s %s" % (hx(rand_num(r) & MAX), hx(e), hx(m))


def gen_sig_check(r: random.Random) -> str:
    return "SIG_CHECK %s %s" % (hx(rand_num(r) & MAX), hx(rand_num(r) & MAX))


def gen_sig_norm(r: random.Random) -> str:
    s = r.choice([1, 2, HALF_N - 1, HALF_N, HALF_N + 1, N - 2, N - 1]) if r.random() < 0.4 \
        else r.randrange(1, N)
    v = r.choice([0, 1, 27, 28, 35, 36, 37, 38, 253, 254]) if r.random() < 0.6 else r.randint(35, 254)
    return "SIG_NORM %s %s" % (hx(s), hx(v))


GENERATORS: Dict[str, Tuple[int, Callable[[random.Random], str]]] = {
    "KECCAK": (8, gen_keccak),
    "HEX_ENC": (5, gen_hex_enc),
    "HEX_DEC": (8, gen_hex_dec),
    "ADDR_ABI": (4, gen_addr_abi),
    "ADDR_FROMABI": (5, gen_addr_fromabi),
    "RLP_ENC": (12, gen_rlp_enc),
    "RLP_DEC": (14, gen_rlp_dec),
    "ABI_ENC": (10, gen_abi_enc),
    "U256_WRAP": (6, gen_u256_wrap),
    "ADDMOD": (7, gen_mod("ADDMOD", True)),
    "MULMOD": (7, gen_mod("MULMOD", True)),
    "SUBMOD": (5, gen_mod("SUBMOD", False)),
    "POWMOD": (3, gen_powmod),
    "SIG_CHECK": (6, gen_sig_check),
    "SIG_NORM": (6, gen_sig_norm),
}


def generate(seed: int, count: int, ops: Optional[List[str]]) -> List[str]:
    r = random.Random(seed)
    names = [o for o in GENERATORS if ops is None or o in ops]
    weights = [GENERATORS[o][0] for o in names]
    return [GENERATORS[r.choices(names, weights)[0]][1](r) for _ in range(count)]


# --------------------------------------------------------------------------- comparison


class Report:
    """Keep one complete example, independent of the diagnostic print limit."""

    def __init__(self, args: argparse.Namespace) -> None:
        self.args = args
        self.shortest = None

    def observe(self, phase: str, index: int, req: str, resp: Dict[str, str],
                reason: str, expected: Optional[str] = None) -> None:
        if self.shortest is None or len(req) < len(self.shortest["request"]):
            self.shortest = dict(phase=phase, index=index, request=req, responses=resp,
                                 reason=reason, expected=expected)
            # Preserve evidence even if a later request crashes an oracle.
            self.write(incomplete=True)

    def write(self, *, incomplete: bool = False, **results) -> None:
        if self.args.report is None:
            return
        data = dict(seed=self.args.seed, revision=os.getenv("GITHUB_SHA"), incomplete=incomplete,
                    self_test=self.args.self_test, shortest_mismatch=self.shortest, **results)
        self.args.report.parent.mkdir(parents=True, exist_ok=True)
        self.args.report.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def participants(op: str) -> List[str]:
    return [o for o in ORACLES if not (o == "ts" and op in TS_UNSUPPORTED)]


def compare(req: str, resp: Dict[str, str]) -> Tuple[Optional[str], bool]:
    """Return (failure message or None, whether zig answered NA)."""
    op = req.split(" ", 1)[0]
    na = False
    for name, out in resp.items():
        if out == "ERR bad-request":
            return f"{name} rejected a well-formed request", na
        if out == "NA":
            if (name, op) not in NA_ALLOWED:
                return f"{name} answered NA for {op}", na
            na = True
    answers = {n: o for n, o in resp.items() if o != "NA"}
    if "lean" not in answers or len(answers) < 2:
        return "fewer than two oracles answered", na
    if len(set(answers.values())) != 1:
        return "responses differ", na
    return None, na


def outcome_class(out: str) -> str:
    return "ERR" if out == "ERR" else ("OK" if out.startswith("OK") else "value")


def run(oracles: Dict[str, Oracle], requests: List[str], max_print: int,
        corrupt_index: Optional[int] = None,
        report: Optional[Report] = None) -> Tuple[int, collections.Counter, collections.Counter]:
    per_op: collections.Counter = collections.Counter()
    classes: collections.Counter = collections.Counter()
    mismatches = 0
    for i, req in enumerate(requests):
        op = req.split(" ", 1)[0]
        resp = {name: oracles[name].ask(req) for name in participants(op) if name in oracles}
        if corrupt_index == i:
            resp["ts" if "ts" in resp else "zig"] += "0"
        failure, na = compare(req, resp)
        per_op[op] += 1
        if na:
            classes[op + ":zig-NA"] += 1
        classes[op + ":" + outcome_class(resp["lean"])] += 1
        if failure:
            mismatches += 1
            if report is not None:
                report.observe("generated", i, req, resp, failure)
            if mismatches <= max_print:
                print(f"MISMATCH #{i} ({failure}): {req[:400]}", file=sys.stderr)
                for name, out in resp.items():
                    print(f"  {name:4} {out[:400]}", file=sys.stderr)
    return mismatches, per_op, classes


def check_anchors(oracles: Dict[str, Oracle], report: Report) -> int:
    bad = 0
    for index, (req, want) in enumerate(ANCHORS):
        op = req.split(" ", 1)[0]
        resp = {name: oracles[name].ask(req) for name in participants(op) if name in oracles}
        for name, got in resp.items():
            if got != want:
                bad += 1
                report.observe("anchor", index, req, resp, "wrong known answer", want)
                print(f"ANCHOR FAIL {name}: {req} -> {got!r} (want {want!r})", file=sys.stderr)
    return bad


def start_oracles(args: argparse.Namespace) -> Dict[str, Oracle]:
    cmds = {"lean": args.lean, "zig": args.zig, "ts": args.ts}
    return {name: Oracle(name, shlex.split(cmds[name])) for name in ORACLES if name not in args.skip}


def self_test(args: argparse.Namespace, report: Report) -> int:
    """Prove the comparison is real: corrupted responses and illegal NA must be detected."""
    oracles = start_oracles(args)
    try:
        reqs = generate(args.seed, 300, None)
        clean, _, _ = run(oracles, reqs, 0, report=report)
        corrupted, _, _ = run(oracles, reqs, 0, corrupt_index=137)
        fail_na, _ = compare("KECCAK -", {"lean": "x", "zig": "NA", "ts": "x"})
        fail_diff, _ = compare("ADDMOD 1 2 3", {"lean": "0", "zig": "3", "ts": "0"})
        fail_bad, _ = compare("PING", {"lean": "PONG", "zig": "ERR bad-request", "ts": "PONG"})
        ok_na, na = compare("RLP_ENC [01,[]]", {"lean": "c301c0", "zig": "NA", "ts": "c301c0"})
        anchors = check_anchors(oracles, report)
    finally:
        codes = {name: o.close() for name, o in oracles.items()}
    checks = {
        "oracle processes exited successfully": all(code == 0 for code in codes.values()),
        "clean 300 vectors agree": clean == 0,
        "corrupted response detected": corrupted == clean + 1,
        "illegal NA detected": fail_na is not None,
        "differing value detected": fail_diff is not None,
        "bad-request detected": fail_bad is not None,
        "allowed zig NA accepted and counted": ok_na is None and na,
        "known-answer anchors pass": anchors == 0,
    }
    report.write(vectors=len(reqs), mismatches=clean, anchors_failed=anchors,
                 exit_codes=codes, checks=checks)
    for name, ok in checks.items():
        print(f"self-test: {'PASS' if ok else 'FAIL'}: {name}")
    return 0 if all(checks.values()) else 1


def main(argv: Optional[Sequence[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=20000)
    ap.add_argument("--ops", help="comma-separated op filter")
    ap.add_argument("--lean", default="verify/lean/.lake/build/bin/voltaire-lean-ref")
    ap.add_argument("--zig", default="zig-out/bin/voltaire-oracle-zig")
    ap.add_argument("--ts", default="bun verify/diff/ts_oracle.ts")
    ap.add_argument("--skip", default="", help="comma-separated oracles to leave out (lean is required)")
    ap.add_argument("--report", type=Path, help="save run counts and the shortest observed mismatch as JSON")
    ap.add_argument("--max-print", type=int, default=20)
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args(argv)
    args.skip = {s for s in args.skip.split(",") if s}
    if "lean" in args.skip:
        ap.error("the Lean oracle cannot be skipped")
    if args.skip.difference(ORACLES):
        ap.error("unknown oracle in --skip")
    if len(ORACLES) - len(args.skip) < 2:
        ap.error("at least two oracles are required")
    if args.count <= 0:
        ap.error("--count must be positive")
    ops = args.ops.split(",") if args.ops is not None else None
    if ops is not None and set(ops).difference(GENERATORS):
        ap.error("unknown operation in --ops")
    report = Report(args)
    # Invalidate a previous result before attempting to launch any oracle.
    report.write(incomplete=True)
    if args.self_test:
        return self_test(args, report)
    requests = generate(args.seed, args.count, ops)
    oracles = start_oracles(args)
    try:
        anchors = check_anchors(oracles, report)
        mismatches, per_op, classes = run(oracles, requests, args.max_print, report=report)
    except OracleError as e:
        report.write(incomplete=True, error=str(e))
        print(f"lean-diff: FAILED: {e}", file=sys.stderr)
        return 1
    finally:
        codes = {name: o.close() for name, o in oracles.items()}
    report.write(vectors=sum(per_op.values()), mismatches=mismatches, anchors_failed=anchors,
                 exit_codes=codes, per_op=dict(per_op))
    for op in sorted(per_op):
        detail = " ".join(f"{k.split(':', 1)[1]}={v}" for k, v in sorted(classes.items())
                          if k.startswith(op + ":"))
        print(f"  {op:13} {per_op[op]:6}  ({detail})")
    total = sum(per_op.values())
    crashed = {n: c for n, c in codes.items() if c != 0}
    print(f"lean-diff: seed={args.seed} vectors={total} oracles={','.join(sorted(oracles))} "
          f"anchors_failed={anchors} mismatches={mismatches} nonzero_exits={crashed or 0}")
    return 1 if mismatches or anchors or crashed else 0


if __name__ == "__main__":
    raise SystemExit(main())
