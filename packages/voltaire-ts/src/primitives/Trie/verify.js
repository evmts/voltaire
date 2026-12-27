import { decodePath } from "./encodePath.js";
import { commonPrefixLength, keyToNibbles } from "./nibbles.js";

/**
 * @typedef {{ keccak256: (data: Uint8Array) => Uint8Array; rlpDecode: (bytes: Uint8Array, stream?: boolean) => any }} VerifyDeps
 */

/**
 * Factory: create a verify function with injected crypto.
 *
 * @param {VerifyDeps} deps
 * @returns {(rootHash: Uint8Array, key: Uint8Array, proof: ReadonlyArray<Uint8Array>) => { value: Uint8Array | null; valid: boolean }}
 */
export function Verify(deps) {
	const { keccak256 } = deps;

	/**
	 * Verify a Merkle proof against a root hash.
	 *
	 * @param {Uint8Array} rootHash - Expected 32-byte root hash
	 * @param {Uint8Array} key - Key to verify
	 * @param {ReadonlyArray<Uint8Array>} proof - Array of RLP-encoded nodes
	 * @returns {{ value: Uint8Array | null; valid: boolean }}
	 */
	// biome-ignore lint/complexity/noExcessiveCognitiveComplexity: inherently complex algorithm
	return function verify(rootHash, key, proof) {
		if (rootHash.length !== 32 || proof.length === 0) {
			return { value: null, valid: false };
		}

		const nibbles = keyToNibbles(key);
		let nibbleIdx = 0;

		// rootHash() always returns 32-byte keccak, even for inline nodes,
		// so we always hash the first proof node for comparison.
		const firstNode = /** @type {Uint8Array} */ (proof[0]);
		const firstNodeHash = keccak256(firstNode);
		if (!bytesEqual(firstNodeHash, rootHash)) {
			return { value: null, valid: false };
		}

		/** @type {Uint8Array} */
		let expectedHash = rootHash;

		for (let i = 0; i < proof.length; i++) {
			const nodeRlp = /** @type {Uint8Array} */ (proof[i]);
			const isLast = i === proof.length - 1;

			if (i > 0 && !matchesExpectedNode(nodeRlp, expectedHash, keccak256)) {
				return { value: null, valid: false };
			}

			const items = decodeRlpList(nodeRlp);
			if (!items) return { value: null, valid: false };

			if (items.length === 17) {
				if (nibbleIdx >= nibbles.length) {
					if (!isLast) return { value: null, valid: false };
					const val = /** @type {Uint8Array} */ (items[16]);
					return { value: val.length > 0 ? val : null, valid: true };
				}
				const nibbleVal = /** @type {number} */ (nibbles[nibbleIdx]);
				const childRef = /** @type {Uint8Array} */ (items[nibbleVal]);
				nibbleIdx++;

				if (childRef.length === 0) {
					return isLast
						? { value: null, valid: true }
						: { value: null, valid: false };
				}

				expectedHash = childRef;
			} else if (items.length === 2) {
				const path = /** @type {Uint8Array} */ (items[0]);
				if (path.length === 0) return { value: null, valid: false };
				const { nibbles: pathNibbles, isLeaf } = decodePath(path);
				const remaining = nibbles.subarray(nibbleIdx);

				if (isLeaf) {
					if (!isLast) return { value: null, valid: false };
					if (
						pathNibbles.length === remaining.length &&
						commonPrefixLength(pathNibbles, remaining) === remaining.length
					) {
						return { value: /** @type {Uint8Array} */ (items[1]), valid: true };
					}
					return { value: null, valid: true };
				}

				const prefixLen = commonPrefixLength(pathNibbles, remaining);
				if (prefixLen !== pathNibbles.length) {
					return isLast
						? { value: null, valid: true }
						: { value: null, valid: false };
				}
				nibbleIdx += pathNibbles.length;
				expectedHash = /** @type {Uint8Array} */ (items[1]);
			} else {
				return { value: null, valid: false };
			}
		}

		return { value: null, valid: false };
	};
}

/**
 * Verify a child proof node matches the parent's expected reference.
 * Per Yellow Paper Appendix D, 32-byte references are keccak256 hashes of
 * nodes with RLP length >= 32; references < 32 bytes are inline raw RLP.
 *
 * @param {Uint8Array} nodeRlp
 * @param {Uint8Array} expectedRef
 * @param {(data: Uint8Array) => Uint8Array} keccak256
 * @returns {boolean}
 */
