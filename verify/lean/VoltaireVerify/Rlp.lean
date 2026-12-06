import VoltaireVerify.Bytes

/-
  VoltaireVerify.Rlp — full recursive RLP (Yellow Paper Appendix B): encoder, canonical
  decoder, and the bijection between well-sized items and accepted byte strings.

  Models (production code):
    * `packages/voltaire-zig/src/primitives/Rlp/Rlp.zig::encodeBytes` and
      `packages/voltaire-ts/src/primitives/Rlp/encodeBytes.js::encodeBytes`
      → `rlpEncodeBytes`.
    * `packages/voltaire-zig/src/primitives/Rlp/Rlp.zig::encode` (list branch: header
      `0xc0 + len` / `0xf7 + len(len)` followed by the concatenated child encodings) and
      `packages/voltaire-ts/src/primitives/Rlp/{encode,encodeList}.js` → `rlpListPrefix`,
      `Rlp.encode`, `Rlp.encodePayload`.
    * `packages/voltaire-zig/src/primitives/Rlp/Rlp.zig::encodeLength` → `encodeLength`
      (in `VoltaireVerify.Bytes`).
    * `packages/voltaire-zig/src/primitives/Rlp/Rlp.zig::decode` with `stream = false`
      (and its worker `_decode`, plus `readLongLength`) and
      `packages/voltaire-ts/src/primitives/Rlp/{decode,getRlpItemLength,isCanonical}.js`
      → `decodeHeader` (one `_decode` prefix dispatch), `splitShort` / `splitLong`
      (short / long length forms), `decodeItem` / `decodeItems` (`_decode` and its
      `while (remaining.len > 0)` list-payload loop), `Rlp.decode` (top level, rejects a
      non-empty remainder: `RlpError.InvalidRemainder`).

  Rejection rules mirrored from `_decode`: empty input (`InputTooShort`), truncated payload
  or length field (`InputTooShort`), `0x81 xx` with `xx < 0x80` (`NonCanonicalSize`),
  length-of-length starting with `0x00` (`LeadingZeros`), long form for a length `< 56`
  (`NonCanonicalSize`), list payloads that do not split exactly into items (the child
  `_decode` runs on the payload slice only), and trailing bytes (`InvalidRemainder`).

  Abstractions:
    * `MAX_RLP_DEPTH = 32` (`RecursionDepthExceeded`) is NOT modelled: `Rlp.decode` accepts
      canonical encodings of any nesting depth. Production rejects nesting ≥ 32.
    * Lengths are unbounded naturals. `readLongLength(usize, ..)` on a 64-bit `usize` always
      succeeds for the ≤ 8 length bytes RLP allows, which `bytesToNat` models exactly; on a
      32-bit target a length ≥ 2^32 fails there with `InputTooShort`, which the model also
      rejects because such a payload cannot be present in the input.
    * Allocation failure (`OutOfMemory`) is not modelled.
    * `decodeItem` takes structural fuel so that concrete vectors reduce by `rfl`/`decide`;
      `Rlp.decode` supplies `2 * input.length`, and `decode_fuel_adequate` proves the fuel
      never changes the answer.
    * `rlpDecodeBytes` is the legacy byte-string-only decoder ported unchanged from
      `formal/VoltaireFormal.lean` (it is NOT canonical-only); `Rlp.decode` is the model of
      production decoding.
-/

namespace VoltaireVerify

/-- An RLP item: a byte string or a list of items (`Rlp.zig::Data`, TS `BrandedRlp`). -/
inductive RlpItem where
  | bytes (b : List UInt8)
  | list (xs : List RlpItem)
  deriving Repr

mutual
/-- Structural decision procedure for equality of items (the derive handler rejects nested types). -/
def RlpItem.decEq : (a b : RlpItem) → Decidable (a = b)
  | .bytes x, .bytes y =>
    if h : x = y then isTrue (congrArg RlpItem.bytes h)
    else isFalse (fun e => h (RlpItem.bytes.inj e))
  | .list xs, .list ys =>
    match RlpItem.decEqList xs ys with
    | isTrue h => isTrue (congrArg RlpItem.list h)
    | isFalse h => isFalse (fun e => h (RlpItem.list.inj e))
  | .bytes _, .list _ => isFalse (fun e => by cases e)
  | .list _, .bytes _ => isFalse (fun e => by cases e)
/-- Equality of item lists, mutually with `RlpItem.decEq`. -/
def RlpItem.decEqList : (a b : List RlpItem) → Decidable (a = b)
  | [], [] => isTrue rfl
  | x :: xs, y :: ys =>
    match RlpItem.decEq x y, RlpItem.decEqList xs ys with
    | isTrue h1, isTrue h2 => isTrue (by subst h1; subst h2; rfl)
    | isFalse h1, _ => isFalse (fun e => h1 (List.cons.inj e).1)
    | _, isFalse h2 => isFalse (fun e => h2 (List.cons.inj e).2)
  | [], _ :: _ => isFalse (fun e => by cases e)
  | _ :: _, [] => isFalse (fun e => by cases e)
end

instance : DecidableEq RlpItem := RlpItem.decEq

/-- `true` for list items (`Rlp.zig::isList`). -/
def RlpItem.isList : RlpItem → Bool
  | .bytes _ => false
  | .list _ => true

namespace Rlp

/-! ## Ported from `formal/VoltaireFormal.lean` Section 3 (names kept) -/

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

/-- Canonical RLP byte-string encoder (`Rlp.zig::encodeBytes`, `Rlp/encodeBytes.js`). -/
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

/-- Canonical RLP list header (`Rlp.zig::encode` list branch, `Rlp/encodeList.js`). -/
def rlpListPrefix (payloadLen : Nat) : List UInt8 :=
  if payloadLen ≤ 55 then
    [UInt8.ofNat (0xc0 + payloadLen)]
  else
    let lenBytes := encodeLength payloadLen
    UInt8.ofNat (0xf7 + lenBytes.length) :: lenBytes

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

/-- Legacy byte-string decoder ported unchanged (inverse of `rlpEncodeBytes`; NOT canonical-only:
    see `Rlp.decode` for the production model). -/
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

/-- RLP byte-string encoding injectivity: distinct byte strings never collide. -/
theorem rlpEncodeBytes_injective {a b : List UInt8}
    (ha : (encodeLength a.length).length ≤ 8)
    (hb : (encodeLength b.length).length ≤ 8)
    (heq : rlpEncodeBytes a = rlpEncodeBytes b) : a = b := by
  have h1 := rlpDecodeBytes_rlpEncodeBytes a ha
  have h2 := rlpDecodeBytes_rlpEncodeBytes b hb
  rw [heq] at h1
  rw [h1] at h2
  exact Option.some.inj h2

/-! ## Recursive encoder (`Rlp.zig::encode`) -/

mutual
/-- `Rlp.zig::encode`: byte strings via `encodeBytes`, lists as header ++ child encodings. -/
def encode : RlpItem → List UInt8
  | .bytes b => rlpEncodeBytes b
  | .list xs =>
    let payload := encodePayload xs
    rlpListPrefix payload.length ++ payload
/-- Concatenated child encodings of a list (the `encoded_items` loop of `Rlp.zig::encode`). -/
def encodePayload : List RlpItem → List UInt8
  | [] => []
  | x :: xs => encode x ++ encodePayload xs
end

mutual
/-- Every byte string and every list payload is shorter than `2^64` (`usize` lengths; the
    length-of-length then fits the 8 slots `0xb8..0xbf` / `0xf8..0xff`). -/
def WellSized : RlpItem → Prop
  | .bytes b => b.length < 2 ^ 64
  | .list xs => (encodePayload xs).length < 2 ^ 64 ∧ WellSizedList xs
/-- `WellSized` for every element of a list. -/
def WellSizedList : List RlpItem → Prop
  | [] => True
  | x :: xs => WellSized x ∧ WellSizedList xs
end

/-! ## Canonical decoder (`Rlp.zig::_decode`, `decode(.., stream = false)`) -/

/-- Short form: `len` payload bytes must be present (`input.len - 1 < length` → `InputTooShort`). -/
def splitShort (len : Nat) (tl : List UInt8) : Option (List UInt8 × List UInt8) :=
  if tl.length < len then none else some (tl.take len, tl.drop len)

/-- Long form with `ll` length bytes: present, no leading `0x00` (`LeadingZeros`), value `≥ 56`
    (`NonCanonicalSize`), payload present (`InputTooShort`). -/
def splitLong (ll : Nat) (tl : List UInt8) : Option (List UInt8 × List UInt8) :=
  if tl.length < ll then none
  else if (tl.take ll).head? = some 0 then none
  else if bytesToNat (tl.take ll) < 56 then none
  else if (tl.drop ll).length < bytesToNat (tl.take ll) then none
  else some ((tl.drop ll).take (bytesToNat (tl.take ll)),
    (tl.drop ll).drop (bytesToNat (tl.take ll)))

/-- A single byte `< 0x80` wrapped as `0x81 xx` (`NonCanonicalSize`). -/
def isWrappedSingle : List UInt8 → Bool
  | [] => false
  | [c] => decide (c.toNat < 0x80)
  | _ :: _ :: _ => false

