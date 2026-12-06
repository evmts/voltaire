/-
  VoltaireFormal — Lean 4 Formal Specification for `evmts/voltaire`

  Kernel-checked proofs with zero placeholders and zero custom assumptions:
    1. 21-fork `Hardfork` total-order, rank/string bijection, alias resolution,
       and protocol feature-gate monotonicity invariants
       (`packages/voltaire-zig/src/primitives/Hardfork/hardfork.zig`,
       `packages/voltaire-ts/src/primitives/Hardfork/`, `GasConstants/types.ts`).
    2. ERC-165 / ERC-20 / ERC-1155 Solidity ABI word-padding and dynamic offset
       invariants (`packages/voltaire-ts/src/standards/{ERC165,ERC20,ERC1155}.ts`).
    3. RLP minimal big-endian length encoding, 5-range tag disjointness, and
       canonical byte-string encoding round-trip & injectivity invariants
       (`packages/voltaire-ts/src/primitives/Rlp/{encodeBytes,encodeList}.js`).
-/

namespace VoltaireFormal

/-! ## Section 1: 21-Fork `Hardfork` Total-Order & Bijection Invariants -/

/-- All 21 Ethereum hardforks supported in Voltaire Zig & TypeScript. -/
inductive Hardfork where
  | frontier
  | homestead
  | dao
  | tangerineWhistle
  | spuriousDragon
  | byzantium
  | constantinople
  | petersburg
  | istanbul
  | muirGlacier
  | berlin
  | london
  | arrowGlacier
  | grayGlacier
  | merge
  | shanghai
  | cancun
  | prague
  | osaka
  | amsterdam
  | bogota
  deriving DecidableEq, Repr

def Hardfork.toNat : Hardfork → Nat
  | .frontier => 0
  | .homestead => 1
  | .dao => 2
  | .tangerineWhistle => 3
  | .spuriousDragon => 4
  | .byzantium => 5
  | .constantinople => 6
  | .petersburg => 7
  | .istanbul => 8
  | .muirGlacier => 9
  | .berlin => 10
  | .london => 11
  | .arrowGlacier => 12
  | .grayGlacier => 13
  | .merge => 14
  | .shanghai => 15
  | .cancun => 16
  | .prague => 17
  | .osaka => 18
  | .amsterdam => 19
  | .bogota => 20

def Hardfork.fromNat? : Nat → Option Hardfork
  | 0 => some .frontier
  | 1 => some .homestead
  | 2 => some .dao
  | 3 => some .tangerineWhistle
  | 4 => some .spuriousDragon
  | 5 => some .byzantium
  | 6 => some .constantinople
  | 7 => some .petersburg
  | 8 => some .istanbul
  | 9 => some .muirGlacier
  | 10 => some .berlin
  | 11 => some .london
  | 12 => some .arrowGlacier
  | 13 => some .grayGlacier
  | 14 => some .merge
  | 15 => some .shanghai
  | 16 => some .cancun
  | 17 => some .prague
  | 18 => some .osaka
  | 19 => some .amsterdam
  | 20 => some .bogota
  | _ => Option.none

theorem hardfork_toNat_lt_21 (h : Hardfork) : h.toNat < 21 := by
  cases h <;> decide

theorem hardfork_nat_left_inv (h : Hardfork) :
    Hardfork.fromNat? h.toNat = some h := by
  cases h <;> rfl

theorem hardfork_nat_right_inv (n : Nat) (h : Hardfork)
    (heq : Hardfork.fromNat? n = some h) : h.toNat = n := by
  match n with
  | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9
  | 10 | 11 | 12 | 13 | 14 | 15 | 16 | 17 | 18 | 19 | 20 =>
    cases heq; rfl
  | _ + 21 =>
    simp [Hardfork.fromNat?] at heq

theorem hardfork_nat_out_of_range (n : Nat) (hn : n ≥ 21) :
    Hardfork.fromNat? n = Option.none := by
  match n with
  | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9
  | 10 | 11 | 12 | 13 | 14 | 15 | 16 | 17 | 18 | 19 | 20 => omega
  | _ + 21 => rfl

theorem hardfork_toNat_injective {a b : Hardfork}
    (h : a.toNat = b.toNat) : a = b := by
  have ha := hardfork_nat_left_inv a
  have hb := hardfork_nat_left_inv b
  rw [h] at ha
  rw [ha] at hb
  exact Option.some.inj hb

/-- Canonical lowercase name (`Hardfork.toString` in Zig and TS). -/
def Hardfork.canonicalName : Hardfork → String
  | .frontier => "frontier"
  | .homestead => "homestead"
  | .dao => "dao"
  | .tangerineWhistle => "tangerinewhistle"
  | .spuriousDragon => "spuriousdragon"
  | .byzantium => "byzantium"
  | .constantinople => "constantinople"
  | .petersburg => "petersburg"
  | .istanbul => "istanbul"
  | .muirGlacier => "muirglacier"
  | .berlin => "berlin"
  | .london => "london"
  | .arrowGlacier => "arrowglacier"
  | .grayGlacier => "grayglacier"
  | .merge => "merge"
  | .shanghai => "shanghai"
  | .cancun => "cancun"
  | .prague => "prague"
  | .osaka => "osaka"
  | .amsterdam => "amsterdam"
  | .bogota => "bogota"

