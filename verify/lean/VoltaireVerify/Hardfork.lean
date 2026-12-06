/-
  VoltaireVerify.Hardfork — the 21-fork total order, rank/name bijection, alias resolution and
  protocol feature-gate monotonicity.

  Models:
    * `packages/voltaire-zig/src/primitives/Hardfork/hardfork.zig::Hardfork` (enum order = `toInt`),
      `Hardfork.isAtLeast`, `Hardfork.isBefore`, `Hardfork.isAfter`, `Hardfork.toString`,
      `Hardfork.fromString` (restricted to lowercase input without the `<`/`>`/`>=` comparison
      prefixes; the Zig parser is additionally case-insensitive), `hasEIP1559`, `hasEIP3855`,
      `hasEIP4844`, `hasEIP1153`, `isPostMerge`.
    * `packages/voltaire-ts/src/primitives/Hardfork/{fromString,toString,isAtLeast,isBefore}.js`.
-/

namespace VoltaireVerify

/-! ## Ported: 21-fork total order and rank/name bijection -/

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

/-! ## Extensions -/

/-- `Hardfork.isAfter` (strict, `toInt() > target.toInt()`). -/
def Hardfork.isAfter (a b : Hardfork) : Bool := decide (a.toNat > b.toNat)

/-- EIP-1153 transient storage gate (`hardfork.zig::hasEIP1153`, Cancun). -/
def Hardfork.hasEIP1153 (h : Hardfork) : Bool := h.isAtLeast .cancun

/-- The fork ranks are exactly `0..20`: every rank below 21 names a fork. -/
theorem hardfork_fromNat_total (n : Nat) (hn : n < 21) : ∃ h, Hardfork.fromNat? n = some h := by
  match n, hn with
  | 0, _ | 1, _ | 2, _ | 3, _ | 4, _ | 5, _ | 6, _ | 7, _ | 8, _ | 9, _
  | 10, _ | 11, _ | 12, _ | 13, _ | 14, _ | 15, _ | 16, _ | 17, _ | 18, _ | 19, _
  | 20, _ => exact ⟨_, rfl⟩
  | _ + 21, h => exact absurd h (by omega)

theorem hardfork_fromNat_total_witness : ∃ h, Hardfork.fromNat? 20 = some h :=
  hardfork_fromNat_total 20 (by decide)

/-- The 4 accepted aliases of `Hardfork.fromString`. -/
def Hardfork.aliases : List String := ["constantinoplefix", "paris", "glamsterdam", "hegota"]

/-- Parser soundness: every accepted string is either the canonical name of the fork it maps to
    or one of the 4 documented aliases (no other spelling is silently accepted). -/
theorem hardfork_parseLower_sound (s : String) (h : Hardfork)
    (hp : Hardfork.parseLower? s = some h) :
    s = h.canonicalName ∨ s ∈ Hardfork.aliases := by
  unfold Hardfork.parseLower? at hp
  split at hp <;> first
    | (cases hp; exact Or.inl rfl)
    | (cases hp; exact Or.inr (by simp [Hardfork.aliases]))
    | exact absurd hp (by simp)

theorem hardfork_parseLower_sound_witness :
    "paris" = Hardfork.merge.canonicalName ∨ "paris" ∈ Hardfork.aliases :=
  hardfork_parseLower_sound "paris" .merge rfl

/-- Canonical names and aliases never collide: no alias is the canonical name of any fork. -/
theorem hardfork_alias_not_canonical (h : Hardfork) : h.canonicalName ∉ Hardfork.aliases := by
  cases h <;> simp [Hardfork.canonicalName, Hardfork.aliases]

theorem hardfork_isAfter_iff_lt (a b : Hardfork) : a.isAfter b = true ↔ Hardfork.lt b a := by
  simp [Hardfork.isAfter, Hardfork.lt]

theorem hardfork_isAfter_asymm (a b : Hardfork) (h : a.isAfter b = true) : b.isAfter a = false := by
  simp only [Hardfork.isAfter, decide_eq_true_eq, decide_eq_false_iff_not] at h ⊢
  omega

theorem hardfork_isAfter_asymm_witness : Hardfork.london.isAfter .berlin = true ∧
    Hardfork.berlin.isAfter .london = false :=
  ⟨rfl, hardfork_isAfter_asymm .london .berlin rfl⟩

