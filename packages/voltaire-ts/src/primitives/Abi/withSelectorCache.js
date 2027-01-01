import { keccak256String } from "../Hash/index.js";

/**
 * Last signature hash per ABI item. Weak keys, so entries die with their item.
 *
 * @type {WeakMap<object, { signature: string, hash: import('../Hash/HashType.js').HashType }>}
 */
const cache = new WeakMap();

/**
 * Wire a GetSelector factory to keccak256, hashing each ABI item's signature once.
 *
 * The signature is still rebuilt on every call and must equal the cached one, so
 * editing an item in place (name, type, nested component) never yields a stale
 * selector. The cached hash is copied, so callers may mutate what they receive.
 *
 * @internal
 * @template {(deps: { keccak256String: (str: string) => import('../Hash/HashType.js').HashType }) => (item: object) => Uint8Array} Factory
 * @param {Factory} GetSelector - Function or event selector factory
 * @returns {ReturnType<Factory>} getSelector with the factory's own signature
 */
export function withSelectorCache(GetSelector) {
	/** @param {object} item */
	const getSelector = (item) =>
		GetSelector({
			keccak256String: (signature) => {
				let entry = cache.get(item);
				if (entry?.signature !== signature) {
					entry = { signature, hash: keccak256String(signature) };
					cache.set(item, entry);
				}
				return /** @type {import('../Hash/HashType.js').HashType} */ (
					entry.hash.slice()
				);
			},
		})(item);
	return /** @type {ReturnType<Factory>} */ (getSelector);
}