/-- Lowercase string parser supporting all 21 canonical names and 4 aliases. -/
def Hardfork.parseLower? : String → Option Hardfork
  | "frontier" => some .frontier
  | "homestead" => some .homestead
  | "dao" => some .dao
  | "tangerinewhistle" => some .tangerineWhistle
  | "spuriousdragon" => some .spuriousDragon
  | "byzantium" => some .byzantium
  | "constantinople" => some .constantinople
  | "petersburg" => some .petersburg
  | "constantinoplefix" => some .petersburg
  | "istanbul" => some .istanbul
  | "muirglacier" => some .muirGlacier
  | "berlin" => some .berlin
  | "london" => some .london
  | "arrowglacier" => some .arrowGlacier
  | "grayglacier" => some .grayGlacier
  | "merge" => some .merge
  | "paris" => some .merge
  | "shanghai" => some .shanghai
  | "cancun" => some .cancun
  | "prague" => some .prague
  | "osaka" => some .osaka
  | "amsterdam" => some .amsterdam
  | "glamsterdam" => some .amsterdam
  | "bogota" => some .bogota
  | "hegota" => some .bogota
  | _ => Option.none

theorem hardfork_canonicalName_left_inv (h : Hardfork) :
    Hardfork.parseLower? h.canonicalName = some h := by
  cases h <;> rfl

theorem hardfork_canonicalName_injective {a b : Hardfork}
    (h : a.canonicalName = b.canonicalName) : a = b := by
  have ha := hardfork_canonicalName_left_inv a
  have hb := hardfork_canonicalName_left_inv b
  rw [h] at ha
  rw [ha] at hb
  exact Option.some.inj hb

theorem hardfork_aliases_resolve_correctly :
    Hardfork.parseLower? "constantinoplefix" = some .petersburg ∧
    Hardfork.parseLower? "paris" = some .merge ∧
    Hardfork.parseLower? "glamsterdam" = some .amsterdam ∧
    Hardfork.parseLower? "hegota" = some .bogota := by
  exact ⟨rfl, rfl, rfl, rfl⟩

/-- Ordering predicates matching Zig `Hardfork` and TS `Hardfork`. -/
def Hardfork.le (a b : Hardfork) : Prop := a.toNat ≤ b.toNat
def Hardfork.lt (a b : Hardfork) : Prop := a.toNat < b.toNat
def Hardfork.isAtLeast (a b : Hardfork) : Bool := decide (a.toNat ≥ b.toNat)
def Hardfork.isBefore (a b : Hardfork) : Bool := decide (a.toNat < b.toNat)
def Hardfork.compare (a b : Hardfork) : Int := (a.toNat : Int) - (b.toNat : Int)

theorem hardfork_le_refl (a : Hardfork) : Hardfork.le a a := Nat.le_refl _

theorem hardfork_le_antisymm {a b : Hardfork}
    (hab : Hardfork.le a b) (hba : Hardfork.le b a) : a = b :=
  hardfork_toNat_injective (Nat.le_antisymm hab hba)

theorem hardfork_le_trans {a b c : Hardfork}
    (hab : Hardfork.le a b) (hbc : Hardfork.le b c) : Hardfork.le a c :=
  Nat.le_trans hab hbc

theorem hardfork_le_total (a b : Hardfork) :
    Hardfork.le a b ∨ Hardfork.le b a :=
  Nat.le_total a.toNat b.toNat

theorem hardfork_trichotomy (a b : Hardfork) :
    Hardfork.lt a b ∨ a = b ∨ Hardfork.lt b a := by
  unfold Hardfork.lt
  rcases Nat.lt_trichotomy a.toNat b.toNat with h | h | h
  · exact Or.inl h
  · exact Or.inr (Or.inl (hardfork_toNat_injective h))
  · exact Or.inr (Or.inr h)

theorem hardfork_isBefore_iff_not_isAtLeast (a b : Hardfork) :
    a.isBefore b = !(a.isAtLeast b) := by
  simp only [Hardfork.isBefore, Hardfork.isAtLeast]
  by_cases h : a.toNat < b.toNat
  · have hge : ¬(a.toNat ≥ b.toNat) := by omega
    simp [h, hge]
  · have hge : a.toNat ≥ b.toNat := by omega
    simp [h, hge]

theorem hardfork_compare_eq_zero_iff (a b : Hardfork) :
    Hardfork.compare a b = 0 ↔ a = b := by
  constructor
  · intro h
    have hsub : (a.toNat : Int) = (b.toNat : Int) := Int.sub_eq_zero.mp h
    exact hardfork_toNat_injective (Int.ofNat.inj hsub)
  · intro h
    rw [h]
    exact Int.sub_self (b.toNat : Int)

/-- Protocol feature gates (all monotone over the 21-fork total order). -/
def Hardfork.hasEIP1559 (h : Hardfork) : Bool := h.isAtLeast .london
def Hardfork.hasEIP3855 (h : Hardfork) : Bool := h.isAtLeast .shanghai
def Hardfork.hasEIP4844 (h : Hardfork) : Bool := h.isAtLeast .cancun
def Hardfork.isPostMerge (h : Hardfork) : Bool := h.isAtLeast .merge
def Hardfork.hasEIP8141 (h : Hardfork) : Bool := h.isAtLeast .bogota

theorem isAtLeast_monotone (gate a b : Hardfork)
    (hle : Hardfork.le a b) (ha : a.isAtLeast gate = true) :
    b.isAtLeast gate = true := by
  simp only [Hardfork.isAtLeast, decide_eq_true_eq] at ha ⊢
  unfold Hardfork.le at hle
  omega

