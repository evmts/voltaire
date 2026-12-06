/-
  VoltaireVerify.Address — the 20-byte address invariant, its 32-byte ABI word, u256 view and hex form.

  Models:
    * `packages/voltaire-zig/src/primitives/Address/address.zig::toAbiEncoded` (12 zero bytes ++ address)
      and `::fromAbiEncoded` (length 32, the 12 padding bytes MUST be zero — the strictness check
      was missing in Zig and is now enforced; TS
      `packages/voltaire-ts/src/primitives/Address/fromAbiEncoded.js` always enforced it).
    * `address.zig::toU256` (`result = (result << 8) | byte` over the 20 bytes) and `::fromU256`
      (`bytes[19 - i] = v & 0xff; v >>= 8`, i.e. the low 160 bits).
    * `address.zig::toHex` / `addressToHex` (`0x` + 40 lowercase digits), reusing `VoltaireVerify.Hex`.
-/
import VoltaireVerify.Bytes
import VoltaireVerify.Hex

namespace VoltaireVerify
namespace Address

/-- The well-formedness invariant carried by Zig's `[20]u8` / TS's branded `AddressType`. -/
abbrev Valid (a : List UInt8) : Prop := a.length = 20

/-- `address.zig::toAbiEncoded`. -/
def toAbi (a : List UInt8) : List UInt8 := List.replicate 12 0 ++ a

/-- `address.zig::fromAbiEncoded` (strict): `none` on wrong length or dirty padding. -/
def fromAbi (w : List UInt8) : Option (List UInt8) :=
  if w.length = 32 ∧ (w.take 12).all (· == 0) = true then some (w.drop 12) else none

/-- `address.zig::toU256`. -/
def toU256 (a : List UInt8) : Nat := bytesToNat a

/-- `address.zig::fromU256` (keeps the low 160 bits). -/
def fromU256 (n : Nat) : List UInt8 := natToFixedBytes 20 n

/-- `address.zig::toHex`. -/
def toHex (a : List UInt8) : List Char := Hex.encode a

theorem toAbi_length (a : List UInt8) (h : Valid a) : (toAbi a).length = 32 := by
  simp [toAbi, Valid] at *
  omega

theorem toAbi_length_witness : (toAbi (List.replicate 20 0xab)).length = 32 :=
  toAbi_length _ (by decide)

/-- The ABI word is left-padded: its first 12 bytes are zero and the rest is the address. -/
theorem toAbi_layout (a : List UInt8) :
    (toAbi a).take 12 = List.replicate 12 0 ∧ (toAbi a).drop 12 = a :=
  ⟨take_append_exact _ _ 12 (by simp), drop_append_exact _ _ 12 (by simp)⟩

/-- Roundtrip: `fromAbiEncoded (toAbiEncoded a) = a`. -/
theorem fromAbi_toAbi (a : List UInt8) (h : Valid a) : fromAbi (toAbi a) = some a := by
  have hl := toAbi_length a h
  have ht := (toAbi_layout a).1
  have hd := (toAbi_layout a).2
  simp only [fromAbi, hl, ht, hd, true_and]
  simp

theorem fromAbi_toAbi_witness : fromAbi (toAbi (List.replicate 20 7)) = some (List.replicate 20 7) :=
  fromAbi_toAbi _ (by decide)