function matchesExpectedNode(nodeRlp, expectedRef, keccak256) {
	if (expectedRef.length === 32) {
		if (nodeRlp.length < 32) return false;
		return bytesEqual(keccak256(nodeRlp), expectedRef);
	}
	if (expectedRef.length > 0 && expectedRef.length < 32) {
		return bytesEqual(nodeRlp, expectedRef);
	}
	return false;
}

/**
 * Decode a canonical big-endian RLP length field without 32-bit shift overflow.
 *
 * @param {Uint8Array} data
 * @param {number} start
 * @param {number} lenOfLen
 * @param {number} limit
 * @returns {number | null}
 */
function readCanonicalRlpLength(data, start, lenOfLen, limit) {
	if (lenOfLen === 0 || lenOfLen > 4 || start + lenOfLen > limit) return null;
	if (data[start] === 0) return null;
	let length = 0;
	for (let i = 0; i < lenOfLen; i++) {
		length = length * 256 + /** @type {number} */ (data[start + i]);
	}
	if (length < 56 || start + lenOfLen + length > limit) return null;
	return length;
}

/**
 * Decode a single canonical RLP item starting at `pos` within `data[0..end]`.
 * @param {Uint8Array} data
 * @param {number} pos
 * @param {number} end
 * @returns {{ item: Uint8Array, nextPos: number } | null}
 */
function decodeRlpItem(data, pos, end) {
	const b = /** @type {number} */ (data[pos]);
	if (b < 0x80) {
		return { item: data.subarray(pos, pos + 1), nextPos: pos + 1 };
	}
	if (b <= 0xb7) {
		const len = b - 0x80;
		const nextPos = pos + 1 + len;
		if (nextPos > end) return null;
		if (len === 1 && /** @type {number} */ (data[pos + 1]) < 0x80) return null;
		return { item: data.subarray(pos + 1, nextPos), nextPos };
	}
	if (b <= 0xbf) {
		const lenOfLen = b - 0xb7;
		const strLen = readCanonicalRlpLength(data, pos + 1, lenOfLen, end);
		if (strLen === null) return null;
		const payloadStart = pos + 1 + lenOfLen;
		const nextPos = payloadStart + strLen;
		return { item: data.subarray(payloadStart, nextPos), nextPos };
	}
	if (b <= 0xf7) {
		const nextPos = pos + 1 + (b - 0xc0);
		if (nextPos > end) return null;
		return { item: data.subarray(pos, nextPos), nextPos };
	}
	const lenOfLen = b - 0xf7;
	const nestedLen = readCanonicalRlpLength(data, pos + 1, lenOfLen, end);
	if (nestedLen === null) return null;
	const nextPos = pos + 1 + lenOfLen + nestedLen;
	return { item: data.subarray(pos, nextPos), nextPos };
}

/**
 * Simple canonical RLP list decoder — returns array of Uint8Array items.
 * Only handles flat lists (branch = 17 items, leaf/ext = 2 items).
 *
 * @param {Uint8Array} data
 * @returns {Uint8Array[] | null}
 */
function decodeRlpList(data) {
	if (data.length === 0) return null;
	const prefix = /** @type {number} */ (data[0]);
	if (prefix < 0xc0) return null;

	let listLen;
	let offset;
	if (prefix <= 0xf7) {
		listLen = prefix - 0xc0;
		offset = 1;
	} else {
		const lenOfLen = prefix - 0xf7;
		const parsed = readCanonicalRlpLength(data, 1, lenOfLen, data.length);
		if (parsed === null) return null;
		listLen = parsed;
		offset = 1 + lenOfLen;
	}

	const end = offset + listLen;
	if (end !== data.length) return null;

	/** @type {Uint8Array[]} */
	const items = [];
	let pos = offset;
	while (pos < end) {
		const decoded = decodeRlpItem(data, pos, end);
		if (!decoded) return null;
		items.push(decoded.item);
		pos = decoded.nextPos;
	}

	return pos === end ? items : null;
}

/**
 * @param {Uint8Array} a
 * @param {Uint8Array} b
 * @returns {boolean}
 */
function bytesEqual(a, b) {
	if (a.length !== b.length) return false;
	for (let i = 0; i < a.length; i++) {
		if (a[i] !== b[i]) return false;
	}
	return true;
}
