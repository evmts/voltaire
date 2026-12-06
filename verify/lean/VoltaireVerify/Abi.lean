import VoltaireVerify.Bytes

/-!
# VoltaireVerify.Abi — Solidity ABI head/tail encoding of top-level tuples

Models (production code):
  * `packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig::encodeAbiParameters`
    (two-pass head/tail layout, offsets relative to the tuple start),
    `::abiWord` / `::encode_static_parameter` (uint256 big-endian word, address left-padded
    with 12 zero bytes, bool as a 0/1 word), `::encode_dynamic_parameter` + `::paddedSize`
    (length word ++ data right-padded to a 32-byte boundary).
  * `packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig::decodeAbiParameters`,
    `::decode_parameter`, `::decode_uint`, `::decode_address` (12 high bytes must be zero),
    `::decode_bool` (31 zero bytes then 0 or 1), `::decode_bytes_dynamic` / `::decode_string`
    (`Cursor.followOffset`: offset word relative to the tuple start, length word, then the
    padded payload must lie inside the data — `Cursor.readBytes(padded_length)`).
  * `packages/voltaire-ts/src/primitives/Abi/encodeParameters.js::encodeParameters`,
    `encodeValue.js::encodeValue` / `encodeUint256`, `isDynamicType.js::isDynamicType`,
    `staticSize.js::staticSize`, `decodeParameters.js::decodeParameters`,
    `decodeValue.js::decodeValue` / `decodeUint256`.
  * Section-2 ports from `formal/VoltaireFormal.lean`:
    `packages/voltaire-ts/src/standards/ERC165.ts::encodeSupportsInterface`,
    `packages/voltaire-ts/src/standards/ERC1155.ts::encodeSafeTransferFrom`,
    `packages/voltaire-ts/src/standards/ERC20.ts::decodeString`.

Abstractions (where the model is narrower than production):
  * Only the five elementary types `uint256 | address | bool | bytes | string`; no `intN`,
    `bytesN`, arrays, or nested tuples.
  * `string` is modelled as raw bytes: Zig `decode_string`'s UTF-8 validation and the TS
    `TextDecoder` step are not modelled.
  * Production length/offset words are written as `u64` into the low 8 bytes (Zig
    `safeIntCast(u64, ..)`); `u256Word` agrees with that for every value `< 2^64`.
  * Resource limits (`MAX_ABI_LENGTH`, `DecodeBudget`, `std.math.cast(usize, ..)`) are not
    modelled; the roundtrip theorems instead assume the encoding is shorter than `2^256`.
  * A production `Address` is a fixed `[20]u8`; the model stores a byte list and encodes its first
    20 bytes (`AbiValue.WellFormed` requires exactly 20).
  * Like Zig `decode_bytes_dynamic`, the decoder does not inspect the zero padding after a
    dynamic payload and ignores trailing bytes after the encoded tuple.
  * The constant-time `allBytes` comparison is modelled as plain list equality.
-/

namespace VoltaireVerify.Abi

/-! ## Section 2 port: ERC-165 / ERC-20 / ERC-1155 ABI word-padding invariants -/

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

/-- Word-aligned padded length for dynamic `bytes` / `string` ABI tails (Zig `paddedSize`). -/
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

/-! ## Generic list / arithmetic helpers -/

theorem two_pow_256_eq : (2 : Nat) ^ 256 = 256 ^ 32 := by decide

theorem lt_256_pow_32 {n : Nat} (h : n < 2 ^ 256) : n < 256 ^ 32 := by
  rw [← two_pow_256_eq]
  exact h

theorem lt_2_pow_256 {n : Nat} (h : n < 256 ^ 32) : n < 2 ^ 256 := by
  rw [two_pow_256_eq]
  exact h

theorem drop_drop_add {α : Type} (l : List α) (m n : Nat) :
    (l.drop m).drop n = l.drop (m + n) := by
  induction l generalizing m with
  | nil => simp
  | cons a t ih =>
    cases m with
    | zero => simp
    | succ m =>
      rw [List.drop_succ_cons, ih, Nat.add_right_comm, List.drop_succ_cons]

theorem take_add_split {α : Type} (l : List α) (m n : Nat) :
    l.take (m + n) = l.take m ++ (l.drop m).take n := by
  induction l generalizing m with
  | nil => simp
  | cons a t ih =>
    cases m with
    | zero => simp
    | succ m =>
      rw [Nat.add_right_comm, List.take_succ_cons, List.take_succ_cons, List.drop_succ_cons, ih,
        List.cons_append]

/-- Right padding of a dynamic payload is fewer than 32 bytes. -/
theorem paddedByteLen_sub_lt (n : Nat) : paddedByteLen n - n < 32 := by
  unfold paddedByteLen
  omega

theorem u256Word_zero_eq : u256Word 0 = List.replicate 32 0 := by decide

theorem u256Word_one_eq : u256Word 1 = List.replicate 31 0 ++ [1] := by decide

/-! ## ABI types, values and the head/tail encoder -/

/-- The elementary Solidity types of the model (Zig `AbiType` / TS `Parameter["type"]` subset). -/
inductive AbiType where
  | uint256
  | address
  | bool
  | bytes
  | string
  deriving DecidableEq, Repr

/-- ABI values (Zig `AbiValue` subset). `string` carries its UTF-8 bytes. -/
inductive AbiValue where
  | uint256 (n : Nat)
  | address (a : List UInt8)
  | bool (b : Bool)
  | bytes (b : List UInt8)
  | string (b : List UInt8)
  deriving DecidableEq, Repr

/-- Zig `AbiValue.get_type`. -/
def AbiValue.type : AbiValue → AbiType
  | .uint256 _ => .uint256
  | .address _ => .address
  | .bool _ => .bool
  | .bytes _ => .bytes
  | .string _ => .string

/-- Zig `AbiType.is_dynamic` / TS `isDynamicType`: only `bytes` and `string` are dynamic here. -/
def AbiType.isDynamic : AbiType → Bool
  | .bytes => true
  | .string => true
  | _ => false

/-- Values the production encoders accept: `u256` range, 20-byte addresses, payloads `< 2^256`. -/
def AbiValue.WellFormed : AbiValue → Prop
  | .uint256 n => n < 2 ^ 256
  | .address a => a.length = 20
  | .bool _ => True
  | .bytes b => b.length < 2 ^ 256
  | .string b => b.length < 2 ^ 256

instance AbiValue.decidableWellFormed (v : AbiValue) : Decidable v.WellFormed :=
  match v with
  | .uint256 n => inferInstanceAs (Decidable (n < 2 ^ 256))
  | .address a => inferInstanceAs (Decidable (a.length = 20))
  | .bool _ => inferInstanceAs (Decidable True)
  | .bytes b => inferInstanceAs (Decidable (b.length < 2 ^ 256))
  | .string b => inferInstanceAs (Decidable (b.length < 2 ^ 256))

/-- Payload bytes of a dynamic value (`[]` for static values). -/
def AbiValue.payload : AbiValue → List UInt8
  | .bytes b => b
  | .string b => b
  | _ => []

/-- The 32-byte head word of a value whose tail (if any) starts at byte `off` of the tuple
    (Zig `abiWord` for static values; the second-pass offset pointer for dynamic ones). -/
def AbiValue.headWord (off : Nat) : AbiValue → List UInt8
  | .uint256 n => u256Word n
  | .address a => leftPad32 (a.take 20)
  | .bool b => u256Word (if b then 1 else 0)
  | .bytes _ => u256Word off
  | .string _ => u256Word off

/-- Tail section of a value (Zig `encode_dynamic_parameter`): length word ++ padded data. -/
def AbiValue.tail : AbiValue → List UInt8
  | .bytes b => u256Word b.length ++ rightPadWords b
  | .string b => u256Word b.length ++ rightPadWords b
  | _ => []

/-- Byte length of `AbiValue.tail`, computed arithmetically. -/
def AbiValue.tailLen : AbiValue → Nat
  | .bytes b => 32 + paddedByteLen b.length
  | .string b => 32 + paddedByteLen b.length
  | _ => 0

/-- Total tail size of a list of values. -/
def tailsLen : List AbiValue → Nat
  | [] => 0
  | v :: vs => v.tailLen + tailsLen vs

/-- Head section: one word per value, dynamic offsets advancing by each tail length. -/
def heads : Nat → List AbiValue → List UInt8
  | _, [] => []
  | off, v :: vs => v.headWord off ++ heads (off + v.tailLen) vs

/-- Tail section: dynamic tails in value order. -/
def tails : List AbiValue → List UInt8
  | [] => []
  | v :: vs => v.tail ++ tails vs

/-- Standard Solidity head/tail encoding of a top-level tuple, no selector
    (Zig `encodeAbiParameters`, TS `encodeParameters`). Offsets are relative to the tuple start,
    so the first tail begins at `32 * values.length`. -/