/-- Exactly one of `isBefore`, equality, `isAfter` holds (Zig `compare` sign agreement). -/
theorem hardfork_before_eq_after_exclusive (a b : Hardfork) :
    (a.isBefore b = true ∧ a ≠ b ∧ a.isAfter b = false) ∨
    (a.isBefore b = false ∧ a = b ∧ a.isAfter b = false) ∨
    (a.isBefore b = false ∧ a ≠ b ∧ a.isAfter b = true) := by
  rcases hardfork_trichotomy a b with h | h | h
  · refine Or.inl ⟨?_, ?_, ?_⟩
    · simpa [Hardfork.isBefore, Hardfork.lt] using h
    · intro he; subst he; unfold Hardfork.lt at h; omega
    · simp only [Hardfork.isAfter, decide_eq_false_iff_not]; unfold Hardfork.lt at h; omega
  · subst h
    refine Or.inr (Or.inl ⟨?_, rfl, ?_⟩) <;> simp [Hardfork.isBefore, Hardfork.isAfter]
  · refine Or.inr (Or.inr ⟨?_, ?_, ?_⟩)
    · simp only [Hardfork.isBefore, decide_eq_false_iff_not]; unfold Hardfork.lt at h; omega
    · intro he; subst he; unfold Hardfork.lt at h; omega
    · simpa [Hardfork.isAfter, Hardfork.lt] using h

/-- Feature inclusion chain: blobs (Cancun) ⇒ PUSH0 (Shanghai) ⇒ post-merge ⇒ EIP-1559 (London). -/
theorem hardfork_feature_chain (h : Hardfork) :
    (h.hasEIP4844 = true → h.hasEIP3855 = true) ∧
    (h.hasEIP3855 = true → h.isPostMerge = true) ∧
    (h.isPostMerge = true → h.hasEIP1559 = true) ∧
    (h.hasEIP1153 = h.hasEIP4844) := by
  cases h <;> decide

/-- Gate thresholds are exact: each feature first activates at its named fork. -/
theorem hardfork_gate_thresholds :
    Hardfork.berlin.hasEIP1559 = false ∧ Hardfork.london.hasEIP1559 = true ∧
    Hardfork.grayGlacier.isPostMerge = false ∧ Hardfork.merge.isPostMerge = true ∧
    Hardfork.merge.hasEIP3855 = false ∧ Hardfork.shanghai.hasEIP3855 = true ∧
    Hardfork.shanghai.hasEIP4844 = false ∧ Hardfork.cancun.hasEIP4844 = true ∧
    Hardfork.shanghai.hasEIP1153 = false ∧ Hardfork.cancun.hasEIP1153 = true := by
  decide

/-- Non-vacuity witnesses for the ported hypothesis-carrying theorems. -/
theorem hardfork_nat_right_inv_witness : Hardfork.cancun.toNat = 16 :=
  hardfork_nat_right_inv 16 .cancun rfl

theorem hardfork_nat_out_of_range_witness : Hardfork.fromNat? 21 = Option.none :=
  hardfork_nat_out_of_range 21 (by decide)

theorem hardfork_toNat_injective_witness : Hardfork.cancun = Hardfork.cancun :=
  hardfork_toNat_injective (a := .cancun) (b := .cancun) rfl

theorem hardfork_canonicalName_injective_witness : Hardfork.osaka = Hardfork.osaka :=
  hardfork_canonicalName_injective (a := .osaka) (b := .osaka) rfl

theorem hardfork_le_antisymm_witness : Hardfork.prague = Hardfork.prague :=
  hardfork_le_antisymm (a := .prague) (b := .prague) (Nat.le_refl _) (Nat.le_refl _)

theorem hardfork_le_trans_witness : Hardfork.le .frontier .bogota :=
  hardfork_le_trans (b := .london) (show Hardfork.frontier.toNat ≤ Hardfork.london.toNat by decide)
    (show Hardfork.london.toNat ≤ Hardfork.bogota.toNat by decide)

theorem isAtLeast_monotone_witness : Hardfork.bogota.isAtLeast .cancun = true :=
  isAtLeast_monotone .cancun .prague .bogota
    (show Hardfork.prague.toNat ≤ Hardfork.bogota.toNat by decide) rfl

end VoltaireVerify
