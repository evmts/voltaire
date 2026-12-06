/-
  VoltaireSpec.Main — `lake exe voltaire-lean-ref`, the Lean side of the three-way differential oracle.

  Line protocol over stdin/stdout: one request line yields exactly one response line, flushed
  immediately, so `verify/diff/run_lean_diff.py` keeps one process alive for a whole campaign.
  Tokens are separated by single spaces; BYTES = unprefixed lowercase hex (`-` = empty),
  NUM = minimal unprefixed lowercase hex. A malformed request answers `ERR bad-request`.

    PING                         -> PONG
    KECCAK <BYTES>               -> <BYTES32>                    Keccak.keccak256
    HEX_ENC <BYTES>              -> 0x...                        Hex.encode
    HEX_DEC <STR>                -> OK <BYTES> | ERR             Hex.decode
    ADDR_ABI <BYTES20>           -> <BYTES32>                    Address.toAbi
    ADDR_FROMABI <BYTES32>       -> OK <BYTES20> | ERR           Address.fromAbi
    RLP_ENC <ITEM>               -> <BYTES>                      Rlp.encode
    RLP_DEC <BYTES>              -> OK <ITEM> | ERR              Rlp.decode
    ABI_ENC <TYPES> <VALUES>     -> <BYTES>                      Abi.encodeTuple
    U256_WRAP <a> <b>            -> <add> <sub> <mul>            U256.wrapAdd/wrapSub/wrapMul
    ADDMOD|MULMOD <a> <b> <m>    -> NUM                          U256.addmod / U256.mulmod
    SUBMOD|POWMOD <a> <b> <m>    -> NUM (m > 0)                  U256.submod / U256.powmod
    SIG_CHECK <r> <s>            -> <valid> <lowS>               Secp256k1.isValidSig / isLowS
    SIG_NORM <s> <v>             -> <s'> <v'>                    Secp256k1.normalize

  Every response is computed by the very definitions the `VoltaireVerify` theorems are about.
-/
import VoltaireSpec.Codec
import VoltaireVerify.Hex
import VoltaireVerify.Address
import VoltaireVerify.Keccak
import VoltaireVerify.Rlp
import VoltaireVerify.Abi
import VoltaireVerify.U256
import VoltaireVerify.Secp256k1

namespace VoltaireSpec
namespace Oracle

open VoltaireVerify
open Codec

/-- Parse one ABI value of the given type name. -/
def abiValue? (ty v : String) : Option Abi.AbiValue :=
  if ty == "uint256" then (num? v).map .uint256
  else if ty == "address" then do
    let a ← bytes? v
    if a.length == 20 then some (.address a) else none
  else if ty == "bool" then
    if v == "0" then some (.bool false) else if v == "1" then some (.bool true) else none
  else if ty == "bytes" then (bytes? v).map .bytes
  else if ty == "string" then (bytes? v).map .string
  else none

def abiValues? : List String → List String → Option (List Abi.AbiValue)
  | [], [] => some []
  | t :: ts, v :: vs => do
    let x ← abiValue? t v
    let xs ← abiValues? ts vs
    pure (x :: xs)
  | _, _ => none

def okOrErr : Option String → String
  | some s => "OK " ++ s
  | none => "ERR"

/-- Answer one request; `none` means malformed. -/
def respond (op : String) (args : List String) : Option String :=
  match op, args with
  | "PING", [] => some "PONG"
  | "KECCAK", [m] => do pure (bytesTok (Keccak.keccak256 (← bytes? m)))
  | "HEX_ENC", [m] => do pure (String.ofList (Hex.encode (← bytes? m)))
  | "HEX_DEC", [s] => some (okOrErr ((Hex.decode s.toList).map bytesTok))
  | "ADDR_ABI", [a] => do
    let bs ← bytes? a
    if bs.length != 20 then none else pure (bytesTok (Address.toAbi bs))
  | "ADDR_FROMABI", [w] => do
    let bs ← bytes? w
    if bs.length != 32 then none else pure (okOrErr ((Address.fromAbi bs).map bytesTok))
  | "RLP_ENC", [i] => do pure (bytesTok (Rlp.encode (← item? i)))
  | "RLP_DEC", [b] => do
    let bs ← bytes? b
    if bs.isEmpty then none else pure (okOrErr ((Rlp.decode bs).map itemTok))
  | "ABI_ENC", [ts, vs] => do
    let values ← abiValues? (ts.splitOn ",") (vs.splitOn ",")
    pure (bytesTok (Abi.encodeTuple values))
  | "U256_WRAP", [a, b] => do
    let x ← num? a
    let y ← num? b
    pure s!"{numTok (U256.wrapAdd x y)} {numTok (U256.wrapSub x y)} {numTok (U256.wrapMul x y)}"
  | "ADDMOD", [a, b, m] => do pure (numTok (U256.addmod (← num? a) (← num? b) (← num? m)))
  | "MULMOD", [a, b, m] => do pure (numTok (U256.mulmod (← num? a) (← num? b) (← num? m)))
  | "SUBMOD", [a, b, m] => do
    let md ← num? m
    if md == 0 then none else pure (numTok (U256.submod (← num? a) (← num? b) md))
  | "POWMOD", [a, b, m] => do
    let md ← num? m
    if md == 0 then none else pure (numTok (U256.powmod (← num? a) (← num? b) md))
  | "SIG_CHECK", [r, s] => do
    let rv ← num? r
    let sv ← num? s
    pure s!"{bitTok (Secp256k1.isValidSig rv sv)} {bitTok (Secp256k1.isLowS sv)}"
  | "SIG_NORM", [s, v] => do
    let (s', v') := Secp256k1.normalize (← num? s) (← num? v)
    pure s!"{numTok s'} {numTok v'}"
  | _, _ => none

def handleLine (line : String) : String :=
  match line.splitOn " " with
  | op :: args => (respond op args).getD "ERR bad-request"
  | [] => "ERR bad-request"

partial def loop (stdin : IO.FS.Stream) (stdout : IO.FS.Stream) : IO Unit := do
  let line ← stdin.getLine
  if line.isEmpty then return
  let req := line.trimAsciiEnd.toString
  stdout.putStrLn (handleLine req)
  stdout.flush
  loop stdin stdout

end Oracle
end VoltaireSpec

def main : IO Unit := do
  VoltaireSpec.Oracle.loop (← IO.getStdin) (← IO.getStdout)