def encodeTuple (values : List AbiValue) : List UInt8 :=
  heads (32 * values.length) values ++ tails values

/-! ## Strict decoder -/

/-- The 32-byte word at `pos`, if it lies inside `data` (Zig `Cursor.readWord`). -/
def wordAt (data : List UInt8) (pos : Nat) : Option (List UInt8) :=
  if pos + 32 ≤ data.length then some ((data.drop pos).take 32) else none

/-- Zig `decode_bytes_dynamic`: follow the offset word at `pos`, read the length word there,
    and require the padded payload to lie inside `data`. -/
def decodeDynamic (data : List UInt8) (pos : Nat) : Option (List UInt8) :=
  match wordAt data pos with
  | none => none
  | some w =>
    match wordAt data (bytesToNat w) with
    | none => none
    | some lw =>
      if bytesToNat w + 32 + paddedByteLen (bytesToNat lw) ≤ data.length then
        some ((data.drop (bytesToNat w + 32)).take (bytesToNat lw))
      else
        none

/-- Zig `decode_parameter` for the modelled types (strict address / bool padding). -/
def decodeAt (data : List UInt8) (pos : Nat) : AbiType → Option AbiValue
  | .uint256 =>
    match wordAt data pos with
    | none => none
    | some w => some (.uint256 (bytesToNat w))
  | .address =>
    match wordAt data pos with
    | none => none
    | some w => if w.take 12 = List.replicate 12 0 then some (.address (w.drop 12)) else none
  | .bool =>
    match wordAt data pos with
    | none => none
    | some w =>
      if w = u256Word 0 then some (.bool false)
      else if w = u256Word 1 then some (.bool true)
      else none
  | .bytes =>
    match decodeDynamic data pos with
    | none => none
    | some b => some (.bytes b)
  | .string =>
    match decodeDynamic data pos with
    | none => none
    | some b => some (.string b)

/-- Decode consecutive head slots starting at byte `pos`. -/
def decodeFrom (data : List UInt8) : Nat → List AbiType → Option (List AbiValue)
  | _, [] => some []
  | pos, t :: ts =>
    match decodeAt data pos t with
    | none => none
    | some v =>
      match decodeFrom data (pos + 32) ts with
      | none => none
      | some vs => some (v :: vs)

/-- Strict top-level tuple decoder (Zig `decodeAbiParameters`): head slot `i` is at `32 * i`,
    dynamic offsets are relative to the tuple start. -/
def decodeTuple (types : List AbiType) (data : List UInt8) : Option (List AbiValue) :=
  decodeFrom data 0 types

/-! ## Per-value layout facts -/

theorem AbiValue.headWord_length (off : Nat) (v : AbiValue) : (v.headWord off).length = 32 := by
  cases v with
  | address a =>
    simp only [AbiValue.headWord, leftPad32, List.length_append, List.length_replicate,
      List.length_take]
    omega
  | uint256 n => exact u256Word_length _
  | bool b => exact u256Word_length _
  | bytes b => exact u256Word_length _
  | string b => exact u256Word_length _

theorem AbiValue.tail_length (v : AbiValue) : v.tail.length = v.tailLen := by
  cases v with
  | bytes b =>
    simp only [AbiValue.tail, AbiValue.tailLen, List.length_append, u256Word_length,
      rightPadWords_length]
  | string b =>
    simp only [AbiValue.tail, AbiValue.tailLen, List.length_append, u256Word_length,
      rightPadWords_length]
  | uint256 n => rfl
  | address a => rfl
  | bool b => rfl

/-- A static value's head word does not depend on the running tail offset. -/
theorem AbiValue.headWord_static (off : Nat) (v : AbiValue) (h : v.type.isDynamic = false) :
    v.headWord off = v.headWord 0 := by
  cases v with
  | uint256 n => rfl
  | address a => rfl
  | bool b => rfl
  | bytes b => cases h
  | string b => cases h

/-- A static value has no tail. -/
theorem AbiValue.tail_static (v : AbiValue) (h : v.type.isDynamic = false) :
    v.tail = [] ∧ v.tailLen = 0 := by
  cases v with
  | uint256 n => exact ⟨rfl, rfl⟩
  | address a => exact ⟨rfl, rfl⟩
  | bool b => exact ⟨rfl, rfl⟩
  | bytes b => cases h
  | string b => cases h

/-- A dynamic value's head is its offset word and its tail is length word ++ padded payload. -/
theorem AbiValue.dynamic_layout (v : AbiValue) (h : v.type.isDynamic = true) (off : Nat) :
    v.headWord off = u256Word off ∧
      v.tail = u256Word v.payload.length ++ rightPadWords v.payload ∧
      v.tailLen = 32 + paddedByteLen v.payload.length := by
  cases v with
  | bytes b => exact ⟨rfl, rfl, rfl⟩
  | string b => exact ⟨rfl, rfl, rfl⟩
  | uint256 n => cases h
  | address a => cases h
  | bool b => cases h

theorem AbiValue.tailLen_mod32 (v : AbiValue) : v.tailLen % 32 = 0 := by
  cases v with
  | bytes b =>
    have := paddedByteLen_mod32 b.length
    show (32 + paddedByteLen b.length) % 32 = 0
    omega
  | string b =>
    have := paddedByteLen_mod32 b.length
    show (32 + paddedByteLen b.length) % 32 = 0
    omega
  | uint256 n => rfl
  | address a => rfl
  | bool b => rfl

/-! ## Padding of individual words -/

/-- Address word = 12 zero bytes ++ the 20 address bytes (Zig `abiWord` `.address`). -/
theorem addressWord_eq (off : Nat) (a : List UInt8) (h : a.length = 20) :
    (AbiValue.address a).headWord off = List.replicate 12 0 ++ a := by
  have ht : a.take 20 = a := List.take_of_length_le (by omega)
  simp only [AbiValue.headWord, leftPad32, ht, h]

/-- Bool word = 31 zero bytes ++ `[0]` or `[1]`. -/
theorem boolWord_eq (off : Nat) (b : Bool) :
    (AbiValue.bool b).headWord off = List.replicate 31 0 ++ [if b then 1 else 0] := by
  cases b with
  | false => exact u256Word_zero_eq
  | true => exact u256Word_one_eq

/-- A uint256 word is exactly 32 bytes and decodes big-endian back to the value. -/
theorem uint256Word_decodes (off n : Nat) (h : n < 2 ^ 256) :
    ((AbiValue.uint256 n).headWord off).length = 32 ∧
      bytesToNat ((AbiValue.uint256 n).headWord off) = n :=
  ⟨u256Word_length n, decode_u256Word n (lt_256_pow_32 h)⟩

/-- Dynamic tail = length word ++ payload ++ `k` zero bytes, with `k < 32` and the padded
    payload 32-byte aligned. -/
theorem dynamicTail_padding (v : AbiValue) (h : v.type.isDynamic = true) :
    ∃ k, k < 32 ∧ (v.payload.length + k) % 32 = 0 ∧
      v.tail = u256Word v.payload.length ++ v.payload ++ List.replicate k 0 := by
  refine ⟨paddedByteLen v.payload.length - v.payload.length,
    paddedByteLen_sub_lt _, ?_, ?_⟩
  · have hge := paddedByteLen_ge v.payload.length
    have hmod := paddedByteLen_mod32 v.payload.length
    omega
  · rw [(AbiValue.dynamic_layout v h 0).2.1, rightPadWords, List.append_assoc]

/-! ## Structure of the encoding -/

theorem heads_length (off : Nat) (vs : List AbiValue) : (heads off vs).length = 32 * vs.length := by
  induction vs generalizing off with
  | nil => rfl
  | cons v vs ih =>
    simp only [heads, List.length_append, AbiValue.headWord_length, ih, List.length_cons]
    omega

theorem tails_length (vs : List AbiValue) : (tails vs).length = tailsLen vs := by
  induction vs with
  | nil => rfl
  | cons v vs ih =>
    simp only [tails, List.length_append, AbiValue.tail_length, ih, tailsLen.eq_2]

theorem tailsLen_append (xs ys : List AbiValue) :
    tailsLen (xs ++ ys) = tailsLen xs + tailsLen ys := by
  induction xs with
  | nil => simp [tailsLen]
  | cons x xs ih =>
    simp only [List.cons_append, tailsLen.eq_2, ih]
    omega

theorem tailsLen_mod32 (vs : List AbiValue) : tailsLen vs % 32 = 0 := by
  induction vs with
  | nil => rfl
  | cons v vs ih =>
    have := AbiValue.tailLen_mod32 v
    rw [tailsLen.eq_2]
    omega

