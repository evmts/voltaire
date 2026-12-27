;; ==========================================================================
;; Theorem : js_double_abi_offset_plus_32
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL safe integers a = dataOffset / offset (<= 2^53 - 1) and typed-array lengths
;;   L <= 2^53 - 1, the binary64 sum s = a + 32 used by TS decodeValue and decodeUint256 is the
;;   exact integer a + 32 whenever that is <= 2^53, and otherwise s > 2^53 - 1 >= L. Hence
;;   decodeUint256's `offset + 32 > data.length` decides exactly as the integer comparison.
;; Notes   :
;;   Safe integers convert to binary64 exactly, so the operands are built from bit-vectors.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [ts] packages/voltaire-ts/src/primitives/Abi/decodeValue.js:36 (decodeUint256)
;;   | export function decodeUint256(data, offset) {
;;   | 	if (offset + 32 > data.length) {
;;   | 		throw new AbiDecodingError("Data too small for uint256");
;;   | 	}
;;   | 	return Uint.toBigInt(Uint.fromAbiEncoded(data.subarray(offset, offset + 32)));
;;   | }
;; --- [ts] packages/voltaire-ts/src/primitives/Abi/decodeValue.js:51 (safeToNumber)
;;   | function safeToNumber(value, context) {
;;   | 	if (value > BigInt(Number.MAX_SAFE_INTEGER)) {
;;   | 		throw new AbiDecodingError(
;;   | 			`${context} exceeds maximum safe integer (got ${value}, max ${Number.MAX_SAFE_INTEGER})`,
;;   | 		);
;;   | 	}
;;   | 	return Number(value);
;;   | }
;; --- [ts] packages/voltaire-ts/src/primitives/Abi/decodeValue.js:198 (decodeValue)
;;   | export function decodeValue(
;;   | 	type,
;;   | 	data,
;;   | 	offset,
;;   | 	components,
;;   | 	budget = createDecodeBudget(data),
;;   | ) {
;;   | 	checkElementBudget(1, budget);
;;   | 	budget.remainingElements--;
;;   | 
;;   | 	// Handle tuples
;;   | 	if (type === "tuple" && components) {
;;   | 		const isDynamic = isDynamicType(type, components);
;;   | 		if (isDynamic) {
;;   | 			const dataOffset = safeToNumber(
;;   | 				decodeUint256(data, offset),
;;   | 				"Tuple data offset",
;;   | 			);
;;   | 			if (dataOffset > data.length) {
;;   | 				throw new AbiDecodingError(
;;   | 					`Tuple data offset ${dataOffset} out of bounds (data length ${data.length})`,
;;   | 				);
;;   | 			}
;;   | 			const value = decodeParameters(
;;   | 				components,
;;   | 				data.subarray(dataOffset),
;;   | 				budget,
;;   | 			);
;;   | 			return { value, newOffset: offset + 32 };
;;   | 		}
;;   | 		// Static tuple - decode inline
;;   | 		const value = decodeParameters(components, data.subarray(offset), budget);
;;   | 		// Calculate static size by summing actual component sizes (fixed-size
;;   | 		// arrays and nested static tuples occupy more than 32 bytes each).
;;   | 		return { value, newOffset: offset + staticSize(type, components) };
;;   | 	}
;;   | 
;;   | 	if (type.endsWith("[]")) {
;;   | 		const elementType = /** @type {Parameter["type"]} */ (type.slice(0, -2));
;;   | 		const dataOffset = safeToNumber(
;;   | 			decodeUint256(data, offset),
;;   | 			"Dynamic array data offset",
;;   | 		);
;;   | 		if (dataOffset + 32 > data.length) {
;;   | 			throw new AbiDecodingError(
;;   | 				`Dynamic array data offset ${dataOffset} out of bounds (data length ${data.length})`,
;;   | 			);
;;   | 		}
;;   | 		const length = safeToNumber(
;;   | 			decodeUint256(data, dataOffset),
;;   | 			"Dynamic array length",
;;   | 		);
;;   | 		// Bound the declared length by the payload before allocating. Every
;;   | 		// element occupies at least one 32-byte head word, so a length larger
;;   | 		// than the remaining words cannot be valid and would otherwise let a
;;   | 		// tiny payload force a huge allocation.
;;   | 		const remaining = data.length - (dataOffset + 32);
;;   | 		const elemHeadSize = isDynamicType(elementType, components)
;;   | 			? 32
;;   | 			: staticSize(elementType, components);
;;   | 		if (
;;   | 			elemHeadSize === 0
;;   | 				? length > MAX_ZERO_SIZE_ELEMENTS
;;   | 				: BigInt(length) * BigInt(elemHeadSize) > BigInt(remaining)
;;   | 		) {
;;   | 			throw new AbiDecodingError(
;;   | 				`Dynamic array length ${length} exceeds remaining payload (${remaining} bytes)`,
;;   | 			);
;;   | 		}
;;   | 
;;   | 		const value = decodeArray(
;;   | 			elementType,
;;   | 			components,
;;   | 			length,
;;   | 			data.subarray(dataOffset + 32),
;;   | 			budget,
;;   | 		);
;;   | 		return { value, newOffset: offset + 32 };
;;   | 	}
;;   | 
;;   | 	const fixedArrayMatch = FIXED_ARRAY_REGEX.exec(type);
;;   | 	if (fixedArrayMatch?.[1] && fixedArrayMatch[2]) {
;;   | 		const elementType = /** @type {Parameter["type"]} */ (fixedArrayMatch[1]);
;;   | 		const arraySize = Number.parseInt(fixedArrayMatch[2], 10);
;;   | 
;;   | 		if (isDynamicType(elementType, components)) {
;;   | 			const dataOffset = safeToNumber(
;;   | 				decodeUint256(data, offset),
;;   | 				"Fixed array data offset",
;;   | 			);
;;   | 			if (dataOffset > data.length) {
;;   | 				throw new AbiDecodingError(
;;   | 					`Fixed array data offset ${dataOffset} out of bounds (data length ${data.length})`,
;;   | 				);
;;   | 			}
;;   | 			const value = decodeArray(
;;   | 				elementType,
;;   | 				components,
;;   | 				arraySize,
;;   | 				data.subarray(dataOffset),
;;   | 				budget,
;;   | 			);
;;   | 			return { value, newOffset: offset + 32 };
;;   | 		}
;;   | 		const value = decodeArray(
;;   | 			elementType,
;;   | 			components,
;;   | 			arraySize,
;;   | 			data.subarray(offset),
;;   | 			budget,
;;   | 		);
;;   | 		// Static elements are encoded inline; nested arrays and static tuples
;;   | 		// occupy more than one word each, so use the full static size.
;;   | 		return { value, newOffset: offset + staticSize(type, components) };
;;   | 	}
;;   | 
;;   | 	const uintMatch = UINT_TYPE_REGEX.exec(type);
;;   | 	if (uintMatch) {
;;   | 		const bits = parseIntBits(uintMatch[1], type);
;;   | 		const value = decodeUint256(data, offset);
;;   | 		const max = (1n << BigInt(bits)) - 1n;
;;   | 		if (value > max) {
;;   | 			throw new AbiDecodingError(`Value ${value} out of range for ${type}`);
;;   | 		}
;;   | 		return { value, newOffset: offset + 32 };
;;   | 	}
;;   | 
;;   | 	const intMatch = INT_TYPE_REGEX.exec(type);
;;   | 	if (intMatch) {
;;   | 		const bits = parseIntBits(intMatch[1], type);
;;   | 		const unsigned = decodeUint256(data, offset);
;;   | 		if (bits === 256) {
;;   | 			const value = unsigned >= 1n << 255n ? unsigned - (1n << 256n) : unsigned;
;;   | 			return { value, newOffset: offset + 32 };
;;   | 		}
;;   | 		// Canonical encoding sign-extends to 256 bits: the upper 256 - bits
;;   | 		// bits must all equal the sign bit.
;;   | 		const mask = (1n << BigInt(bits)) - 1n;
;;   | 		const masked = unsigned & mask;
;;   | 		const negative = masked >= 1n << (BigInt(bits) - 1n);
;;   | 		const high = unsigned >> BigInt(bits);
;;   | 		const expectedHigh = negative ? (1n << BigInt(256 - bits)) - 1n : 0n;
;;   | 		if (high !== expectedHigh) {
;;   | 			throw new AbiDecodingError(
;;   | 				`Non-canonical ${type}: upper ${256 - bits} bits must sign-extend`,
;;   | 			);
;;   | 		}
;;   | 		const value = negative ? masked - (1n << BigInt(bits)) : masked;
;;   | 		return { value, newOffset: offset + 32 };
;;   | 	}
;;   | 
;;   | 	if (type === "address") {
;;   | 		if (offset + 32 > data.length) {
;;   | 			throw new AbiDecodingError("Data too small for address");
;;   | 		}
;;   | 		for (let i = 0; i < 12; i++) {
;;   | 			if (data[offset + i] !== 0) {
;;   | 				throw new AbiDecodingError(
;;   | 					"Non-canonical address: leading 12 bytes must be zero",
;;   | 				);
;;   | 			}
;;   | 		}
;;   | 		const slice = data.subarray(offset, offset + 32);
;;   | 		const addr = Address.fromAbiEncoded(slice);
;;   | 		const hex = Address.toHex(addr);
;;   | 		return { value: hex, newOffset: offset + 32 };
;;   | 	}
;;   | 
;;   | 	if (type === "bool") {
;;   | 		if (offset + 32 > data.length) {
;;   | 			throw new AbiDecodingError("Data too small for bool");
;;   | 		}
;;   | 		for (let i = 0; i < 31; i++) {
;;   | 			if (data[offset + i] !== 0) {
;;   | 				throw new AbiDecodingError(
;;   | 					"Non-canonical bool: leading 31 bytes must be zero",
;;   | 				);
;;   | 			}
;;   | 		}
;;   | 		const last = data[offset + 31];
;;   | 		if (last !== 0 && last !== 1) {
;;   | 			throw new AbiDecodingError(
;;   | 				`Non-canonical bool: expected 0 or 1, got ${last}`,
;;   | 			);
;;   | 		}
;;   | 		return { value: last === 1, newOffset: offset + 32 };
;;   | 	}
;;   | 
;;   | 	// `function` is not in the Parameter type union but parseHumanReadable emits it.
;;   | 	if (/** @type {string} */ (type) === "function") {
;;   | 		// Solidity external function type: address (20) + selector (4) as bytes24.
;;   | 		return decodeFixedBytes(type, 24, data, offset, budget);
;;   | 	}
;;   | 
;;   | 	const bytesMatch = BYTES_N_REGEX.exec(type);
;;   | 	if (bytesMatch?.[1]) {
;;   | 		const size = Number(bytesMatch[1]);
;;   | 		if (size >= 1 && size <= 32) {
;;   | 			return decodeFixedBytes(type, size, data, offset, budget);
;;   | 		}
;;   | 	}
;;   | 
;;   | 	if (type === "bytes") {
;;   | 		const dataOffset = safeToNumber(
;;   | 			decodeUint256(data, offset),
;;   | 			"Bytes data offset",
;;   | 		);
;;   | 		const length = safeToNumber(
;;   | 			decodeUint256(data, dataOffset),
;;   | 			"Bytes length",
;;   | 		);
;;   | 		if (dataOffset + 32 + length > data.length) {
;;   | 			throw new AbiDecodingError("Data too small for bytes");
;;   | 		}
;;   | 		chargeBytes(length, budget);
;;   | 		const value = data.slice(dataOffset + 32, dataOffset + 32 + length);
;;   | 		return { value, newOffset: offset + 32 };
;;   | 	}
;;   | 
;;   | 	if (type === "string") {
;;   | 		const dataOffset = safeToNumber(
;;   | 			decodeUint256(data, offset),
;;   | 			"String data offset",
;;   | 		);
;;   | 		const length = safeToNumber(
;;   | 			decodeUint256(data, dataOffset),
;;   | 			"String length",
;;   | 		);
;;   | 		if (dataOffset + 32 + length > data.length) {
;;   | 			throw new AbiDecodingError("Data too small for string");
;;   | 		}
;;   | 		chargeBytes(length, budget);
;;   | 		const bytes = data.subarray(dataOffset + 32, dataOffset + 32 + length);
;;   | 		const value = textDecoder.decode(bytes);
;;   | 		return { value, newOffset: offset + 32 };
;;   | 	}
;;   | 
;;   | 	throw new AbiDecodingError(`Unsupported type: ${type}`);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_FPBV)
(define-sort Word () (_ BitVec 256))

(declare-const ab (_ BitVec 64))
(declare-const lb (_ BitVec 64))
(define-fun fpZero () Float64 (_ +zero 11 53))
(define-fun isNatural ((x Float64)) Bool
  (and (not (fp.isNaN x)) (not (fp.isInfinite x)) (fp.leq fpZero x) (fp.eq (fp.roundToIntegral RTZ x) x)))
(define-fun fromU ((x (_ BitVec 64))) Float64 ((_ to_fp_unsigned 11 53) RNE x))
(define-fun s () Float64 (fp.add RNE (fromU ab) (fromU #x0000000000000020)))
(define-fun exact () (_ BitVec 64) (bvadd ab #x0000000000000020))

;; ---- Hypotheses
; offset is a safe integer (safeToNumber)
(assert (bvule ab #x001fffffffffffff))
; data.length is a typed-array length
(assert (bvule lb #x001fffffffffffff))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> (bvule exact #x0020000000000000) (= ((_ fp.to_ubv 64) RTZ s) exact))
    (=> (bvugt exact #x0020000000000000) (fp.gt s (fromU lb)))
    (= (fp.gt s (fromU lb)) (bvugt exact lb)))))
(check-sat)
(exit)
