/-
  VoltaireVerify.Bytes — big-endian byte/natural-number codecs shared by every module.

  Models:
    * `packages/voltaire-zig/src/primitives/Rlp/Rlp.zig::encodeLength`
      (minimal big-endian length bytes, `temp >>= 8` loop) and
      `packages/voltaire-ts/src/primitives/Rlp/encodeBytes.js` (`encodeLength`).
    * `std.mem.readInt(u256, _, .big)` / `std.mem.writeInt(u256, _, _, .big)` as used by
      `packages/voltaire-zig/src/crypto/secp256k1.zig` and
      `packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig` (32-byte ABI words).

  `bytesToNat` / `natToFixedBytes` form a bijection between `Fin (256^k)` and
  `k`-byte lists; `encodeLength` is the minimal (no leading zero) big-endian encoding.
-/

namespace VoltaireVerify

/-! ## Generic list helpers -/

theorem uint8_toNat_ofNat_lt (n : Nat) (h : n < 256) :
    (UInt8.ofNat n).toNat = n := by
  first
    | (simp only [UInt8.toNat, UInt8.ofNat, BitVec.toNat_ofNat]; omega)
    | (rw [UInt8.toNat_ofNat']; omega)
    | (simp; omega)

theorem uint8_ofNat_toNat (b : UInt8) : UInt8.ofNat b.toNat = b := by
  apply UInt8.toNat.inj
  exact uint8_toNat_ofNat_lt b.toNat b.toNat_lt

theorem drop_append_exact {α : Type} (xs ys : List α) (n : Nat) (h : xs.length = n) :
    (xs ++ ys).drop n = ys := by
  subst h
  simp

theorem take_append_exact {α : Type} (xs ys : List α) (n : Nat) (h : xs.length = n) :
    (xs ++ ys).take n = xs := by
  subst h
  simp

/-! ## Big-endian decoding -/

/-- Big-endian base-256 conversion of a byte list to a natural number. -/
def bytesToNat : List UInt8 → Nat
  | [] => 0
  | b :: rest => bytesToNat rest + b.toNat * (256 ^ rest.length)

theorem bytesToNat_append (xs ys : List UInt8) :
    bytesToNat (xs ++ ys) = bytesToNat xs * (256 ^ ys.length) + bytesToNat ys := by
  induction xs with
  | nil => simp [bytesToNat]
  | cons x xs ih =>
    simp only [List.cons_append, bytesToNat, ih, List.length_append, Nat.pow_add]
    have hmul :
        (bytesToNat xs + x.toNat * 256 ^ xs.length) * 256 ^ ys.length =
          bytesToNat xs * 256 ^ ys.length + x.toNat * (256 ^ xs.length * 256 ^ ys.length) := by
      rw [Nat.add_mul, Nat.mul_assoc]
    rw [hmul]
    omega

theorem bytesToNat_singleton (b : UInt8) : bytesToNat [b] = b.toNat := by
  simp [bytesToNat]

/-- A `k`-byte big-endian value is strictly below `256^k`. -/
theorem bytesToNat_lt (bs : List UInt8) : bytesToNat bs < 256 ^ bs.length := by
  induction bs with
  | nil => simp [bytesToNat]
  | cons b rest ih =>
    simp only [bytesToNat, List.length_cons, Nat.pow_succ]
    have hb : b.toNat ≤ 255 := by have := b.toNat_lt; omega
    have h1 : b.toNat * 256 ^ rest.length ≤ 255 * 256 ^ rest.length := Nat.mul_le_mul_right _ hb
    omega

/-- Leading zero bytes do not change the big-endian value. -/
theorem bytesToNat_zeros_append (k : Nat) (bs : List UInt8) :
    bytesToNat (List.replicate k 0 ++ bs) = bytesToNat bs := by
  induction k with
  | zero => simp
  | succ k ih =>
    simp only [List.replicate_succ, List.cons_append, bytesToNat, ih]
    simp

/-! ## Fixed-width big-endian encoding -/

/-- Fixed-width big-endian encoder emitting exactly `k` bytes for `n` (high bytes truncated). -/
def natToFixedBytes : Nat → Nat → List UInt8
  | 0, _ => []
  | k + 1, n => natToFixedBytes k (n / 256) ++ [UInt8.ofNat (n % 256)]

theorem natToFixedBytes_length (k n : Nat) : (natToFixedBytes k n).length = k := by
  induction k generalizing n with
  | zero => rfl
  | succ k ih => simp [natToFixedBytes, ih]

theorem bytesToNat_natToFixedBytes (k n : Nat) (h : n < 256 ^ k) :
    bytesToNat (natToFixedBytes k n) = n := by
  induction k generalizing n with
  | zero =>
    simp only [Nat.pow_zero] at h
    have hn : n = 0 := by omega
    subst hn
    rfl
  | succ k ih =>
    have hdiv : n / 256 < 256 ^ k := by
      have hp : 256 ^ (k + 1) = 256 * 256 ^ k := Nat.pow_succ'
      rw [hp] at h
      exact Nat.div_lt_of_lt_mul h
    simp only [natToFixedBytes, bytesToNat_append, List.length_singleton, Nat.pow_one]
    rw [ih (n / 256) hdiv, bytesToNat_singleton,
      uint8_toNat_ofNat_lt (n % 256) (Nat.mod_lt n (by decide))]
    have hdivmod := Nat.div_add_mod n 256
    omega

/-- Without the range hypothesis the encoder still decodes to `n mod 256^k` (truncation). -/
theorem bytesToNat_natToFixedBytes_mod (k n : Nat) :
    bytesToNat (natToFixedBytes k n) = n % 256 ^ k := by
  induction k generalizing n with
  | zero => simp [natToFixedBytes, bytesToNat, Nat.mod_one]
  | succ k ih =>
    simp only [natToFixedBytes, bytesToNat_append, List.length_singleton, Nat.pow_one]
    rw [ih (n / 256), bytesToNat_singleton,
      uint8_toNat_ofNat_lt (n % 256) (Nat.mod_lt n (by decide))]
    rw [Nat.pow_succ', Nat.mod_mul]
    omega

/-- Big-endian decoding is injective on byte lists of equal length. -/
theorem bytesToNat_injective_of_length_eq :
    ∀ {xs ys : List UInt8}, xs.length = ys.length → bytesToNat xs = bytesToNat ys → xs = ys
  | [], [], _, _ => rfl
  | [], _ :: _, hl, _ => by simp at hl
  | _ :: _, [], hl, _ => by simp at hl
  | x :: xs, y :: ys, hl, hv => by
    simp only [List.length_cons, Nat.add_right_cancel_iff] at hl
    simp only [bytesToNat] at hv
    have hP : 0 < 256 ^ xs.length := Nat.pow_pos (by decide)
    have hx := bytesToNat_lt xs
    have hy := bytesToNat_lt ys
    rw [← hl] at hy hv
    have hdx : (bytesToNat xs + x.toNat * 256 ^ xs.length) / 256 ^ xs.length = x.toNat := by
      rw [Nat.add_mul_div_right _ _ hP, Nat.div_eq_of_lt hx, Nat.zero_add]
    have hdy : (bytesToNat ys + y.toNat * 256 ^ xs.length) / 256 ^ xs.length = y.toNat := by
      rw [Nat.add_mul_div_right _ _ hP, Nat.div_eq_of_lt hy, Nat.zero_add]
    have hmx : (bytesToNat xs + x.toNat * 256 ^ xs.length) % 256 ^ xs.length = bytesToNat xs := by
      rw [Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hx]
    have hmy : (bytesToNat ys + y.toNat * 256 ^ xs.length) % 256 ^ xs.length = bytesToNat ys := by
      rw [Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hy]
    have hxy : x = y := UInt8.toNat.inj (by rw [← hdx, ← hdy, hv])
    have htail : bytesToNat xs = bytesToNat ys := by rw [← hmx, ← hmy, hv]
    rw [hxy, bytesToNat_injective_of_length_eq hl htail]

/-- Encoding a decoded `k`-byte list gives the list back: the codec is a bijection. -/
theorem natToFixedBytes_bytesToNat (bs : List UInt8) :
    natToFixedBytes bs.length (bytesToNat bs) = bs :=
  bytesToNat_injective_of_length_eq (natToFixedBytes_length _ _)
    (bytesToNat_natToFixedBytes _ _ (bytesToNat_lt bs))

theorem natToFixedBytes_injective {k a b : Nat} (ha : a < 256 ^ k) (hb : b < 256 ^ k)
    (h : natToFixedBytes k a = natToFixedBytes k b) : a = b := by
  have h1 := bytesToNat_natToFixedBytes k a ha
  have h2 := bytesToNat_natToFixedBytes k b hb
  rw [h] at h1
  rw [← h1, h2]

/-! ## Minimal big-endian length encoding (RLP `encodeLength`) -/

/-- Fuel-bounded worker for `encodeLength` (structural, so concrete values reduce by `decide`). -/
def encodeLengthFuel : Nat → Nat → List UInt8
  | 0, _ => []
  | fuel + 1, n => if n = 0 then [] else encodeLengthFuel fuel (n / 256) ++ [UInt8.ofNat (n % 256)]

/-- Minimal big-endian encoder (`Rlp.zig::encodeLength`): `0` encodes to `[]`.
    The fuel `n` always suffices because every step divides by 256. -/
def encodeLength (n : Nat) : List UInt8 := encodeLengthFuel n n

theorem encodeLengthFuel_fuel_irrel :
    ∀ (f1 f2 m : Nat), m ≤ f1 → m ≤ f2 → encodeLengthFuel f1 m = encodeLengthFuel f2 m
  | 0, f2, m, h1, _ => by
    have hm : m = 0 := by omega
    subst hm
    cases f2 <;> simp [encodeLengthFuel]
  | f1 + 1, 0, m, _, h2 => by
    have hm : m = 0 := by omega
    subst hm
    simp [encodeLengthFuel]
  | f1 + 1, f2 + 1, m, h1, h2 => by
    simp only [encodeLengthFuel]
    by_cases hm : m = 0
    · simp [hm]
    · have hd : m / 256 < m := Nat.div_lt_self (Nat.pos_of_ne_zero hm) (by decide)
      simp only [hm, ↓reduceIte]
      rw [encodeLengthFuel_fuel_irrel f1 f2 (m / 256) (by omega) (by omega)]

theorem encodeLength_zero : encodeLength 0 = [] := rfl

theorem encodeLength_pos_eq (n : Nat) (h : n ≠ 0) :
    encodeLength n = encodeLength (n / 256) ++ [UInt8.ofNat (n % 256)] := by
  cases n with
  | zero => exact absurd rfl h
  | succ k =>
    have hd : (k + 1) / 256 ≤ k := by omega
    simp only [encodeLength, encodeLengthFuel, Nat.add_one_ne_zero, ↓reduceIte]
    rw [encodeLengthFuel_fuel_irrel k ((k + 1) / 256) ((k + 1) / 256) hd (Nat.le_refl _)]

theorem encodeLength_nonempty (n : Nat) (h : n > 0) : encodeLength n ≠ [] := by
  rw [encodeLength_pos_eq n (Nat.ne_of_gt h)]
  simp

theorem encodeLength_len_pos (n : Nat) (h : n > 0) : (encodeLength n).length ≥ 1 := by
  have hne := encodeLength_nonempty n h
  cases hlst : encodeLength n with
  | nil => exact absurd hlst hne
  | cons _ _ => simp

/-- Minimal representation: `encodeLength n` never starts with a leading `0x00` byte. -/
theorem encodeLength_no_leading_zero (n : Nat) (h : n > 0) :
    (encodeLength n).head? ≠ some 0 := by
  induction n using Nat.strongRecOn with
  | ind n ih =>
    rw [encodeLength_pos_eq n (Nat.ne_of_gt h)]
    by_cases hdiv : n / 256 = 0
    · rw [hdiv, encodeLength_zero, List.nil_append]
      simp only [List.head?_cons, ne_eq, Option.some.injEq]
      intro hzero
      have hval : (UInt8.ofNat (n % 256)).toNat = 0 := congrArg UInt8.toNat hzero
      rw [uint8_toNat_ofNat_lt (n % 256) (Nat.mod_lt n (by decide))] at hval
      omega
    · have hdiv_pos : n / 256 > 0 := Nat.pos_of_ne_zero hdiv
      have hdiv_lt : n / 256 < n := Nat.div_lt_self h (by decide)
      have hne : encodeLength (n / 256) ≠ [] := encodeLength_nonempty (n / 256) hdiv_pos
      cases hlst : encodeLength (n / 256) with
      | nil => exact absurd hlst hne
      | cons hd tl =>
        simp only [List.cons_append, List.head?_cons]
        have hprev := ih (n / 256) hdiv_lt hdiv_pos
        rw [hlst] at hprev
        exact hprev

theorem bytesToNat_encodeLength (n : Nat) : bytesToNat (encodeLength n) = n := by
  induction n using Nat.strongRecOn with
  | ind n ih =>
    by_cases h : n = 0
    · subst h
      rw [encodeLength_zero]
      rfl
    · have hpos : n > 0 := Nat.pos_of_ne_zero h
      have hlt : n / 256 < n := Nat.div_lt_self hpos (by decide)
      rw [encodeLength_pos_eq n h, bytesToNat_append, ih (n / 256) hlt,
        List.length_singleton, Nat.pow_one, bytesToNat_singleton,
        uint8_toNat_ofNat_lt (n % 256) (Nat.mod_lt n (by decide))]
      have hdm := Nat.div_add_mod n 256
      omega

/-- `encodeLength` is injective on all natural numbers. -/
theorem encodeLength_injective {a b : Nat} (h : encodeLength a = encodeLength b) : a = b := by
  have ha := bytesToNat_encodeLength a
  have hb := bytesToNat_encodeLength b
  rw [h] at ha
  rw [← ha, hb]

/-- `encodeLength n` uses at most `k` bytes whenever `n < 256^k`
    (so every `usize`-sized length fits the 8 length-of-length slots of RLP). -/
theorem encodeLength_length_le (k n : Nat) (h : n < 256 ^ k) : (encodeLength n).length ≤ k := by
  induction k generalizing n with
  | zero =>
    simp only [Nat.pow_zero] at h
    have hn : n = 0 := by omega
    subst hn
    simp [encodeLength_zero]
  | succ k ih =>
    by_cases hn : n = 0
    · subst hn
      simp [encodeLength_zero]
    · rw [encodeLength_pos_eq n hn, List.length_append, List.length_singleton]
      have hdiv : n / 256 < 256 ^ k := by
        have hp : 256 ^ (k + 1) = 256 * 256 ^ k := Nat.pow_succ'
        rw [hp] at h
        exact Nat.div_lt_of_lt_mul h
      have := ih (n / 256) hdiv
      omega

/-- Conversely `encodeLength n` is exactly as long as needed: `n ≥ 256^(len-1)`. -/
theorem encodeLength_lower_bound (n : Nat) (h : n > 0) :
    256 ^ ((encodeLength n).length - 1) ≤ n := by
  induction n using Nat.strongRecOn with
  | ind n ih =>
    rw [encodeLength_pos_eq n (Nat.ne_of_gt h), List.length_append, List.length_singleton]
    by_cases hdiv : n / 256 = 0
    · rw [hdiv, encodeLength_zero]
      simp only [List.length_nil, Nat.zero_add, Nat.sub_self, Nat.pow_zero]
      omega
    · have hpos : n / 256 > 0 := Nat.pos_of_ne_zero hdiv
      have hlt : n / 256 < n := Nat.div_lt_self h (by decide)
      have hprev := ih (n / 256) hlt hpos
      have hlen := encodeLength_len_pos (n / 256) hpos
      have heq : (encodeLength (n / 256)).length + 1 - 1 =
          ((encodeLength (n / 256)).length - 1) + 1 := by omega
      rw [heq, Nat.pow_succ]
      exact Nat.le_trans (Nat.mul_le_mul_right 256 hprev) (Nat.div_mul_le_self n 256)

/-- Every 8-byte RLP length (any `u64`/`usize` length) has a length-of-length in `1..8`. -/
theorem encodeLength_u64_bounds (n : Nat) (hpos : n > 0) (h : n < 2 ^ 64) :
    1 ≤ (encodeLength n).length ∧ (encodeLength n).length ≤ 8 :=
  ⟨encodeLength_len_pos n hpos, encodeLength_length_le 8 n (by rw [show (256:Nat) ^ 8 = 2 ^ 64 from rfl]; exact h)⟩

/-! ## Non-vacuity witnesses (every hypothesis instantiated with concrete values) -/

theorem bytesToNat_natToFixedBytes_witness :
    bytesToNat (natToFixedBytes 2 0x1234) = 0x1234 :=
  bytesToNat_natToFixedBytes 2 0x1234 (by show 0x1234 < 65536; decide)

theorem natToFixedBytes_injective_witness :
    natToFixedBytes 2 0x1234 ≠ natToFixedBytes 2 0x1235 := by
  intro h
  have := natToFixedBytes_injective (k := 2) (by show 0x1234 < 65536; decide)
    (by show 0x1235 < 65536; decide) h
  omega

theorem encodeLength_no_leading_zero_witness :
    encodeLength 256 = [1, 0] ∧ (encodeLength 256).head? ≠ some 0 :=
  ⟨by decide, encodeLength_no_leading_zero 256 (by decide)⟩

theorem encodeLength_length_le_witness : (encodeLength 0xffff).length ≤ 2 :=
  encodeLength_length_le 2 0xffff (by show 0xffff < 65536; decide)

theorem encodeLength_lower_bound_witness :
    256 ^ ((encodeLength 0x10000).length - 1) ≤ 0x10000 :=
  encodeLength_lower_bound 0x10000 (by decide)

theorem encodeLength_u64_bounds_witness :
    1 ≤ (encodeLength 56).length ∧ (encodeLength 56).length ≤ 8 :=
  encodeLength_u64_bounds 56 (by decide) (by show 56 < 18446744073709551616; decide)

theorem uint8_toNat_ofNat_lt_witness : (UInt8.ofNat 42).toNat = 42 :=
  uint8_toNat_ofNat_lt 42 (by decide)

theorem drop_append_exact_witness : ([1, 2] ++ [3, 4] : List Nat).drop 2 = [3, 4] :=
  drop_append_exact [1, 2] [3, 4] 2 rfl

theorem take_append_exact_witness : ([1, 2] ++ [3, 4] : List Nat).take 2 = [1, 2] :=
  take_append_exact [1, 2] [3, 4] 2 rfl

theorem bytesToNat_injective_of_length_eq_witness : ([1, 2] : List UInt8) = [1, 2] :=
  bytesToNat_injective_of_length_eq (xs := [1, 2]) (ys := [1, 2]) rfl rfl

theorem encodeLengthFuel_fuel_irrel_witness :
    encodeLengthFuel 5 2 = encodeLengthFuel 8 2 :=
  encodeLengthFuel_fuel_irrel 5 8 2 (by decide) (by decide)

theorem encodeLength_pos_eq_witness :
    encodeLength 256 = encodeLength (256 / 256) ++ [UInt8.ofNat (256 % 256)] :=
  encodeLength_pos_eq 256 (by decide)

theorem encodeLength_nonempty_witness : encodeLength 1 ≠ [] :=
  encodeLength_nonempty 1 (by decide)

theorem encodeLength_len_pos_witness : (encodeLength 1).length ≥ 1 :=
  encodeLength_len_pos 1 (by decide)

theorem encodeLength_injective_witness : (42 : Nat) = 42 :=
  encodeLength_injective (a := 42) (b := 42) rfl

end VoltaireVerify
