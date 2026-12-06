import VoltaireVerify.Bytes
import VoltaireVerify.U256

/-
  VoltaireVerify.Secp256k1 — secp256k1 signature-scalar rules: range checks, low-s
  (EIP-2) malleability normalization, and recovery-id / `v` encodings.

  Models:
    * `packages/voltaire-zig/src/crypto/secp256k1.zig::SECP256K1_N` -> `n`; `SECP256K1_N >> 1` -> `halfN`.
    * `secp256k1.zig::unauditedValidateSignature` / `validateSignature` -> `isValidSig`
      (`1 ≤ r < n ∧ 1 ≤ s < n ∧ s ≤ halfN`) and, flag by flag, `validateSignatureCt`
      (`constantTimeIsZeroU256`, `constantTimeGteU256`, `constantTimeLtU256` from
      `packages/voltaire-zig/src/crypto/constant_time.zig` OR-ed as `u8` flags, `invalid == 0`).
      The same predicate is `packages/voltaire-ts/src/crypto/Secp256k1/isValidSignature.js`
      (`r`/`s` range and `s <= CURVE_ORDER / 2n`); its extra `v ∈ {0, 1, 27, 28}` check is
      `tsIsValidSignature`.
    * `packages/voltaire-zig/src/primitives/Signature/Signature.zig::isCanonical` and
      `packages/voltaire-ts/src/primitives/Signature/isCanonical.js` (big-endian byte-wise compare
      against the 32-byte `SECP256K1_N_DIV_2` table) -> `lexLe` against `halfNBytes`; proved equal
      to `isLowS (bytesToNat s)`.
    * `Signature.zig::flipV` and the `v` flip inside
      `packages/voltaire-ts/src/primitives/Signature/normalize.js` -> `flipV` (unbounded `v`, as in
      TS); the `u8` Zig switch (`35...254`, so `255` is unchanged) -> `zigFlipV`.
    * `Signature.zig::normalize` / `normalize.js` on secp256k1 `(s, v)` -> `normalize`.
    * `secp256k1.zig::recoverPubkeyWithOptions` `v` -> `recoveryId` mapping (`27/28 → 0/1`,
      `0/1 → 0/1`, otherwise error) -> `recIdOfV`; legacy encoding `v = 27 + recId` -> `vOfRecId`;
      EIP-155 `v = 35 + 2 * chainId + recId` -> `eip155V` / `decodeEip155`.

  Abstractions:
    * Constant-time compares are modelled by the `0/1` flag they return (`if`), not their mask code.
    * `normalize` computes `n - s` on naturals; Zig/TS compute it with a byte-wise borrow
      subtraction over the 32-byte big-endian encoding.
-/

namespace VoltaireVerify
namespace Secp256k1

/-! ## Definitions -/

/-- secp256k1 group order (`SECP256K1_N`). -/
def n : Nat := 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141

/-- `SECP256K1_N >> 1`, the EIP-2 low-s bound. -/
def halfN : Nat := n / 2

/-- Low-s (canonical) scalar: `s ≤ n / 2`. -/
def isLowS (s : Nat) : Bool := decide (s ≤ halfN)

/-- `unauditedValidateSignature(r, s)`. -/
def isValidSig (r s : Nat) : Bool := decide (1 ≤ r ∧ r < n ∧ 1 ≤ s ∧ s < n ∧ s ≤ halfN)

/-- Flip the y-parity encoded in `v` (unbounded TS semantics). -/
def flipV (v : Nat) : Nat :=
  if v = 0 then 1
  else if v = 1 then 0
  else if v = 27 then 28
  else if v = 28 then 27
  else if 35 ≤ v then (if v % 2 = 1 then v + 1 else v - 1)
  else v

/-- `Signature.zig::flipV` on `u8` (`35...254` range, everything else unchanged). -/
def zigFlipV (v : Nat) : Nat :=
  if v = 0 then 1
  else if v = 1 then 0
  else if v = 27 then 28
  else if v = 28 then 27
  else if 35 ≤ v ∧ v ≤ 254 then (if v % 2 = 1 then v + 1 else v - 1)
  else v

/-- Low-s normalization of a secp256k1 `(s, v)` pair. -/
def normalize (s v : Nat) : Nat × Nat := if s ≤ halfN then (s, v) else (n - s, flipV v)

