/-
  VoltaireVerify.Keccak — Keccak-256 sponge padding invariants and an executable Keccak-f[1600] spec.

  Models:
    * `packages/voltaire-zig/src/crypto/hash_utils.zig::keccak256` (std `Keccak256`, rate 136,
      Keccak domain byte `0x01`), `packages/voltaire-zig/src/crypto/keccak256_accel.zig::hash`,
      `packages/voltaire-zig/src/crypto/keccak_asm.zig::keccak256`.
    * `packages/voltaire-ts/src/crypto/Keccak256/hash.js` (noble `keccak_256`).
  Padding is Ethereum's original Keccak pad10*1 with domain byte `0x01` (NOT FIPS-202 SHA3 `0x06`):
  `msg ++ 0x01 ++ 0x00* ++ 0x80`, or the single byte `0x81` when exactly one byte of the block is left.

  The padding theorems are kernel-checked. The permutation itself is an executable reference
  (UInt64 lanes, 24 rounds, `ι` constants from the Keccak reference) whose correctness is checked
  at build time by `#guard` against published digests and at fuzz time against Zig and TS.
-/
import VoltaireVerify.Bytes

namespace VoltaireVerify
namespace Keccak

/-- Keccak-256 rate in bytes (1600 - 2·256 bits). -/
def rate : Nat := 136

/-- Number of padding bytes appended to an `n`-byte message: always in `[1, 136]`. -/
def padLen (n : Nat) : Nat := rate - n % rate

/-- The pad10*1 suffix for an `n`-byte message. -/
def padding (n : Nat) : List UInt8 :=
  if padLen n = 1 then [0x81] else 0x01 :: (List.replicate (padLen n - 2) 0 ++ [0x80])

/-- Padded message fed to the sponge. -/
def pad (msg : List UInt8) : List UInt8 := msg ++ padding msg.length

theorem padLen_bounds (n : Nat) : 1 ≤ padLen n ∧ padLen n ≤ rate := by
  have := Nat.mod_lt n (show rate > 0 by decide)
  unfold padLen
  omega

theorem padding_length (n : Nat) : (padding n).length = padLen n := by
  unfold padding
  have := (padLen_bounds n).1
  split <;> simp <;> omega

/-- The padded length is a positive multiple of the rate. -/
theorem pad_length (msg : List UInt8) :
    (pad msg).length % rate = 0 ∧ (pad msg).length > 0 ∧
      (pad msg).length = msg.length + padLen msg.length := by
  have hb := padLen_bounds msg.length
  have hlen : (pad msg).length = msg.length + padLen msg.length := by
    simp [pad, padding_length]
  refine ⟨?_, by omega, hlen⟩
  rw [hlen]
  unfold padLen
  have := Nat.mod_lt msg.length (show rate > 0 by decide)
  have hdm := Nat.div_add_mod msg.length rate
  have : msg.length + (rate - msg.length % rate) = rate * (msg.length / rate + 1) := by
    rw [Nat.mul_add, Nat.mul_one]; omega
  rw [this, Nat.mul_mod_right]

/-- The sponge absorbs exactly `⌊len / 136⌋ + 1` blocks (a full extra block when `len % 136 = 0`). -/
theorem pad_blocks (msg : List UInt8) : (pad msg).length / rate = msg.length / rate + 1 := by
  rw [(pad_length msg).2.2]
  unfold padLen
  have := Nat.mod_lt msg.length (show rate > 0 by decide)
  have hdm := Nat.div_add_mod msg.length rate
  have : msg.length + (rate - msg.length % rate) = (msg.length / rate + 1) * rate := by
    rw [Nat.add_mul, Nat.one_mul, Nat.mul_comm]; omega
  rw [this, Nat.mul_div_cancel _ (by decide)]

private theorem getLast?_cons_append_singleton (a : UInt8) (l : List UInt8) (b : UInt8) :
    (a :: (l ++ [b])).getLast? = some b := by
  induction l generalizing a with
  | nil => rfl
  | cons x xs ih => exact ih x

