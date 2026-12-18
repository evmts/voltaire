import { Eip712TypeNotFoundError } from "./errors.js";

/**
 * Encode type string for EIP-712 hashing.
 *
 * Produces type encoding like "Mail(Person from,Person to,string contents)Person(string name,address wallet)"
 *
 * @see https://voltaire.tevm.sh/crypto for crypto documentation
 * @since 0.0.0
 * @param {string} primaryType - Primary type name to encode
 * @param {import('./EIP712Type.js').TypeDefinitions} types - Type definitions mapping
 * @returns {string} Encoded type string with primary type followed by referenced types in alphabetical order
 * @throws {Eip712TypeNotFoundError} If primaryType or any referenced type is not found
 * @example
 * ```javascript
 * import * as EIP712 from './crypto/EIP712/index.js';
 * const types = { Mail: [{ name: 'from', type: 'Person' }], Person: [{ name: 'name', type: 'string' }] };
 * const typeString = EIP712.encodeType('Mail', types);
 * // Returns: "Mail(Person from)Person(string name)"
 * ```
 */
export function encodeType(primaryType, types) {
	if (!types[primaryType]) {
		throw new Eip712TypeNotFoundError(`Type '${primaryType}' not found`, {
			code: -32602,
			context: { typeName: primaryType, availableTypes: Object.keys(types) },
			docsPath: "/crypto/eip712/encode-type#error-handling",
		});
	}

	/** @type {Set<string>} */
	const deps = new Set();
	/** @type {Set<string>} */
	const visited = new Set([primaryType]);

	/** @param {string} typeName */
	function collectDeps(typeName) {
		const typeProps = types[typeName];
		if (!typeProps) return;
		for (const prop of typeProps) {
			// Strip any array suffixes (e.g. "Person[]", "Person[2]", "Person[][]")
			const bracketIdx = prop.type.indexOf("[");
			const baseType =
				bracketIdx === -1 ? prop.type : prop.type.slice(0, bracketIdx);
			if (types[baseType] !== undefined && !visited.has(baseType)) {
				visited.add(baseType);
				deps.add(baseType);
				collectDeps(baseType);
			}
		}
	}

	collectDeps(primaryType);

	// EIP-712: primaryType followed by all transitively referenced types sorted alphabetically
	const orderedTypes = [primaryType, ...Array.from(deps).sort()];
	return orderedTypes
		.map((typeName) => {
			const typeProps = types[typeName];
			if (!typeProps) return "";
			const fields = typeProps.map((p) => `${p.type} ${p.name}`).join(",");
			return `${typeName}(${fields})`;
		})
		.join("");
}
