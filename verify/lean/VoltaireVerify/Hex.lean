/-
  VoltaireVerify.Hex — `0x`-prefixed hexadecimal encoding/decoding of byte strings.

  Models:
    * `packages/voltaire-zig/src/primitives/Hex/Hex.zig::bytesToHex` — emits `"0x"` then two
      lowercase digits per byte (`hex_chars[byte >> 4]`, `hex_chars[byte & 0x0F]`).
    * `packages/voltaire-zig/src/primitives/Hex/Hex.zig::hexToBytes` — requires the exact `"0x"`
      prefix, an even digit count, and every digit in `[0-9a-fA-F]` (`hexCharToValue`).
    * `packages/voltaire-ts/src/primitives/Hex/{fromBytes,toBytes,encodeHexDigits,decodeHexDigitsInto}.js`
      — same accepted language (the TS decoder reports invalid characters before odd length, so
      the error *kind* may differ, but accept/reject and the decoded bytes agree).
  Strings are modelled as `List Char`.
-/
import VoltaireVerify.Bytes

namespace VoltaireVerify
namespace Hex

/-- Lowercase hex digit for a nibble (`"0123456789abcdef"[n]`). -/
def nibbleChar (n : Nat) : Char :=
  if n < 10 then Char.ofNat (48 + n) else Char.ofNat (87 + n)

/-- `Hex.zig::hexCharToValue` on a code point: `0-9`, `A-F`, `a-f` and nothing else. -/
def hexValNat (n : Nat) : Option Nat :=
  if n < 48 then none
  else if n < 58 then some (n - 48)
  else if n < 65 then none
  else if n < 71 then some (n - 55)
  else if n < 97 then none
  else if n < 103 then some (n - 87)
  else none

/-- `Hex.zig::hexCharToValue`. -/
def hexVal (c : Char) : Option Nat := hexValNat c.toNat

/-- The two digits of one byte, high nibble first. -/
def byteDigits (b : UInt8) : List Char := [nibbleChar (b.toNat / 16), nibbleChar (b.toNat % 16)]

/-- Digits of a byte string (no prefix). -/
def encodeDigits : List UInt8 → List Char
  | [] => []
  | b :: bs => byteDigits b ++ encodeDigits bs

/-- `Hex.zig::bytesToHex` / TS `Hex.fromBytes`. -/
def encode (bs : List UInt8) : List Char := '0' :: 'x' :: encodeDigits bs

/-- Pairwise digit decoder; an odd trailing digit or any invalid character fails. -/
def decodeDigits : List Char → Option (List UInt8)
  | [] => some []
  | [_] => none
  | h :: l :: rest =>
    match hexVal h, hexVal l, decodeDigits rest with
    | some hv, some lv, some tl => some (UInt8.ofNat (hv * 16 + lv) :: tl)
    | _, _, _ => none

/-- `Hex.zig::hexToBytes` / TS `Hex.toBytes`. -/
def decode : List Char → Option (List UInt8)
  | '0' :: 'x' :: rest => decodeDigits rest
  | _ => none

/-- The 16 digits `bytesToHex` can emit. -/
def lowerDigits : List Char := "0123456789abcdef".toList

/-- The 6 uppercase digits `hexToBytes` additionally accepts. -/
def upperDigits : List Char := "ABCDEF".toList

/-- Lowercase a single hex digit (identity on everything except `A-F`). -/
def toLowerDigit (c : Char) : Char :=
  if 65 ≤ c.toNat ∧ c.toNat ≤ 70 then Char.ofNat (c.toNat + 32) else c

/-! ## Digit-level facts (finite, closed by `decide`) -/

theorem hexVal_nibbleChar : ∀ n : Fin 16, hexVal (nibbleChar n.val) = some n.val := by decide

theorem nibbleChar_mem_lowerDigits : ∀ n : Fin 16, nibbleChar n.val ∈ lowerDigits := by decide

/-- Decoding then re-encoding a lowercase digit is the identity. -/
theorem lowerDigits_canonical :
    ∀ c ∈ lowerDigits, ∃ v, v < 16 ∧ hexVal c = some v ∧ nibbleChar v = c := by decide

/-- Uppercase digits decode to the same value as their lowercase forms. -/
theorem upperDigits_case_insensitive :
    ∀ c ∈ upperDigits, hexVal c = hexVal (toLowerDigit c) ∧ toLowerDigit c ∈ lowerDigits := by
  decide