theorem bogota_enables_all_prior_features :
    Hardfork.bogota.hasEIP1559 = true ∧
    Hardfork.bogota.hasEIP3855 = true ∧
    Hardfork.bogota.hasEIP4844 = true ∧
    Hardfork.bogota.isPostMerge = true ∧
    Hardfork.bogota.hasEIP8141 = true ∧
    Hardfork.amsterdam.hasEIP8141 = false := by
  decide

/-! ## Section 2: ERC-165 / ERC-20 / ERC-1155 ABI Word-Padding Invariants -/

private theorem uint8_toNat_ofNat_lt (n : Nat) (h : n < 256) :
    (UInt8.ofNat n).toNat = n := by
  simp only [UInt8.toNat, UInt8.ofNat, BitVec.toNat_ofNat]
  exact Nat.mod_eq_of_lt h

private theorem drop_append_exact {α : Type} (xs ys : List α) (n : Nat) (h : xs.length = n) :
    (xs ++ ys).drop n = ys := by
  subst h
  simp

private theorem take_append_exact {α : Type} (xs ys : List α) (n : Nat) (h : xs.length = n) :
    (xs ++ ys).take n = xs := by
  subst h
  simp

/-- Big-endian base-256 conversion of a byte list to a natural number. -/
def bytesToNat : List UInt8 → Nat
  | [] => 0
  | b :: rest =>
    bytesToNat rest + b.toNat * (256 ^ rest.length)

private theorem bytesToNat_append (xs ys : List UInt8) :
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

/-- Fixed-width big-endian encoder emitting exactly `k` bytes for `n`. -/
def natToFixedBytes : Nat → Nat → List UInt8
  | 0, _ => []
  | k + 1, n =>
    natToFixedBytes k (n / 256) ++ [UInt8.ofNat (n % 256)]

theorem natToFixedBytes_length (k n : Nat) :
    (natToFixedBytes k n).length = k := by
  induction k generalizing n with
  | zero => rfl
  | succ k ih =>
    simp [natToFixedBytes, ih]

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
    rw [ih (n / 256) hdiv]
    simp only [bytesToNat, List.length_nil, Nat.pow_zero, Nat.mul_one, Nat.zero_add]
    rw [uint8_toNat_ofNat_lt (n % 256) (Nat.mod_lt n (by decide))]
    have hdivmod := Nat.div_add_mod n 256
    omega

/-- 32-byte ABI word encoding of a `uint256` (`n < 2^256`). -/
def u256Word (n : Nat) : List UInt8 := natToFixedBytes 32 n

theorem u256Word_length (n : Nat) : (u256Word n).length = 32 :=
  natToFixedBytes_length 32 n

theorem decode_u256Word (n : Nat) (h : n < 256 ^ 32) :
    bytesToNat (u256Word n) = n :=
  bytesToNat_natToFixedBytes 32 n h

/-- Solidity ABI right-padding for fixed `bytesN` (`N ≤ 32`). -/
def rightPad32 (bs : List UInt8) : List UInt8 :=
  bs ++ List.replicate (32 - bs.length) 0

/-- Solidity ABI left-padding for `uintN` / `address` (`N ≤ 32`). -/
def leftPad32 (bs : List UInt8) : List UInt8 :=
  List.replicate (32 - bs.length) 0 ++ bs

theorem rightPad32_length (bs : List UInt8) (h : bs.length ≤ 32) :
    (rightPad32 bs).length = 32 := by
  simp [rightPad32]
  omega

theorem leftPad32_length (bs : List UInt8) (h : bs.length ≤ 32) :
    (leftPad32 bs).length = 32 := by
  simp [leftPad32]
  omega

/-- ERC-165 `supportsInterface(bytes4)` selector `0x01ffc9a7`. -/
def erc165Selector : List UInt8 := [0x01, 0xff, 0xc9, 0xa7]

/-- Canonical ERC-165 calldata encoding (`packages/voltaire-ts/src/standards/ERC165.ts:40-46`). -/
def encodeSupportsInterface (interfaceId : List UInt8) : List UInt8 :=
  erc165Selector ++ rightPad32 interfaceId

theorem erc165_calldata_length (id : List UInt8) (hlen : id.length = 4) :
    (encodeSupportsInterface id).length = 36 := by
  simp [encodeSupportsInterface, erc165Selector, rightPad32, hlen]

theorem erc165_preserves_selector_and_right_pads (id : List UInt8) (hlen : id.length = 4) :
    (encodeSupportsInterface id).take 4 = erc165Selector ∧
    ((encodeSupportsInterface id).drop 4).take 4 = id ∧
    ((encodeSupportsInterface id).drop 8) = List.replicate 28 0 := by
  refine ⟨?_, ?_, ?_⟩
  · simp [encodeSupportsInterface, erc165Selector]
  · simp [encodeSupportsInterface, erc165Selector, rightPad32, hlen]
  · simp [encodeSupportsInterface, erc165Selector, rightPad32, hlen]

/--
  Pass 1 Regression Guard (ERC-165):
  For any non-zero 4-byte `interfaceId`, Solidity ABI right-padding strictly
  differs from left-padding (ruling out the legacy `padStart(64, "0")` bug).
-/
theorem erc165_rightPad_ne_leftPad (id : List UInt8) (hlen : id.length = 4)
    (hnonzero : id ≠ List.replicate 4 0) :
    rightPad32 id ≠ leftPad32 id := by
  intro heq
  have htake : (rightPad32 id).take 4 = (leftPad32 id).take 4 := congrArg (List.take 4) heq
  have hleft : (rightPad32 id).take 4 = id := by
    simp [rightPad32, hlen]
  have hright : (leftPad32 id).take 4 = List.replicate 4 0 := by
    simp [leftPad32, hlen]
  rw [hleft, hright] at htake
  exact hnonzero htake