/-- Strictness / canonicality: anything `fromAbi` accepts is exactly `toAbi` of a valid address. -/
theorem fromAbi_sound (w a : List UInt8) (h : fromAbi w = some a) : Valid a ∧ toAbi a = w := by
  unfold fromAbi at h
  by_cases hc : w.length = 32 ∧ (w.take 12).all (· == 0) = true
  · simp only [hc, and_self, ↓reduceIte, Option.some.injEq] at h
    subst h
    obtain ⟨hl, hz⟩ := hc
    refine ⟨by simp [Valid, hl], ?_⟩
    have hz' : w.take 12 = List.replicate 12 0 := by
      apply List.eq_replicate_iff.mpr
      refine ⟨by simp [hl], ?_⟩
      intro b hb
      have := List.all_eq_true.mp hz b hb
      simpa using this
    calc toAbi (w.drop 12) = w.take 12 ++ w.drop 12 := by rw [hz']; rfl
      _ = w := List.take_append_drop 12 w
  · split at h
    · contradiction
    · cases h

theorem fromAbi_sound_witness :
    Valid (List.replicate 20 1) ∧ toAbi (List.replicate 20 1) = List.replicate 12 0 ++ List.replicate 20 1 :=
  fromAbi_sound _ _ (by decide)

/-- Dirty padding is rejected: a non-zero byte in the first 12 positions makes decoding fail. -/
theorem fromAbi_rejects_dirty_padding (w : List UInt8) (i : Nat) (hi : i < 12)
    (hb : w[i]? ≠ some 0) : fromAbi w = none := by
  cases h : fromAbi w with
  | none => rfl
  | some a =>
    exfalso
    obtain ⟨hv, hw⟩ := fromAbi_sound w a h
    apply hb
    rw [← hw]
    simp only [toAbi]
    rw [List.getElem?_append_left (by simp; omega), List.getElem?_replicate]
    simp [hi]

theorem fromAbi_rejects_dirty_padding_witness :
    fromAbi (1 :: List.replicate 31 0) = none :=
  fromAbi_rejects_dirty_padding _ 0 (by decide) (by decide)

/-- Wrong word length is rejected. -/
theorem fromAbi_rejects_length (w : List UInt8) (h : w.length ≠ 32) : fromAbi w = none := by
  simp [fromAbi, h]

theorem fromAbi_rejects_length_witness : fromAbi (List.replicate 31 0) = none :=
  fromAbi_rejects_length _ (by decide)

/-- `toAbiEncoded` is injective. -/
theorem toAbi_injective {a b : List UInt8} (h : toAbi a = toAbi b) : a = b := by
  have := congrArg (List.drop 12) h
  rwa [(toAbi_layout a).2, (toAbi_layout b).2] at this

theorem toAbi_injective_witness : (List.replicate 20 3 : List UInt8) = List.replicate 20 3 :=
  toAbi_injective rfl

/-- The ABI word's integer value equals the address's integer value and fits in 160 bits. -/
theorem toAbi_value (a : List UInt8) (h : Valid a) :
    bytesToNat (toAbi a) = toU256 a ∧ toU256 a < 2 ^ 160 := by
  refine ⟨bytesToNat_zeros_append 12 a, ?_⟩
  have := bytesToNat_lt a
  rw [show a.length = 20 from h] at this
  simpa [toU256] using this

theorem toAbi_value_witness :
    bytesToNat (toAbi (List.replicate 20 0xff)) = toU256 (List.replicate 20 0xff) ∧
      toU256 (List.replicate 20 0xff) < 2 ^ 160 :=
  toAbi_value _ (by decide)

/-- `fromU256 (toU256 a) = a` for every valid address. -/
theorem fromU256_toU256 (a : List UInt8) (h : Valid a) : fromU256 (toU256 a) = a := by
  have := natToFixedBytes_bytesToNat a
  rw [show a.length = 20 from h] at this
  exact this

theorem fromU256_toU256_witness : fromU256 (toU256 (List.replicate 20 9)) = List.replicate 20 9 :=
  fromU256_toU256 _ (by decide)

/-- `toU256 (fromU256 n) = n mod 2^160`: `fromU256` truncates exactly the high 96 bits. -/
theorem toU256_fromU256 (n : Nat) : toU256 (fromU256 n) = n % 2 ^ 160 := by
  have := bytesToNat_natToFixedBytes_mod 20 n
  rw [show (256 : Nat) ^ 20 = 2 ^ 160 from rfl] at this
  exact this

theorem fromU256_valid (n : Nat) : Valid (fromU256 n) := natToFixedBytes_length 20 n

/-- Two addresses are equal iff their u256 views are equal (`address.zig::equals` vs `toU256`). -/
theorem toU256_injective {a b : List UInt8} (ha : Valid a) (hb : Valid b)
    (h : toU256 a = toU256 b) : a = b :=
  bytesToNat_injective_of_length_eq (by rw [ha, hb]) h

theorem toU256_injective_witness : (List.replicate 20 4 : List UInt8) = List.replicate 20 4 :=
  toU256_injective (by decide) (by decide) rfl

/-- `toHex` is always 42 characters (`[42]u8` in Zig). -/
theorem toHex_length (a : List UInt8) (h : Valid a) : (toHex a).length = 42 := by
  rw [toHex, Hex.encode_length, show a.length = 20 from h]

theorem toHex_length_witness : (toHex (List.replicate 20 0)).length = 42 :=
  toHex_length _ (by decide)

/-- Hex roundtrip for addresses. -/
theorem toHex_roundtrip (a : List UInt8) : Hex.decode (toHex a) = some a := Hex.decode_encode a

/-- Concrete vector: the `vitalik.eth` address `0xd8dA…6045` ABI-encodes with 12 zero bytes. -/
theorem abi_vector :
    toAbi [0xd8, 0xda, 0x6b, 0xf2, 0x69, 0x64, 0xaf, 0x9d, 0x7e, 0xed,
           0x9e, 0x03, 0xe5, 0x34, 0x15, 0xd3, 0x7a, 0xa9, 0x60, 0x45] =
      [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
       0xd8, 0xda, 0x6b, 0xf2, 0x69, 0x64, 0xaf, 0x9d, 0x7e, 0xed,
       0x9e, 0x03, 0xe5, 0x34, 0x15, 0xd3, 0x7a, 0xa9, 0x60, 0x45] := by decide

end Address
end VoltaireVerify