/-- Big-endian lexicographic `≤` (the `isCanonical` byte loop). -/
def lexLe : List UInt8 → List UInt8 → Bool
  | [], _ => true
  | _, [] => true
  | x :: xs, y :: ys =>
    if x.toNat < y.toNat then true
    else if y.toNat < x.toNat then false
    else lexLe xs ys

/-- The 32-byte `SECP256K1_N_DIV_2` table in `Signature.zig` and `isCanonical.js`. -/
def halfNBytes : List UInt8 :=
  [0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
   0x5d, 0x57, 0x6e, 0x73, 0x57, 0xa4, 0x50, 0x1d, 0xdf, 0xe9, 0x2f, 0x46, 0x68, 0x1b, 0x20, 0xa0]

/-- `constantTimeIsZeroU256`. -/
def ctIsZero (x : Nat) : Nat := if x = 0 then 1 else 0

/-- `constantTimeGteU256(a, b)`. -/
def ctGte (a b : Nat) : Nat := if b ≤ a then 1 else 0

/-- `constantTimeLtU256(a, b)`. -/
def ctLt (a b : Nat) : Nat := if a < b then 1 else 0

/-- `secp256k1.zig::validateSignature` as written: OR of `u8` invalidity flags, `invalid == 0`. -/
def validateSignatureCt (r s : Nat) (enforceLowS : Bool) : Bool :=
  (ctIsZero r ||| ctGte r n ||| ctIsZero s ||| ctGte s n |||
    (if enforceLowS then ctLt halfN s else 0)) == 0

/-- `isValidSignature.js`: scalar rules plus `v ∈ {0, 1, 27, 28}`. -/
def tsIsValidSignature (r s v : Nat) : Bool :=
  isValidSig r s && (v == 0 || v == 1 || v == 27 || v == 28)

/-- `recoverPubkeyWithOptions`: `v ∈ [27, 28] → v - 27`, `v ≤ 1 → v`, otherwise error. -/
def recIdOfV (v : Nat) : Option Nat :=
  if 27 ≤ v ∧ v ≤ 28 then some (v - 27)
  else if v ≤ 1 then some v
  else none

/-- Legacy (pre-EIP-155) `v` for a recovery id. -/
def vOfRecId (r : Nat) : Nat := 27 + r

/-- EIP-155 `v = 35 + 2 * chainId + recId`. -/
def eip155V (chainId recId : Nat) : Nat := 35 + 2 * chainId + recId

/-- Decode an EIP-155 `v` into `(chainId, recId)`. -/
def decodeEip155 (v : Nat) : Option (Nat × Nat) :=
  if 35 ≤ v then some ((v - 35) / 2, (v - 35) % 2) else none

/-! ## Curve-order constants -/

theorem n_odd : n % 2 = 1 := by decide

theorem n_lt_size : n < U256.size := by decide

theorem halfN_spec : 2 * halfN + 1 = n := by decide

/-- `SECP256K1_N >> 1` equals the hard-coded `SECP256K1_N_DIV_2` value. -/
theorem halfN_value : halfN = 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0 := by
  decide

/-- The Zig/TS 32-byte threshold table encodes exactly `halfN`. -/
theorem halfNBytes_spec : halfNBytes.length = 32 ∧ bytesToNat halfNBytes = halfN := by decide

/-! ## Byte-wise `isCanonical` -/

