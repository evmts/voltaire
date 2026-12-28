import { toBytes as hexToBytes } from "../../../primitives/Hex/toBytes.js";
import { Eip712InvalidDomainError } from "../errors.js";

/**
 * Canonical EIP-712 domain field order per EIP-712 spec
 */
const CANONICAL_DOMAIN_ORDER = [
	"name",
	"version",
	"chainId",
	"verifyingContract",
	"salt",
];

/**
 * All possible EIP-712 domain fields
 * @type {Record<string, {name: string, type: string}>}
 */
const DOMAIN_FIELD_TYPES = {
	name: { name: "name", type: "string" },
	version: { name: "version", type: "string" },
	chainId: { name: "chainId", type: "uint256" },
	verifyingContract: { name: "verifyingContract", type: "address" },
	salt: { name: "salt", type: "bytes32" },
};

const DOMAIN_DOCS_PATH = "/crypto/eip712/domain#error-handling";

/**
 * @param {string} message
 * @param {Record<string, unknown>} context
 */
const throwInvalidDomain = (message, context) => {
	throw new Eip712InvalidDomainError(message, {
		code: -32602,
		context,
		docsPath: DOMAIN_DOCS_PATH,
	});
};

/**
 * @param {unknown} value
 * @returns {boolean}
 */
const isByteLike = (value) =>
	value instanceof Uint8Array ||
	typeof value === "string" ||
	(typeof value === "object" && value !== null && "length" in value);

/**
 * @param {unknown} value
 * @returns {boolean}
 */
const isChainIdType = (value) =>
	typeof value === "bigint" ||
	typeof value === "number" ||
	value instanceof Uint8Array;

/**
 * @param {unknown} value
 */
const validateName = (value) => {
	if (typeof value !== "string") {
		throwInvalidDomain(
			`Invalid domain field: 'name' must be a string, got ${typeof value}`,
			{
				field: "name",
				value,
				expectedType: "string",
			},
		);
	}
};

/**
 * @param {unknown} value
 */
const validateVersion = (value) => {
	if (typeof value !== "string") {
		throwInvalidDomain(
			`Invalid domain field: 'version' must be a string, got ${typeof value}`,
			{
				field: "version",
				value,
				expectedType: "string",
			},
		);
	}
};

/**
 * @param {unknown} value
 */
const validateChainId = (value) => {
	if (!isChainIdType(value)) {
		throwInvalidDomain(
			`Invalid domain field: 'chainId' must be a bigint, number, or Uint8Array, got ${typeof value}`,
			{
				field: "chainId",
				value,
				expectedType: "bigint | number | Uint8Array",
			},
		);
	}
};

/**
 * @param {unknown} value
 */
const validateVerifyingContract = (value) => {
	if (!isByteLike(value)) {
		throwInvalidDomain(
			`Invalid domain field: 'verifyingContract' must be an address (Uint8Array or hex string), got ${typeof value}`,
			{
				field: "verifyingContract",
				value,
				expectedType: "address",
			},
		);
	}
	if (value instanceof Uint8Array && value.length !== 20) {
		throwInvalidDomain(
			`Invalid domain field: 'verifyingContract' must be 20 bytes, got ${value.length} bytes`,
			{
				field: "verifyingContract",
				value,
				expectedLength: 20,
				actualLength: value.length,
			},
		);
	}
};

/**
 * @param {unknown} value
 */
const validateSalt = (value) => {
	if (!isByteLike(value)) {
		throwInvalidDomain(
			`Invalid domain field: 'salt' must be bytes32 (Uint8Array or hex string), got ${typeof value}`,
			{
				field: "salt",
				value,
				expectedType: "bytes32",
			},
		);
	}
	if (value instanceof Uint8Array && value.length !== 32) {
		throwInvalidDomain(
			`Invalid domain field: 'salt' must be 32 bytes, got ${value.length} bytes`,
			{
				field: "salt",
				value,
				expectedLength: 32,
				actualLength: value.length,
			},
		);
	}
};

/** @type {Record<string, (value: unknown) => void>} */
const DOMAIN_FIELD_VALIDATORS = {
	name: validateName,
	version: validateVersion,
	chainId: validateChainId,
	verifyingContract: validateVerifyingContract,
	salt: validateSalt,
};

/**
 * Validate EIP712Domain field values.
 *
 * @param {string} field - Field name
 * @param {unknown} value - Field value
 * @throws {Eip712InvalidDomainError} If field value is invalid
 */