theorem erc165_encode_injective {a b : List UInt8} (ha : a.length = 4) (hb : b.length = 4)
    (heq : encodeSupportsInterface a = encodeSupportsInterface b) : a = b := by
  have h1 := (erc165_preserves_selector_and_right_pads a ha).2.1
  have h2 := (erc165_preserves_selector_and_right_pads b hb).2.1
  rw [heq] at h1
  rw [← h1, h2]

/-- Word-aligned padded length for dynamic `bytes` / `string` ABI tails. -/
def paddedByteLen (n : Nat) : Nat := ((n + 31) / 32) * 32

theorem paddedByteLen_ge (n : Nat) : n ≤ paddedByteLen n := by
  unfold paddedByteLen
  omega

theorem paddedByteLen_mod32 (n : Nat) : paddedByteLen n % 32 = 0 := by
  unfold paddedByteLen
  exact Nat.mul_mod_left ((n + 31) / 32) 32

/-- Right-pad arbitrary dynamic byte payload to a 32-byte word boundary. -/
def rightPadWords (bs : List UInt8) : List UInt8 :=
  bs ++ List.replicate (paddedByteLen bs.length - bs.length) 0

theorem rightPadWords_length (bs : List UInt8) :
    (rightPadWords bs).length = paddedByteLen bs.length := by
  simp only [rightPadWords, List.length_append, List.length_replicate]
  have hge := paddedByteLen_ge bs.length
  omega

/-- ERC-1155 `safeTransferFrom(address,address,uint256,uint256,bytes)` selector `0xf242432a`. -/
def erc1155SafeTransferFromSelector : List UInt8 := [0xf2, 0x42, 0x43, 0x2a]

/-- Dynamic `data` head offset = 5 static 32-byte head slots = 160 = `0xa0`. -/
def erc1155DataOffset : Nat := 160

/-- Canonical ERC-1155 calldata (`packages/voltaire-ts/src/standards/ERC1155.ts:78-100`). -/
def encodeSafeTransferFrom
    (fromAddr toAddr : List UInt8) (tokenId amount : Nat) (data : List UInt8) : List UInt8 :=
  erc1155SafeTransferFromSelector ++
    leftPad32 fromAddr ++
    leftPad32 toAddr ++
    u256Word tokenId ++
    u256Word amount ++
    u256Word erc1155DataOffset ++
    u256Word data.length ++
    rightPadWords data

/--
  Pass 1 Regression Guard (ERC-1155):
  With 32-byte padded `dataOffset = 0xa0`, calldata length is `4 + 192 + paddedByteLen data.length`
  (196 bytes / 394 hex chars with `0x` for empty data — never the buggy 1-byte offset encoding)
  and the ABI argument body after the 4-byte selector is always 32-byte aligned.
-/
theorem erc1155_calldata_length_and_alignment
    (fromAddr toAddr : List UInt8) (hfrom : fromAddr.length = 20) (hto : toAddr.length = 20)
    (tokenId amount : Nat) (data : List UInt8) :
    (encodeSafeTransferFrom fromAddr toAddr tokenId amount data).length =
      4 + 192 + paddedByteLen data.length ∧
    ((encodeSafeTransferFrom fromAddr toAddr tokenId amount data).length - 4) % 32 = 0 := by
  have hlen :
      (encodeSafeTransferFrom fromAddr toAddr tokenId amount data).length =
        4 + 192 + paddedByteLen data.length := by
    simp only [encodeSafeTransferFrom, erc1155SafeTransferFromSelector, leftPad32, u256Word,
      List.length_append, List.length_cons, List.length_nil, List.length_replicate,
      natToFixedBytes_length, rightPadWords_length, hfrom, hto]
  constructor
  · exact hlen
  · rw [hlen]
    have hmod := paddedByteLen_mod32 data.length
    omega

/-- Dynamic ABI bytes/string decoder honoring the encoded head offset (`ERC20.ts:228-243`). -/
def decodeAbiDynamicBytes (encoded : List UInt8) : Option (List UInt8) :=
  if encoded.length < 32 then
    Option.none
  else
    let offset := bytesToNat (encoded.take 32)
    if offset + 32 > encoded.length then
      Option.none
    else
      let len := bytesToNat ((encoded.drop offset).take 32)
      let dataStart := offset + 32
      if dataStart + len > encoded.length then
        Option.none
      else
        some ((encoded.drop dataStart).take len)

/-- Decode the dynamic `data` parameter of ERC-1155 `safeTransferFrom` using its offset word. -/
def decodeSafeTransferFromData (calldata : List UInt8) : Option (List UInt8) :=
  let args := calldata.drop 4
  let offset := bytesToNat ((args.drop 128).take 32)
  if offset + 32 > args.length then
    Option.none
  else
    let len := bytesToNat ((args.drop offset).take 32)
    if offset + 32 + len > args.length then
      Option.none
    else
      some ((args.drop (offset + 32)).take len)