/-- The tail size is the sum, over the dynamic values, of `32 + paddedByteLen len`. -/
theorem tailsLen_eq_dynamic_sum (vs : List AbiValue) :
    tailsLen vs =
      ((vs.filter (fun v => v.type.isDynamic)).map
        (fun v => 32 + paddedByteLen v.payload.length)).sum := by
  induction vs with
  | nil => rfl
  | cons v vs ih =>
    cases v <;>
      simp [tailsLen.eq_2, AbiValue.tailLen, AbiValue.type, AbiType.isDynamic,
        AbiValue.payload, ih]

theorem heads_append (off : Nat) (xs ys : List AbiValue) :
    heads off (xs ++ ys) = heads off xs ++ heads (off + tailsLen xs) ys := by
  induction xs generalizing off with
  | nil => simp [heads, tailsLen]
  | cons x xs ih =>
    simp only [List.cons_append, heads, ih, tailsLen.eq_2, List.append_assoc, Nat.add_assoc]

theorem tails_append (xs ys : List AbiValue) : tails (xs ++ ys) = tails xs ++ tails ys := by
  induction xs with
  | nil => rfl
  | cons x xs ih => simp only [List.cons_append, tails, ih, List.append_assoc]

/-- Encoded length = `32 * n` head bytes + the tail bytes. -/
theorem encodeTuple_length (vs : List AbiValue) :
    (encodeTuple vs).length = 32 * vs.length + tailsLen vs := by
  rw [encodeTuple, List.length_append, heads_length, tails_length]

/-- Encoded length = `32 * n + Σ_{dynamic} (32 + paddedByteLen len)`. -/
theorem encodeTuple_length_sum (vs : List AbiValue) :
    (encodeTuple vs).length =
      32 * vs.length +
        ((vs.filter (fun v => v.type.isDynamic)).map
          (fun v => 32 + paddedByteLen v.payload.length)).sum := by
  rw [encodeTuple_length, tailsLen_eq_dynamic_sum]

/-- Every encoding is a whole number of 32-byte words. -/
theorem encodeTuple_length_mod32 (vs : List AbiValue) : (encodeTuple vs).length % 32 = 0 := by
  rw [encodeTuple_length]
  have := tailsLen_mod32 vs
  omega

/-- The head occupies exactly the first `32 * n` bytes and the tail starts right after it. -/
theorem encodeTuple_head_tail_split (vs : List AbiValue) :
    (encodeTuple vs).take (32 * vs.length) = heads (32 * vs.length) vs ∧
      (encodeTuple vs).drop (32 * vs.length) = tails vs :=
  ⟨take_append_exact _ _ _ (heads_length _ _), drop_append_exact _ _ _ (heads_length _ _)⟩

/-- Slot lemma: value `v` at index `pre.length` owns the word at `32 * pre.length`, and its tail
    starts at `32 * n + tailsLen pre`. -/
theorem encodeTuple_slot (pre suf : List AbiValue) (v : AbiValue) :
    ((encodeTuple (pre ++ v :: suf)).drop (32 * pre.length)).take 32 =
        v.headWord (32 * (pre ++ v :: suf).length + tailsLen pre) ∧
      (encodeTuple (pre ++ v :: suf)).drop (32 * (pre ++ v :: suf).length + tailsLen pre) =
        v.tail ++ tails suf := by
  constructor
  · have hE : encodeTuple (pre ++ v :: suf) =
        heads (32 * (pre ++ v :: suf).length) pre ++
          (v.headWord (32 * (pre ++ v :: suf).length + tailsLen pre) ++
            (heads (32 * (pre ++ v :: suf).length + tailsLen pre + v.tailLen) suf ++
              tails (pre ++ v :: suf))) := by
      rw [encodeTuple, heads_append]
      simp only [heads, List.append_assoc]
    rw [hE, drop_append_exact _ _ (32 * pre.length) (heads_length _ _)]
    exact take_append_exact _ _ 32 (AbiValue.headWord_length _ _)
  · have hE : encodeTuple (pre ++ v :: suf) =
        (heads (32 * (pre ++ v :: suf).length) (pre ++ v :: suf) ++ tails pre) ++
          (v.tail ++ tails suf) := by
      rw [encodeTuple, tails_append]
      simp only [tails, List.append_assoc]
    rw [hE]
    apply drop_append_exact
    rw [List.length_append, heads_length, tails_length]

/-- A static value sits verbatim in the word at `32 * i`, whatever surrounds it. -/
theorem encodeTuple_static_word (pre suf : List AbiValue) (v : AbiValue)
    (hv : v.type.isDynamic = false) :
    ((encodeTuple (pre ++ v :: suf)).drop (32 * pre.length)).take 32 = v.headWord 0 := by
  rw [(encodeTuple_slot pre suf v).1, AbiValue.headWord_static _ v hv]

/-- Dynamic value at index `pre.length`: its head word decodes to an offset
    `off = 32 * n + tailsLen pre` that is word aligned, at least `32 * n` (the tail start),
    keeps `off + 32 + paddedByteLen len` inside the encoding, points at the length word and
    then at the payload. -/
theorem encodeTuple_dynamic_slot (pre suf : List AbiValue) (v : AbiValue)
    (hdyn : v.type.isDynamic = true)
    (hbound : (encodeTuple (pre ++ v :: suf)).length < 2 ^ 256) :
    bytesToNat (((encodeTuple (pre ++ v :: suf)).drop (32 * pre.length)).take 32) =
        32 * (pre ++ v :: suf).length + tailsLen pre ∧
      (32 * (pre ++ v :: suf).length + tailsLen pre) % 32 = 0 ∧
      32 * (pre ++ v :: suf).length + tailsLen pre + 32 + paddedByteLen v.payload.length ≤
        (encodeTuple (pre ++ v :: suf)).length ∧
      ((encodeTuple (pre ++ v :: suf)).drop (32 * (pre ++ v :: suf).length + tailsLen pre)).take 32 =
        u256Word v.payload.length ∧
      ((encodeTuple (pre ++ v :: suf)).drop
          (32 * (pre ++ v :: suf).length + tailsLen pre + 32)).take v.payload.length =
        v.payload := by
  obtain ⟨hhead, hdrop⟩ := encodeTuple_slot pre suf v
  obtain ⟨hw, ht, hl⟩ :=
    AbiValue.dynamic_layout v hdyn (32 * (pre ++ v :: suf).length + tailsLen pre)
  have hlen : (encodeTuple (pre ++ v :: suf)).length =
      32 * (pre ++ v :: suf).length + tailsLen pre + (32 + paddedByteLen v.payload.length) +
        tailsLen suf := by
    rw [encodeTuple_length, tailsLen_append, tailsLen.eq_2, hl]
    omega
  have hle : 32 * (pre ++ v :: suf).length + tailsLen pre ≤ (encodeTuple (pre ++ v :: suf)).length := by
    clear hbound
    omega
  have hX : 32 * (pre ++ v :: suf).length + tailsLen pre < 256 ^ 32 :=
    Nat.lt_of_le_of_lt hle (lt_256_pow_32 hbound)
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · rw [hhead, hw]
    exact decode_u256Word _ hX
  · have := tailsLen_mod32 pre
    clear hbound hX
    omega
  · clear hbound hX
    omega
  · rw [hdrop, ht, List.append_assoc]
    exact take_append_exact _ _ 32 (u256Word_length _)
  · rw [← drop_drop_add, hdrop, ht, List.append_assoc,
      drop_append_exact _ _ 32 (u256Word_length _), rightPadWords, List.append_assoc]
    exact take_append_exact _ _ _ rfl

/-- Dynamic offsets strictly increase in value order, and tails never overlap:
    the tail of an earlier dynamic value ends before the next one starts. -/
theorem encodeTuple_offsets_ordered (pre mid suf : List AbiValue) (v w : AbiValue)
    (hv : v.type.isDynamic = true) (hw : w.type.isDynamic = true)
    (hbound : (encodeTuple (pre ++ v :: mid ++ w :: suf)).length < 2 ^ 256) :
    bytesToNat (((encodeTuple (pre ++ v :: mid ++ w :: suf)).drop (32 * pre.length)).take 32) +
        32 + paddedByteLen v.payload.length ≤
      bytesToNat (((encodeTuple (pre ++ v :: mid ++ w :: suf)).drop
        (32 * (pre ++ v :: mid).length)).take 32) := by
  have heq : pre ++ v :: mid ++ w :: suf = pre ++ v :: (mid ++ w :: suf) := by simp
  have hb1 : (encodeTuple (pre ++ v :: (mid ++ w :: suf))).length < 2 ^ 256 := by
    rw [← heq]
    exact hbound
  have h1 := (encodeTuple_dynamic_slot pre (mid ++ w :: suf) v hv hb1).1
  have h2 := (encodeTuple_dynamic_slot (pre ++ v :: mid) suf w hw hbound).1
  rw [← heq] at h1
  rw [h1, h2, tailsLen_append, tailsLen.eq_2, (AbiValue.dynamic_layout v hv 0).2.2]
  clear hbound hb1 h1 h2
  omega