/-- The first padding byte carries the `0x01` domain bit, the last carries the final `0x80` bit. -/
theorem padding_frame (n : Nat) :
    ((padding n).head? = some 0x01 ∨ (padding n).head? = some 0x81) ∧
    ((padding n).getLast? = some 0x80 ∨ (padding n).getLast? = some 0x81) := by
  unfold padding
  split
  · simp
  · exact ⟨Or.inl rfl, Or.inl (getLast?_cons_append_singleton _ _ _)⟩

/-- The single-byte `0x81` form happens exactly when the message ends one byte before a block boundary. -/
theorem padding_single_iff (n : Nat) : padding n = [0x81] ↔ n % rate = rate - 1 := by
  have := Nat.mod_lt n (show rate > 0 by decide)
  unfold padding padLen
  split
  · simp; omega
  · constructor
    · intro h; simp at h
    · intro h; omega

theorem padding_single_iff_witness : padding 135 = [0x81] := (padding_single_iff 135).mpr rfl

/-- Bytes strictly between the first and last padding byte are zero. -/
theorem padding_middle_zero (n : Nat) (h : padLen n ≥ 2) :
    padding n = 0x01 :: (List.replicate (padLen n - 2) 0 ++ [0x80]) := by
  unfold padding
  simp only [show padLen n ≠ 1 by omega, ↓reduceIte]

theorem padding_middle_zero_witness :
    padding 0 = 0x01 :: (List.replicate 134 0 ++ [0x80]) :=
  padding_middle_zero 0 (by decide)

/-- Strip the pad10*1 suffix (inverse of `pad`). -/
def unpad (p : List UInt8) : List UInt8 :=
  match p.reverse with
  | 0x81 :: rest => rest.reverse
  | 0x80 :: rest =>
    match rest.dropWhile (· == 0) with
    | 0x01 :: msgRev => msgRev.reverse
    | _ => p
  | _ => p

private theorem dropWhile_zeros (k : Nat) (l : List UInt8) :
    (List.replicate k 0 ++ 0x01 :: l).dropWhile (· == 0) = 0x01 :: l := by
  induction k with
  | zero => rfl
  | succ k ih => simp [List.replicate_succ, ih]

/-- `pad` is reversible, hence injective: distinct messages never collide before the permutation. -/
theorem unpad_pad (msg : List UInt8) : unpad (pad msg) = msg := by
  unfold pad padding
  split
  · simp [unpad]
  · simp only [unpad, List.reverse_append, List.reverse_cons, List.reverse_replicate,
      List.reverse_nil, List.nil_append, List.cons_append, List.append_assoc]
    rw [dropWhile_zeros]
    simp

theorem pad_injective {a b : List UInt8} (h : pad a = pad b) : a = b := by
  rw [← unpad_pad a, h, unpad_pad]

theorem pad_injective_witness : ([1, 2, 3] : List UInt8) = [1, 2, 3] := pad_injective rfl

/-- Concrete padding vectors: empty message, 135 bytes, 136 bytes (full extra block). -/
theorem padding_vectors :
    (pad []).length = 136 ∧ (pad (List.replicate 135 0xaa)).length = 136 ∧
    (pad (List.replicate 136 0xaa)).length = 272 ∧
    padding 135 = [0x81] ∧ (padding 136).length = 136 := by
  refine ⟨?_, ?_, ?_, by decide, ?_⟩
  · rw [(pad_length _).2.2]; decide
  · rw [(pad_length _).2.2, List.length_replicate]; decide
  · rw [(pad_length _).2.2, List.length_replicate]; decide
  · rw [padding_length]; decide

/-! ## Executable Keccak-f[1600] and keccak256 -/

def roundConstants : Array UInt64 := #[
  0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
  0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
  0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
  0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
  0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
  0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008]

def rotationOffsets : Array Nat :=
  #[1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44]

def piLanes : Array Nat :=
  #[10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1]

@[inline] def rotl (x : UInt64) (n : Nat) : UInt64 :=
  if n % 64 = 0 then x else (x <<< UInt64.ofNat (n % 64)) ||| (x >>> UInt64.ofNat (64 - n % 64))