theorem erc1155_safeTransferFrom_data_roundtrip
    (fromAddr toAddr : List UInt8) (hfrom : fromAddr.length = 20) (hto : toAddr.length = 20)
    (tokenId amount : Nat) (data : List UInt8) (hdata : data.length < 256 ^ 32) :
    decodeSafeTransferFromData (encodeSafeTransferFrom fromAddr toAddr tokenId amount data) =
      some data := by
  let head4 := leftPad32 fromAddr ++ leftPad32 toAddr ++ u256Word tokenId ++ u256Word amount
  have hhead : head4.length = 128 := by
    simp [head4, leftPad32, u256Word, natToFixedBytes_length, hfrom, hto]
  have h160 : (head4 ++ u256Word erc1155DataOffset).length = 160 := by
    simp [hhead, u256Word_length]
  have h192 : (head4 ++ u256Word erc1155DataOffset ++ u256Word data.length).length = 192 := by
    simp [hhead, u256Word_length]
  have hoff_lt : erc1155DataOffset < 256 ^ 32 := by decide
  let args := head4 ++ u256Word erc1155DataOffset ++ u256Word data.length ++ rightPadWords data
  have hargs : (encodeSafeTransferFrom fromAddr toAddr tokenId amount data).drop 4 = args := by
    simp [encodeSafeTransferFrom, erc1155SafeTransferFromSelector, args, head4, List.append_assoc]
  have hdrop128 : args.drop 128 = u256Word erc1155DataOffset ++ u256Word data.length ++ rightPadWords data := by
    have heq : args = head4 ++ (u256Word erc1155DataOffset ++ u256Word data.length ++ rightPadWords data) := by
      simp [args, List.append_assoc]
    rw [heq]
    exact drop_append_exact _ _ 128 hhead
  have htakeOff : (u256Word erc1155DataOffset ++ u256Word data.length ++ rightPadWords data).take 32 =
      u256Word erc1155DataOffset := by
    rw [List.append_assoc]
    exact take_append_exact _ _ 32 (u256Word_length _)
  have hdrop160 : args.drop 160 = u256Word data.length ++ rightPadWords data := by
    have heq : args = (head4 ++ u256Word erc1155DataOffset) ++ (u256Word data.length ++ rightPadWords data) := by
      simp [args, List.append_assoc]
    rw [heq]
    exact drop_append_exact _ _ 160 h160
  have hdrop192 : args.drop 192 = rightPadWords data :=
    drop_append_exact _ _ 192 h192
  have htakeLen : (u256Word data.length ++ rightPadWords data).take 32 = u256Word data.length :=
    take_append_exact _ _ 32 (u256Word_length _)
  have htakeData : (rightPadWords data).take data.length = data :=
    take_append_exact data _ data.length rfl
  have htot : args.length = 192 + paddedByteLen data.length := by
    simp only [args, List.length_append, hhead, u256Word_length, rightPadWords_length]
  have hge := paddedByteLen_ge data.length
  have hcond1 : ¬(160 + 32 > 192 + paddedByteLen data.length) := by omega
  have hcond2 : ¬(160 + 32 + data.length > 192 + paddedByteLen data.length) := by omega
  dsimp only [decodeSafeTransferFromData]
  rw [hargs, hdrop128, htakeOff, decode_u256Word erc1155DataOffset hoff_lt]
  have hoff_val : erc1155DataOffset = 160 := rfl
  rw [hoff_val, htot]
  simp only [hcond1, ↓reduceIte, hdrop160, htakeLen, decode_u256Word data.length hdata,
    hcond2, hdrop192, htakeData]

/--
  ABI-encoded dynamic string at an arbitrary byte offset `offset ≥ 32`
  (standard single-return uses `offset = 0x20 = 32`; non-standard / multi-word
  returns may use `offset = 0x40 = 64` or any larger offset).
-/
def abiEncodeStringAtOffset (offset : Nat) (payload : List UInt8) : List UInt8 :=
  u256Word offset ++
    List.replicate (offset - 32) 0 ++
    u256Word payload.length ++
    rightPadWords payload

/--
  Pass 1 Regression Guard (ERC-20 `decodeString`):
  `decodeAbiDynamicBytes` honors ANY valid ABI byte offset `offset ≥ 32`
  (both `0x20` and `0x40` and arbitrary larger offsets), recovering `payload`
  losslessly.