/-- Static-only tuples are the plain concatenation of one 32-byte word per value. -/
theorem heads_static :
    ∀ (vs : List AbiValue) (off : Nat), (∀ v ∈ vs, v.type.isDynamic = false) →
      heads off vs = (vs.map (fun v => v.headWord 0)).flatten
  | [], _, _ => rfl
  | v :: vs, off, hst => by
    have hv : v.type.isDynamic = false := hst v (by simp)
    simp only [heads, List.map_cons, List.flatten_cons, AbiValue.headWord_static off v hv,
      heads_static vs (off + v.tailLen) (fun w hw => hst w (by simp [hw]))]

theorem tails_static :
    ∀ (vs : List AbiValue), (∀ v ∈ vs, v.type.isDynamic = false) → tails vs = []
  | [], _ => rfl
  | v :: vs, hst => by
    have hv : v.type.isDynamic = false := hst v (by simp)
    simp only [tails, (AbiValue.tail_static v hv).1,
      tails_static vs (fun w hw => hst w (by simp [hw])), List.append_nil]

theorem encodeTuple_static (vs : List AbiValue) (hst : ∀ v ∈ vs, v.type.isDynamic = false) :
    encodeTuple vs = (vs.map (fun v => v.headWord 0)).flatten ∧
      (encodeTuple vs).length = 32 * vs.length := by
  have hE : encodeTuple vs = (vs.map (fun v => v.headWord 0)).flatten := by
    rw [encodeTuple, heads_static vs _ hst, tails_static vs hst, List.append_nil]
  refine ⟨hE, ?_⟩
  rw [encodeTuple, tails_static vs hst, List.append_nil, heads_length]

/-! ## Decoder lemmas -/

theorem wordAt_some {D : List UInt8} {p : Nat} {w : List UInt8} (h : wordAt D p = some w) :
    (D.drop p).take 32 = w ∧ p + 32 ≤ D.length := by
  unfold wordAt at h
  split at h
  · rename_i hc
    exact ⟨Option.some.inj h, hc⟩
  · cases h

theorem wordAt_length {D : List UInt8} {p : Nat} {w : List UInt8} (h : wordAt D p = some w) :
    w.length = 32 := by
  obtain ⟨h1, h2⟩ := wordAt_some h
  rw [← h1, List.length_take, List.length_drop]
  omega

theorem wordAt_none {D : List UInt8} {p : Nat} (h : D.length < p + 32) : wordAt D p = none := by
  unfold wordAt
  split
  · omega
  · rfl

theorem wordAt_layout (pre w rest : List UInt8) (hw : w.length = 32) :
    wordAt (pre ++ (w ++ rest)) pre.length = some w := by
  have hc : pre.length + 32 ≤ (pre ++ (w ++ rest)).length := by
    simp only [List.length_append]
    omega
  unfold wordAt
  simp only [hc, ↓reduceIte]
  rw [drop_append_exact pre (w ++ rest) pre.length rfl, take_append_exact w rest 32 hw]

theorem decodeDynamic_of_layout (D : List UInt8) (p off : Nat) (b ts : List UInt8)
    (hD : D.length < 256 ^ 32) (hb : b.length < 256 ^ 32)
    (hw : wordAt D p = some (u256Word off))
    (htail : D.drop off = u256Word b.length ++ rightPadWords b ++ ts) :
    decodeDynamic D p = some b := by
  have hlen : (D.drop off).length = D.length - off := by simp
  have htl : (u256Word b.length ++ rightPadWords b ++ ts).length =
      32 + paddedByteLen b.length + ts.length := by
    simp only [List.length_append, u256Word_length, rightPadWords_length]
  rw [htail, htl] at hlen
  have hfit : off + 32 + paddedByteLen b.length ≤ D.length := by
    clear hD hb
    omega
  have hoff : off < 256 ^ 32 := Nat.lt_of_lt_of_le (by clear hD hb; omega) (Nat.le_of_lt hD)
  have hw2 : wordAt D off = some (u256Word b.length) := by
    have hc : off + 32 ≤ D.length := by
      clear hD hb hoff
      omega
    unfold wordAt
    simp only [hc, ↓reduceIte, htail, List.append_assoc]
    rw [take_append_exact _ _ 32 (u256Word_length _)]
  have hdrop : D.drop (off + 32) = rightPadWords b ++ ts := by
    rw [← drop_drop_add, htail, List.append_assoc]
    exact drop_append_exact _ _ 32 (u256Word_length _)
  have hdata : (D.drop (off + 32)).take b.length = b := by
    rw [hdrop, rightPadWords, List.append_assoc]
    exact take_append_exact _ _ _ rfl
  have hdec1 : bytesToNat (u256Word off) = off := decode_u256Word off hoff
  have hdec2 : bytesToNat (u256Word b.length) = b.length := decode_u256Word b.length hb
  unfold decodeDynamic
  split
  · rename_i hnone
    rw [hw] at hnone
    cases hnone
  · rename_i w hw'
    rw [hw] at hw'
    cases Option.some.inj hw'
    rw [hdec1]
    split
    · rename_i hnone2
      rw [hw2] at hnone2
      cases hnone2
    · rename_i lw hw2'
      rw [hw2] at hw2'
      cases Option.some.inj hw2'
      rw [hdec2, ite_eq_left hfit, hdata]

theorem decodeAt_of_layout (D : List UInt8) (p off : Nat) (v : AbiValue) (ts : List UInt8)
    (hwf : v.WellFormed) (hD : D.length < 256 ^ 32)
    (hw : wordAt D p = some (v.headWord off))
    (htail : D.drop off = v.tail ++ ts) :
    decodeAt D p v.type = some v := by
  cases v with
  | uint256 n =>
    simp only [AbiValue.type, decodeAt, hw, AbiValue.headWord,
      decode_u256Word n (lt_256_pow_32 hwf)]
  | address a =>
    rw [addressWord_eq off a hwf] at hw
    have h12 : (List.replicate 12 (0 : UInt8) ++ a).take 12 = List.replicate 12 0 :=
      take_append_exact _ _ 12 (by simp)
    have hd12 : (List.replicate 12 (0 : UInt8) ++ a).drop 12 = a :=
      drop_append_exact _ _ 12 (by simp)
    simp only [AbiValue.type, decodeAt, hw, h12, hd12, ↓reduceIte]
  | bool b =>
    cases b <;> simp only [AbiValue.type, decodeAt, hw, AbiValue.headWord] <;> decide
  | bytes b =>
    have h := decodeDynamic_of_layout D p off b ts hD (lt_256_pow_32 hwf) hw htail
    simp only [AbiValue.type, decodeAt, h]
  | string b =>
    have h := decodeDynamic_of_layout D p off b ts hD (lt_256_pow_32 hwf) hw htail
    simp only [AbiValue.type, decodeAt, h]

