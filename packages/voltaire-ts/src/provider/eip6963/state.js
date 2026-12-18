/**
 * Shared state for EIP-6963 provider discovery
 *
 * Module-scoped state for tracking discovered providers and listeners.
 *
 * @module provider/eip6963/state
 */

/**
 * Map of uuid -> ProviderDetail for deduplication
 * @type {Map<string, import('./types.js').ProviderDetailType>}
 */
export const providers = new Map();

/**
 * Set of listener functions
 * @type {Set<import('./types.js').ProviderListener>}
 */
export const listeners = new Set();

/**
 * Whether we're currently listening for announcements
 * @type {boolean}
 */
export let listening = false;

/**
 * Active announce listener reference so reset() can detach it cleanly.
 * @type {((event: Event) => void) | null}
 */
export let activeAnnounceListener = null;

/**
 * Set listening state and optional active handler
 * @param {boolean} value
 * @param {((event: Event) => void) | null} [handler]
 */
export function setListening(value, handler) {
	listening = value;
	if (handler !== undefined) {
		activeAnnounceListener = handler;
	} else if (!value) {
		activeAnnounceListener = null;
	}
}

/**
 * Notify all listeners of current state
 */
export function notify() {
	const snapshot = [...providers.values()];
	for (const listener of listeners) {
		try {
			listener(snapshot);
		} catch {
			// Ignore listener errors
		}
	}
}

/**
 * Clear all state (for testing) and detach active window listener if attached
 */
export function reset() {
	if (
		listening &&
		activeAnnounceListener &&
		typeof globalThis.removeEventListener === "function"
	) {
		globalThis.removeEventListener(
			"eip6963:announceProvider",
			activeAnnounceListener,
		);
	}
	providers.clear();
	listeners.clear();
	listening = false;
	activeAnnounceListener = null;
}