-/
theorem erc20_decodeString_honors_arbitrary_offset
    (offset : Nat) (payload : List UInt8)
    (hoff_ge : offset ≥ 32) (hoff_lt : offset < 256 ^ 32)
    (hlen_lt : payload.length < 256 ^ 32) :
    decodeAbiDynamicBytes (abiEncodeStringAtOffset offset payload) = some payload := by
  have hge := paddedByteLen_ge payload.length
  have hprefixLen : (u256Word offset ++ List.replicate (offset - 32) 0).length = offset := by
    simp [u256Word_length]
    omega
  have hfullPrefixLen :
      (u256Word offset ++ List.replicate (offset - 32) 0 ++ u256Word payload.length).length =
        offset + 32 := by
    simp only [List.length_append, u256Word_length, List.length_replicate]
    omega
  have htotLen :
      (abiEncodeStringAtOffset offset payload).length =
        offset + 32 + paddedByteLen payload.length := by
    simp only [abiEncodeStringAtOffset, List.length_append, u256Word_length,
      List.length_replicate, rightPadWords_length]
    omega
  have htakeHead : (abiEncodeStringAtOffset offset payload).take 32 = u256Word offset := by
    have heq : abiEncodeStringAtOffset offset payload =
        u256Word offset ++ (List.replicate (offset - 32) 0 ++ u256Word payload.length ++ rightPadWords payload) := by
      simp [abiEncodeStringAtOffset, List.append_assoc]
    rw [heq]
    exact take_append_exact _ _ 32 (u256Word_length _)
  have hdropOff :
      (abiEncodeStringAtOffset offset payload).drop offset =
        u256Word payload.length ++ rightPadWords payload := by
    have heq : abiEncodeStringAtOffset offset payload =
        (u256Word offset ++ List.replicate (offset - 32) 0) ++
          (u256Word payload.length ++ rightPadWords payload) := by
      simp [abiEncodeStringAtOffset, List.append_assoc]
    rw [heq]
    exact drop_append_exact _ _ offset hprefixLen
  have hdropData :
      (abiEncodeStringAtOffset offset payload).drop (offset + 32) = rightPadWords payload :=
    drop_append_exact _ _ (offset + 32) hfullPrefixLen
  have htakeLen :
      (u256Word payload.length ++ rightPadWords payload).take 32 = u256Word payload.length :=
    take_append_exact _ _ 32 (u256Word_length _)
  have htakePayload : (rightPadWords payload).take payload.length = payload :=
    take_append_exact payload _ payload.length rfl
  have hc1 : ¬(offset + 32 + paddedByteLen payload.length < 32) := by omega
  have hc2 : ¬(offset + 32 > offset + 32 + paddedByteLen payload.length) := by omega
  have hc3 : ¬(offset + 32 + payload.length > offset + 32 + paddedByteLen payload.length) := by omega
  dsimp only [decodeAbiDynamicBytes]
  rw [htotLen]
  simp only [hc1, ↓reduceIte, htakeHead, decode_u256Word offset hoff_lt,
    hc2, hdropOff, htakeLen, decode_u256Word payload.length hlen_lt, hc3, hdropData, htakePayload]

/-! ## Section 3: RLP Length-Prefix Injectivity & Canonical Disjointness -/

/-- Minimal big-endian length encoder matching `Rlp/encodeBytes.js:9-18`. -/
def encodeLength : Nat → List UInt8
  | 0 => []
  | n + 1 =>
    encodeLength ((n + 1) / 256) ++ [UInt8.ofNat ((n + 1) % 256)]
termination_by n => n
decreasing_by
  exact Nat.div_lt_self (Nat.succ_pos n) (by decide)

theorem encodeLength_zero : encodeLength 0 = [] := by
  rw [encodeLength]

theorem encodeLength_pos_eq (n : Nat) (h : n ≠ 0) :
    encodeLength n = encodeLength (n / 256) ++ [UInt8.ofNat (n % 256)] := by
  cases n with
  | zero => exact absurd rfl h
  | succ k => rw [encodeLength]

theorem encodeLength_nonempty (n : Nat) (h : n > 0) : encodeLength n ≠ [] := by
  rw [encodeLength_pos_eq n (Nat.ne_of_gt h)]
  simp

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

theorem bytesToNat_encodeLength (n : Nat) :
    bytesToNat (encodeLength n) = n := by
  induction n using Nat.strongRecOn with
  | ind n ih =>
    by_cases h : n = 0
    · subst h
      rw [encodeLength_zero]
      rfl
    · have hpos : n > 0 := Nat.pos_of_ne_zero h
      have hlt : n / 256 < n := Nat.div_lt_self hpos (by decide)
      rw [encodeLength_pos_eq n h, bytesToNat_append]
      rw [ih (n / 256) hlt]
      simp only [List.length_singleton, Nat.pow_one, bytesToNat, List.length_nil,
        Nat.pow_zero, Nat.mul_one, Nat.zero_add]
      rw [uint8_toNat_ofNat_lt (n % 256) (Nat.mod_lt n (by decide))]
      have hdm := Nat.div_add_mod n 256
      omega

/-- `encodeLength` is injective on all natural numbers. -/
theorem encodeLength_injective {a b : Nat}
    (h : encodeLength a = encodeLength b) : a = b := by
  have ha := bytesToNat_encodeLength a
  have hb := bytesToNat_encodeLength b
  rw [h] at ha
  rw [← ha, hb]

/-- The 5 canonical Ethereum Yellow Paper RLP prefix categories. -/
inductive RlpTagKind where
  | singleByte   -- 0x00 ..= 0x7f
  | shortString  -- 0x80 ..= 0xb7
  | longString   -- 0xb8 ..= 0xbf
  | shortList    -- 0xc0 ..= 0xf7
  | longList     -- 0xf8 ..= 0xff
  deriving DecidableEq, Repr

def classifyRlpPrefix (b : UInt8) : RlpTagKind :=
  let v := b.toNat
  if v < 0x80 then .singleByte
  else if v ≤ 0xb7 then .shortString
  else if v ≤ 0xbf then .longString
  else if v ≤ 0xf7 then .shortList
  else .longList

/-- Canonical RLP byte-string encoder (`packages/voltaire-ts/src/primitives/Rlp/encodeBytes.js:47-73`). -/
def rlpEncodeBytes (bs : List UInt8) : List UInt8 :=
  match bs with
  | [b] =>
    if b.toNat < 0x80 then
      [b]
    else
      [0x81, b]
  | _ =>
    if bs.length ≤ 55 then
      UInt8.ofNat (0x80 + bs.length) :: bs
    else
      let lenBytes := encodeLength bs.length
      UInt8.ofNat (0xb7 + lenBytes.length) :: (lenBytes ++ bs)