/-- One `_decode` prefix dispatch: `(isList, payload, remainder)`. -/
def decodeHeader : List UInt8 → Option (Bool × List UInt8 × List UInt8)
  | [] => none
  | p :: tl =>
    if p.toNat < 0x80 then some (false, [p], tl)
    else if p.toNat ≤ 0xb7 then
      match splitShort (p.toNat - 0x80) tl with
      | none => none
      | some (pl, r) => if isWrappedSingle pl then none else some (false, pl, r)
    else if p.toNat ≤ 0xbf then
      match splitLong (p.toNat - 0xb7) tl with
      | none => none
      | some (pl, r) => some (false, pl, r)
    else if p.toNat ≤ 0xf7 then
      match splitShort (p.toNat - 0xc0) tl with
      | none => none
      | some (pl, r) => some (true, pl, r)
    else
      match splitLong (p.toNat - 0xf7) tl with
      | none => none
      | some (pl, r) => some (true, pl, r)

mutual
/-- Streaming item decoder (`Rlp.zig::_decode`): item and remainder. `fuel` bounds the work. -/
def decodeItem : Nat → List UInt8 → Option (RlpItem × List UInt8)
  | 0, _ => none
  | f + 1, bs =>
    match decodeHeader bs with
    | some (false, pl, r) => some (.bytes pl, r)
    | some (true, pl, r) =>
      match decodeItems f pl with
      | some xs => some (.list xs, r)
      | none => none
    | none => none
/-- List payload loop (`while (remaining.len > 0) _decode(remaining)`): must split exactly. -/
def decodeItems : Nat → List UInt8 → Option (List RlpItem)
  | _, [] => some []
  | 0, _ :: _ => none
  | f + 1, b :: bs =>
    match decodeItem f (b :: bs) with
    | some (x, r) =>
      match decodeItems f r with
      | some xs => some (x :: xs)
      | none => none
    | none => none
end

/-- `Rlp.zig::decode(alloc, input, false)` minus `MAX_RLP_DEPTH`: total, full consumption,
    canonical encodings only. -/
def decode (bs : List UInt8) : Option RlpItem :=
  match decodeItem (2 * bs.length) bs with
  | some (x, []) => some x
  | _ => none

/-! ## Encoder shape lemmas -/

theorem encode_bytes (b : List UInt8) : encode (.bytes b) = rlpEncodeBytes b := by
  simp only [encode]

/-- The list payload is exactly the concatenation of the child encodings. -/
theorem encodePayload_eq_flatten (xs : List RlpItem) :
    encodePayload xs = (xs.map encode).flatten := by
  induction xs with
  | nil => simp only [encodePayload, List.map_nil, List.flatten_nil]
  | cons x xs ih => simp only [encodePayload, ih, List.map_cons, List.flatten_cons]

/-- `encode` of a list is its header followed by the concatenated child encodings. -/
theorem encode_list_eq_prefix_flatten (xs : List RlpItem) :
    encode (.list xs) =
      rlpListPrefix ((xs.map encode).flatten.length) ++ (xs.map encode).flatten := by
  simp only [encode, encodePayload_eq_flatten]

theorem encodePayload_append (xs ys : List RlpItem) :
    encodePayload (xs ++ ys) = encodePayload xs ++ encodePayload ys := by
  simp only [encodePayload_eq_flatten, List.map_append, List.flatten_append]

theorem rlpEncodeBytes_length_pos (b : List UInt8) : 0 < (rlpEncodeBytes b).length := by
  unfold rlpEncodeBytes
  split
  · split <;> simp
  · split <;> simp

theorem rlpListPrefix_length_pos (n : Nat) : 0 < (rlpListPrefix n).length := by
  unfold rlpListPrefix
  split <;> simp

/-- Every encoding is non-empty (so every item consumes at least one byte). -/
theorem encode_length_pos (x : RlpItem) : 0 < (encode x).length := by
  cases x with
  | bytes b => simp only [encode]; exact rlpEncodeBytes_length_pos b
  | list xs =>
    simp only [encode, List.length_append]
    have := rlpListPrefix_length_pos (encodePayload xs).length
    omega

theorem isWrappedSingle_true {pl : List UInt8} (h : isWrappedSingle pl = true) :
    ∃ c, pl = [c] ∧ c.toNat < 0x80 := by
  cases pl with
  | nil => simp [isWrappedSingle] at h
  | cons c t =>
    cases t with
    | nil => exact ⟨c, rfl, by simpa [isWrappedSingle] using h⟩
    | cons d e => simp [isWrappedSingle] at h

/-- Short string form: `0x80 + len` header, for every short string except a bare byte `< 0x80`. -/
theorem rlpEncodeBytes_short (b : List UInt8) (hlen : b.length ≤ 55)
    (hw : isWrappedSingle b = false) :
    rlpEncodeBytes b = UInt8.ofNat (0x80 + b.length) :: b := by
  match b, hlen, hw with
  | [], _, _ => rfl
  | [c], _, hw =>
    have hc : ¬ c.toNat < 0x80 := by simpa [isWrappedSingle] using hw
    unfold rlpEncodeBytes
    simp only [hc, ↓reduceIte, List.length_singleton]
    rfl
  | c :: d :: e, hlen, _ =>
    unfold rlpEncodeBytes
    simp only [hlen, ↓reduceIte]

/-- Long string form: `0xb7 + len(len)` header, big-endian length, payload. -/
theorem rlpEncodeBytes_long (b : List UInt8) (h : 56 ≤ b.length) :
    rlpEncodeBytes b =
      UInt8.ofNat (0xb7 + (encodeLength b.length).length) :: (encodeLength b.length ++ b) := by
  match b, h with
  | [], h => simp at h
  | [_], h => simp at h
  | c :: d :: e, h =>
    have hle : ¬ (c :: d :: e).length ≤ 55 := by omega
    unfold rlpEncodeBytes
    simp only [hle, ↓reduceIte]

theorem rlpListPrefix_short (n : Nat) (h : n ≤ 55) :
    rlpListPrefix n = [UInt8.ofNat (0xc0 + n)] := by
  simp only [rlpListPrefix, h, ↓reduceIte]