theorem decodeFrom_of_layout (D : List UInt8) (hD : D.length < 256 ^ 32) :
    ∀ (vs : List AbiValue) (pre post : List UInt8) (off : Nat),
      (∀ v ∈ vs, v.WellFormed) →
      D = pre ++ (heads off vs ++ post) →
      D.drop off = tails vs →
      decodeFrom D pre.length (vs.map AbiValue.type) = some vs := by
  intro vs
  induction vs with
  | nil => intro _ _ _ _ _ _; rfl
  | cons v vs ih =>
    intro pre post off hwf hlay htail
    have htail' : D.drop off = v.tail ++ tails vs := htail
    have hv : decodeAt D pre.length v.type = some v := by
      apply decodeAt_of_layout D pre.length off v (tails vs) (hwf v (by simp)) hD _ htail'
      rw [hlay]
      simp only [heads, List.append_assoc]
      exact wordAt_layout _ _ _ (AbiValue.headWord_length off v)
    have hrest := ih (pre ++ v.headWord off) post (off + v.tailLen)
      (fun w hw => hwf w (by simp [hw]))
      (by rw [hlay]; simp only [heads, List.append_assoc])
      (by rw [← drop_drop_add, htail']; exact drop_append_exact _ _ _ (AbiValue.tail_length v))
    rw [List.length_append, AbiValue.headWord_length] at hrest
    simp only [List.map_cons, decodeFrom, hv, hrest]

/-! ## Roundtrip and injectivity -/

/-- Full roundtrip for any mix of the five types: the strict decoder recovers every
    well-formed tuple whose encoding is shorter than `2^256` bytes. -/
theorem decodeTuple_encodeTuple (vs : List AbiValue) (hwf : ∀ v ∈ vs, v.WellFormed)
    (hbound : (encodeTuple vs).length < 2 ^ 256) :
    decodeTuple (vs.map AbiValue.type) (encodeTuple vs) = some vs :=
  decodeFrom_of_layout (encodeTuple vs) (lt_256_pow_32 hbound) vs [] (tails vs)
    (32 * vs.length) hwf rfl (drop_append_exact _ _ _ (heads_length _ _))

/-- `encodeTuple` is injective on well-formed tuples of the same type list. -/
theorem encodeTuple_injective {vs ws : List AbiValue}
    (hty : vs.map AbiValue.type = ws.map AbiValue.type)
    (hv : ∀ v ∈ vs, v.WellFormed) (hw : ∀ w ∈ ws, w.WellFormed)
    (hbound : (encodeTuple vs).length < 2 ^ 256)
    (heq : encodeTuple vs = encodeTuple ws) : vs = ws := by
  have hbound' : (encodeTuple ws).length < 2 ^ 256 := by
    rw [← heq]
    exact hbound
  have h1 := decodeTuple_encodeTuple vs hv hbound
  have h2 := decodeTuple_encodeTuple ws hw hbound'
  rw [hty, heq, h2] at h1
  exact (Option.some.inj h1).symm

/-! ## Decoder soundness and strictness -/

/-- Every accepted dynamic payload lies fully inside the data: the offset word is followed by a
    canonical length word and the padded payload ends within bounds. -/
theorem decodeDynamic_sound {D : List UInt8} {p : Nat} {b : List UInt8}
    (h : decodeDynamic D p = some b) :
    b.length < 2 ^ 256 ∧ p + 32 ≤ D.length ∧
      bytesToNat ((D.drop p).take 32) + 32 + paddedByteLen b.length ≤ D.length ∧
      (D.drop (bytesToNat ((D.drop p).take 32))).take 32 = u256Word b.length ∧
      (D.drop (bytesToNat ((D.drop p).take 32) + 32)).take b.length = b := by
  cases hw : wordAt D p with
  | none => simp [decodeDynamic, hw] at h
  | some w =>
    cases hlw : wordAt D (bytesToNat w) with
    | none => simp [decodeDynamic, hw, hlw] at h
    | some lw =>
      simp only [decodeDynamic, hw, hlw] at h
      split at h
      · rename_i hfit
        have hb := Option.some.inj h
        obtain ⟨hw1, hp⟩ := wordAt_some hw
        have hlw1 := (wordAt_some hlw).1
        have hlwl := wordAt_length hlw
        have hge := paddedByteLen_ge (bytesToNat lw)
        have hblen : b.length = bytesToNat lw := by
          rw [← hb, List.length_take, List.length_drop]
          omega
        have hlt := bytesToNat_lt lw
        rw [hlwl] at hlt
        rw [hw1]
        refine ⟨?_, hp, ?_, ?_, ?_⟩
        · rw [hblen]
          exact lt_2_pow_256 hlt
        · rw [hblen]
          exact hfit
        · rw [hlw1, hblen]
          show lw = natToFixedBytes 32 (bytesToNat lw)
          rw [← hlwl, natToFixedBytes_bytesToNat]
        · rw [hblen]
          exact hb
      · cases h

/-- Decoded values carry the requested type and are well-formed. -/
theorem decodeAt_type_wf {D : List UInt8} {p : Nat} {t : AbiType} {v : AbiValue}
    (h : decodeAt D p t = some v) : v.type = t ∧ v.WellFormed := by
  cases t with
  | uint256 =>
    cases hw : wordAt D p with
    | none => simp [decodeAt, hw] at h
    | some w =>
      simp only [decodeAt, hw, Option.some.injEq] at h
      subst h
      refine ⟨rfl, ?_⟩
      have hlt := bytesToNat_lt w
      rw [wordAt_length hw] at hlt
      exact lt_2_pow_256 hlt
  | address =>
    cases hw : wordAt D p with
    | none => simp [decodeAt, hw] at h
    | some w =>
      simp only [decodeAt, hw] at h
      split at h
      · cases h
        refine ⟨rfl, ?_⟩
        show (w.drop 12).length = 20
        simp only [List.length_drop, wordAt_length hw]
      · cases h
  | bool =>
    cases hw : wordAt D p with
    | none => simp [decodeAt, hw] at h
    | some w =>
      simp only [decodeAt, hw] at h
      split at h
      · cases h
        exact ⟨rfl, trivial⟩
      · split at h
        · cases h
          exact ⟨rfl, trivial⟩
        · cases h
  | bytes =>
    cases hd : decodeDynamic D p with
    | none => simp [decodeAt, hd] at h
    | some b =>
      simp only [decodeAt, hd, Option.some.injEq] at h
      subst h
      exact ⟨rfl, (decodeDynamic_sound hd).1⟩
  | string =>
    cases hd : decodeDynamic D p with
    | none => simp [decodeAt, hd] at h
    | some b =>
      simp only [decodeAt, hd, Option.some.injEq] at h
      subst h
      exact ⟨rfl, (decodeDynamic_sound hd).1⟩

theorem decodeFrom_type_wf (D : List UInt8) :
    ∀ (ts : List AbiType) (p : Nat) (vs : List AbiValue), decodeFrom D p ts = some vs →
      vs.map AbiValue.type = ts ∧ ∀ v ∈ vs, v.WellFormed := by
  intro ts
  induction ts with
  | nil =>
    intro p vs h
    simp only [decodeFrom, Option.some.injEq] at h
    subst h
    exact ⟨rfl, by simp⟩
  | cons t ts ih =>
    intro p vs h
    cases hv : decodeAt D p t with
    | none => simp [decodeFrom, hv] at h
    | some v =>
      cases hr : decodeFrom D (p + 32) ts with
      | none => simp [decodeFrom, hv, hr] at h
      | some vs' =>
        simp only [decodeFrom, hv, hr, Option.some.injEq] at h
        subst h
        obtain ⟨ht, hwf⟩ := decodeAt_type_wf hv
        obtain ⟨hts, hwfs⟩ := ih (p + 32) vs' hr
        refine ⟨by simp [ht, hts], ?_⟩
        intro w hw
        simp only [List.mem_cons] at hw
        rcases hw with rfl | hw
        · exact hwf
        · exact hwfs w hw

/-- The strict decoder only returns well-typed, well-formed tuples. -/
theorem decodeTuple_type_wf {ts : List AbiType} {D : List UInt8} {vs : List AbiValue}
    (h : decodeTuple ts D = some vs) :
    vs.map AbiValue.type = ts ∧ ∀ v ∈ vs, v.WellFormed :=
  decodeFrom_type_wf D ts 0 vs h

/-- Strictness for static types: an accepted static word is exactly the canonical encoding
    of the decoded value (no dirty address / bool padding is ever accepted). -/
theorem decodeAt_static_canonical {D : List UInt8} {p : Nat} {t : AbiType} {v : AbiValue}
    (ht : t.isDynamic = false) (h : decodeAt D p t = some v) :
    wordAt D p = some (v.headWord 0) := by
  cases t with
  | uint256 =>
    cases hw : wordAt D p with
    | none => simp [decodeAt, hw] at h
    | some w =>
      simp only [decodeAt, hw, Option.some.injEq] at h
      subst h
      have hl := wordAt_length hw
      show some w = some (natToFixedBytes 32 (bytesToNat w))
      rw [← hl, natToFixedBytes_bytesToNat]
  | address =>
    cases hw : wordAt D p with
    | none => simp [decodeAt, hw] at h
    | some w =>
      simp only [decodeAt, hw] at h
      split at h
      · rename_i hz
        cases h
        have hlen : (w.drop 12).length = 20 := by
          simp only [List.length_drop, wordAt_length hw]
        rw [addressWord_eq 0 _ hlen, ← hz, List.take_append_drop]
      · cases h
  | bool =>
    cases hw : wordAt D p with
    | none => simp [decodeAt, hw] at h
    | some w =>
      simp only [decodeAt, hw] at h
      split at h
      · rename_i h0
        cases h
        subst h0
        rfl
      · split at h
        · rename_i h1
          cases h
          subst h1
          rfl
        · cases h
  | bytes => exact absurd ht (by decide)
  | string => exact absurd ht (by decide)

theorem decodeFrom_static_canonical (D : List UInt8) :
    ∀ (ts : List AbiType) (p off : Nat) (vs : List AbiValue),
      (∀ t ∈ ts, t.isDynamic = false) → decodeFrom D p ts = some vs →
      heads off vs = (D.drop p).take (32 * ts.length) ∧ tails vs = [] := by
  intro ts
  induction ts with
  | nil =>
    intro p off vs _ h
    simp only [decodeFrom, Option.some.injEq] at h
    subst h
    simp [heads, tails]
  | cons t ts ih =>
    intro p off vs hst h
    cases hv : decodeAt D p t with
    | none => simp [decodeFrom, hv] at h
    | some v =>
      cases hr : decodeFrom D (p + 32) ts with
      | none => simp [decodeFrom, hv, hr] at h
      | some vs' =>
        simp only [decodeFrom, hv, hr, Option.some.injEq] at h
        subst h
        have hts : t.isDynamic = false := hst t (by simp)
        have hw := (wordAt_some (decodeAt_static_canonical hts hv)).1
        have hstat : v.type.isDynamic = false := by
          rw [(decodeAt_type_wf hv).1]
          exact hts
        obtain ⟨ih1, ih2⟩ := ih (p + 32) (off + v.tailLen) vs'
          (fun t' ht' => hst t' (by simp [ht'])) hr
        constructor
        · rw [List.length_cons, show 32 * (ts.length + 1) = 32 + 32 * ts.length by omega,
            take_add_split, hw, drop_drop_add, ← ih1]
          simp only [heads, AbiValue.headWord_static off v hstat]
        · simp only [tails, ih2, (AbiValue.tail_static v hstat).1, List.append_nil]