/-- Canonical RLP list header (`packages/voltaire-ts/src/primitives/Rlp/encodeList.js:96-106`). -/
def rlpListPrefix (payloadLen : Nat) : List UInt8 :=
  if payloadLen ≤ 55 then
    [UInt8.ofNat (0xc0 + payloadLen)]
  else
    let lenBytes := encodeLength payloadLen
    UInt8.ofNat (0xf7 + lenBytes.length) :: lenBytes

private theorem encodeLength_len_pos (n : Nat) (h : n > 0) :
    (encodeLength n).length ≥ 1 := by
  have hne := encodeLength_nonempty n h
  cases hlst : encodeLength n with
  | nil => exact absurd hlst hne
  | cons _ _ => simp

/-- Canonical RLP byte-string prefix tags never collide with list prefix tags (for lenBytes ≤ 8). -/
theorem rlp_bytes_prefix_disjoint_from_list (bs : List UInt8)
    (hbound : (encodeLength bs.length).length ≤ 8) :
    match (rlpEncodeBytes bs).head? with
    | some p =>
      classifyRlpPrefix p = .singleByte ∨
      classifyRlpPrefix p = .shortString ∨
      classifyRlpPrefix p = .longString
    | Option.none => False := by
  cases bs with
  | nil =>
    simp [rlpEncodeBytes, classifyRlpPrefix]
  | cons b tail =>
    cases tail with
    | nil =>
      by_cases hlt : b.toNat < 0x80
      · simp [rlpEncodeBytes, classifyRlpPrefix, hlt]
      · simp [rlpEncodeBytes, classifyRlpPrefix, hlt]
    | cons b2 rest =>
      by_cases hle : (b :: b2 :: rest).length ≤ 55
      · have htag : rlpEncodeBytes (b :: b2 :: rest) =
            UInt8.ofNat (0x80 + (b :: b2 :: rest).length) :: (b :: b2 :: rest) := by
          unfold rlpEncodeBytes
          simp only [hle, ↓reduceIte]
        rw [htag]
        simp only [List.head?_cons, classifyRlpPrefix]
        rw [uint8_toNat_ofNat_lt (0x80 + (b :: b2 :: rest).length) (by omega)]
        have h1 : ¬(0x80 + (b :: b2 :: rest).length < 0x80) := by omega
        have h2 : 0x80 + (b :: b2 :: rest).length ≤ 0xb7 := by omega
        simp only [h1, h2, ↓reduceIte, or_true, true_or]
      · have htag : rlpEncodeBytes (b :: b2 :: rest) =
            UInt8.ofNat (0xb7 + (encodeLength (b :: b2 :: rest).length).length) ::
              (encodeLength (b :: b2 :: rest).length ++ (b :: b2 :: rest)) := by
          unfold rlpEncodeBytes
          simp only [hle, ↓reduceIte]
        rw [htag]
        simp only [List.head?_cons, classifyRlpPrefix]
        have hll_pos : (encodeLength (b :: b2 :: rest).length).length ≥ 1 :=
          encodeLength_len_pos (b :: b2 :: rest).length (by omega)
        have hll_le : (encodeLength (b :: b2 :: rest).length).length ≤ 8 := hbound
        rw [uint8_toNat_ofNat_lt (0xb7 + (encodeLength (b :: b2 :: rest).length).length) (by omega)]
        have h1 : ¬(0xb7 + (encodeLength (b :: b2 :: rest).length).length < 0x80) := by omega
        have h2 : ¬(0xb7 + (encodeLength (b :: b2 :: rest).length).length ≤ 0xb7) := by omega
        have h3 : 0xb7 + (encodeLength (b :: b2 :: rest).length).length ≤ 0xbf := by omega
        simp only [h1, h2, h3, ↓reduceIte, or_true]

theorem rlp_list_prefix_classified_as_list (payloadLen : Nat)
    (hbound : (encodeLength payloadLen).length ≤ 8) :
    match (rlpListPrefix payloadLen).head? with
    | some p => classifyRlpPrefix p = .shortList ∨ classifyRlpPrefix p = .longList
    | Option.none => False := by
  by_cases hle : payloadLen ≤ 55
  · have htag : rlpListPrefix payloadLen = [UInt8.ofNat (0xc0 + payloadLen)] := by
      simp [rlpListPrefix, hle]
    rw [htag]
    simp only [List.head?_cons, classifyRlpPrefix]
    rw [uint8_toNat_ofNat_lt (0xc0 + payloadLen) (by omega)]
    have h1 : ¬(0xc0 + payloadLen < 0x80) := by omega
    have h2 : ¬(0xc0 + payloadLen ≤ 0xb7) := by omega
    have h3 : ¬(0xc0 + payloadLen ≤ 0xbf) := by omega
    have h4 : 0xc0 + payloadLen ≤ 0xf7 := by omega
    simp [h1, h2, h3, h4]
  · have htag : rlpListPrefix payloadLen =
        UInt8.ofNat (0xf7 + (encodeLength payloadLen).length) :: encodeLength payloadLen := by
      simp [rlpListPrefix, hle]
    rw [htag]
    simp only [List.head?_cons, classifyRlpPrefix]
    have hll_pos : (encodeLength payloadLen).length ≥ 1 := encodeLength_len_pos payloadLen (by omega)
    rw [uint8_toNat_ofNat_lt (0xf7 + (encodeLength payloadLen).length) (by omega)]
    have h1 : ¬(0xf7 + (encodeLength payloadLen).length < 0x80) := by omega
    have h2 : ¬(0xf7 + (encodeLength payloadLen).length ≤ 0xb7) := by omega
    have h3 : ¬(0xf7 + (encodeLength payloadLen).length ≤ 0xbf) := by omega
    have h4 : ¬(0xf7 + (encodeLength payloadLen).length ≤ 0xf7) := by omega
    simp [h1, h2, h3, h4]