@[inline] def lane (st : Array UInt64) (i : Nat) : UInt64 := st.getD i 0

/-- One round of Keccak-f[1600]: θ, ρ∘π, χ, ι. -/
def round (st : Array UInt64) (rc : UInt64) : Array UInt64 := Id.run do
  let mut st := st
  let mut bc : Array UInt64 := Array.replicate 5 0
  for i in [0:5] do
    bc := bc.set! i (lane st i ^^^ lane st (i + 5) ^^^ lane st (i + 10) ^^^ lane st (i + 15) ^^^
      lane st (i + 20))
  for i in [0:5] do
    let t := lane bc ((i + 4) % 5) ^^^ rotl (lane bc ((i + 1) % 5)) 1
    for j in [0:5] do
      st := st.set! (j * 5 + i) (lane st (j * 5 + i) ^^^ t)
  let mut t := lane st 1
  for i in [0:24] do
    let j := piLanes.getD i 0
    let saved := lane st j
    st := st.set! j (rotl t (rotationOffsets.getD i 0))
    t := saved
  for j in [0:5] do
    let row := #[lane st (j * 5), lane st (j * 5 + 1), lane st (j * 5 + 2), lane st (j * 5 + 3),
      lane st (j * 5 + 4)]
    for i in [0:5] do
      st := st.set! (j * 5 + i) (lane row i ^^^ ((~~~ lane row ((i + 1) % 5)) &&& lane row ((i + 2) % 5)))
  st := st.set! 0 (lane st 0 ^^^ rc)
  return st

/-- Keccak-f[1600] on 25 little-endian 64-bit lanes. -/
def permute (st : Array UInt64) : Array UInt64 := roundConstants.foldl round st

/-- Little-endian 64-bit lane from 8 bytes. -/
def laneOfBytes (bs : List UInt8) : UInt64 :=
  bs.foldr (fun b acc => (acc <<< 8) ||| b.toUInt64) 0

/-- XOR one 136-byte block into the first 17 lanes. -/
def absorbBlock (st : Array UInt64) (block : List UInt8) : Array UInt64 := Id.run do
  let mut st := st
  for i in [0:rate / 8] do
    st := st.set! i (lane st i ^^^ laneOfBytes ((block.drop (8 * i)).take 8))
  return st

/-- Absorb every block of an already padded message (structural on the block count). -/
def absorbAll (st : Array UInt64) : Nat → List UInt8 → Array UInt64
  | 0, _ => st
  | k + 1, p => absorbAll (permute (absorbBlock st (p.take rate))) k (p.drop rate)

/-- Ethereum `keccak256`: pad, absorb, squeeze the first 32 bytes (4 lanes, little-endian). -/
def keccak256 (msg : List UInt8) : List UInt8 :=
  let p := pad msg
  let st := absorbAll (Array.replicate 25 0) (p.length / rate) p
  (List.range 4).flatMap fun i =>
    (List.range 8).map fun k => ((lane st i) >>> UInt64.ofNat (8 * k)).toUInt8

/-- The digest is always 32 bytes. -/
theorem keccak256_length (msg : List UInt8) : (keccak256 msg).length = 32 := by
  simp [keccak256, List.length_flatMap] <;> decide

/-! Build-time vectors (evaluated by the compiler; a wrong permutation fails `lake build`). -/

private def hexOf (bs : List UInt8) : String :=
  String.join (bs.map fun b =>
    let d := "0123456789abcdef".toList
    String.ofList [d.getD (b.toNat / 16) '0', d.getD (b.toNat % 16) '0'])

#guard hexOf (keccak256 []) ==
  "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"
#guard hexOf (keccak256 "abc".toUTF8.toList) ==
  "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45"
#guard hexOf (keccak256 "The quick brown fox jumps over the lazy dog".toUTF8.toList) ==
  "4d741b6f1eb29cb2a9b9911c82f56fa8d73b04959d3d9d222895df6c0b28aa15"
#guard hexOf (keccak256 (List.replicate 136 0x61)) != hexOf (keccak256 (List.replicate 135 0x61))

end Keccak
end VoltaireVerify