function validateDomainField(field, value) {
	const validator = DOMAIN_FIELD_VALIDATORS[field];
	if (!validator) {
		throwInvalidDomain(`Unknown domain field: '${field}'`, {
			field,
			value,
			validFields: Object.keys(DOMAIN_FIELD_TYPES),
		});
		return;
	}
	validator(value);
}

/**
 * Normalize a validated domain value into the representation expected by encodeValue.
 * @param {string} key
 * @param {unknown} value
 * @returns {import('../EIP712Type.js').MessageValue}
 */
function normalizeDomainValue(key, value) {
	if (key === "chainId" && value instanceof Uint8Array) {
		let acc = 0n;
		for (let i = 0; i < value.length; i++) {
			acc = (acc << 8n) | BigInt(value[i] ?? 0);
		}
		return acc;
	}
	if (
		(key === "verifyingContract" || key === "salt") &&
		typeof value === "string"
	) {
		const expectedLen = key === "verifyingContract" ? 20 : 32;
		/** @type {Uint8Array} */
		let bytes;
		try {
			bytes = hexToBytes(
				/** @type {import('../../../primitives/Hex/HexType.js').HexType} */ (
					value
				),
			);
		} catch {
			throwInvalidDomain(
				`Invalid domain field: '${key}' must be a valid ${expectedLen}-byte hex string`,
				{ field: key, value, expectedLength: expectedLen },
			);
			throw new Error("unreachable");
		}
		if (bytes.length !== expectedLen) {
			throwInvalidDomain(
				`Invalid domain field: '${key}' must be ${expectedLen} bytes, got ${bytes.length} bytes`,
				{
					field: key,
					value,
					expectedLength: expectedLen,
					actualLength: bytes.length,
				},
			);
		}
		return /** @type {import('../EIP712Type.js').MessageValue} */ (bytes);
	}
	return /** @type {import('../EIP712Type.js').MessageValue} */ (value);
}

/**
 * Factory: Hash EIP-712 domain separator.
 *
 * Only includes fields that are defined in the domain object.
 * Validates that all fields have correct types per EIP-712 spec.
 *
 * @see https://voltaire.tevm.sh/crypto for crypto documentation
 * @since 0.0.0
 * @param {Object} deps - Crypto dependencies
 * @param {(primaryType: string, data: import('../EIP712Type.js').Message, types: import('../EIP712Type.js').TypeDefinitions) => import('../../../primitives/Hash/index.js').HashType} deps.hashStruct - Hash struct function
 * @returns {(domain: import('../EIP712Type.js').Domain) => import('../../../primitives/Hash/index.js').HashType} Function that hashes domain
 * @throws {Eip712InvalidDomainError} If domain field is unknown, or has an invalid type, length or hex string
 * @throws {Eip712EncodingError} If a field value cannot be encoded, for example a negative or fractional chainId (thrown by deps.hashStruct)
 * @example
 * ```javascript
 * import { HashDomain, hashStruct } from './crypto/EIP712/index.js';
 * const hashDomain = HashDomain({ hashStruct });
 * const domainSeparator = hashDomain({ name: 'MyApp', version: '1', chainId: 1n });
 * console.log(domainSeparator.length); // 32
 * ```
 */
export function Hash({ hashStruct }) {
	return function hash(domain) {
		const record = /** @type {Record<string, unknown>} */ (
			/** @type {unknown} */ (domain)
		);
		// Validate all defined keys (rejecting unknown domain fields)
		for (const key of Object.keys(record)) {
			const value = record[key];
			if (value !== undefined) {
				validateDomainField(key, value);
			}
		}

		// Build EIP712Domain type & values in canonical EIP-712 order
		/** @type {Record<string, import('../EIP712Type.js').MessageValue>} */
		const filteredDomain = {};
		/** @type {Array<{name: string, type: string}>} */
		const domainFields = [];

		for (const key of CANONICAL_DOMAIN_ORDER) {
			const value = record[key];
			if (value !== undefined) {
				filteredDomain[key] = normalizeDomainValue(key, value);
				const fieldDef = DOMAIN_FIELD_TYPES[key];
				if (fieldDef) {
					domainFields.push(fieldDef);
				}
			}
		}

		/** @type {import('../EIP712Type.js').TypeDefinitions} */
		const domainTypes = {
			EIP712Domain: domainFields,
		};

		return hashStruct("EIP712Domain", filteredDomain, domainTypes);
	};
}