/-- Canonical RLP byte-string decoder (inverse of `rlpEncodeBytes`). -/
def rlpDecodeBytes : List UInt8 → Option (List UInt8)
  | [] => Option.none
  | p :: rest =>
    let v := p.toNat
    if v < 0x80 then
      if rest.isEmpty then some [p] else Option.none
    else if v ≤ 0xb7 then
      let len := v - 0x80
      if rest.length = len then some rest else Option.none
    else if v ≤ 0xbf then
      let lenOfLen := v - 0xb7
      if rest.length < lenOfLen then
        Option.none
      else
        let lenBytes := rest.take lenOfLen
        let payload := rest.drop lenOfLen
        let len := bytesToNat lenBytes
        if payload.length = len then some payload else Option.none
    else
      Option.none

/-- Exact round-trip decoding for every canonical RLP byte string (up to 64-bit length). -/
theorem rlpDecodeBytes_rlpEncodeBytes (bs : List UInt8)
    (hbound : (encodeLength bs.length).length ≤ 8) :
    rlpDecodeBytes (rlpEncodeBytes bs) = some bs := by
  cases bs with
  | nil =>
    simp [rlpEncodeBytes, rlpDecodeBytes]
  | cons b tail =>
    cases tail with
    | nil =>
      by_cases hlt : b.toNat < 0x80
      · simp [rlpEncodeBytes, rlpDecodeBytes, hlt]
      · simp [rlpEncodeBytes, rlpDecodeBytes, hlt]
    | cons b2 rest =>
      by_cases hle : (b :: b2 :: rest).length ≤ 55
      · have htag : rlpEncodeBytes (b :: b2 :: rest) =
            UInt8.ofNat (0x80 + (b :: b2 :: rest).length) :: (b :: b2 :: rest) := by
          unfold rlpEncodeBytes
          simp only [hle, ↓reduceIte]
        rw [htag]
        dsimp only [rlpDecodeBytes]
        rw [uint8_toNat_ofNat_lt (0x80 + (b :: b2 :: rest).length) (by omega)]
        have h1 : ¬(0x80 + (b :: b2 :: rest).length < 0x80) := by omega
        have h2 : 0x80 + (b :: b2 :: rest).length ≤ 0xb7 := by omega
        have hsub : 0x80 + (b :: b2 :: rest).length - 0x80 = (b :: b2 :: rest).length := by omega
        simp only [h1, h2, ↓reduceIte, hsub]
      · have htag : rlpEncodeBytes (b :: b2 :: rest) =
            UInt8.ofNat (0xb7 + (encodeLength (b :: b2 :: rest).length).length) ::
              (encodeLength (b :: b2 :: rest).length ++ (b :: b2 :: rest)) := by
          unfold rlpEncodeBytes
          simp only [hle, ↓reduceIte]
        rw [htag]
        dsimp only [rlpDecodeBytes]
        have hll_pos : (encodeLength (b :: b2 :: rest).length).length ≥ 1 :=
          encodeLength_len_pos (b :: b2 :: rest).length (by omega)
        have hll_le : (encodeLength (b :: b2 :: rest).length).length ≤ 8 := hbound
        rw [uint8_toNat_ofNat_lt (0xb7 + (encodeLength (b :: b2 :: rest).length).length) (by omega)]
        have h1 : ¬(0xb7 + (encodeLength (b :: b2 :: rest).length).length < 0x80) := by omega
        have h2 : ¬(0xb7 + (encodeLength (b :: b2 :: rest).length).length ≤ 0xb7) := by omega
        have h3 : 0xb7 + (encodeLength (b :: b2 :: rest).length).length ≤ 0xbf := by omega
        have hsub : 0xb7 + (encodeLength (b :: b2 :: rest).length).length - 0xb7 =
            (encodeLength (b :: b2 :: rest).length).length := by omega
        have hlt_false : ¬((encodeLength (b :: b2 :: rest).length ++ (b :: b2 :: rest)).length <
            (encodeLength (b :: b2 :: rest).length).length) := by
          simp
        have htake : (encodeLength (b :: b2 :: rest).length ++ (b :: b2 :: rest)).take
            (encodeLength (b :: b2 :: rest).length).length =
            encodeLength (b :: b2 :: rest).length :=
          take_append_exact _ _ _ rfl
        have hdrop : (encodeLength (b :: b2 :: rest).length ++ (b :: b2 :: rest)).drop
            (encodeLength (b :: b2 :: rest).length).length = (b :: b2 :: rest) :=
          drop_append_exact _ _ _ rfl
        simp only [h1, h2, h3, ↓reduceIte, hsub, hlt_false, htake, hdrop, bytesToNat_encodeLength]

/--
  RLP Byte-String Encoding Injectivity:
  Distinct byte strings never collide under canonical RLP encoding.
-/
theorem rlpEncodeBytes_injective {a b : List UInt8}
    (ha : (encodeLength a.length).length ≤ 8)
    (hb : (encodeLength b.length).length ≤ 8)
    (heq : rlpEncodeBytes a = rlpEncodeBytes b) : a = b := by
  have h1 := rlpDecodeBytes_rlpEncodeBytes a ha
  have h2 := rlpDecodeBytes_rlpEncodeBytes b hb
  rw [heq] at h1
  rw [h1] at h2
  exact Option.some.inj h2

end VoltaireFormal