/-- Canonicity of static tuples: whatever bytes the strict decoder accepts for a static type
    list, re-encoding the result reproduces exactly the consumed `32 * n` head bytes. -/
theorem decodeTuple_static_canonical (ts : List AbiType) (D : List UInt8) (vs : List AbiValue)
    (hst : ∀ t ∈ ts, t.isDynamic = false) (h : decodeTuple ts D = some vs) :
    encodeTuple vs = D.take (32 * ts.length) := by
  obtain ⟨h1, h2⟩ := decodeFrom_static_canonical D ts 0 (32 * vs.length) vs hst h
  rw [encodeTuple, h1, h2, List.append_nil, List.drop_zero]

/-- A word whose 12 high bytes are not all zero is rejected as an address. -/
theorem decodeAt_rejects_dirty_address (D : List UInt8) (p : Nat)
    (hdirty : ((D.drop p).take 32).take 12 ≠ List.replicate 12 0) :
    decodeAt D p .address = none := by
  cases hw : wordAt D p with
  | none => simp only [decodeAt, hw]
  | some w =>
    rw [(wordAt_some hw).1] at hdirty
    simp only [decodeAt, hw, hdirty, ↓reduceIte]

/-- A word other than `31 zeros ++ [0]` / `31 zeros ++ [1]` is rejected as a bool. -/
theorem decodeAt_rejects_dirty_bool (D : List UInt8) (p : Nat)
    (h0 : (D.drop p).take 32 ≠ List.replicate 32 0)
    (h1 : (D.drop p).take 32 ≠ List.replicate 31 0 ++ [1]) :
    decodeAt D p .bool = none := by
  cases hw : wordAt D p with
  | none => simp only [decodeAt, hw]
  | some w =>
    rw [(wordAt_some hw).1, ← u256Word_zero_eq] at h0
    rw [(wordAt_some hw).1, ← u256Word_one_eq] at h1
    simp only [decodeAt, hw, h0, h1, ↓reduceIte]

/-- A dynamic offset whose length word would run past the data is rejected. -/
theorem decodeAt_rejects_offset_out_of_range (D : List UInt8) (p : Nat) (t : AbiType)
    (ht : t.isDynamic = true)
    (hoff : D.length < bytesToNat ((D.drop p).take 32) + 32) :
    decodeAt D p t = none := by
  have hdyn : decodeDynamic D p = none := by
    cases hw : wordAt D p with
    | none => simp only [decodeDynamic, hw]
    | some w =>
      rw [(wordAt_some hw).1] at hoff
      simp only [decodeDynamic, hw, wordAt_none hoff]
  cases t with
  | bytes => simp only [decodeAt, hdyn]
  | string => simp only [decodeAt, hdyn]
  | uint256 => exact absurd ht (by decide)
  | address => exact absurd ht (by decide)
  | bool => exact absurd ht (by decide)

theorem decodeAt_inBounds {D : List UInt8} {p : Nat} {t : AbiType} {v : AbiValue}
    (h : decodeAt D p t = some v) : p + 32 ≤ D.length := by
  cases hw : wordAt D p with
  | none => cases t <;> simp [decodeAt, decodeDynamic, hw] at h
  | some w => exact (wordAt_some hw).2

theorem decodeFrom_inBounds (D : List UInt8) :
    ∀ (ts : List AbiType) (p : Nat) (vs : List AbiValue), ts ≠ [] →
      decodeFrom D p ts = some vs → p + 32 * ts.length ≤ D.length := by
  intro ts
  induction ts with
  | nil => intro _ _ hne _; exact absurd rfl hne
  | cons t ts ih =>
    intro p vs _ h
    cases hv : decodeAt D p t with
    | none => simp [decodeFrom, hv] at h
    | some v =>
      cases hr : decodeFrom D (p + 32) ts with
      | none => simp [decodeFrom, hv, hr] at h
      | some vs' =>
        have hb := decodeAt_inBounds hv
        cases ts with
        | nil =>
          simp only [List.length_cons, List.length_nil]
          omega
        | cons t' ts' =>
          have := ih (p + 32) vs' (by simp) hr
          simp only [List.length_cons] at this ⊢
          omega

/-- Data shorter than `32 * n` is rejected (Zig `AbiError.DataTooSmall`). -/
theorem decodeTuple_too_short (ts : List AbiType) (D : List UInt8)
    (h : D.length < 32 * ts.length) : decodeTuple ts D = none := by
  cases hd : decodeTuple ts D with
  | none => rfl
  | some vs =>
    have hne : ts ≠ [] := by
      intro he
      subst he
      simp at h
    have := decodeFrom_inBounds D ts 0 vs hne hd
    omega

/-! ## Concrete Solidity vectors (closed by `decide`) -/

/-- `abi.encode(uint256(42), bytes(hex"0102"))`: 128 bytes. -/
theorem vector_uint256_bytes :
    encodeTuple [.uint256 42, .bytes [1, 2]] =
      List.replicate 31 0 ++ [0x2a] ++
      List.replicate 31 0 ++ [0x40] ++
      List.replicate 31 0 ++ [0x02] ++
      [0x01, 0x02] ++ List.replicate 30 0 := by decide

/-- `abi.encode(address(0x1111..11), "hi")`. -/
theorem vector_address_string :
    encodeTuple [.address (List.replicate 20 0x11), .string [0x68, 0x69]] =
      List.replicate 12 0 ++ List.replicate 20 0x11 ++
      List.replicate 31 0 ++ [0x40] ++
      List.replicate 31 0 ++ [0x02] ++
      [0x68, 0x69] ++ List.replicate 30 0 := by decide

/-- `abi.encode(true, uint256(1), bytes(""))`: empty payload has a length word and no data. -/
theorem vector_bool_uint256_emptyBytes :
    encodeTuple [.bool true, .uint256 1, .bytes []] =
      List.replicate 31 0 ++ [0x01] ++
      List.replicate 31 0 ++ [0x01] ++
      List.replicate 31 0 ++ [0x60] ++
      List.replicate 32 0 := by decide

/-- Two dynamic values: offsets `0x40` and `0x80`. -/
theorem vector_two_dynamic :
    encodeTuple [.bytes [0xaa], .string [0x62, 0x63]] =
      List.replicate 31 0 ++ [0x40] ++
      List.replicate 31 0 ++ [0x80] ++
      List.replicate 31 0 ++ [0x01] ++ [0xaa] ++ List.replicate 31 0 ++
      List.replicate 31 0 ++ [0x02] ++ [0x62, 0x63] ++ List.replicate 30 0 := by decide

/-- 33-byte payload pads to 64 bytes. -/
theorem vector_bytes33 :
    encodeTuple [.bytes (List.replicate 33 0xff)] =
      List.replicate 31 0 ++ [0x20] ++
      List.replicate 31 0 ++ [0x21] ++
      List.replicate 33 0xff ++ List.replicate 31 0 := by decide

private theorem lt_two_pow_256_of_lt_1024 {n : Nat} (h : n < 1024) : n < 2 ^ 256 :=
  Nat.lt_trans h (by decide)

theorem vector_roundtrip_bool_uint256_bytes :
    decodeTuple [.bool, .uint256, .bytes] (encodeTuple [.bool false, .uint256 7, .bytes [9, 8, 7]]) =
      some [.bool false, .uint256 7, .bytes [9, 8, 7]] :=
  decodeTuple_encodeTuple [.bool false, .uint256 7, .bytes [9, 8, 7]]
    (by
      intro v hv
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hv
      rcases hv with rfl | rfl | rfl <;> simp [AbiValue.WellFormed]
      all_goals exact lt_two_pow_256_of_lt_1024 (by decide))
    (lt_two_pow_256_of_lt_1024 (by simp [encodeTuple_length, tailsLen, AbiValue.tailLen, paddedByteLen]))

