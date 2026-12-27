const textEncoder = new TextEncoder();

/**
 * Factory: Create ENS namehash function with explicit crypto dependency
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(name: import('./EnsType.js').EnsType) => Uint8Array} Function that computes ENS namehash
 */
export function Namehash({ keccak256 }) {
	/**
	 * Compute ENS namehash for a given name
	 *
	 * Implements EIP-137: namehash(name) = keccak256(namehash(parent) ‖ labelhash(label))
	 * Empty string has hash of 32 zero bytes.
	 *
	 * @param {import('./EnsType.js').EnsType} name - ENS name
	 * @returns {Uint8Array} - ENS namehash as bytes
	 */
	return function namehash(name) {
		// Start with root hash (32 zero bytes)
		/** @type {Uint8Array} */
		let hash = new Uint8Array(32);

		// Empty string returns root hash
		if (!name || name.length === 0) {
			return hash;
		}

		// Split into labels and process in reverse order using one reusable 64B buffer
		const labels = name.split(".");
		const combined = new Uint8Array(64);

		for (let i = labels.length - 1; i >= 0; i--) {
			const label = labels[i];
			if (label === undefined || label.length === 0) continue;

			const labelHash = keccak256(textEncoder.encode(label));
			combined.set(hash, 0);
			combined.set(labelHash, 32);
			hash = keccak256(combined);
		}

		return hash;
	};
}