/-- Big-endian lexicographic comparison of equal-length byte strings is numeric `≤`. -/
theorem lexLe_eq (xs ys : List UInt8) (h : xs.length = ys.length) :
    lexLe xs ys = decide (bytesToNat xs ≤ bytesToNat ys) := by
  induction xs generalizing ys with
  | nil =>
    cases ys with
    | nil => rfl
    | cons _ _ => simp at h
  | cons x xs ih =>
    cases ys with
    | nil => simp at h
    | cons y ys =>
      have hl : xs.length = ys.length := by simpa using h
      have hX := bytesToNat_lt xs
      have hY := bytesToNat_lt ys
      rw [← hl] at hY
      simp only [lexLe, bytesToNat]
      rw [ih ys hl, ← hl]
      generalize 256 ^ xs.length = B at hX hY ⊢
      generalize bytesToNat xs = X at hX ⊢
      generalize bytesToNat ys = Y at hY ⊢
      by_cases h1 : x.toNat < y.toNat
      · have hm : (x.toNat + 1) * B ≤ y.toNat * B := Nat.mul_le_mul_right B h1
        rw [Nat.add_one_mul] at hm
        simp only [h1, ↓reduceIte]
        exact (decide_eq_true (by omega)).symm
      · by_cases h2 : y.toNat < x.toNat
        · have hm : (y.toNat + 1) * B ≤ x.toNat * B := Nat.mul_le_mul_right B h2
          rw [Nat.add_one_mul] at hm
          simp only [h1, h2, ↓reduceIte]
          exact (decide_eq_false (by omega)).symm
        · have he : x.toNat = y.toNat := by omega
          simp only [h1, h2, ↓reduceIte]
          rw [he]
          by_cases h3 : X ≤ Y
          · have h4 : X + y.toNat * B ≤ Y + y.toNat * B := by omega
            rw [decide_eq_true h3, decide_eq_true h4]
          · have h4 : ¬ (X + y.toNat * B ≤ Y + y.toNat * B) := by omega
            rw [decide_eq_false h3, decide_eq_false h4]

theorem lexLe_eq_witness : lexLe [1, 2] [1, 3] = decide (bytesToNat [1, 2] ≤ bytesToNat [1, 3]) :=
  lexLe_eq [1, 2] [1, 3] rfl

/-- Zig/TS `isCanonical` on a 32-byte `s` is exactly the numeric low-s rule. -/
theorem isCanonical_eq_isLowS (sb : List UInt8) (h : sb.length = 32) :
    lexLe sb halfNBytes = isLowS (bytesToNat sb) := by
  have hl : sb.length = halfNBytes.length := by rw [h, halfNBytes_spec.1]
  unfold isLowS
  rw [lexLe_eq sb halfNBytes hl, halfNBytes_spec.2]

theorem isCanonical_eq_isLowS_witness :
    lexLe halfNBytes halfNBytes = isLowS (bytesToNat halfNBytes) :=
  isCanonical_eq_isLowS halfNBytes halfNBytes_spec.1

/-! ## Low-s malleability -/

/-- Exactly one of `s` and `n - s` is low: the low-s rule picks a unique representative of each
    malleable pair `{s, n - s}`. -/
