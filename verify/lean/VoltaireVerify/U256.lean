/-
  VoltaireVerify.U256 — 256-bit wrapping arithmetic and the secp256k1 modular helpers.

  Values of Zig type `u256` are modelled as naturals `< 2^256` (`size`).

  Models:
    * `packages/voltaire-zig/src/primitives/Uint/Uint.zig::wrapping_add` / `wrapping_sub` /
      `wrapping_mul` (and Zig's `+%`, `-%`, `*%` on `u256`) -> `wrapAdd`, `wrapSub`, `wrapMul`.
      Each is proved equal to Lean's `BitVec 256` operation, the reference semantics of
      two's-complement wrapping arithmetic.
    * `packages/voltaire-zig/src/crypto/secp256k1.zig::addmod` -> `zigAddmod`, statement by statement:
      `a_mod`, `b_mod`, `m_minus_b = m - b_mod` (non-wrapping; never underflows because
      `b_mod < m`), `overflow = constantTimeGteU256(a_mod, m_minus_b)`, `reduced = a_mod -% m_minus_b`,
      `summed = a_mod +% b_mod`, `constantTimeSelectU256(overflow, reduced, summed)`.
      `addmodGt` is the pre-fix variant that used `constantTimeGtU256` (strict `>`); it returns `m`
      instead of `0` exactly when `a_mod + b_mod = m` (`addmodGt_counterexample`,
      `addmodGt_eq`).
    * `secp256k1.zig::submod` -> `zigSubmod` (`ge`, `direct = a_mod -% b_mod`,
      `wrapped = m -% (b_mod -% a_mod)`).
    * `secp256k1.zig::mulmod` generic path `@truncate((@as(u512, a_mod) * b_mod) % m)` -> `zigMulmod`
      (including its `m == 0`, `a == 0`, `b == 0`, `a_mod == 0`, `b_mod == 0` early returns).
    * `secp256k1.zig::powmod` (variable-time square-and-multiply, `mulmod` per step) -> `powmod`
      via `powmodLoop`. The loop is structural on a fuel argument equal to the exponent and exits as
      soon as the exponent reaches 0, so it runs `log2 e + 1` iterations (≤ 256 for `u256`).
    * `secp256k1.zig::ctMulmod` (fixed 256-iteration double-and-add over `addmod`) -> `ctMulmod`
      via `ctMulmodStep` (one loop body) / `ctMulmodIter` (k loop bodies).
    * `secp256k1.zig::ctPowmod` (fixed 256-iteration square-and-multiply over `ctMulmod`) ->
      `ctPowmod` via `ctPowmodLoop`.
    * `packages/voltaire-zig/src/crypto/constant_time.zig::constantTimeGteU256` /
      `constantTimeGtU256` are modelled as the `≤` / `<` conditions they compute and
      `constantTimeSelectU256(c, x, y)` as `if c then x else y`.

  Abstractions:
    * Constant-time selects/compares are modelled by their value semantics, not their mask code.
    * `mulmod` / `ctMulmod` fast paths for `SECP256K1_P` / `SECP256K1_N` (Fiat-Crypto field and
      scalar multiplication) are abstracted: the model always takes the generic path, i.e. it assumes
      the Fiat-Crypto code computes `(a * b) % m`.
    * `powmod` with modulus `0` and exponent `> 0` divides by zero in Zig (safety panic); the model
      returns `0` there, matching the `addmod` / `mulmod` / `submod` `m == 0` contract.
-/

namespace VoltaireVerify
namespace U256

/-! ## Definitions -/

/-- Number of `u256` values. -/
def size : Nat := 2 ^ 256

/-- Zig `a +% b` on `u256`. -/
def wrapAdd (a b : Nat) : Nat := (a + b) % size

/-- Zig `a -% b` on `u256`: `(a - b) mod 2^256` (two's complement). -/
def wrapSub (a b : Nat) : Nat := (a + size - b % size) % size

/-- Zig `a *% b` on `u256`. -/
def wrapMul (a b : Nat) : Nat := (a * b) % size

/-- EVM / Zig `addmod` specification: modulus `0` yields `0`. -/
def addmod (a b m : Nat) : Nat := if m = 0 then 0 else (a + b) % m

/-- EVM / Zig `mulmod` specification: modulus `0` yields `0`. -/
def mulmod (a b m : Nat) : Nat := if m = 0 then 0 else (a * b) % m

/-- Modular subtraction specification: modulus `0` yields `0`. -/
def submod (a b m : Nat) : Nat := if m = 0 then 0 else ((a % m) + m - (b % m)) % m

/-- `secp256k1.zig::addmod` as written (post-fix, `constantTimeGteU256`). -/
def zigAddmod (a b m : Nat) : Nat :=
  if m = 0 then 0
  else if m - b % m ≤ a % m then wrapSub (a % m) (m - b % m)
  else wrapAdd (a % m) (b % m)

/-- `secp256k1.zig::addmod` before the fix (strict `constantTimeGtU256(a_mod, m_minus_b)`). -/
def addmodGt (a b m : Nat) : Nat :=
  if m = 0 then 0
  else if m - b % m < a % m then wrapSub (a % m) (m - b % m)
  else wrapAdd (a % m) (b % m)

/-- `secp256k1.zig::submod` as written. -/
def zigSubmod (a b m : Nat) : Nat :=
  if m = 0 then 0
  else if b % m ≤ a % m then wrapSub (a % m) (b % m)
  else wrapSub m (wrapSub (b % m) (a % m))

/-- `secp256k1.zig::mulmod` generic path: u512 product, `% m`, `@truncate` to u256. -/
def zigMulmod (a b m : Nat) : Nat :=
  if m = 0 ∨ a = 0 ∨ b = 0 then 0
  else if a % m = 0 ∨ b % m = 0 then 0
  else ((a % m) * (b % m)) % 2 ^ 512 % m % size

/-- `secp256k1.zig::powmod` loop: `fuel` bounds the iterations, `e` is `exp_remaining`. -/
def powmodLoop (m : Nat) : Nat → Nat → Nat → Nat → Nat
  | 0, r, _, _ => r
  | f + 1, r, b, e =>
    if e = 0 then r
    else powmodLoop m f (if e % 2 = 1 then mulmod r b m else r) (mulmod b b m) (e / 2)

/-- `secp256k1.zig::powmod` (`modulus == 1 → 0`, `exp == 0 → 1`, then square-and-multiply). -/
def powmod (b e m : Nat) : Nat :=
  if m = 1 then 0
  else if e = 0 then 1
  else if m = 0 then 0
  else powmodLoop m e 1 (b % m) e

/-- One `ctMulmod` loop body on `(result, multiplicand, multiplier)`. -/
def ctMulmodStep (m : Nat) (s : Nat × Nat × Nat) : Nat × Nat × Nat :=
  (if s.2.2 % 2 = 1 then zigAddmod s.1 s.2.1 m else s.1, zigAddmod s.2.1 s.2.1 m, s.2.2 / 2)

/-- `k` iterations of the `ctMulmod` loop body. -/
def ctMulmodIter (m : Nat) : Nat → Nat × Nat × Nat → Nat × Nat × Nat
  | 0, s => s
  | k + 1, s => ctMulmodStep m (ctMulmodIter m k s)

/-- `secp256k1.zig::ctMulmod` (generic path): 256 double-and-add iterations. -/
def ctMulmod (a b m : Nat) : Nat := (ctMulmodIter m 256 (0, a % m, b % m)).1

/-- `secp256k1.zig::ctPowmod` loop on `(result, base_mod, exp_remaining)`. -/
def ctPowmodLoop (m : Nat) : Nat → Nat → Nat → Nat → Nat
  | 0, r, _, _ => r
  | k + 1, r, b, e =>
    ctPowmodLoop m k (if e % 2 = 1 then ctMulmod r b m else r) (ctMulmod b b m) (e / 2)

/-- `secp256k1.zig::ctPowmod`: 256 square-and-multiply iterations, `result = 1 % m`. -/
def ctPowmod (b e m : Nat) : Nat := ctPowmodLoop m 256 (1 % m) (b % m) e

/-! ## Arithmetic helpers -/

theorem size_pos : 0 < size := by decide

private theorem mod_eq_sub_of_lt_two_mul {t k : Nat} (h1 : k ≤ t) (h2 : t < 2 * k) :
    t % k = t - k := by
  rw [Nat.mod_eq_sub_mod h1]
  exact Nat.mod_eq_of_lt (by omega)

private theorem mod_eq_sub_of_lt_two_mul_witness : (7 : Nat) % 5 = 7 - 5 :=
  mod_eq_sub_of_lt_two_mul (by decide) (by decide)

private theorem mod_two_pow_succ (x k : Nat) :
    x % 2 ^ (k + 1) = x % 2 + 2 * (x / 2 % 2 ^ k) := by
  rw [Nat.pow_add_one', Nat.mod_mul]

private theorem add_mul_mod_congr (X y q m : Nat) :
    (X + y % m * q) % m = (X + y * q) % m := by
  rw [Nat.add_mod X (y % m * q) m, Nat.mod_mul_mod, ← Nat.add_mod]

private theorem mul_pow_mod_congr (X y q m : Nat) :
    X * (y % m) ^ q % m = X * y ^ q % m := by
  rw [← Nat.mul_mod_mod X ((y % m) ^ q) m, ← Nat.pow_mod, Nat.mul_mod_mod]

/-- One square-and-multiply step preserves `result * base^exp (mod m)`. -/
private theorem sq_mul_step (r b m eb q : Nat) :
    (r * b ^ eb % m) * ((b * b % m) ^ q) % m = r * b ^ (eb + 2 * q) % m := by
  rw [Nat.mod_mul_mod, mul_pow_mod_congr, Nat.pow_add, Nat.pow_mul, Nat.pow_two, Nat.mul_assoc]

/-! ## Wrapping arithmetic -/

theorem wrapAdd_eq_bitVec (a b : Nat) :
    wrapAdd a b = (BitVec.ofNat 256 a + BitVec.ofNat 256 b).toNat := by
  unfold wrapAdd size
  rw [BitVec.toNat_add, BitVec.toNat_ofNat, BitVec.toNat_ofNat, ← Nat.add_mod]

theorem wrapSub_eq_bitVec (a b : Nat) :
    wrapSub a b = (BitVec.ofNat 256 a - BitVec.ofNat 256 b).toNat := by
  unfold wrapSub size
  rw [BitVec.toNat_sub, BitVec.toNat_ofNat, BitVec.toNat_ofNat, Nat.add_mod_mod]
  have hb : b % 2 ^ 256 < 2 ^ 256 := Nat.mod_lt _ (by decide)
  generalize 2 ^ 256 = N at hb ⊢
  congr 1
  omega

theorem wrapMul_eq_bitVec (a b : Nat) :
    wrapMul a b = (BitVec.ofNat 256 a * BitVec.ofNat 256 b).toNat := by
  unfold wrapMul size
  rw [BitVec.toNat_mul, BitVec.toNat_ofNat, BitVec.toNat_ofNat, ← Nat.mul_mod]

theorem wrapAdd_lt (a b : Nat) : wrapAdd a b < size := Nat.mod_lt _ size_pos

theorem wrapSub_lt (a b : Nat) : wrapSub a b < size := Nat.mod_lt _ size_pos

theorem wrapMul_lt (a b : Nat) : wrapMul a b < size := Nat.mod_lt _ size_pos

/-- No carry: `+%` is ordinary addition. -/
theorem wrapAdd_of_lt {a b : Nat} (h : a + b < size) : wrapAdd a b = a + b :=
  Nat.mod_eq_of_lt h

theorem wrapAdd_of_lt_witness : wrapAdd 2 3 = 5 := wrapAdd_of_lt (by decide)

/-- Carry out of bit 255: `+%` drops exactly `2^256`. -/
theorem wrapAdd_of_overflow {a b : Nat} (ha : a < size) (hb : b < size) (h : size ≤ a + b) :
    wrapAdd a b = a + b - size :=
  mod_eq_sub_of_lt_two_mul h (by omega)

theorem wrapAdd_of_overflow_witness : wrapAdd (size - 1) 2 = size - 1 + 2 - size :=
  wrapAdd_of_overflow (by decide) (by decide) (by decide)

/-- No borrow: `-%` is ordinary subtraction. -/
theorem wrapSub_of_le {a b : Nat} (ha : a < size) (h : b ≤ a) : wrapSub a b = a - b := by
  unfold wrapSub
  have hb : b < size := by omega
  rw [Nat.mod_eq_of_lt hb]
  have h1 : size ≤ a + size - b := by omega
  have h2 : a + size - b < 2 * size := by omega
  rw [mod_eq_sub_of_lt_two_mul h1 h2]
  omega

theorem wrapSub_of_le_witness : wrapSub 5 3 = 5 - 3 := wrapSub_of_le (by decide) (by decide)

/-- Borrow: `a -% b = 2^256 - (b - a)` when `a < b`. -/
theorem wrapSub_of_lt {a b : Nat} (hb : b < size) (h : a < b) :
    wrapSub a b = size - (b - a) := by
  unfold wrapSub
  rw [Nat.mod_eq_of_lt hb]
  have h1 : a + size - b < size := by omega
  rw [Nat.mod_eq_of_lt h1]
  omega

theorem wrapSub_of_lt_witness : wrapSub 0 1 = size - (1 - 0) := wrapSub_of_lt (by decide) (by decide)

theorem wrapSub_self (a : Nat) : wrapSub a a = 0 := by
  unfold wrapSub
  have hd := Nat.mod_add_div a size
  have hl := Nat.mod_lt a size_pos
  have e : a + size - a % size = 0 + size * (a / size + 1) := by
    rw [Nat.mul_add, Nat.mul_one]
    omega
  rw [e, Nat.add_mul_mod_self_left, Nat.zero_mod]

/-- `(a -% b) +% b = a`. -/
theorem wrapAdd_wrapSub {a b : Nat} (ha : a < size) (hb : b < size) :
    wrapAdd (wrapSub a b) b = a := by
  by_cases h : b ≤ a
  · rw [wrapSub_of_le ha h]
    have h1 : a - b + b < size := by omega
    rw [wrapAdd_of_lt h1]
    omega
  · have hlt : a < b := by omega
    rw [wrapSub_of_lt hb hlt]
    have h1 : size - (b - a) < size := by omega
    have h2 : size ≤ size - (b - a) + b := by omega
    rw [wrapAdd_of_overflow h1 hb h2]
    omega

theorem wrapAdd_wrapSub_witness : wrapAdd (wrapSub 1 2) 2 = 1 :=
  wrapAdd_wrapSub (by decide) (by decide)

/-- `(a +% b) -% b = a`. -/
theorem wrapSub_wrapAdd {a b : Nat} (ha : a < size) (hb : b < size) :
    wrapSub (wrapAdd a b) b = a := by
  by_cases h : a + b < size
  · rw [wrapAdd_of_lt h]
    have h1 : a + b < size := h
    have h2 : b ≤ a + b := by omega
    rw [wrapSub_of_le h1 h2]
    omega
  · have h' : size ≤ a + b := by omega
    rw [wrapAdd_of_overflow ha hb h']
    have h1 : a + b - size < b := by omega
    rw [wrapSub_of_lt hb h1]
    omega

theorem wrapSub_wrapAdd_witness : wrapSub (wrapAdd (size - 1) 2) 2 = size - 1 :=
  wrapSub_wrapAdd (by decide) (by decide)

/-! ## Modular specification facts -/

theorem addmod_lt (a b : Nat) {m : Nat} (hm : 0 < m) : addmod a b m < m := by
  unfold addmod
  have h0 : m ≠ 0 := by omega
  simp only [h0, ↓reduceIte]
  exact Nat.mod_lt _ hm

theorem addmod_lt_witness : addmod 5 9 7 < 7 := addmod_lt 5 9 (by decide)

theorem submod_lt (a b : Nat) {m : Nat} (hm : 0 < m) : submod a b m < m := by
  unfold submod
  have h0 : m ≠ 0 := by omega
  simp only [h0, ↓reduceIte]
  exact Nat.mod_lt _ hm

theorem submod_lt_witness : submod 2 9 7 < 7 := submod_lt 2 9 (by decide)

/-- `submod` is subtraction modulo `m`: adding `b` back recovers `a (mod m)`. -/
theorem submod_add (a b : Nat) {m : Nat} (hm : 0 < m) : (submod a b m + b) % m = a % m := by
  unfold submod
  have h0 : m ≠ 0 := by omega
  simp only [h0, ↓reduceIte]
  rw [Nat.mod_add_mod]
  have hd := Nat.mod_add_div b m
  have hl := Nat.mod_lt b hm
  have e : a % m + m - b % m + b = a % m + m * (b / m + 1) := by
    rw [Nat.mul_add, Nat.mul_one]
    omega
  rw [e, Nat.add_mul_mod_self_left, Nat.mod_mod]

theorem submod_add_witness : (submod 2 9 7 + 9) % 7 = 2 % 7 := submod_add 2 9 (by decide)

/-! ## `addmod`: the fixed Zig algorithm and the old strict-`>` bug -/

/-- Overflow freedom of Zig `addmod`: for every `u256` modulus the selected branch never wraps,
    so the post-fix algorithm equals `(a + b) % m` (and `0` for `m = 0`). -/
theorem zigAddmod_eq_addmod (a b m : Nat) (hm : m < size) : zigAddmod a b m = addmod a b m := by
  unfold zigAddmod addmod
  by_cases h0 : m = 0
  · simp [h0]
  · have hmpos : 0 < m := Nat.pos_of_ne_zero h0
    have hx : a % m < m := Nat.mod_lt _ hmpos
    have hy : b % m < m := Nat.mod_lt _ hmpos
    simp only [h0, ↓reduceIte]
    rw [Nat.add_mod a b m]
    by_cases hc : m - b % m ≤ a % m
    · simp only [hc, ↓reduceIte]
      have h1 : a % m < size := by omega
      have h2 : m ≤ a % m + b % m := by omega
      have h3 : a % m + b % m < 2 * m := by omega
      rw [wrapSub_of_le h1 hc, mod_eq_sub_of_lt_two_mul h2 h3]
      omega
    · simp only [hc, ↓reduceIte]
      have h1 : a % m + b % m < size := by omega
      have h2 : a % m + b % m < m := by omega
      rw [wrapAdd_of_lt h1, Nat.mod_eq_of_lt h2]

theorem zigAddmod_eq_addmod_witness : zigAddmod 1 2 3 = addmod 1 2 3 :=
  zigAddmod_eq_addmod 1 2 3 (by decide)

/-- The selected branch of Zig `addmod` is `a_mod + b_mod - m` or `a_mod + b_mod`, never a
    wrapped value, and the result is a canonical residue. -/
theorem zigAddmod_lt (a b m : Nat) (hm0 : 0 < m) (hm : m < size) : zigAddmod a b m < m := by
  rw [zigAddmod_eq_addmod a b m hm]
  exact addmod_lt a b hm0

theorem zigAddmod_lt_witness : zigAddmod 6 6 7 < 7 := zigAddmod_lt 6 6 7 (by decide) (by decide)

/-- Regression guard: the pre-fix strict-`>` algorithm returns `m` (not a residue) for
    `1 + 2 (mod 3)`, while the specification and the fixed algorithm return `0`. -/
theorem addmodGt_counterexample :
    addmodGt 1 2 3 = 3 ∧ addmod 1 2 3 = 0 ∧ zigAddmod 1 2 3 = 0 := by decide

/-- The pre-fix algorithm is wrong exactly on the equality case `a_mod + b_mod = m`, where it
    returns `m`; everywhere else it agrees with the specification. -/
theorem addmodGt_eq (a b m : Nat) (hm0 : 0 < m) (hm : m < size) :
    addmodGt a b m = if a % m + b % m = m then m else addmod a b m := by
  have h0 : m ≠ 0 := by omega
  have hx : a % m < m := Nat.mod_lt _ hm0
  have hy : b % m < m := Nat.mod_lt _ hm0
  unfold addmodGt addmod
  simp only [h0, ↓reduceIte]
  rw [Nat.add_mod a b m]
  by_cases hc : m - b % m < a % m
  · have he : ¬ (a % m + b % m = m) := by omega
    simp only [hc, he, ↓reduceIte]
    have h1 : a % m < size := by omega
    have h1' : m - b % m ≤ a % m := by omega
    have h2 : m ≤ a % m + b % m := by omega
    have h3 : a % m + b % m < 2 * m := by omega
    rw [wrapSub_of_le h1 h1', mod_eq_sub_of_lt_two_mul h2 h3]
    omega
  · simp only [hc, ↓reduceIte]
    have h1 : a % m + b % m < size := by omega
    rw [wrapAdd_of_lt h1]
    by_cases he : a % m + b % m = m
    · simp [he]
    · simp only [he, ↓reduceIte]
      have h2 : a % m + b % m < m := by omega
      rw [Nat.mod_eq_of_lt h2]

theorem addmodGt_eq_witness :
    addmodGt 1 2 3 = if 1 % 3 + 2 % 3 = 3 then 3 else addmod 1 2 3 :=
  addmodGt_eq 1 2 3 (by decide) (by decide)

/-- The pre-fix result is out of range (`= m`) whenever the residues sum to `m`. -/
theorem addmodGt_out_of_range (a b m : Nat) (hm0 : 0 < m) (hm : m < size)
    (h : a % m + b % m = m) : addmodGt a b m = m ∧ addmod a b m = 0 := by
  constructor
  · rw [addmodGt_eq a b m hm0 hm]
    simp [h]
  · have h0 : m ≠ 0 := by omega
    unfold addmod
    simp only [h0, ↓reduceIte]
    rw [Nat.add_mod, h, Nat.mod_self]

theorem addmodGt_out_of_range_witness : addmodGt 1 2 3 = 3 ∧ addmod 1 2 3 = 0 :=
  addmodGt_out_of_range 1 2 3 (by decide) (by decide) (by decide)

/-! ## `submod` -/

/-- Zig `submod` (`direct` / `wrapped` with wrapping ops) equals the specification. -/
theorem zigSubmod_eq_submod (a b m : Nat) (hm : m < size) : zigSubmod a b m = submod a b m := by
  unfold zigSubmod submod
  by_cases h0 : m = 0
  · simp [h0]
  · have hmpos : 0 < m := Nat.pos_of_ne_zero h0
    have hx : a % m < m := Nat.mod_lt _ hmpos
    have hy : b % m < m := Nat.mod_lt _ hmpos
    simp only [h0, ↓reduceIte]
    by_cases hc : b % m ≤ a % m
    · simp only [hc, ↓reduceIte]
      have h1 : a % m < size := by omega
      have h2 : m ≤ a % m + m - b % m := by omega
      have h3 : a % m + m - b % m < 2 * m := by omega
      rw [wrapSub_of_le h1 hc, mod_eq_sub_of_lt_two_mul h2 h3]
      omega
    · simp only [hc, ↓reduceIte]
      have h1 : b % m < size := by omega
      have h1' : a % m ≤ b % m := by omega
      rw [wrapSub_of_le h1 h1']
      have h2 : b % m - a % m ≤ m := by omega
      rw [wrapSub_of_le hm h2]
      have h3 : a % m + m - b % m < m := by omega
      rw [Nat.mod_eq_of_lt h3]
      omega

theorem zigSubmod_eq_submod_witness : zigSubmod 2 9 7 = submod 2 9 7 :=
  zigSubmod_eq_submod 2 9 7 (by decide)

/-! ## `mulmod` generic u512 path -/

/-- The u512 product of two reduced `u256` operands never overflows u512. -/
set_option exponentiation.threshold 512 in
theorem mulmod_product_lt (a b m : Nat) (hm0 : 0 < m) (hm : m < size) :
    (a % m) * (b % m) < 2 ^ 512 := by
  have hx : a % m < size := Nat.lt_trans (Nat.mod_lt _ hm0) hm
  have hy : b % m < size := Nat.lt_trans (Nat.mod_lt _ hm0) hm
  have hs : size * size = 2 ^ 512 := (Nat.pow_add 2 256 256).symm
  rw [← hs]
  exact Nat.mul_lt_mul'' hx hy

theorem mulmod_product_lt_witness : (5 % 7) * (6 % 7) < 2 ^ 512 :=
  mulmod_product_lt 5 6 7 (by decide) (by decide)

/-- Zig `mulmod` generic path (u512 product, `% m`, `@truncate`) equals the specification. -/
theorem zigMulmod_eq_mulmod (a b m : Nat) (hm : m < size) : zigMulmod a b m = mulmod a b m := by
  unfold zigMulmod mulmod
  by_cases hz : m = 0 ∨ a = 0 ∨ b = 0
  · rw [ite_eq_left hz]
    rcases hz with hz | hz | hz
    · simp [hz]
    · simp [hz]
    · simp [hz]
  · have h0 : m ≠ 0 := fun h => hz (Or.inl h)
    have hmpos : 0 < m := Nat.pos_of_ne_zero h0
    rw [ite_eq_right hz, ite_eq_right h0]
    by_cases hr : a % m = 0 ∨ b % m = 0
    · rw [ite_eq_left hr, Nat.mul_mod]
      rcases hr with hr | hr
      · rw [hr, Nat.zero_mul, Nat.zero_mod]
      · rw [hr, Nat.mul_zero, Nat.zero_mod]
    · rw [ite_eq_right hr, Nat.mod_eq_of_lt (mulmod_product_lt a b m hmpos hm), ← Nat.mul_mod]
      exact Nat.mod_eq_of_lt (Nat.lt_trans (Nat.mod_lt _ hmpos) hm)

theorem zigMulmod_eq_mulmod_witness : zigMulmod 5 6 7 = mulmod 5 6 7 :=
  zigMulmod_eq_mulmod 5 6 7 (by decide)

/-! ## Variable-time `powmod` -/

private theorem mulmod_of_pos (a b : Nat) {m : Nat} (hm : 0 < m) : mulmod a b m = a * b % m := by
  unfold mulmod
  have h0 : m ≠ 0 := by omega
  simp only [h0, ↓reduceIte]

private theorem mulmod_of_pos_witness : mulmod 3 4 5 = 3 * 4 % 5 := mulmod_of_pos 3 4 (by decide)

/-- Loop invariant of `powmod`: with enough fuel the loop computes `result * base^exp (mod m)`. -/
theorem powmodLoop_eq (m : Nat) (hm0 : 0 < m) :
    ∀ (f r b e : Nat), r < m → e ≤ f → powmodLoop m f r b e = r * b ^ e % m := by
  intro f
  induction f with
  | zero =>
    intro r b e hr he
    have he0 : e = 0 := by omega
    subst he0
    simp [powmodLoop, Nat.mod_eq_of_lt hr]
  | succ f ih =>
    intro r b e hr he
    by_cases he0 : e = 0
    · subst he0
      simp [powmodLoop, Nat.mod_eq_of_lt hr]
    · simp only [powmodLoop, he0, ↓reduceIte]
      have hr' : (if e % 2 = 1 then mulmod r b m else r) = r * b ^ (e % 2) % m := by
        rcases Nat.mod_two_eq_zero_or_one e with h | h
        · simp [h, Nat.mod_eq_of_lt hr]
        · simp [h, mulmod_of_pos r b hm0]
      have hf : e / 2 ≤ f := by omega
      rw [hr', mulmod_of_pos b b hm0, ih _ _ _ (Nat.mod_lt _ hm0) hf, sq_mul_step,
        Nat.mod_add_div]

theorem powmodLoop_eq_witness : powmodLoop 7 5 1 3 5 = 1 * 3 ^ 5 % 7 :=
  powmodLoop_eq 7 (by decide) 5 1 3 5 (by decide) (by decide)

/-- Zig `powmod` equals `b ^ e % m` for every positive modulus, using at most
    `log2 e + 1` loop iterations. -/
theorem powmod_eq (b e : Nat) {m : Nat} (hm : 0 < m) : powmod b e m = b ^ e % m := by
  unfold powmod
  by_cases h1 : m = 1
  · subst h1
    simp [Nat.mod_one]
  · by_cases he : e = 0
    · subst he
      rw [ite_eq_right h1, ite_eq_left rfl, Nat.pow_zero]
      exact (Nat.mod_eq_of_lt (by omega : 1 < m)).symm
    · have h0 : m ≠ 0 := by omega
      simp only [h1, he, h0, ↓reduceIte]
      rw [powmodLoop_eq m hm e 1 (b % m) e (by omega : 1 < m) (Nat.le_refl e), Nat.one_mul,
        ← Nat.pow_mod]

theorem powmod_eq_witness : powmod 3 5 7 = 3 ^ 5 % 7 := powmod_eq 3 5 (by decide)

/-- `modulus == 1` short-circuits to `0` for every base and exponent. -/
theorem powmod_mod_one (b e : Nat) : powmod b e 1 = 0 := by
  simp [powmod]

/-- Concrete regression values (small and full-width exponents). -/
theorem powmod_values :
    powmod 2 10 1000 = 24 ∧ powmod 3 0 5 = 1 ∧ powmod 0 0 7 = 1 ∧ powmod 5 3 13 = 8 := by decide

/-! ## Constant-time `ctMulmod` -/

/-- Loop invariant of `ctMulmod` after `i` iterations from `(0, x, y)`:
    `result = x * (y mod 2^i) mod m`, `multiplicand = x * 2^i mod m`, `multiplier = y / 2^i`. -/
theorem ctMulmodIter_inv (m x y : Nat) (hm0 : 0 < m) (hm : m < size) (hx : x < m) (i : Nat) :
    ctMulmodIter m i (0, x, y) = (x * (y % 2 ^ i) % m, x * 2 ^ i % m, y / 2 ^ i) := by
  have hz : ∀ p q, zigAddmod p q m = (p + q) % m := by
    intro p q
    rw [zigAddmod_eq_addmod p q m hm]
    unfold addmod
    have h0 : m ≠ 0 := by omega
    simp only [h0, ↓reduceIte]
  induction i with
  | zero => simp [ctMulmodIter, Nat.mod_one, Nat.mod_eq_of_lt hx]
  | succ i ih =>
    show ctMulmodStep m (ctMulmodIter m i (0, x, y)) = _
    rw [ih]
    show (if y / 2 ^ i % 2 = 1 then zigAddmod (x * (y % 2 ^ i) % m) (x * 2 ^ i % m) m
        else x * (y % 2 ^ i) % m,
      zigAddmod (x * 2 ^ i % m) (x * 2 ^ i % m) m, y / 2 ^ i / 2) = _
    have h3 : y / 2 ^ i / 2 = y / 2 ^ (i + 1) := by
      rw [Nat.div_div_eq_div_mul, Nat.pow_add_one]
    have hdbl : x * 2 ^ (i + 1) = x * 2 ^ i + x * 2 ^ i := by
      rw [Nat.pow_add_one, ← Nat.mul_assoc, Nat.mul_two]
    have h2 : zigAddmod (x * 2 ^ i % m) (x * 2 ^ i % m) m = x * 2 ^ (i + 1) % m := by
      rw [hz, ← Nat.add_mod, hdbl]
    have hsplit : y % 2 ^ (i + 1) = y % 2 ^ i + 2 ^ i * (y / 2 ^ i % 2) := Nat.mod_pow_succ
    have h1 : (if y / 2 ^ i % 2 = 1 then zigAddmod (x * (y % 2 ^ i) % m) (x * 2 ^ i % m) m
        else x * (y % 2 ^ i) % m) = x * (y % 2 ^ (i + 1)) % m := by
      rw [hsplit]
      rcases Nat.mod_two_eq_zero_or_one (y / 2 ^ i) with hb | hb
      · rw [hb]
        simp
      · rw [hb]
        simp [hz, Nat.mul_add]
    rw [h1, h2, h3]

theorem ctMulmodIter_inv_witness :
    ctMulmodIter 7 3 (0, 5, 6) = (5 * (6 % 2 ^ 3) % 7, 5 * 2 ^ 3 % 7, 6 / 2 ^ 3) :=
  ctMulmodIter_inv 7 5 6 (by decide) (by decide) (by decide) 3

/-- Every intermediate `result` and `multiplicand` of `ctMulmod` is a canonical residue `< m`,
    so each `addmod` call stays inside its proven precondition. -/
theorem ctMulmodIter_bounded (m x y : Nat) (hm0 : 0 < m) (hm : m < size) (hx : x < m)
    (i : Nat) : (ctMulmodIter m i (0, x, y)).1 < m ∧ (ctMulmodIter m i (0, x, y)).2.1 < m := by
  rw [ctMulmodIter_inv m x y hm0 hm hx i]
  exact ⟨Nat.mod_lt _ hm0, Nat.mod_lt _ hm0⟩

theorem ctMulmodIter_bounded_witness :
    (ctMulmodIter 7 3 (0, 5, 6)).1 < 7 ∧ (ctMulmodIter 7 3 (0, 5, 6)).2.1 < 7 :=
  ctMulmodIter_bounded 7 5 6 (by decide) (by decide) (by decide) 3

/-- The fixed 256-iteration double-and-add equals `(a * b) % m` for every `u256` modulus. -/
theorem ctMulmod_eq (a b m : Nat) (hm0 : 0 < m) (hm : m < size) : ctMulmod a b m = a * b % m := by
  unfold ctMulmod
  rw [ctMulmodIter_inv m (a % m) (b % m) hm0 hm (Nat.mod_lt _ hm0) 256]
  have hb : b % m < 2 ^ 256 := Nat.lt_trans (Nat.mod_lt _ hm0) hm
  show a % m * (b % m % 2 ^ 256) % m = a * b % m
  rw [Nat.mod_eq_of_lt hb, ← Nat.mul_mod]

theorem ctMulmod_eq_witness : ctMulmod 5 6 7 = 5 * 6 % 7 := ctMulmod_eq 5 6 7 (by decide) (by decide)

/-! ## Constant-time `ctPowmod` -/

theorem ctPowmodLoop_eq (m : Nat) (hm0 : 0 < m) (hm : m < size) :
    ∀ (k r b e : Nat), r < m → ctPowmodLoop m k r b e = r * b ^ (e % 2 ^ k) % m := by
  have hct : ∀ p q, ctMulmod p q m = p * q % m := fun p q => ctMulmod_eq p q m hm0 hm
  intro k
  induction k with
  | zero =>
    intro r b e hr
    simp [ctPowmodLoop, Nat.mod_one, Nat.mod_eq_of_lt hr]
  | succ k ih =>
    intro r b e hr
    show ctPowmodLoop m k (if e % 2 = 1 then ctMulmod r b m else r) (ctMulmod b b m) (e / 2) = _
    have hr' : (if e % 2 = 1 then ctMulmod r b m else r) = r * b ^ (e % 2) % m := by
      rcases Nat.mod_two_eq_zero_or_one e with h | h
      · simp [h, Nat.mod_eq_of_lt hr]
      · simp [h, hct]
    rw [hr', hct b b, ih _ _ _ (Nat.mod_lt _ hm0), mod_two_pow_succ, sq_mul_step]

theorem ctPowmodLoop_eq_witness : ctPowmodLoop 7 2 1 3 5 = 1 * 3 ^ (5 % 2 ^ 2) % 7 :=
  ctPowmodLoop_eq 7 (by decide) (by decide) 2 1 3 5 (by decide)

/-- The fixed 256-iteration square-and-multiply equals `b ^ e % m` for every `u256` exponent. -/
theorem ctPowmod_eq (b e m : Nat) (hm0 : 0 < m) (hm : m < size) (he : e < size) :
    ctPowmod b e m = b ^ e % m := by
  unfold ctPowmod
  rw [ctPowmodLoop_eq m hm0 hm 256 (1 % m) (b % m) e (Nat.mod_lt _ hm0)]
  have he' : e < 2 ^ 256 := he
  rw [Nat.mod_eq_of_lt he', Nat.mod_mul_mod, Nat.one_mul, ← Nat.pow_mod]

theorem ctPowmod_eq_witness : ctPowmod 3 5 7 = 3 ^ 5 % 7 :=
  ctPowmod_eq 3 5 7 (by decide) (by decide) (by decide)

/-- The constant-time and variable-time exponentiations agree on every `u256` input. -/
theorem ctPowmod_eq_powmod (b e m : Nat) (hm0 : 0 < m) (hm : m < size) (he : e < size) :
    ctPowmod b e m = powmod b e m := by
  rw [ctPowmod_eq b e m hm0 hm he, powmod_eq b e hm0]

theorem ctPowmod_eq_powmod_witness : ctPowmod 3 5 7 = powmod 3 5 7 :=
  ctPowmod_eq_powmod 3 5 7 (by decide) (by decide) (by decide)

end U256
end VoltaireVerify