theorem rlpListPrefix_long (n : Nat) (h : 55 < n) :
    rlpListPrefix n = UInt8.ofNat (0xf7 + (encodeLength n).length) :: encodeLength n := by
  have h' : ¬ n ≤ 55 := by omega
  simp only [rlpListPrefix, h', ↓reduceIte]

/-! ## Length-field lemmas -/

/-- A non-empty big-endian field without a leading zero is exactly the minimal encoding of its
    value: the decoder's `LeadingZeros` check is what makes the length field unique. -/
theorem encodeLength_bytesToNat (lb : List UInt8) (hne : lb ≠ []) (hh : lb.head? ≠ some 0) :
    encodeLength (bytesToNat lb) = lb := by
  cases lb with
  | nil => exact absurd rfl hne
  | cons h t =>
    have hh0 : h ≠ 0 := fun e => hh (by subst e; rfl)
    have hpos : 1 ≤ h.toNat := by
      rcases Nat.eq_zero_or_pos h.toNat with h0 | h0
      · exact absurd (UInt8.toNat.inj (by simp [h0])) hh0
      · exact h0
    have hlow : 256 ^ t.length ≤ bytesToNat (h :: t) := by
      show 256 ^ t.length ≤ bytesToNat t + h.toNat * 256 ^ t.length
      exact Nat.le_trans (Nat.le_mul_of_pos_left _ hpos) (Nat.le_add_left _ _)
    have hup : bytesToNat (h :: t) < 256 ^ (h :: t).length := bytesToNat_lt _
    have hlen_le : (encodeLength (bytesToNat (h :: t))).length ≤ (h :: t).length :=
      encodeLength_length_le _ _ hup
    have hval_lt : bytesToNat (h :: t) < 256 ^ (encodeLength (bytesToNat (h :: t))).length := by
      have := bytesToNat_lt (encodeLength (bytesToNat (h :: t)))
      rw [bytesToNat_encodeLength] at this
      exact this
    have hlen : (encodeLength (bytesToNat (h :: t))).length = (h :: t).length := by
      apply Nat.le_antisymm hlen_le
      rcases Nat.lt_or_ge (encodeLength (bytesToNat (h :: t))).length (h :: t).length with
        hlt | hge
      · exfalso
        have hle : (encodeLength (bytesToNat (h :: t))).length ≤ t.length := by
          simp only [List.length_cons] at hlt
          omega
        have hpow := Nat.pow_le_pow_right (show 256 > 0 by decide) hle
        exact Nat.lt_irrefl _ (Nat.lt_of_lt_of_le hval_lt (Nat.le_trans hpow hlow))
      · exact hge
    exact bytesToNat_injective_of_length_eq hlen (bytesToNat_encodeLength _)

theorem splitShort_append (p rest : List UInt8) :
    splitShort p.length (p ++ rest) = some (p, rest) := by
  have h : ¬ (p ++ rest).length < p.length := by rw [List.length_append]; omega
  simp only [splitShort, h, ↓reduceIte, take_append_exact p rest p.length rfl,
    drop_append_exact p rest p.length rfl]

theorem splitShort_sound {n : Nat} {tl pl r : List UInt8} (h : splitShort n tl = some (pl, r)) :
    pl.length = n ∧ tl = pl ++ r := by
  unfold splitShort at h
  by_cases hl : tl.length < n
  · simp [hl] at h
  · simp only [hl, ↓reduceIte, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨hpl, hr⟩ := h
    subst hpl
    subst hr
    exact ⟨by rw [List.length_take]; omega, (List.take_append_drop n tl).symm⟩

theorem splitLong_append (p rest : List UInt8) (h56 : 56 ≤ p.length) :
    splitLong (encodeLength p.length).length (encodeLength p.length ++ (p ++ rest)) =
      some (p, rest) := by
  have hhead : ¬ (encodeLength p.length).head? = some 0 :=
    encodeLength_no_leading_zero _ (by omega)
  have h1 : ¬ (encodeLength p.length ++ (p ++ rest)).length < (encodeLength p.length).length := by
    rw [List.length_append]; omega
  have htake : (encodeLength p.length ++ (p ++ rest)).take (encodeLength p.length).length =
      encodeLength p.length := take_append_exact _ _ _ rfl
  have hdrop : (encodeLength p.length ++ (p ++ rest)).drop (encodeLength p.length).length =
      p ++ rest := drop_append_exact _ _ _ rfl
  have h3 : ¬ p.length < 56 := by omega
  have h4 : ¬ (p ++ rest).length < p.length := by rw [List.length_append]; omega
  simp only [splitLong, h1, ↓reduceIte, htake, hdrop, hhead, bytesToNat_encodeLength, h3, h4,
    take_append_exact p rest p.length rfl, drop_append_exact p rest p.length rfl]

theorem splitLong_sound {ll : Nat} {tl pl r : List UInt8} (h : splitLong ll tl = some (pl, r)) :
    56 ≤ pl.length ∧ (encodeLength pl.length).length = ll ∧
      tl = encodeLength pl.length ++ (pl ++ r) ∧ pl.length < 256 ^ ll := by
  unfold splitLong at h
  by_cases h1 : tl.length < ll
  · simp [h1] at h
  simp only [h1, ↓reduceIte] at h
  by_cases h2 : (tl.take ll).head? = some 0
  · simp [h2] at h
  simp only [h2, ↓reduceIte] at h
  by_cases h3 : bytesToNat (tl.take ll) < 56
  · simp [h3] at h
  simp only [h3, ↓reduceIte] at h
  by_cases h4 : (tl.drop ll).length < bytesToNat (tl.take ll)
  · simp only [h4, ↓reduceIte] at h <;> simp at h
  simp only [h4, ↓reduceIte, Option.some.injEq, Prod.mk.injEq] at h
  obtain ⟨hpl, hr⟩ := h
  subst hpl
  subst hr
  have hlenpl : ((tl.drop ll).take (bytesToNat (tl.take ll))).length = bytesToNat (tl.take ll) := by
    rw [List.length_take]; omega
  have hlb : (tl.take ll).length = ll := by rw [List.length_take]; omega
  have hne : tl.take ll ≠ [] := by
    intro e
    rw [e] at h3
    exact h3 (by decide)
  have henc : encodeLength (bytesToNat (tl.take ll)) = tl.take ll :=
    encodeLength_bytesToNat _ hne h2
  rw [hlenpl, henc]
  refine ⟨by omega, hlb, ?_, ?_⟩
  · rw [List.take_append_drop]
    exact (List.take_append_drop ll tl).symm
  · have := bytesToNat_lt (tl.take ll)
    rw [hlb] at this
    exact this

/-- A long-form length field with value `< 56` is rejected (`NonCanonicalSize`). -/
theorem splitLong_short_len (ll : Nat) (tl : List UInt8) (h : bytesToNat (tl.take ll) < 56) :
    splitLong ll tl = none := by
  unfold splitLong
  by_cases h1 : tl.length < ll
  · simp only [h1, ↓reduceIte]
  · by_cases h2 : (tl.take ll).head? = some 0
    · simp only [h1, h2, ↓reduceIte]
    · simp only [h1, h2, h, ↓reduceIte]

/-- A long-form length field starting with `0x00` is rejected (`LeadingZeros`). -/
theorem splitLong_leading_zero (ll : Nat) (tl : List UInt8) (h : (tl.take ll).head? = some 0) :
    splitLong ll tl = none := by
  unfold splitLong
  by_cases h1 : tl.length < ll
  · simp only [h1, ↓reduceIte]
  · simp only [h1, h, ↓reduceIte]

/-! ## Header completeness and soundness -/

theorem decodeHeader_encodeBytes (b rest : List UInt8) (hw : b.length < 2 ^ 64) :
    decodeHeader (rlpEncodeBytes b ++ rest) = some (false, b, rest) := by
  cases hws : isWrappedSingle b with
  | true =>
    obtain ⟨c, rfl, hc⟩ := isWrappedSingle_true hws
    have he : rlpEncodeBytes [c] = [c] := by
      unfold rlpEncodeBytes
      simp only [hc, ↓reduceIte]
    rw [he]
    simp only [List.cons_append, List.nil_append, decodeHeader, hc, ↓reduceIte]
  | false =>
    by_cases hle : b.length ≤ 55
    · rw [rlpEncodeBytes_short b hle hws]
      have hp : (UInt8.ofNat (0x80 + b.length)).toNat = 0x80 + b.length :=
        uint8_toNat_ofNat_lt _ (by omega)
      have h0 : ¬ (0x80 + b.length < 0x80) := by omega
      have h1 : 0x80 + b.length ≤ 0xb7 := by omega
      have hs : 0x80 + b.length - 0x80 = b.length := by omega
      simp only [List.cons_append, decodeHeader, hp, h0, h1, ↓reduceIte, hs, splitShort_append,
        hws, Bool.false_eq_true]
    · have h56 : 56 ≤ b.length := by omega
      rw [rlpEncodeBytes_long b h56]
      obtain ⟨hll1, hll8⟩ := encodeLength_u64_bounds b.length (by omega) hw
      have hp : (UInt8.ofNat (0xb7 + (encodeLength b.length).length)).toNat =
          0xb7 + (encodeLength b.length).length := uint8_toNat_ofNat_lt _ (by omega)
      have h0 : ¬ (0xb7 + (encodeLength b.length).length < 0x80) := by omega
      have h1 : ¬ (0xb7 + (encodeLength b.length).length ≤ 0xb7) := by omega
      have h2 : 0xb7 + (encodeLength b.length).length ≤ 0xbf := by omega
      have hs : 0xb7 + (encodeLength b.length).length - 0xb7 = (encodeLength b.length).length := by
        omega
      simp only [List.cons_append, List.append_assoc, decodeHeader, hp, h0, h1, h2, ↓reduceIte, hs,
        splitLong_append b rest h56]

theorem decodeHeader_listPrefix (p rest : List UInt8) (hw : p.length < 2 ^ 64) :
    decodeHeader (rlpListPrefix p.length ++ (p ++ rest)) = some (true, p, rest) := by
  by_cases hle : p.length ≤ 55
  · rw [rlpListPrefix_short _ hle]
    have hp : (UInt8.ofNat (0xc0 + p.length)).toNat = 0xc0 + p.length :=
      uint8_toNat_ofNat_lt _ (by omega)
    have h0 : ¬ (0xc0 + p.length < 0x80) := by omega
    have h1 : ¬ (0xc0 + p.length ≤ 0xb7) := by omega
    have h2 : ¬ (0xc0 + p.length ≤ 0xbf) := by omega
    have h3 : 0xc0 + p.length ≤ 0xf7 := by omega
    have hs : 0xc0 + p.length - 0xc0 = p.length := by omega
    simp only [List.cons_append, List.nil_append, decodeHeader, hp, h0, h1, h2, h3, ↓reduceIte,
      hs, splitShort_append]
  · have h56 : 56 ≤ p.length := by omega
    rw [rlpListPrefix_long _ (by omega)]
    obtain ⟨hll1, hll8⟩ := encodeLength_u64_bounds p.length (by omega) hw
    have hp : (UInt8.ofNat (0xf7 + (encodeLength p.length).length)).toNat =
        0xf7 + (encodeLength p.length).length := uint8_toNat_ofNat_lt _ (by omega)
    have h0 : ¬ (0xf7 + (encodeLength p.length).length < 0x80) := by omega
    have h1 : ¬ (0xf7 + (encodeLength p.length).length ≤ 0xb7) := by omega
    have h2 : ¬ (0xf7 + (encodeLength p.length).length ≤ 0xbf) := by omega
    have h3 : ¬ (0xf7 + (encodeLength p.length).length ≤ 0xf7) := by omega
    have hs : 0xf7 + (encodeLength p.length).length - 0xf7 = (encodeLength p.length).length := by
      omega
    simp only [List.cons_append, decodeHeader, hp, h0, h1, h2, h3, ↓reduceIte, hs,
      splitLong_append p rest h56]

/-- Header soundness: an accepted header is exactly the canonical header of its payload, and the
    payload length fits 64 bits. -/
theorem decodeHeader_sound {bs pl r : List UInt8} {k : Bool}
    (h : decodeHeader bs = some (k, pl, r)) :
    pl.length < 2 ^ 64 ∧
      bs = (if k then rlpListPrefix pl.length ++ pl else rlpEncodeBytes pl) ++ r := by
  cases bs with
  | nil => simp [decodeHeader] at h
  | cons p tl =>
    have hp256 : p.toNat < 256 := p.toNat_lt
    have h264 : (256 : Nat) ^ 8 = 2 ^ 64 := by decide
    simp only [decodeHeader] at h
    by_cases h0 : p.toNat < 0x80
    · simp only [h0, ↓reduceIte, Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨hk, hpl, hr⟩ := h
      subst hk
      subst hpl
      subst hr
      have he : rlpEncodeBytes [p] = [p] := by
        unfold rlpEncodeBytes
        simp only [h0, ↓reduceIte]
      refine ⟨by simp, ?_⟩
      simp only [Bool.false_eq_true, ↓reduceIte, he, List.cons_append, List.nil_append]
    simp only [h0, ↓reduceIte] at h
    by_cases h1 : p.toNat ≤ 0xb7
    · simp only [h1, ↓reduceIte] at h
      cases hs : splitShort (p.toNat - 0x80) tl with
      | none => simp [hs] at h
      | some q =>
        obtain ⟨pl', r'⟩ := q
        obtain ⟨hlen, htl⟩ := splitShort_sound hs
        simp only [hs] at h
        cases hws : isWrappedSingle pl' with
        | true => simp [hws] at h
        | false =>
          simp only [hws, Bool.false_eq_true, ↓reduceIte, Option.some.injEq,
            Prod.mk.injEq] at h
          obtain ⟨hk, hpl, hr⟩ := h
          subst hk
          subst hpl
          subst hr
          refine ⟨by omega, ?_⟩
          rw [rlpEncodeBytes_short pl' (by omega) hws, hlen, htl]
          have e : 0x80 + (p.toNat - 0x80) = p.toNat := by omega
          simp only [Bool.false_eq_true, ↓reduceIte, e, uint8_ofNat_toNat, List.cons_append]
    simp only [h1, ↓reduceIte] at h
    by_cases h2 : p.toNat ≤ 0xbf
    · simp only [h2, ↓reduceIte] at h
      cases hs : splitLong (p.toNat - 0xb7) tl with
      | none => simp [hs] at h
      | some q =>
        obtain ⟨pl', r'⟩ := q
        obtain ⟨h56, hll, htl, hlt⟩ := splitLong_sound hs
        simp only [hs, Option.some.injEq, Prod.mk.injEq] at h
        obtain ⟨hk, hpl, hr⟩ := h
        subst hk
        subst hpl
        subst hr
        refine ⟨?_, ?_⟩
        · rw [← h264]
          exact Nat.lt_of_lt_of_le hlt (Nat.pow_le_pow_right (by decide) (by omega))
        · rw [rlpEncodeBytes_long pl' h56, hll, htl]
          have e : 0xb7 + (p.toNat - 0xb7) = p.toNat := by omega
          simp only [Bool.false_eq_true, ↓reduceIte, e, uint8_ofNat_toNat, List.cons_append,
            List.append_assoc]
    simp only [h2, ↓reduceIte] at h
    by_cases h3 : p.toNat ≤ 0xf7
    · simp only [h3, ↓reduceIte] at h
      cases hs : splitShort (p.toNat - 0xc0) tl with
      | none => simp [hs] at h
      | some q =>
        obtain ⟨pl', r'⟩ := q
        obtain ⟨hlen, htl⟩ := splitShort_sound hs
        simp only [hs, Option.some.injEq, Prod.mk.injEq] at h
        obtain ⟨hk, hpl, hr⟩ := h
        subst hk
        subst hpl
        subst hr
        refine ⟨by omega, ?_⟩
        rw [rlpListPrefix_short pl'.length (by omega), hlen, htl]
        have e : 0xc0 + (p.toNat - 0xc0) = p.toNat := by omega
        simp only [↓reduceIte, e, uint8_ofNat_toNat, List.cons_append, List.nil_append]
    simp only [h3, ↓reduceIte] at h
    cases hs : splitLong (p.toNat - 0xf7) tl with
    | none => simp [hs] at h
    | some q =>
      obtain ⟨pl', r'⟩ := q
      obtain ⟨h56, hll, htl, hlt⟩ := splitLong_sound hs
      simp only [hs, Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨hk, hpl, hr⟩ := h
      subst hk
      subst hpl
      subst hr
      refine ⟨?_, ?_⟩
      · rw [← h264]
        exact Nat.lt_of_lt_of_le hlt (Nat.pow_le_pow_right (by decide) (by omega))
      · rw [rlpListPrefix_long pl'.length (by omega), hll, htl]
        have e : 0xf7 + (p.toNat - 0xf7) = p.toNat := by omega
        simp only [↓reduceIte, e, uint8_ofNat_toNat, List.cons_append, List.append_assoc]

/-! ## Stream lemmas: soundness and completeness of the fuelled decoder -/

/-- Decoder soundness (by induction on fuel): whatever `decodeItem` / `decodeItems` accept is
    the canonical encoding of a well-sized item (resp. item list) followed by the remainder. -/
theorem decode_sound_aux (f : Nat) :
    (∀ bs x r, decodeItem f bs = some (x, r) → bs = encode x ++ r ∧ WellSized x) ∧
    (∀ bs xs, decodeItems f bs = some xs → bs = encodePayload xs ∧ WellSizedList xs) := by
  induction f with
  | zero =>
    refine ⟨fun bs x r h => by simp [decodeItem] at h, fun bs xs h => ?_⟩
    cases bs with
    | nil =>
      simp only [decodeItems, Option.some.injEq] at h
      subst h
      exact ⟨rfl, trivial⟩
    | cons b bs => simp [decodeItems] at h
  | succ f ih =>
    refine ⟨fun bs x r h => ?_, fun bs xs h => ?_⟩
    · cases hh : decodeHeader bs with
      | none => simp [decodeItem, hh] at h
      | some t =>
        obtain ⟨k, pl, r'⟩ := t
        obtain ⟨hlen, hbs⟩ := decodeHeader_sound hh
        cases k with
        | false =>
          simp only [decodeItem, hh, Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨hx, hr⟩ := h
          subst hx
          subst hr
          refine ⟨?_, ?_⟩
          · simp only [hbs, Bool.false_eq_true, ↓reduceIte, encode]
          · simp only [WellSized]
            exact hlen
        | true =>
          cases hd : decodeItems f pl with
          | none => simp [decodeItem, hh, hd] at h
          | some xs =>
            simp only [decodeItem, hh, hd, Option.some.injEq, Prod.mk.injEq] at h
            obtain ⟨hx, hr⟩ := h
            subst hx
            subst hr
            obtain ⟨hpl, hws⟩ := ih.2 pl xs hd
            subst hpl
            refine ⟨?_, ?_⟩
            · simp only [hbs, ↓reduceIte, encode]
            · simp only [WellSized]
              exact ⟨hlen, hws⟩
    · cases bs with
      | nil =>
        simp only [decodeItems, Option.some.injEq] at h
        subst h
        exact ⟨rfl, trivial⟩
      | cons b bs =>
        cases hi : decodeItem f (b :: bs) with
        | none => simp [decodeItems, hi] at h
        | some q =>
          obtain ⟨x, r⟩ := q
          cases hd : decodeItems f r with
          | none => simp [decodeItems, hi, hd] at h
          | some xs' =>
            simp only [decodeItems, hi, hd, Option.some.injEq] at h
            subst h
            obtain ⟨hb, hwx⟩ := ih.1 _ x r hi
            obtain ⟨hr, hwxs⟩ := ih.2 r xs' hd
            refine ⟨?_, ?_⟩
            · rw [hb, hr]
              simp only [encodePayload]
            · simp only [WellSizedList]
              exact ⟨hwx, hwxs⟩

/-- Decoder completeness (by induction on fuel): with fuel `≥ 2 * |encode x|` the decoder
    reads back exactly `x` and leaves `rest` untouched. -/
theorem decode_encode_aux (f : Nat) :
    (∀ x rest, WellSized x → 2 * (encode x).length ≤ f →
      decodeItem f (encode x ++ rest) = some (x, rest)) ∧
    (∀ xs, WellSizedList xs → 2 * (encodePayload xs).length + 1 ≤ f →
      decodeItems f (encodePayload xs) = some xs) := by
  induction f with
  | zero =>
    refine ⟨fun x _ _ hf => ?_, fun _ _ hf => by omega⟩
    have := encode_length_pos x
    omega
  | succ f ih =>
    refine ⟨fun x rest hw hf => ?_, fun xs hw hf => ?_⟩
    · cases x with
      | bytes b =>
        simp only [WellSized] at hw
        simp only [encode, decodeItem, decodeHeader_encodeBytes b rest hw]
      | list xs =>
        simp only [WellSized] at hw
        obtain ⟨hwp, hws⟩ := hw
        have hpre := rlpListPrefix_length_pos (encodePayload xs).length
        have hlen : (encode (.list xs)).length =
            (rlpListPrefix (encodePayload xs).length).length + (encodePayload xs).length := by
          simp only [encode, List.length_append]
        have hrec := ih.2 xs hws (by omega)
        simp only [encode, List.append_assoc, decodeItem,
          decodeHeader_listPrefix _ rest hwp, hrec]
    · cases xs with
      | nil => simp only [encodePayload, decodeItems]
      | cons x xs =>
        simp only [WellSizedList] at hw
        obtain ⟨hwx, hws⟩ := hw
        have hx := encode_length_pos x
        have hl : (encodePayload (x :: xs)).length =
            (encode x).length + (encodePayload xs).length := by
          simp only [encodePayload, List.length_append]
        obtain ⟨b, bs, hb⟩ : ∃ b bs, encode x ++ encodePayload xs = b :: bs := by
          cases he : encode x with
          | nil =>
            rw [he] at hx
            simp at hx
          | cons b bs => exact ⟨b, bs ++ encodePayload xs, rfl⟩
        have h1 := ih.1 x (encodePayload xs) hwx (by omega)
        have h2 := ih.2 xs hws (by omega)
        simp only [encodePayload]
        rw [hb]
        simp only [decodeItems]
        rw [← hb, h1]
        simp only [h2]

/-- Stream roundtrip: decoding `encode x ++ rest` yields `x` and exactly `rest` (prefix-freeness). -/
theorem decodeItem_encode (x : RlpItem) (rest : List UInt8) (f : Nat) (hw : WellSized x)
    (hf : 2 * (encode x).length ≤ f) :
    decodeItem f (encode x ++ rest) = some (x, rest) :=
  (decode_encode_aux f).1 x rest hw hf

/-! ## Main theorems: roundtrip, canonicality, injectivity -/

/-- Roundtrip: every well-sized item (any nesting) decodes back from its encoding. -/
theorem decode_encode (x : RlpItem) (hw : WellSized x) : decode (encode x) = some x := by
  have h := decodeItem_encode x [] (2 * (encode x).length) hw (Nat.le_refl _)
  rw [List.append_nil] at h
  simp only [decode, h]

/-- Decoder soundness: the decoder accepts ONLY canonical encodings of well-sized items. -/
theorem decode_sound {bs : List UInt8} {x : RlpItem} (h : decode bs = some x) :
    encode x = bs ∧ WellSized x := by
  cases hd : decodeItem (2 * bs.length) bs with
  | none => simp [decode, hd] at h
  | some q =>
    obtain ⟨y, r⟩ := q
    cases r with
    | cons c t => simp [decode, hd] at h
    | nil =>
      simp only [decode, hd, Option.some.injEq] at h
      subst h
      obtain ⟨hb, hw⟩ := (decode_sound_aux _).1 bs y [] hd
      exact ⟨by rw [hb, List.append_nil], hw⟩

/-- Canonicality: `decode bs = some x → encode x = bs`. -/
theorem encode_decode {bs : List UInt8} {x : RlpItem} (h : decode bs = some x) :
    encode x = bs :=
  (decode_sound h).1

theorem decode_wellSized {bs : List UInt8} {x : RlpItem} (h : decode bs = some x) :
    WellSized x :=
  (decode_sound h).2

/-- Bijection: `decode` is exactly the inverse of `encode` on well-sized items. -/
theorem decode_eq_some_iff (bs : List UInt8) (x : RlpItem) :
    decode bs = some x ↔ WellSized x ∧ encode x = bs := by
  constructor
  · intro h
    exact ⟨decode_wellSized h, encode_decode h⟩
  · rintro ⟨hw, rfl⟩
    exact decode_encode x hw

/-- Rejection is complete: `decode` fails exactly on byte strings outside the encoder's image. -/
theorem decode_eq_none_iff (bs : List UInt8) :
    decode bs = none ↔ ∀ x, WellSized x → encode x ≠ bs := by
  constructor
  · intro h x hw he
    rw [← he, decode_encode x hw] at h
    simp at h
  · intro h
    cases hd : decode bs with
    | none => rfl
    | some x =>
      obtain ⟨he, hw⟩ := decode_sound hd
      exact absurd he (h x hw)

/-- Injectivity of the full recursive encoder on well-sized items. -/
theorem encode_injective {x y : RlpItem} (hx : WellSized x) (hy : WellSized y)
    (h : encode x = encode y) : x = y := by
  have h1 := decode_encode x hx
  rw [h, decode_encode y hy] at h1
  exact (Option.some.inj h1).symm

/-- Prefix-freeness: an encoding followed by arbitrary bytes determines both parts. -/
theorem encode_prefix_free {x y : RlpItem} {r r' : List UInt8} (hx : WellSized x)
    (hy : WellSized y) (h : encode x ++ r = encode y ++ r') : x = y ∧ r = r' := by
  have h1 := decodeItem_encode x r (2 * (encode x).length + 2 * (encode y).length) hx (by omega)
  have h2 := decodeItem_encode y r' (2 * (encode x).length + 2 * (encode y).length) hy (by omega)
  rw [h, h2] at h1
  simp only [Option.some.injEq, Prod.mk.injEq] at h1
  exact ⟨h1.1.symm, h1.2.symm⟩

/-- The fuel `2 * input.length` never decides the answer: `decode` succeeds iff some fuel
    decodes the whole input. -/
theorem decode_fuel_adequate (bs : List UInt8) (x : RlpItem) :
    decode bs = some x ↔ ∃ f, decodeItem f bs = some (x, []) := by
  constructor
  · intro h
    obtain ⟨he, hw⟩ := decode_sound h
    refine ⟨2 * bs.length, ?_⟩
    have := decodeItem_encode x [] (2 * bs.length) hw (by rw [he]; exact Nat.le_refl _)
    rw [List.append_nil, he] at this
    exact this
  · rintro ⟨f, hf⟩
    obtain ⟨hb, hw⟩ := (decode_sound_aux f).1 bs x [] hf
    rw [hb, List.append_nil]
    exact decode_encode x hw

/-! ## Rejection theorems (canonical-only decoding) -/

theorem decode_nil : decode [] = none := rfl

/-- Trailing bytes after a complete item are rejected (`InvalidRemainder`). -/
theorem decode_append_ne_nil {bs t : List UInt8} {x : RlpItem} (h : decode bs = some x)
    (ht : t ≠ []) : decode (bs ++ t) = none := by
  obtain ⟨he, hw⟩ := decode_sound h
  subst he
  have h1 := decodeItem_encode x t (2 * (encode x ++ t).length) hw
    (by rw [List.length_append]; omega)
  cases t with
  | nil => exact absurd rfl ht
  | cons c t' => simp only [decode, h1]

/-- Every strict prefix of an accepted input is rejected (`InputTooShort`). -/
theorem decode_take_lt {bs : List UInt8} {x : RlpItem} {k : Nat} (h : decode bs = some x)
    (hk : k < bs.length) : decode (bs.take k) = none := by
  cases hd : decode (bs.take k) with
  | none => rfl
  | some y =>
    have hne : bs.drop k ≠ [] := by
      intro e
      have := congrArg List.length e
      rw [List.length_drop, List.length_nil] at this
      omega
    have := decode_append_ne_nil hd hne
    rw [List.take_append_drop, h] at this
    simp at this

theorem decode_of_decodeHeader_none (bs : List UInt8) (h : decodeHeader bs = none) :
    decode bs = none := by
  cases bs with
  | nil => rfl
  | cons b t =>
    have hf : 2 * (b :: t).length = (2 * t.length + 1) + 1 := by
      simp only [List.length_cons]
      omega
    simp only [decode, hf, decodeItem, h]

/-- `0x81 xx` with `xx < 0x80` is rejected (`NonCanonicalSize`), whatever follows. -/
theorem decode_wrapped_single_rejected (c : UInt8) (t : List UInt8) (hc : c.toNat < 0x80) :
    decode (0x81 :: c :: t) = none := by
  apply decode_of_decodeHeader_none
  have hs : splitShort ((0x81 : UInt8).toNat - 0x80) (c :: t) = some ([c], t) :=
    splitShort_append [c] t
  have hw : isWrappedSingle [c] = true := by simp only [isWrappedSingle, hc, decide_true]
  have h0 : ¬ ((0x81 : UInt8).toNat < 0x80) := by decide
  have h1 : (0x81 : UInt8).toNat ≤ 0xb7 := by decide
  simp only [decodeHeader, h0, h1, ↓reduceIte, hs, hw]

/-- Long string form (`0xb8..0xbf`) whose length value is `< 56` is rejected (`NonCanonicalSize`). -/
theorem decode_long_string_short_length_rejected (p : UInt8) (tl : List UInt8)
    (h1 : 0xb7 < p.toNat) (h2 : p.toNat ≤ 0xbf)
    (h : bytesToNat (tl.take (p.toNat - 0xb7)) < 56) : decode (p :: tl) = none := by
  apply decode_of_decodeHeader_none
  have h0 : ¬ p.toNat < 0x80 := by omega
  have h1' : ¬ p.toNat ≤ 0xb7 := by omega
  simp only [decodeHeader, h0, h1', h2, ↓reduceIte, splitLong_short_len _ _ h]

/-- Long list form (`0xf8..0xff`) whose length value is `< 56` is rejected (`NonCanonicalSize`). -/
theorem decode_long_list_short_length_rejected (p : UInt8) (tl : List UInt8)
    (h1 : 0xf7 < p.toNat) (h : bytesToNat (tl.take (p.toNat - 0xf7)) < 56) :
    decode (p :: tl) = none := by
  apply decode_of_decodeHeader_none
  have h0 : ¬ p.toNat < 0x80 := by omega
  have h1' : ¬ p.toNat ≤ 0xb7 := by omega
  have h2 : ¬ p.toNat ≤ 0xbf := by omega
  have h3 : ¬ p.toNat ≤ 0xf7 := by omega
  simp only [decodeHeader, h0, h1', h2, h3, ↓reduceIte, splitLong_short_len _ _ h]

theorem take_zero_cons_head (k : Nat) (tl : List UInt8) (hk : 1 ≤ k) :
    (((0 : UInt8) :: tl).take k).head? = some 0 := by
  obtain ⟨k', rfl⟩ : ∃ k', k = k' + 1 := ⟨k - 1, by omega⟩
  simp

/-- Long string form with a leading `0x00` length byte is rejected (`LeadingZeros`). -/
theorem decode_long_string_leading_zero_rejected (p : UInt8) (tl : List UInt8)
    (h1 : 0xb7 < p.toNat) (h2 : p.toNat ≤ 0xbf) : decode (p :: 0 :: tl) = none := by
  apply decode_of_decodeHeader_none
  have h0 : ¬ p.toNat < 0x80 := by omega
  have h1' : ¬ p.toNat ≤ 0xb7 := by omega
  simp only [decodeHeader, h0, h1', h2, ↓reduceIte,
    splitLong_leading_zero _ _ (take_zero_cons_head (p.toNat - 0xb7) tl (by omega))]

/-- Long list form with a leading `0x00` length byte is rejected (`LeadingZeros`). -/
theorem decode_long_list_leading_zero_rejected (p : UInt8) (tl : List UInt8)
    (h1 : 0xf7 < p.toNat) : decode (p :: 0 :: tl) = none := by
  apply decode_of_decodeHeader_none
  have h0 : ¬ p.toNat < 0x80 := by omega
  have h1' : ¬ p.toNat ≤ 0xb7 := by omega
  have h2 : ¬ p.toNat ≤ 0xbf := by omega
  have h3 : ¬ p.toNat ≤ 0xf7 := by omega
  simp only [decodeHeader, h0, h1', h2, h3, ↓reduceIte,
    splitLong_leading_zero _ _ (take_zero_cons_head (p.toNat - 0xf7) tl (by omega))]

/-! ## Length, boundary and first-byte facts -/

/-- A single byte `< 0x80` is its own encoding. -/
theorem encode_single_byte (c : UInt8) (h : c.toNat < 0x80) : encode (.bytes [c]) = [c] := by
  simp only [encode]
  unfold rlpEncodeBytes
  simp only [h, ↓reduceIte]

/-- A single byte `≥ 0x80` is wrapped as `0x81 c`. -/
theorem encode_single_byte_high (c : UInt8) (h : 0x80 ≤ c.toNat) :
    encode (.bytes [c]) = [0x81, c] := by
  have h' : ¬ c.toNat < 0x80 := by omega
  simp only [encode]
  unfold rlpEncodeBytes
  simp only [h', ↓reduceIte]

/-- Short strings: header `0x80 + len`, total length `len + 1`. -/
theorem encode_bytes_short_form (b : List UInt8) (hlen : b.length ≤ 55)
    (hw : isWrappedSingle b = false) :
    encode (.bytes b) = UInt8.ofNat (0x80 + b.length) :: b ∧
      (encode (.bytes b)).length = b.length + 1 := by
  rw [encode_bytes, rlpEncodeBytes_short b hlen hw]
  exact ⟨rfl, rfl⟩

/-- Long strings: header `0xb7 + len(len)`, 1..8 length bytes, total `1 + len(len) + len`. -/
theorem encode_bytes_long_form (b : List UInt8) (h56 : 56 ≤ b.length) (hw : b.length < 2 ^ 64) :
    encode (.bytes b) =
        UInt8.ofNat (0xb7 + (encodeLength b.length).length) :: (encodeLength b.length ++ b) ∧
      (encode (.bytes b)).length = 1 + (encodeLength b.length).length + b.length ∧
      1 ≤ (encodeLength b.length).length ∧ (encodeLength b.length).length ≤ 8 := by
  rw [encode_bytes, rlpEncodeBytes_long b h56]
  obtain ⟨h1, h8⟩ := encodeLength_u64_bounds b.length (by omega) hw
  refine ⟨rfl, ?_, h1, h8⟩
  simp only [List.length_cons, List.length_append]
  omega

/-- Short lists: header `0xc0 + payloadLen`, total length `payloadLen + 1`. -/
theorem encode_list_short_form (xs : List RlpItem) (h : (encodePayload xs).length ≤ 55) :
    encode (.list xs) = UInt8.ofNat (0xc0 + (encodePayload xs).length) :: encodePayload xs ∧
      (encode (.list xs)).length = (encodePayload xs).length + 1 := by
  simp only [encode, rlpListPrefix_short _ h, List.cons_append, List.nil_append, List.length_cons,
    and_self]

/-- Long lists: header `0xf7 + len(len)`, 1..8 length bytes, total `1 + len(len) + payloadLen`. -/
theorem encode_list_long_form (xs : List RlpItem) (h56 : 56 ≤ (encodePayload xs).length)
    (hw : (encodePayload xs).length < 2 ^ 64) :
    encode (.list xs) =
        UInt8.ofNat (0xf7 + (encodeLength (encodePayload xs).length).length) ::
          (encodeLength (encodePayload xs).length ++ encodePayload xs) ∧
      (encode (.list xs)).length =
        1 + (encodeLength (encodePayload xs).length).length + (encodePayload xs).length ∧
      1 ≤ (encodeLength (encodePayload xs).length).length ∧
      (encodeLength (encodePayload xs).length).length ≤ 8 := by
  obtain ⟨h1, h8⟩ := encodeLength_u64_bounds (encodePayload xs).length (by omega) hw
  refine ⟨?_, ?_, h1, h8⟩
  · simp only [encode, rlpListPrefix_long (encodePayload xs).length (by omega), List.cons_append]
  · simp only [encode, rlpListPrefix_long (encodePayload xs).length (by omega), List.cons_append,
      List.length_cons, List.length_append]
    omega

/-- Boundary: a 55-byte string is the last short form (`0xb7`). -/
theorem encode_bytes_boundary_55 (b : List UInt8) (h : b.length = 55) :
    encode (.bytes b) = 0xb7 :: b := by
  have hw : isWrappedSingle b = false := by
    match b, h with
    | _ :: _ :: _, _ => rfl
  rw [(encode_bytes_short_form b (by omega) hw).1, h]
  rfl

/-- Boundary: a 56-byte string is the first long form (`0xb8 0x38`). -/
theorem encode_bytes_boundary_56 (b : List UInt8) (h : b.length = 56) :
    encode (.bytes b) = 0xb8 :: 0x38 :: b := by
  rw [encode_bytes, rlpEncodeBytes_long b (by omega), h]
  rfl

/-- Boundary: a 55-byte list payload is the last short list form (`0xf7`). -/
theorem encode_list_boundary_55 (xs : List RlpItem) (h : (encodePayload xs).length = 55) :
    encode (.list xs) = 0xf7 :: encodePayload xs := by
  rw [(encode_list_short_form xs (by omega)).1, h]
  rfl

/-- Boundary: a 56-byte list payload is the first long list form (`0xf8 0x38`). -/
theorem encode_list_boundary_56 (xs : List RlpItem) (h : (encodePayload xs).length = 56) :
    encode (.list xs) = 0xf8 :: 0x38 :: encodePayload xs := by
  simp only [encode, h]
  rfl

/-- The first byte of a byte-string encoding is a string tag (`0x00..0xbf`). -/
theorem encode_bytes_classify (b : List UInt8) (hw : b.length < 2 ^ 64) :
    match (encode (.bytes b)).head? with
    | some p =>
      classifyRlpPrefix p = .singleByte ∨
      classifyRlpPrefix p = .shortString ∨
      classifyRlpPrefix p = .longString
    | Option.none => False := by
  rw [encode_bytes]
  exact rlp_bytes_prefix_disjoint_from_list b
    (encodeLength_length_le 8 _ (by rw [show (256 : Nat) ^ 8 = 2 ^ 64 by decide]; exact hw))

/-- The first byte of a list encoding is a list tag (`0xc0..0xff`). -/
theorem encode_list_classify (xs : List RlpItem) (hw : (encodePayload xs).length < 2 ^ 64) :
    match (encode (.list xs)).head? with
    | some p => classifyRlpPrefix p = .shortList ∨ classifyRlpPrefix p = .longList
    | Option.none => False := by
  have hb := rlp_list_prefix_classified_as_list (encodePayload xs).length
    (encodeLength_length_le 8 _ (by rw [show (256 : Nat) ^ 8 = 2 ^ 64 by decide]; exact hw))
  have hne := rlpListPrefix_length_pos (encodePayload xs).length
  simp only [encode]
  cases hp : rlpListPrefix (encodePayload xs).length with
  | nil => rw [hp] at hne; simp at hne
  | cons q qs =>
    rw [hp] at hb
    simpa using hb

/-- The first byte alone tells lists from byte strings: it is `≥ 0xc0` iff the item is a list. -/
theorem encode_head_isList (x : RlpItem) (hw : WellSized x) :
    ∃ p tl, encode x = p :: tl ∧ (0xc0 ≤ p.toNat ↔ x.isList = true) := by
  cases x with
  | bytes b =>
    simp only [WellSized] at hw
    cases hws : isWrappedSingle b with
    | true =>
      obtain ⟨c, rfl, hc⟩ := isWrappedSingle_true hws
      refine ⟨c, [], encode_single_byte c hc, ?_⟩
      simp only [RlpItem.isList, Bool.false_eq_true, iff_false]
      omega
    | false =>
      by_cases hle : b.length ≤ 55
      · refine ⟨_, b, (encode_bytes_short_form b hle hws).1, ?_⟩
        rw [uint8_toNat_ofNat_lt _ (by omega)]
        simp only [RlpItem.isList, Bool.false_eq_true, iff_false]
        omega
      · obtain ⟨he, _, h1, h8⟩ := encode_bytes_long_form b (by omega) hw
        refine ⟨_, _, he, ?_⟩
        rw [uint8_toNat_ofNat_lt _ (by omega)]
        simp only [RlpItem.isList, Bool.false_eq_true, iff_false]
        omega
  | list xs =>
    simp only [WellSized] at hw
    obtain ⟨hwp, _⟩ := hw
    by_cases hle : (encodePayload xs).length ≤ 55
    · refine ⟨_, _, (encode_list_short_form xs hle).1, ?_⟩
      rw [uint8_toNat_ofNat_lt _ (by omega)]
      simp only [RlpItem.isList, iff_true]
      omega
    · obtain ⟨he, _, h1, h8⟩ := encode_list_long_form xs (by omega) hwp
      refine ⟨_, _, he, ?_⟩
      rw [uint8_toNat_ofNat_lt _ (by omega)]
      simp only [RlpItem.isList, iff_true]
      omega

/-! ## Concrete regression vectors (Yellow Paper Appendix B and rejection cases) -/

theorem vector_dog :
    encode (.bytes [0x64, 0x6f, 0x67]) = [0x83, 0x64, 0x6f, 0x67] ∧
      decode [0x83, 0x64, 0x6f, 0x67] = some (.bytes [0x64, 0x6f, 0x67]) := ⟨rfl, rfl⟩

theorem vector_cat_dog :
    encode (.list [.bytes [0x63, 0x61, 0x74], .bytes [0x64, 0x6f, 0x67]]) =
        [0xc8, 0x83, 0x63, 0x61, 0x74, 0x83, 0x64, 0x6f, 0x67] ∧
      decode [0xc8, 0x83, 0x63, 0x61, 0x74, 0x83, 0x64, 0x6f, 0x67] =
        some (.list [.bytes [0x63, 0x61, 0x74], .bytes [0x64, 0x6f, 0x67]]) := ⟨rfl, rfl⟩

theorem vector_empty_list : encode (.list []) = [0xc0] ∧ decode [0xc0] = some (.list []) :=
  ⟨rfl, rfl⟩

theorem vector_empty_string : encode (.bytes []) = [0x80] ∧ decode [0x80] = some (.bytes []) :=
  ⟨rfl, rfl⟩

theorem vector_zero_byte : encode (.bytes [0x00]) = [0x00] ∧ decode [0x00] = some (.bytes [0x00]) :=
  ⟨rfl, rfl⟩

theorem vector_integer_1024 :
    encode (.bytes [0x04, 0x00]) = [0x82, 0x04, 0x00] ∧
      decode [0x82, 0x04, 0x00] = some (.bytes [0x04, 0x00]) := ⟨rfl, rfl⟩

/-- Set-theoretic representation of three: `[ [], [[]], [ [], [[]] ] ]`. -/
theorem vector_set_theoretic_three :
    encode (.list [.list [], .list [.list []], .list [.list [], .list [.list []]]]) =
        [0xc7, 0xc0, 0xc1, 0xc0, 0xc3, 0xc0, 0xc1, 0xc0] ∧
      decode [0xc7, 0xc0, 0xc1, 0xc0, 0xc3, 0xc0, 0xc1, 0xc0] =
        some (.list [.list [], .list [.list []], .list [.list [], .list [.list []]]]) :=
  ⟨rfl, rfl⟩

/-- 56-byte string: first long form (`b8 38 ..`), decoded back. -/
theorem vector_long_string_56 :
    encode (.bytes (List.replicate 56 0x61)) = 0xb8 :: 0x38 :: List.replicate 56 0x61 ∧
      decode (0xb8 :: 0x38 :: List.replicate 56 0x61) = some (.bytes (List.replicate 56 0x61)) :=
  ⟨rfl, rfl⟩

theorem reject_wrapped_zero : decode [0x81, 0x00] = none := rfl

theorem reject_wrapped_7f : decode [0x81, 0x7f] = none := rfl

theorem accept_wrapped_80 : decode [0x81, 0x80] = some (.bytes [0x80]) := rfl

theorem reject_long_form_for_short : decode [0xb8, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05] = none :=
  rfl

theorem reject_leading_zero_length :
    decode (0xb9 :: 0x00 :: 0x38 :: List.replicate 56 0x00) = none := rfl

theorem reject_leading_zero_list_length :
    decode (0xf9 :: 0x00 :: 0x38 :: List.replicate 56 0xc0) = none := rfl

theorem reject_long_list_for_short : decode [0xf8, 0x01, 0xc0] = none := rfl

theorem reject_trailing_byte : decode [0x83, 0x64, 0x6f, 0x67, 0x00] = none := rfl

theorem reject_truncated : decode [0x83, 0x64, 0x6f] = none := rfl

theorem reject_truncated_long_length : decode [0xb9, 0x01] = none := rfl

/-- A child item may not run past its list payload even if the bytes exist after it. -/
theorem reject_child_overruns_payload : decode [0xc1, 0x82, 0x01, 0x02] = none := rfl

/-- A list payload that is not a whole number of items is rejected. -/
theorem reject_list_payload_partial_item : decode [0xc2, 0x80, 0x81] = none := rfl

/-! ## Non-vacuity witnesses (every hypothesis instantiated with concrete values) -/

theorem rlp_bytes_prefix_disjoint_from_list_witness :
    match (rlpEncodeBytes [0x64, 0x6f, 0x67]).head? with
    | some p =>
      classifyRlpPrefix p = .singleByte ∨
      classifyRlpPrefix p = .shortString ∨
      classifyRlpPrefix p = .longString
    | Option.none => False :=
  rlp_bytes_prefix_disjoint_from_list [0x64, 0x6f, 0x67] (by decide)

theorem rlp_list_prefix_classified_as_list_witness :
    match (rlpListPrefix 60).head? with
    | some p => classifyRlpPrefix p = .shortList ∨ classifyRlpPrefix p = .longList
    | Option.none => False :=
  rlp_list_prefix_classified_as_list 60 (by decide)

theorem rlpDecodeBytes_rlpEncodeBytes_witness :
    rlpDecodeBytes (rlpEncodeBytes (List.replicate 60 0x61)) = some (List.replicate 60 0x61) :=
  rlpDecodeBytes_rlpEncodeBytes _ (by decide)

theorem rlpEncodeBytes_injective_witness :
    ([0x64, 0x6f, 0x67] : List UInt8) = [0x64, 0x6f, 0x67] :=
  rlpEncodeBytes_injective (by decide) (by decide) rfl

theorem isWrappedSingle_true_witness : ∃ c, [(0x05 : UInt8)] = [c] ∧ c.toNat < 0x80 :=
  isWrappedSingle_true (pl := [0x05]) rfl

theorem rlpEncodeBytes_short_witness :
    rlpEncodeBytes [0x80] = UInt8.ofNat (0x80 + 1) :: [0x80] :=
  rlpEncodeBytes_short [0x80] (by decide) rfl

theorem rlpEncodeBytes_long_witness :
    rlpEncodeBytes (List.replicate 56 0) =
      UInt8.ofNat (0xb7 + (encodeLength 56).length) :: (encodeLength 56 ++ List.replicate 56 0) :=
  rlpEncodeBytes_long _ (by decide)

theorem rlpListPrefix_short_witness : rlpListPrefix 3 = [UInt8.ofNat (0xc0 + 3)] :=
  rlpListPrefix_short 3 (by decide)

theorem rlpListPrefix_long_witness :
    rlpListPrefix 56 = UInt8.ofNat (0xf7 + (encodeLength 56).length) :: encodeLength 56 :=
  rlpListPrefix_long 56 (by decide)

theorem encodeLength_bytesToNat_witness : encodeLength (bytesToNat [0x01, 0x00]) = [0x01, 0x00] :=
  encodeLength_bytesToNat [0x01, 0x00] (by decide) (by decide)

theorem splitShort_sound_witness :
    [(0x01 : UInt8)].length = 1 ∧ ([0x01, 0x02] : List UInt8) = [0x01] ++ [0x02] :=
  splitShort_sound (n := 1) (tl := [0x01, 0x02]) rfl

theorem splitLong_append_witness :
    splitLong (encodeLength 56).length (encodeLength 56 ++ (List.replicate 56 0 ++ [0x01])) =
      some (List.replicate 56 0, [0x01]) :=
  splitLong_append (List.replicate 56 0) [0x01] (by decide)

theorem splitLong_sound_witness :
    56 ≤ (List.replicate 56 (0 : UInt8)).length ∧
      (encodeLength (List.replicate 56 (0 : UInt8)).length).length = 1 ∧
      (0x38 :: List.replicate 56 0 : List UInt8) =
        encodeLength (List.replicate 56 (0 : UInt8)).length ++ (List.replicate 56 0 ++ []) ∧
      (List.replicate 56 (0 : UInt8)).length < 256 ^ 1 :=
  splitLong_sound (ll := 1) (tl := 0x38 :: List.replicate 56 0) rfl

theorem splitLong_short_len_witness : splitLong 1 [0x05, 0x01, 0x02, 0x03, 0x04, 0x05] = none :=
  splitLong_short_len 1 _ (by decide)

theorem splitLong_leading_zero_witness : splitLong 2 [0x00, 0x38] = none :=
  splitLong_leading_zero 2 _ rfl

theorem decodeHeader_encodeBytes_witness :
    decodeHeader (rlpEncodeBytes [0x64, 0x6f, 0x67] ++ [0xff]) =
      some (false, [0x64, 0x6f, 0x67], [0xff]) :=
  decodeHeader_encodeBytes _ _ (by decide)

theorem decodeHeader_listPrefix_witness :
    decodeHeader (rlpListPrefix [0xc0].length ++ ([0xc0] ++ [0xff])) =
      some (true, [0xc0], [0xff]) :=
  decodeHeader_listPrefix [0xc0] [0xff] (by decide)

theorem decodeHeader_sound_witness :
    [(0x64 : UInt8), 0x6f, 0x67].length < 2 ^ 64 ∧
      ([0x83, 0x64, 0x6f, 0x67] : List UInt8) =
        (if false then rlpListPrefix [(0x64 : UInt8), 0x6f, 0x67].length ++ [0x64, 0x6f, 0x67]
          else rlpEncodeBytes [0x64, 0x6f, 0x67]) ++ [] :=
  decodeHeader_sound (bs := [0x83, 0x64, 0x6f, 0x67]) rfl

theorem decode_sound_aux_witness :
    ([0xc1, 0x80] : List UInt8) = encode (.list [.bytes []]) ++ [] ∧ WellSized (.list [.bytes []]) :=
  (decode_sound_aux 4).1 [0xc1, 0x80] (.list [.bytes []]) [] rfl

theorem decode_encode_aux_witness :
    decodeItem 4 (encode (.list [.bytes []]) ++ [0x01]) = some (.list [.bytes []], [0x01]) :=
  (decode_encode_aux 4).1 _ _ (by simp only [WellSized, WellSizedList] <;> decide) (by decide)

theorem decodeItem_encode_witness :
    decodeItem 8 (encode (.bytes [0x64, 0x6f, 0x67]) ++ [0xc0]) =
      some (.bytes [0x64, 0x6f, 0x67], [0xc0]) :=
  decodeItem_encode _ _ 8 (by simp only [WellSized] <;> decide) (by decide)

theorem decode_encode_witness :
    decode (encode (.list [.list [], .bytes [0x80]])) = some (.list [.list [], .bytes [0x80]]) :=
  decode_encode _ (by simp only [WellSized, WellSizedList] <;> decide)

theorem decode_sound_witness :
    encode (.bytes [0x64, 0x6f, 0x67]) = [0x83, 0x64, 0x6f, 0x67] ∧
      WellSized (.bytes [0x64, 0x6f, 0x67]) :=
  decode_sound (bs := [0x83, 0x64, 0x6f, 0x67]) rfl

theorem encode_decode_witness : encode (.list []) = [0xc0] :=
  encode_decode (bs := [0xc0]) rfl

theorem decode_wellSized_witness : WellSized (.list []) :=
  decode_wellSized (bs := [0xc0]) rfl

theorem encode_injective_witness : RlpItem.list [.bytes []] = .list [.bytes []] :=
  encode_injective (by simp only [WellSized, WellSizedList] <;> decide)
    (by simp only [WellSized, WellSizedList] <;> decide) rfl

theorem encode_prefix_free_witness :
    RlpItem.bytes [0x01] = .bytes [0x01] ∧ ([0x02] : List UInt8) = [0x02] :=
  encode_prefix_free (r := [0x02]) (r' := [0x02])
    (by simp only [WellSized] <;> decide) (by simp only [WellSized] <;> decide) rfl

theorem decode_append_ne_nil_witness : decode ([0xc0] ++ [0x00]) = none :=
  decode_append_ne_nil (x := .list []) rfl (by decide)

theorem decode_take_lt_witness : decode ([0x83, 0x64, 0x6f, 0x67].take 3) = none :=
  decode_take_lt (x := .bytes [0x64, 0x6f, 0x67]) rfl (by decide)

theorem decode_of_decodeHeader_none_witness : decode [0xc1] = none :=
  decode_of_decodeHeader_none [0xc1] rfl

theorem decode_wrapped_single_rejected_witness : decode [0x81, 0x00, 0x01] = none :=
  decode_wrapped_single_rejected 0x00 [0x01] (by decide)

theorem decode_long_string_short_length_rejected_witness :
    decode [0xb8, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05] = none :=
  decode_long_string_short_length_rejected 0xb8 _ (by decide) (by decide) (by decide)

theorem decode_long_list_short_length_rejected_witness : decode [0xf8, 0x01, 0xc0] = none :=
  decode_long_list_short_length_rejected 0xf8 _ (by decide) (by decide)

theorem take_zero_cons_head_witness : (((0 : UInt8) :: [0x38]).take 2).head? = some 0 :=
  take_zero_cons_head 2 [0x38] (by decide)

theorem decode_long_string_leading_zero_rejected_witness : decode [0xb9, 0x00, 0x38] = none :=
  decode_long_string_leading_zero_rejected 0xb9 [0x38] (by decide) (by decide)

theorem decode_long_list_leading_zero_rejected_witness : decode [0xf9, 0x00, 0x38] = none :=
  decode_long_list_leading_zero_rejected 0xf9 [0x38] (by decide)

theorem encode_single_byte_witness : encode (.bytes [0x7f]) = [0x7f] :=
  encode_single_byte 0x7f (by decide)

theorem encode_single_byte_high_witness : encode (.bytes [0x80]) = [0x81, 0x80] :=
  encode_single_byte_high 0x80 (by decide)

theorem encode_bytes_short_form_witness :
    encode (.bytes [0x64, 0x6f, 0x67]) = UInt8.ofNat (0x80 + 3) :: [0x64, 0x6f, 0x67] ∧
      (encode (.bytes [0x64, 0x6f, 0x67])).length = 3 + 1 :=
  encode_bytes_short_form [0x64, 0x6f, 0x67] (by decide) rfl

theorem encode_bytes_long_form_witness :
    (encode (.bytes (List.replicate 300 0))).length =
      1 + (encodeLength (List.replicate 300 (0 : UInt8)).length).length +
        (List.replicate 300 (0 : UInt8)).length :=
  (encode_bytes_long_form (List.replicate 300 0) (by rw [List.length_replicate]; decide)
    (by rw [List.length_replicate]; decide)).2.1

theorem encode_list_short_form_witness :
    (encode (.list [.bytes [0x64, 0x6f, 0x67]])).length = 4 + 1 :=
  (encode_list_short_form [.bytes [0x64, 0x6f, 0x67]] (by decide)).2

theorem encode_list_long_form_witness :
    (encode (.list [.bytes (List.replicate 60 0x61)])).length = 1 + 1 + 62 := by
  have h := (encode_list_long_form [.bytes (List.replicate 60 0x61)] (by decide)
    (by decide)).2.1
  rw [h]
  decide

theorem encode_bytes_boundary_55_witness :
    encode (.bytes (List.replicate 55 0x61)) = 0xb7 :: List.replicate 55 0x61 :=
  encode_bytes_boundary_55 _ (by decide)

theorem encode_bytes_boundary_56_witness :
    encode (.bytes (List.replicate 56 0x61)) = 0xb8 :: 0x38 :: List.replicate 56 0x61 :=
  encode_bytes_boundary_56 _ (by decide)

theorem encode_list_boundary_55_witness :
    encode (.list [.bytes (List.replicate 54 0x61)]) =
      0xf7 :: encodePayload [.bytes (List.replicate 54 0x61)] :=
  encode_list_boundary_55 _ (by decide)

theorem encode_list_boundary_56_witness :
    encode (.list [.bytes (List.replicate 55 0x61)]) =
      0xf8 :: 0x38 :: encodePayload [.bytes (List.replicate 55 0x61)] :=
  encode_list_boundary_56 _ (by decide)

theorem encode_bytes_classify_witness :
    match (encode (.bytes [0x64, 0x6f, 0x67])).head? with
    | some p =>
      classifyRlpPrefix p = .singleByte ∨
      classifyRlpPrefix p = .shortString ∨
      classifyRlpPrefix p = .longString
    | Option.none => False :=
  encode_bytes_classify [0x64, 0x6f, 0x67] (by decide)

theorem encode_list_classify_witness :
    match (encode (.list [.list []])).head? with
    | some p => classifyRlpPrefix p = .shortList ∨ classifyRlpPrefix p = .longList
    | Option.none => False :=
  encode_list_classify [.list []] (by decide)

theorem encode_head_isList_witness :
    ∃ p tl, encode (.list [.list []]) = p :: tl ∧
      (0xc0 ≤ p.toNat ↔ (RlpItem.list [.list []]).isList = true) :=
  encode_head_isList _ (by simp only [WellSized, WellSizedList] <;> decide)

end Rlp

end VoltaireVerify