theorem vector_rejects_dirty_address :
    decodeTuple [.address] (List.replicate 11 0 ++ [1] ++ List.replicate 20 0x11) = none := by
  decide

theorem vector_rejects_bool_two :
    decodeTuple [.bool] (List.replicate 31 0 ++ [2]) = none := by decide

theorem vector_rejects_offset_past_end :
    decodeTuple [.bytes] (List.replicate 31 0 ++ [0x20]) = none := by decide

theorem vector_rejects_short_payload :
    decodeTuple [.bytes] (List.replicate 31 0 ++ [0x20] ++ List.replicate 31 0 ++ [0x05] ++
      [1, 2, 3, 4, 5]) = none := by decide

/-! ## Non-vacuity witnesses (every hypothesis instantiated with concrete values) -/

theorem decode_u256Word_witness : bytesToNat (u256Word 42) = 42 :=
  decode_u256Word 42 (by decide)

theorem rightPad32_length_witness : (rightPad32 [0x80, 0xac, 0x58, 0xcd]).length = 32 :=
  rightPad32_length _ (by decide)

theorem leftPad32_length_witness : (leftPad32 (List.replicate 20 0x11)).length = 32 :=
  leftPad32_length _ (by decide)

theorem erc165_calldata_length_witness :
    (encodeSupportsInterface [0x80, 0xac, 0x58, 0xcd]).length = 36 :=
  erc165_calldata_length _ rfl

theorem erc165_preserves_selector_and_right_pads_witness :
    (encodeSupportsInterface [0x80, 0xac, 0x58, 0xcd]).take 4 = erc165Selector ∧
    ((encodeSupportsInterface [0x80, 0xac, 0x58, 0xcd]).drop 4).take 4 = [0x80, 0xac, 0x58, 0xcd] ∧
    ((encodeSupportsInterface [0x80, 0xac, 0x58, 0xcd]).drop 8) = List.replicate 28 0 :=
  erc165_preserves_selector_and_right_pads _ rfl

theorem erc165_rightPad_ne_leftPad_witness :
    rightPad32 [0x80, 0xac, 0x58, 0xcd] ≠ leftPad32 [0x80, 0xac, 0x58, 0xcd] :=
  erc165_rightPad_ne_leftPad _ rfl (by decide)

theorem erc165_encode_injective_witness :
    encodeSupportsInterface [0x80, 0xac, 0x58, 0xcd] ≠
      encodeSupportsInterface [0x01, 0xff, 0xc9, 0xa7] := by
  intro h
  have := erc165_encode_injective (a := [0x80, 0xac, 0x58, 0xcd]) (b := [0x01, 0xff, 0xc9, 0xa7])
    rfl rfl h
  exact absurd this (by decide)

theorem erc1155_calldata_length_and_alignment_witness :
    (encodeSafeTransferFrom (List.replicate 20 1) (List.replicate 20 2) 1 2 []).length =
      4 + 192 + paddedByteLen 0 ∧
    ((encodeSafeTransferFrom (List.replicate 20 1) (List.replicate 20 2) 1 2 []).length - 4) % 32 = 0 :=
  erc1155_calldata_length_and_alignment _ _ (by simp) (by simp) 1 2 []

theorem erc1155_safeTransferFrom_data_roundtrip_witness :
    decodeSafeTransferFromData
      (encodeSafeTransferFrom (List.replicate 20 1) (List.replicate 20 2) 1 2 [0xde, 0xad]) =
      some [0xde, 0xad] :=
  erc1155_safeTransferFrom_data_roundtrip _ _ (by simp) (by simp) 1 2 _ (by decide)

theorem erc20_decodeString_honors_arbitrary_offset_witness :
    decodeAbiDynamicBytes (abiEncodeStringAtOffset 64 [0x41, 0x42]) = some [0x41, 0x42] :=
  erc20_decodeString_honors_arbitrary_offset 64 _ (by decide) (by decide) (by decide)

theorem lt_256_pow_32_witness : (5 : Nat) < 256 ^ 32 := lt_256_pow_32 (by decide)

theorem lt_2_pow_256_witness : (5 : Nat) < 2 ^ 256 := lt_2_pow_256 (by decide)

theorem AbiValue.headWord_static_witness :
    (AbiValue.uint256 7).headWord 96 = (AbiValue.uint256 7).headWord 0 :=
  AbiValue.headWord_static 96 _ (by decide)

theorem AbiValue.tail_static_witness :
    (AbiValue.bool true).tail = [] ∧ (AbiValue.bool true).tailLen = 0 :=
  AbiValue.tail_static _ (by decide)

theorem AbiValue.dynamic_layout_witness :
    (AbiValue.bytes [1]).headWord 64 = u256Word 64 ∧
      (AbiValue.bytes [1]).tail = u256Word (AbiValue.bytes [1]).payload.length ++
        rightPadWords (AbiValue.bytes [1]).payload ∧
      (AbiValue.bytes [1]).tailLen = 32 + paddedByteLen (AbiValue.bytes [1]).payload.length :=
  AbiValue.dynamic_layout _ (by decide) 64

theorem addressWord_eq_witness :
    (AbiValue.address (List.replicate 20 0x11)).headWord 0 =
      List.replicate 12 0 ++ List.replicate 20 0x11 :=
  addressWord_eq 0 _ (by simp)

theorem uint256Word_decodes_witness :
    ((AbiValue.uint256 42).headWord 0).length = 32 ∧
      bytesToNat ((AbiValue.uint256 42).headWord 0) = 42 :=
  uint256Word_decodes 0 42 (by decide)

theorem dynamicTail_padding_witness :
    ∃ k, k < 32 ∧ ((AbiValue.string [0x68, 0x69]).payload.length + k) % 32 = 0 ∧
      (AbiValue.string [0x68, 0x69]).tail =
        u256Word (AbiValue.string [0x68, 0x69]).payload.length ++
          (AbiValue.string [0x68, 0x69]).payload ++ List.replicate k 0 :=
  dynamicTail_padding _ (by decide)

theorem encodeTuple_static_word_witness :
    ((encodeTuple ([AbiValue.bytes [1]] ++ AbiValue.bool true :: [])).drop
      (32 * [AbiValue.bytes [1]].length)).take 32 = (AbiValue.bool true).headWord 0 :=
  encodeTuple_static_word _ _ _ (by decide)

theorem encodeTuple_dynamic_slot_witness :
    bytesToNat (((encodeTuple ([AbiValue.uint256 42] ++ AbiValue.bytes [1, 2] :: [])).drop
        (32 * [AbiValue.uint256 42].length)).take 32) =
      32 * ([AbiValue.uint256 42] ++ AbiValue.bytes [1, 2] :: []).length +
        tailsLen [AbiValue.uint256 42] :=
  (encodeTuple_dynamic_slot [.uint256 42] [] (.bytes [1, 2]) (by decide)
    (lt_two_pow_256_of_lt_1024 (by simp [encodeTuple_length, tailsLen, AbiValue.tailLen, paddedByteLen]))).1

theorem encodeTuple_offsets_ordered_witness :
    bytesToNat (((encodeTuple ([] ++ AbiValue.bytes [0xaa] :: [AbiValue.uint256 3] ++
        AbiValue.string [0x62] :: [])).drop (32 * ([] : List AbiValue).length)).take 32) + 32 +
        paddedByteLen (AbiValue.bytes [0xaa]).payload.length ≤
      bytesToNat (((encodeTuple ([] ++ AbiValue.bytes [0xaa] :: [AbiValue.uint256 3] ++
        AbiValue.string [0x62] :: [])).drop
        (32 * ([] ++ AbiValue.bytes [0xaa] :: [AbiValue.uint256 3]).length)).take 32) :=
  encodeTuple_offsets_ordered [] [.uint256 3] [] (.bytes [0xaa]) (.string [0x62])
    (by decide) (by decide)
    (lt_two_pow_256_of_lt_1024 (by simp [encodeTuple_length, tailsLen, AbiValue.tailLen, paddedByteLen]))

theorem heads_static_witness :
    heads 64 [AbiValue.uint256 1, AbiValue.bool false] =
      ([AbiValue.uint256 1, AbiValue.bool false].map (fun v => v.headWord 0)).flatten :=
  heads_static _ 64 (by decide)

theorem tails_static_witness : tails [AbiValue.uint256 1, AbiValue.bool false] = [] :=
  tails_static _ (by decide)

theorem encodeTuple_static_witness :
    encodeTuple [AbiValue.uint256 1, AbiValue.address (List.replicate 20 0x11)] =
        ([AbiValue.uint256 1, AbiValue.address (List.replicate 20 0x11)].map
          (fun v => v.headWord 0)).flatten ∧
      (encodeTuple [AbiValue.uint256 1, AbiValue.address (List.replicate 20 0x11)]).length =
        32 * 2 :=
  encodeTuple_static _ (by decide)

