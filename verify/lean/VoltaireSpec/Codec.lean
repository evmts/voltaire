/-
  VoltaireSpec.Codec — token codecs for the differential-oracle line protocol.

  Byte strings travel as unprefixed lowercase hex (`-` = empty), numbers as minimal unprefixed
  lowercase hex (`0` = zero), RLP items in the bracket grammar
  `ITEM := "-" | HEX | "[]" | "[" ITEM ("," ITEM)* "]"`.
  Every function is total; malformed tokens yield `none`. Hex digits are decoded with the proven
  `VoltaireVerify.Hex.decodeDigits` / encoded with `VoltaireVerify.Hex.encodeDigits`.
-/
import VoltaireVerify.Hex
import VoltaireVerify.Rlp

namespace VoltaireSpec
namespace Codec

open VoltaireVerify

/-- Parse a BYTES token. -/
def bytes? (s : String) : Option (List UInt8) :=
  if s == "-" then some [] else if s.isEmpty then none else Hex.decodeDigits s.toList

/-- Render a BYTES token. -/
def bytesTok (bs : List UInt8) : String :=
  if bs.isEmpty then "-" else String.ofList (Hex.encodeDigits bs)

/-- Parse a NUM token (unprefixed hex, at most 64 digits so the value is `< 2^256`). -/
def num? (s : String) : Option Nat :=
  if s.isEmpty || s.length > 64 then none
  else s.foldl (fun acc c => do
    let a ← acc
    let d ← Hex.hexVal c
    pure (a * 16 + d)) (some 0)

/-- Render a NUM token (minimal lowercase hex). -/
def numTok (n : Nat) : String := String.ofList (Nat.toDigits 16 n)

def bitTok (b : Bool) : String := if b then "1" else "0"

def isHexDigit (c : Char) : Bool := (Hex.hexVal c).isSome

mutual
  /-- Parse one RLP item; returns the item and the unconsumed characters. -/
  def parseItem : Nat → List Char → Option (RlpItem × List Char)
    | 0, _ => none
    | _ + 1, '-' :: rest => some (.bytes [], rest)
    | _ + 1, '[' :: ']' :: rest => some (.list [], rest)
    | f + 1, '[' :: rest => parseItems f rest []
    | _ + 1, cs =>
      let hex := cs.takeWhile isHexDigit
      if hex.isEmpty then none
      else (Hex.decodeDigits hex).map fun b => (.bytes b, cs.dropWhile isHexDigit)

  /-- Parse `ITEM ("," ITEM)* "]"` after an opening bracket. -/
  def parseItems : Nat → List Char → List RlpItem → Option (RlpItem × List Char)
    | 0, _, _ => none
    | f + 1, cs, acc =>
      match parseItem f cs with
      | some (it, ',' :: rest) => parseItems f rest (acc ++ [it])
      | some (it, ']' :: rest) => some (.list (acc ++ [it]), rest)
      | _ => none
end

/-- Parse a complete ITEM token (fuel = token length + 1 bounds the nesting). -/
def item? (s : String) : Option RlpItem :=
  match parseItem (s.length + 1) s.toList with
  | some (it, []) => some it
  | _ => none

mutual
  /-- Render an RLP item in the bracket grammar. -/
  def itemTok : RlpItem → String
    | .bytes b => bytesTok b
    | .list xs => "[" ++ ",".intercalate (itemToks xs) ++ "]"

  def itemToks : List RlpItem → List String
    | [] => []
    | x :: xs => itemTok x :: itemToks xs
end

end Codec
end VoltaireSpec