/-- Exhaustive table over ASCII: accepted code points have value `< 16` and are hex digits. -/
theorem hexValNat_ascii_table : ∀ n : Fin 128, hexValNat n.val ≠ none →
    (hexValNat n.val).getD 16 < 16 ∧
      (Char.ofNat n.val ∈ lowerDigits ∨ Char.ofNat n.val ∈ upperDigits) := by
  decide

/-- Nothing outside ASCII is accepted. -/
theorem hexVal_lt_128 (c : Char) (v : Nat) (h : hexVal c = some v) : c.toNat < 128 := by
  rcases Nat.lt_or_ge c.toNat 128 with hlt | hge
  · exact hlt
  · exfalso
    have h' : hexValNat c.toNat = some v := h
    simp [hexValNat, show ¬ c.toNat < 48 by omega, show ¬ c.toNat < 58 by omega,
      show ¬ c.toNat < 65 by omega, show ¬ c.toNat < 71 by omega, show ¬ c.toNat < 97 by omega,
      show ¬ c.toNat < 103 by omega] at h'

/-- Every accepted character is one of the 22 hex digits, with value below 16. -/
theorem hexVal_some (c : Char) (v : Nat) (h : hexVal c = some v) :
    v < 16 ∧ (c ∈ lowerDigits ∨ c ∈ upperDigits) := by
  have h' : hexValNat c.toNat = some v := h
  have t := hexValNat_ascii_table ⟨c.toNat, hexVal_lt_128 c v h⟩ (by simp [h'])
  simp only [h', Option.getD_some, Char.ofNat_toNat] at t
  exact t

theorem hexVal_some_witness : (5 : Nat) < 16 ∧ ('5' ∈ lowerDigits ∨ '5' ∈ upperDigits) :=
  hexVal_some '5' 5 rfl

/-- Characters outside `[0-9a-fA-F]` are rejected (e.g. `g`, `x`, space). -/
theorem hexVal_rejects : hexVal 'g' = none ∧ hexVal 'x' = none ∧ hexVal ' ' = none ∧
    hexVal 'G' = none ∧ hexVal '/' = none ∧ hexVal ':' = none ∧ hexVal '@' = none ∧
    hexVal '`' = none := by decide

/-! ## Byte-level facts -/

theorem byte_split (b : UInt8) :
    UInt8.ofNat (b.toNat / 16 * 16 + b.toNat % 16) = b := by
  have : b.toNat / 16 * 16 + b.toNat % 16 = b.toNat := by omega
  rw [this, uint8_ofNat_toNat]

theorem decodeDigits_byteDigits (b : UInt8) (rest : List Char) :
    decodeDigits (byteDigits b ++ rest) =
      (decodeDigits rest).map (fun tl => b :: tl) := by
  have hb := b.toNat_lt
  have h1 := hexVal_nibbleChar ⟨b.toNat / 16, by omega⟩
  have h2 := hexVal_nibbleChar ⟨b.toNat % 16, by omega⟩
  simp only at h1 h2
  simp only [byteDigits, List.cons_append, List.nil_append, decodeDigits, h1, h2]
  cases decodeDigits rest with
  | none => rfl
  | some tl =>
    show (some (UInt8.ofNat (b.toNat / 16 * 16 + b.toNat % 16) :: tl) : Option (List UInt8)) =
      some (b :: tl)
    rw [byte_split]

/-- Digit-level roundtrip. -/
theorem decodeDigits_encodeDigits (bs : List UInt8) :
    decodeDigits (encodeDigits bs) = some bs := by
  induction bs with
  | nil => rfl
  | cons b bs ih => simp [encodeDigits, decodeDigits_byteDigits, ih]

/-- Roundtrip: `hexToBytes (bytesToHex bs) = bs` for every byte string. -/
theorem decode_encode (bs : List UInt8) : decode (encode bs) = some bs := by
  simp [encode, decode, decodeDigits_encodeDigits]

/-- `bytesToHex` allocates exactly `2 + 2n` characters. -/
theorem encode_length (bs : List UInt8) : (encode bs).length = 2 + 2 * bs.length := by
  induction bs with
  | nil => rfl
  | cons b bs ih =>
    simp only [encode, List.length_cons] at ih ⊢
    simp only [encodeDigits, byteDigits, List.length_append, List.length_cons, List.length_nil]
    omega

/-- Every emitted digit is a lowercase hex digit (output is canonical lowercase). -/
theorem encodeDigits_lowercase (bs : List UInt8) : ∀ c ∈ encodeDigits bs, c ∈ lowerDigits := by
  induction bs with
  | nil => simp [encodeDigits]
  | cons b bs ih =>
    intro c hc
    simp only [encodeDigits, byteDigits, List.cons_append, List.nil_append, List.mem_cons] at hc
    have hb := b.toNat_lt
    rcases hc with h | h | h
    · rw [h]; exact nibbleChar_mem_lowerDigits ⟨b.toNat / 16, by omega⟩
    · rw [h]; exact nibbleChar_mem_lowerDigits ⟨b.toNat % 16, by omega⟩
    · exact ih c h

theorem encodeDigits_lowercase_witness : '0' ∈ lowerDigits :=
  encodeDigits_lowercase [0x0a] '0' (by decide)

/-- `bytesToHex` is injective. -/
theorem encode_injective {a b : List UInt8} (h : encode a = encode b) : a = b := by
  have ha := decode_encode a
  rw [h, decode_encode] at ha
  exact (Option.some.inj ha).symm

theorem encode_injective_witness : ([0xab] : List UInt8) = [0xab] := encode_injective rfl

/-- The decoder consumes exactly two digits per byte. -/
theorem decodeDigits_length : ∀ (s : List Char) (bs : List UInt8),
    decodeDigits s = some bs → s.length = 2 * bs.length
  | [], bs, h => by simp [decodeDigits] at h; subst h; rfl
  | [_], _, h => by simp [decodeDigits] at h
  | x :: y :: rest, bs, h => by
    cases hx : hexVal x <;> cases hy : hexVal y <;> cases hr : decodeDigits rest <;>
      simp only [decodeDigits, hx, hy, hr, reduceCtorEq] at h
    rename_i _ _ tl
    have := decodeDigits_length rest tl hr
    cases h
    simp only [List.length_cons]
    omega

theorem decodeDigits_length_witness : ("0aff".toList).length = 2 * ([0x0a, 0xff] : List UInt8).length :=
  decodeDigits_length "0aff".toList [0x0a, 0xff] (by decide)

/-- Anything `hexToBytes` accepts starts with the exact `0x` prefix followed by valid digit pairs. -/
theorem decode_some (s : List Char) (bs : List UInt8) (h : decode s = some bs) :
    ∃ rest, s = '0' :: 'x' :: rest ∧ decodeDigits rest = some bs := by
  unfold decode at h
  split at h
  · exact ⟨_, rfl, h⟩
  · cases h

theorem decode_some_witness :
    ∃ rest, "0x0a".toList = '0' :: 'x' :: rest ∧ decodeDigits rest = some [0x0a] :=
  decode_some "0x0a".toList [0x0a] (by decide)

/-- Accepted strings have the shape `0x` + 2n digits. -/
theorem decode_length (s : List Char) (bs : List UInt8) (h : decode s = some bs) :
    s.length = 2 + 2 * bs.length := by
  obtain ⟨rest, rfl, hr⟩ := decode_some s bs h
  have := decodeDigits_length rest bs hr
  simp only [List.length_cons]
  omega

theorem decode_length_witness : ("0x0aff".toList).length = 2 + 2 * ([0x0a, 0xff] : List UInt8).length :=
  decode_length "0x0aff".toList [0x0a, 0xff] (by decide)

/-- Odd digit counts are always rejected. -/
theorem decodeDigits_odd (s : List Char) (hodd : s.length % 2 = 1) : decodeDigits s = none := by
  cases h : decodeDigits s with
  | none => rfl
  | some bs =>
    have := decodeDigits_length s bs h
    omega

theorem decodeDigits_odd_witness : decodeDigits "abc".toList = none :=
  decodeDigits_odd "abc".toList (by decide)

/-- Strings without the exact lowercase `0x` prefix are rejected (`0X`, bare digits, empty). -/
theorem decode_requires_prefix (c d : Char) (rest : List Char) (h : ¬(c = '0' ∧ d = 'x')) :
    decode (c :: d :: rest) = none := by
  unfold decode
  split
  · rename_i heq
    simp only [List.cons.injEq] at heq
    exact absurd ⟨heq.1, heq.2.1⟩ h
  · rfl

theorem decode_requires_prefix_witness : decode "0Xab".toList = none :=
  decode_requires_prefix '0' 'X' "ab".toList (by decide)

/-- Canonicality modulo case: decoding a lowercase string and re-encoding returns the same string. -/
theorem encodeDigits_decodeDigits_lower : ∀ (s : List Char) (bs : List UInt8),
    (∀ c ∈ s, c ∈ lowerDigits) → decodeDigits s = some bs → encodeDigits bs = s
  | [], bs, _, h => by simp [decodeDigits] at h; subst h; rfl
  | [_], _, _, h => by simp [decodeDigits] at h
  | x :: y :: rest, bs, hl, h => by
    cases hx : hexVal x <;> cases hy : hexVal y <;> cases hr : decodeDigits rest <;>
      simp only [decodeDigits, hx, hy, hr, reduceCtorEq] at h
    rename_i hv lv tl
    cases h
    obtain ⟨vx, hvx, hxv, hnx⟩ := lowerDigits_canonical x (hl x (by simp))
    obtain ⟨vy, hvy, hyv, hny⟩ := lowerDigits_canonical y (hl y (by simp))
    have e1 : hv = vx := Option.some.inj (hx.symm.trans hxv)
    have e2 : lv = vy := Option.some.inj (hy.symm.trans hyv)
    rw [← e1] at hnx hvx
    rw [← e2] at hny hvy
    have htl := encodeDigits_decodeDigits_lower rest tl (fun c hc => hl c (by simp [hc])) hr
    have hbyte : (UInt8.ofNat (hv * 16 + lv)).toNat = hv * 16 + lv :=
      uint8_toNat_ofNat_lt _ (by omega)
    have hq : (hv * 16 + lv) / 16 = hv := by omega
    have hm : (hv * 16 + lv) % 16 = lv := by omega
    simp only [encodeDigits, byteDigits, hbyte, hq, hm, hnx, hny, htl, List.cons_append,
      List.nil_append]

theorem encodeDigits_decodeDigits_lower_witness : encodeDigits [0x0a, 0xff] = "0aff".toList :=
  encodeDigits_decodeDigits_lower "0aff".toList [0x0a, 0xff] (by decide) (by decide)

/-- Full canonicality: every lowercase string accepted by `hexToBytes` is exactly `bytesToHex` of
    its decoding, so the lowercase language is in bijection with byte strings. -/
theorem encode_decode_lower (s : List Char) (bs : List UInt8)
    (hl : ∀ c ∈ s.drop 2, c ∈ lowerDigits) (h : decode s = some bs) : encode bs = s := by
  obtain ⟨rest, rfl, hr⟩ := decode_some s bs h
  simp only [List.drop_succ_cons, List.drop_zero] at hl
  simp only [encode, encodeDigits_decodeDigits_lower rest bs hl hr]

theorem encode_decode_lower_witness : encode [0xde, 0xad] = "0xdead".toList :=
  encode_decode_lower "0xdead".toList [0xde, 0xad] (by decide) (by decide)

/-- Concrete vectors (`Hex.zig` tests): empty, single byte, mixed case accepted, invalid rejected. -/
theorem hex_vectors :
    encode [] = "0x".toList ∧
    encode [0x00, 0x0f, 0xf0, 0xff] = "0x000ff0ff".toList ∧
    decode "0xDeAdBeEf".toList = some [0xde, 0xad, 0xbe, 0xef] ∧
    decode "0x".toList = some [] ∧
    decode "0x0".toList = none ∧
    decode "0xgg".toList = none ∧
    decode "deadbeef".toList = none := by decide

theorem lowerDigits_canonical_witness :
    ∃ v, v < 16 ∧ hexVal 'a' = some v ∧ nibbleChar v = 'a' :=
  lowerDigits_canonical 'a' (by decide)

theorem upperDigits_case_insensitive_witness :
    hexVal 'A' = hexVal (toLowerDigit 'A') ∧ toLowerDigit 'A' ∈ lowerDigits :=
  upperDigits_case_insensitive 'A' (by decide)

theorem hexValNat_ascii_table_witness :
    (hexValNat 97).getD 16 < 16 ∧
      (Char.ofNat 97 ∈ lowerDigits ∨ Char.ofNat 97 ∈ upperDigits) :=
  hexValNat_ascii_table ⟨97, by decide⟩ (by decide)

theorem hexVal_lt_128_witness : 'f'.toNat < 128 :=
  hexVal_lt_128 'f' 15 (by decide)

end Hex
end VoltaireVerify