theorem wordAt_some_witness :
    ((List.replicate 32 (7 : UInt8)).drop 0).take 32 = List.replicate 32 7 ∧
      0 + 32 ≤ (List.replicate 32 (7 : UInt8)).length :=
  wordAt_some (by decide)

theorem wordAt_length_witness : (List.replicate 32 (7 : UInt8)).length = 32 :=
  wordAt_length (D := List.replicate 32 7) (p := 0) (by decide)

theorem wordAt_none_witness : wordAt (List.replicate 31 0) 0 = none :=
  wordAt_none (by decide)

theorem wordAt_layout_witness :
    wordAt ([1, 2] ++ (List.replicate 32 7 ++ [3])) [(1 : UInt8), 2].length =
      some (List.replicate 32 7) :=
  wordAt_layout _ _ _ (by decide)

theorem decodeDynamic_of_layout_witness :
    decodeDynamic (encodeTuple [.bytes [1, 2]]) 0 = some [1, 2] :=
  decodeDynamic_of_layout _ 0 32 [1, 2] [] (by decide) (by decide) (by decide) (by decide)

theorem decodeAt_of_layout_witness :
    decodeAt (encodeTuple [.string [0x68]]) 0 (AbiValue.string [0x68]).type =
      some (.string [0x68]) :=
  decodeAt_of_layout _ 0 32 (.string [0x68]) [] (by decide) (by decide) (by decide) (by decide)

theorem decodeFrom_of_layout_witness :
    decodeFrom (encodeTuple [.uint256 5, .bytes [1]]) ([] : List UInt8).length
      ([AbiValue.uint256 5, .bytes [1]].map AbiValue.type) = some [.uint256 5, .bytes [1]] :=
  decodeFrom_of_layout _
    (lt_256_pow_32 (lt_two_pow_256_of_lt_1024 (by simp [encodeTuple_length, tailsLen, AbiValue.tailLen, paddedByteLen])))
    [.uint256 5, .bytes [1]] [] (tails [.uint256 5, .bytes [1]]) 64
    (by
      intro v hv
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hv
      rcases hv with rfl | rfl <;> simp [AbiValue.WellFormed]
      all_goals exact lt_two_pow_256_of_lt_1024 (by decide))
    (by simp [encodeTuple])
    (by
      have h := (encodeTuple_head_tail_split [.uint256 5, .bytes [1]]).2
      simpa using h)

theorem decodeTuple_encodeTuple_witness :
    decodeTuple [.uint256, .address, .bool, .bytes, .string]
        (encodeTuple [.uint256 42, .address (List.replicate 20 0x11), .bool true, .bytes [1, 2],
          .string [0x68, 0x69]]) =
      some [.uint256 42, .address (List.replicate 20 0x11), .bool true, .bytes [1, 2],
        .string [0x68, 0x69]] :=
  decodeTuple_encodeTuple [.uint256 42, .address (List.replicate 20 0x11), .bool true, .bytes [1, 2],
    .string [0x68, 0x69]]
    (by
      intro v hv
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hv
      rcases hv with rfl | rfl | rfl | rfl | rfl <;> simp [AbiValue.WellFormed]
      all_goals exact lt_two_pow_256_of_lt_1024 (by decide))
    (lt_two_pow_256_of_lt_1024 (by simp [encodeTuple_length, tailsLen, AbiValue.tailLen, paddedByteLen]))

theorem encodeTuple_injective_witness :
    encodeTuple [.uint256 1, .bytes [1]] ≠ encodeTuple [.uint256 1, .bytes [2]] := by
  intro h
  have := encodeTuple_injective (vs := [.uint256 1, .bytes [1]]) (ws := [.uint256 1, .bytes [2]])
    rfl
    (by
      intro v hv
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hv
      rcases hv with rfl | rfl <;> simp [AbiValue.WellFormed]
      all_goals exact lt_two_pow_256_of_lt_1024 (by decide))
    (by
      intro v hv
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hv
      rcases hv with rfl | rfl <;> simp [AbiValue.WellFormed]
      all_goals exact lt_two_pow_256_of_lt_1024 (by decide))
    (lt_two_pow_256_of_lt_1024 (by simp [encodeTuple_length, tailsLen, AbiValue.tailLen, paddedByteLen])) h
  exact absurd this (by decide)

theorem decodeDynamic_sound_witness :
    (([1, 2] : List UInt8)).length < 2 ^ 256 ∧ 0 + 32 ≤ (encodeTuple [.bytes [1, 2]]).length ∧
      bytesToNat (((encodeTuple [.bytes [1, 2]]).drop 0).take 32) + 32 +
          paddedByteLen ([1, 2] : List UInt8).length ≤ (encodeTuple [.bytes [1, 2]]).length ∧
      ((encodeTuple [.bytes [1, 2]]).drop
          (bytesToNat (((encodeTuple [.bytes [1, 2]]).drop 0).take 32))).take 32 =
        u256Word ([1, 2] : List UInt8).length ∧
      ((encodeTuple [.bytes [1, 2]]).drop
          (bytesToNat (((encodeTuple [.bytes [1, 2]]).drop 0).take 32) + 32)).take
          ([1, 2] : List UInt8).length = [1, 2] :=
  decodeDynamic_sound (by decide)

theorem decodeAt_type_wf_witness :
    (AbiValue.bool true).type = .bool ∧ (AbiValue.bool true).WellFormed :=
  decodeAt_type_wf (D := List.replicate 31 0 ++ [1]) (p := 0) (by decide)

theorem decodeFrom_type_wf_witness :
    [AbiValue.uint256 3].map AbiValue.type = [.uint256] ∧
      ∀ v ∈ [AbiValue.uint256 3], v.WellFormed :=
  decodeFrom_type_wf (List.replicate 31 0 ++ [3]) [.uint256] 0 _ (by decide)

theorem decodeTuple_type_wf_witness :
    [AbiValue.bytes [1]].map AbiValue.type = [.bytes] ∧ ∀ v ∈ [AbiValue.bytes [1]], v.WellFormed :=
  decodeTuple_type_wf (ts := [.bytes]) (D := encodeTuple [.bytes [1]]) (by decide)

theorem decodeAt_static_canonical_witness :
    wordAt (List.replicate 31 0 ++ [1]) 0 = some ((AbiValue.bool true).headWord 0) :=
  decodeAt_static_canonical (t := .bool) (by decide) (by decide)

theorem decodeFrom_static_canonical_witness :
    heads 0 [AbiValue.uint256 3] = ((List.replicate 31 0 ++ [(3 : UInt8)]).drop 0).take
        (32 * [AbiType.uint256].length) ∧
      tails [AbiValue.uint256 3] = [] :=
  decodeFrom_static_canonical _ [.uint256] 0 0 _ (by decide) (by decide)

theorem decodeTuple_static_canonical_witness :
    encodeTuple [AbiValue.uint256 3, .bool true] =
      (List.replicate 31 0 ++ [(3 : UInt8)] ++ List.replicate 31 0 ++ [1] ++ [0xff]).take
        (32 * [AbiType.uint256, .bool].length) :=
  decodeTuple_static_canonical [.uint256, .bool] _ _ (by decide) (by decide)

theorem decodeAt_rejects_dirty_address_witness :
    decodeAt (List.replicate 11 0 ++ [1] ++ List.replicate 20 0x11) 0 .address = none :=
  decodeAt_rejects_dirty_address _ 0 (by decide)

theorem decodeAt_rejects_dirty_bool_witness :
    decodeAt (List.replicate 31 0 ++ [2]) 0 .bool = none :=
  decodeAt_rejects_dirty_bool _ 0 (by decide) (by decide)

theorem decodeAt_rejects_offset_out_of_range_witness :
    decodeAt (List.replicate 31 0 ++ [0x20]) 0 .string = none :=
  decodeAt_rejects_offset_out_of_range _ 0 .string (by decide) (by decide)

theorem decodeAt_inBounds_witness : 0 + 32 ≤ (List.replicate 31 (0 : UInt8) ++ [1]).length :=
  decodeAt_inBounds (t := .bool) (v := .bool true) (by decide)

theorem decodeFrom_inBounds_witness :
    0 + 32 * [AbiType.uint256].length ≤ (List.replicate 32 (0 : UInt8)).length :=
  decodeFrom_inBounds _ [.uint256] 0 [.uint256 0] (by decide) (by decide)

theorem decodeTuple_too_short_witness :
    decodeTuple [.uint256, .uint256] (List.replicate 63 0) = none :=
  decodeTuple_too_short _ _ (by decide)

end VoltaireVerify.Abi