theorem isLowS_sub (s : Nat) : isLowS (n - s) = !isLowS s := by
  have hh := halfN_spec
  unfold isLowS
  by_cases hs : s ≤ halfN
  · have h' : ¬ (n - s ≤ halfN) := by omega
    rw [decide_eq_true hs, decide_eq_false h'] <;> rfl
  · have h' : n - s ≤ halfN := by omega
    rw [decide_eq_false hs, decide_eq_true h'] <;> rfl

theorem normalize_of_low {s : Nat} (v : Nat) (h : s ≤ halfN) : normalize s v = (s, v) := by
  unfold normalize
  rw [ite_eq_left h]

theorem normalize_of_low_witness : normalize 1 27 = (1, 27) := normalize_of_low 27 (by decide)

theorem normalize_of_high {s : Nat} (v : Nat) (h : halfN < s) :
    normalize s v = (n - s, flipV v) := by
  unfold normalize
  rw [ite_eq_right (by omega : ¬ s ≤ halfN)]

theorem normalize_of_high_witness : normalize (n - 1) 27 = (n - (n - 1), flipV 27) :=
  normalize_of_high 27 (by decide)

/-- `normalize` always outputs a low-s scalar. -/
theorem normalize_isLowS (s v : Nat) : isLowS (normalize s v).1 = true := by
  have hh := halfN_spec
  by_cases hs : s ≤ halfN
  · rw [normalize_of_low v hs]
    show decide (s ≤ halfN) = true
    exact decide_eq_true hs
  · rw [normalize_of_high v (by omega : halfN < s)]
    show decide (n - s ≤ halfN) = true
    exact decide_eq_true (by omega)

/-- `normalize` keeps a scalar in `[1, n - 1]`. -/
theorem normalize_range (s v : Nat) (h1 : 1 ≤ s) (h2 : s < n) :
    1 ≤ (normalize s v).1 ∧ (normalize s v).1 < n := by
  have hh := halfN_spec
  by_cases hs : s ≤ halfN
  · rw [normalize_of_low v hs]
    exact ⟨h1, h2⟩
  · rw [normalize_of_high v (by omega : halfN < s)]
    show 1 ≤ n - s ∧ n - s < n
    omega

theorem normalize_range_witness : 1 ≤ (normalize (n - 1) 0).1 ∧ (normalize (n - 1) 0).1 < n :=
  normalize_range (n - 1) 0 (by decide) (by decide)

/-- `normalize` is idempotent. -/
theorem normalize_idem (s v : Nat) :
    normalize (normalize s v).1 (normalize s v).2 = normalize s v := by
  have h := normalize_isLowS s v
  exact normalize_of_low (normalize s v).2 (of_decide_eq_true h)

/-- Both members of a malleable pair normalize to the same scalar. -/
theorem normalize_pair (s v w : Nat) (h1 : 1 ≤ s) (h2 : s < n) :
    (normalize s v).1 = (normalize (n - s) w).1 := by
  have hh := halfN_spec
  by_cases hs : s ≤ halfN
  · rw [normalize_of_low v hs, normalize_of_high w (by omega : halfN < n - s)]
    show s = n - (n - s)
    omega
  · rw [normalize_of_high v (by omega : halfN < s), normalize_of_low w (by omega : n - s ≤ halfN)]
      <;> rfl

theorem normalize_pair_witness : (normalize 1 0 0).1 = (normalize (n - 1) 1).1 :=
  normalize_pair 1 0 1 (by decide) (by decide)

/-! ## Signature validity -/

/-- Malleability: if `(r, s)` passes `unauditedValidateSignature`, `(r, n - s)` fails. -/
theorem isValidSig_sub (r s : Nat) (h : isValidSig r s = true) : isValidSig r (n - s) = false := by
  have hh := halfN_spec
  have hv := of_decide_eq_true h
  unfold isValidSig
  apply decide_eq_false
  intro hc
  obtain ⟨_, _, _, h4, h5⟩ := hv
  obtain ⟨_, _, _, _, h5'⟩ := hc
  omega

theorem isValidSig_sub_witness : isValidSig 1 (n - 1) = false :=
  isValidSig_sub 1 1 (by decide)

/-- Normalizing any in-range `(r, s)` yields a signature that passes validation. -/
theorem isValidSig_normalize (r s v : Nat) (h1 : 1 ≤ r) (h2 : r < n) (h3 : 1 ≤ s) (h4 : s < n) :
    isValidSig r (normalize s v).1 = true := by
  have hr := normalize_range s v h3 h4
  have hl : (normalize s v).1 ≤ halfN := of_decide_eq_true (normalize_isLowS s v)
  unfold isValidSig
  exact decide_eq_true ⟨h1, h2, hr.1, hr.2, hl⟩

theorem isValidSig_normalize_witness : isValidSig 1 (normalize (n - 1) 27).1 = true :=
  isValidSig_normalize 1 (n - 1) 27 (by decide) (by decide) (by decide) (by decide)

/-- For in-range scalars, validity is exactly being a fixed point of `normalize`. -/
theorem isValidSig_iff_normalize_fixed (r s v : Nat) (h1 : 1 ≤ r) (h2 : r < n) (h3 : 1 ≤ s)
    (h4 : s < n) : isValidSig r s = true ↔ (normalize s v).1 = s := by
  have hh := halfN_spec
  constructor
  · intro h
    have hv := of_decide_eq_true h
    exact congrArg Prod.fst (normalize_of_low v hv.2.2.2.2)
  · intro h
    by_cases hs : s ≤ halfN
    · unfold isValidSig
      exact decide_eq_true ⟨h1, h2, h3, h4, hs⟩
    · rw [normalize_of_high v (by omega : halfN < s)] at h
      have h' : n - s = s := h
      omega

theorem isValidSig_iff_normalize_fixed_witness :
    isValidSig 1 1 = true ↔ (normalize 1 0).1 = 1 :=
  isValidSig_iff_normalize_fixed 1 1 0 (by decide) (by decide) (by decide) (by decide)

/-- The constant-time OR-of-flags formulation in `validateSignature(r, s, true)` agrees with the
    specification. -/
theorem validateSignatureCt_eq (r s : Nat) : validateSignatureCt r s true = isValidSig r s := by
  have flag : ∀ (p : Prop) [Decidable p], ((if p then 1 else 0 : Nat) = 0 ↔ ¬ p) := by
    intro p _
    by_cases hp : p <;> simp [hp]
  unfold validateSignatureCt isValidSig ctIsZero ctGte ctLt
  rw [Bool.eq_iff_iff]
  simp only [beq_iff_eq, Nat.or_eq_zero_iff, flag, decide_eq_true_eq, ↓reduceIte]
  constructor
  · intro h
    obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := h
    exact ⟨by omega, by omega, by omega, by omega, by omega⟩
  · rintro ⟨h1, h2, h3, h4, h5⟩
    exact ⟨⟨⟨⟨by omega, by omega⟩, by omega⟩, by omega⟩, by omega⟩

theorem isValidSig_halfN : isValidSig 1 halfN = true := by decide

theorem isValidSig_halfN_succ : isValidSig 1 (halfN + 1) = false := by decide

theorem isValidSig_r_zero : isValidSig 0 1 = false := by decide

theorem isValidSig_r_n : isValidSig n 1 = false := by decide

theorem isValidSig_s_zero : isValidSig 1 0 = false := by decide

theorem isValidSig_r_max : isValidSig (n - 1) 1 = true := by decide

/-! ## `v` flipping -/

private theorem flipV_ge35 {v : Nat} (h : 35 ≤ v) :
    flipV v = if v % 2 = 1 then v + 1 else v - 1 := by
  unfold flipV
  rw [ite_eq_right (by omega : ¬ v = 0), ite_eq_right (by omega : ¬ v = 1),
    ite_eq_right (by omega : ¬ v = 27), ite_eq_right (by omega : ¬ v = 28), ite_eq_left h]

private theorem flipV_ge35_witness : flipV 35 = if 35 % 2 = 1 then 35 + 1 else 35 - 1 :=
  flipV_ge35 (by decide)

/-- `flipV` is an involution on every `v` it encodes a parity in. -/
theorem flipV_involutive (v : Nat) (h : v = 0 ∨ v = 1 ∨ v = 27 ∨ v = 28 ∨ 35 ≤ v) :
    flipV (flipV v) = v := by
  rcases h with rfl | rfl | rfl | rfl | h
  · decide
  · decide
  · decide
  · decide
  · rw [flipV_ge35 h]
    by_cases hv : v % 2 = 1
    · rw [ite_eq_left hv, flipV_ge35 (by omega : 35 ≤ v + 1),
        ite_eq_right (by omega : ¬ (v + 1) % 2 = 1)] <;> omega
    · rw [ite_eq_right hv, flipV_ge35 (by omega : 35 ≤ v - 1),
        ite_eq_left (by omega : (v - 1) % 2 = 1)] <;> omega

theorem flipV_involutive_witness : flipV (flipV 37) = 37 :=
  flipV_involutive 37 (by decide)

/-- `flipV` always changes the parity of an encoded `v` (so it never fixes one). -/
theorem flipV_parity (v : Nat) (h : v = 0 ∨ v = 1 ∨ v = 27 ∨ v = 28 ∨ 35 ≤ v) :
    flipV v % 2 ≠ v % 2 := by
  rcases h with rfl | rfl | rfl | rfl | h
  · decide
  · decide
  · decide
  · decide
  · rw [flipV_ge35 h]
    by_cases hv : v % 2 = 1
    · rw [ite_eq_left hv]
      omega
    · rw [ite_eq_right hv]
      omega

theorem flipV_parity_witness : flipV 28 % 2 ≠ 28 % 2 := flipV_parity 28 (by decide)

/-- On EIP-155 values `flipV` stays EIP-155 and preserves the encoded chain id. -/
theorem flipV_chainId (v : Nat) (h : 35 ≤ v) :
    35 ≤ flipV v ∧ (flipV v - 35) / 2 = (v - 35) / 2 := by
  rw [flipV_ge35 h]
  by_cases hv : v % 2 = 1
  · rw [ite_eq_left hv]
    omega
  · rw [ite_eq_right hv]
    omega

theorem flipV_chainId_witness : 35 ≤ flipV 38 ∧ (flipV 38 - 35) / 2 = (38 - 35) / 2 :=
  flipV_chainId 38 (by decide)

/-- Values that encode no parity are left unchanged. -/
theorem flipV_fixed (v : Nat) (h1 : 2 ≤ v) (h2 : v ≠ 27) (h3 : v ≠ 28) (h4 : v < 35) :
    flipV v = v := by
  unfold flipV
  rw [ite_eq_right (by omega : ¬ v = 0), ite_eq_right (by omega : ¬ v = 1), ite_eq_right h2,
    ite_eq_right h3, ite_eq_right (by omega : ¬ 35 ≤ v)]

theorem flipV_fixed_witness : flipV 29 = 29 := flipV_fixed 29 (by decide) (by decide) (by decide) (by decide)

/-- The `u8` Zig `flipV` agrees with the unbounded model on `[0, 254]`. -/
theorem zigFlipV_eq_flipV (v : Nat) (h : v ≤ 254) : zigFlipV v = flipV v := by
  unfold zigFlipV flipV
  by_cases h35 : 35 ≤ v
  · rw [ite_eq_left (show 35 ≤ v ∧ v ≤ 254 from ⟨h35, h⟩), ite_eq_left h35]
  · rw [ite_eq_right (show ¬ (35 ≤ v ∧ v ≤ 254) from fun hc => h35 hc.1), ite_eq_right h35]

theorem zigFlipV_eq_flipV_witness : zigFlipV 254 = flipV 254 := zigFlipV_eq_flipV 254 (by decide)

/-- `255` is the only divergence: Zig leaves it unchanged since `256` does not fit in `u8`. -/
theorem zigFlipV_255 : zigFlipV 255 = 255 ∧ flipV 255 = 256 := by decide

/-- Zig `flipV` never overflows `u8`. -/
theorem zigFlipV_lt (v : Nat) (h : v < 256) : zigFlipV v < 256 := by
  unfold zigFlipV
  split
  · omega
  · split
    · omega
    · split
      · omega
      · split
        · omega
        · split
          · split <;> omega
          · omega

theorem zigFlipV_lt_witness : zigFlipV 255 < 256 := zigFlipV_lt 255 (by decide)

/-! ## Recovery id and `v` -/

theorem recIdOfV_vOfRecId (r : Nat) (h : r < 2) : recIdOfV (vOfRecId r) = some r := by
  unfold recIdOfV vOfRecId
  rw [ite_eq_left (by omega : 27 ≤ 27 + r ∧ 27 + r ≤ 28), Nat.add_sub_cancel_left]

theorem recIdOfV_vOfRecId_witness : recIdOfV (vOfRecId 1) = some 1 :=
  recIdOfV_vOfRecId 1 (by decide)

/-- A legacy `v` that recovers is re-encoded exactly by `vOfRecId`. -/
theorem vOfRecId_recIdOfV (v r : Nat) (h : recIdOfV v = some r) (hv : 27 ≤ v) :
    vOfRecId r = v := by
  unfold recIdOfV at h
  unfold vOfRecId
  split at h
  · simp only [Option.some.injEq] at h
    omega
  · split at h
    · omega
    · simp at h

theorem vOfRecId_recIdOfV_witness : vOfRecId 1 = 28 :=
  vOfRecId_recIdOfV 28 1 (by decide) (by decide)

/-- Every accepted `v` yields a recovery id in `{0, 1}`. -/
theorem recIdOfV_lt (v r : Nat) (h : recIdOfV v = some r) : r < 2 := by
  unfold recIdOfV at h
  split at h
  · simp only [Option.some.injEq] at h
    omega
  · split at h
    · simp only [Option.some.injEq] at h
      omega
    · simp at h

theorem recIdOfV_lt_witness : 0 < 2 := recIdOfV_lt 0 0 (by decide)

/-- `recoverPubkeyWithOptions` rejects every `v` outside `{0, 1, 27, 28}`. -/
theorem recIdOfV_none (v : Nat) (h1 : 2 ≤ v) (h2 : v ≠ 27) (h3 : v ≠ 28) : recIdOfV v = none := by
  unfold recIdOfV
  rw [ite_eq_right (by omega : ¬ (27 ≤ v ∧ v ≤ 28)), ite_eq_right (by omega : ¬ v ≤ 1)]

theorem recIdOfV_none_witness : recIdOfV 35 = none :=
  recIdOfV_none 35 (by decide) (by decide) (by decide)

/-- On recoverable `v`, `flipV` flips the recovery id (`recId xor 1`). -/
theorem recIdOfV_flipV (v : Nat) (h : v = 0 ∨ v = 1 ∨ v = 27 ∨ v = 28) :
    recIdOfV (flipV v) = (recIdOfV v).map (· ^^^ 1) := by
  rcases h with rfl | rfl | rfl | rfl <;> decide

theorem recIdOfV_flipV_witness : recIdOfV (flipV 27) = (recIdOfV 27).map (· ^^^ 1) :=
  recIdOfV_flipV 27 (by decide)

/-- Every `v` accepted by `isValidSignature.js` is recoverable. -/
theorem tsIsValidSignature_recoverable (r s v : Nat) (h : tsIsValidSignature r s v = true) :
    (recIdOfV v).isSome = true := by
  unfold tsIsValidSignature at h
  simp only [Bool.and_eq_true_iff, Bool.or_eq_true_iff, beq_iff_eq] at h
  rcases h with ⟨_, ((rfl | rfl) | rfl) | rfl⟩ <;> decide

theorem tsIsValidSignature_recoverable_witness : (recIdOfV 27).isSome = true :=
  tsIsValidSignature_recoverable 1 1 27 (by decide)

/-! ## EIP-155 -/

theorem decodeEip155_eip155V (c r : Nat) (h : r < 2) : decodeEip155 (eip155V c r) = some (c, r) := by
  unfold decodeEip155 eip155V
  have e1 : (35 + 2 * c + r - 35) / 2 = c := by omega
  have e2 : (35 + 2 * c + r - 35) % 2 = r := by omega
  rw [ite_eq_left (by omega : 35 ≤ 35 + 2 * c + r), e1, e2]

theorem decodeEip155_eip155V_witness : decodeEip155 (eip155V 1 1) = some (1, 1) :=
  decodeEip155_eip155V 1 1 (by decide)

/-- Every decodable `v` is the EIP-155 encoding of its decoded `(chainId, recId)`. -/
theorem eip155V_decodeEip155 (v c r : Nat) (h : decodeEip155 v = some (c, r)) :
    r < 2 ∧ eip155V c r = v := by
  unfold decodeEip155 at h
  unfold eip155V
  split at h
  · simp only [Option.some.injEq, Prod.mk.injEq] at h
    omega
  · simp at h

theorem eip155V_decodeEip155_witness : 0 < 2 ∧ eip155V 1 0 = 37 :=
  eip155V_decodeEip155 37 1 0 (by decide)

/-- On EIP-155 values `flipV` keeps the chain id and xors the recovery id with 1. -/
theorem flipV_eip155V (c r : Nat) (h : r < 2) : flipV (eip155V c r) = eip155V c (r ^^^ 1) := by
  unfold eip155V
  rw [flipV_ge35 (by omega : 35 ≤ 35 + 2 * c + r)]
  rcases (by omega : r = 0 ∨ r = 1) with rfl | rfl
  · have hx : (0 : Nat) ^^^ 1 = 1 := by decide
    rw [ite_eq_left (by omega : (35 + 2 * c + 0) % 2 = 1), hx] <;> omega
  · have hx : (1 : Nat) ^^^ 1 = 0 := by decide
    rw [ite_eq_right (by omega : ¬ (35 + 2 * c + 1) % 2 = 1), hx] <;> omega

theorem flipV_eip155V_witness : flipV (eip155V 1 0) = eip155V 1 (0 ^^^ 1) :=
  flipV_eip155V 1 0 (by decide)

/-- Decoding a flipped EIP-155 `v` yields the same chain id and the opposite recovery id. -/
theorem decodeEip155_flipV (c r : Nat) (h : r < 2) :
    decodeEip155 (flipV (eip155V c r)) = some (c, r ^^^ 1) := by
  have hx : r ^^^ 1 < 2 := by
    rcases (by omega : r = 0 ∨ r = 1) with rfl | rfl <;> decide
  rw [flipV_eip155V c r h, decodeEip155_eip155V c (r ^^^ 1) hx]

theorem decodeEip155_flipV_witness : decodeEip155 (flipV (eip155V 5 1)) = some (5, 1 ^^^ 1) :=
  decodeEip155_flipV 5 1 (by decide)

end Secp256k1
end VoltaireVerify
