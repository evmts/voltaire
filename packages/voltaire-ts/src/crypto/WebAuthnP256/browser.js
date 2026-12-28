/**
 * Global object typed as a browser page.
 *
 * Read its members when a function runs, not when the module loads: they do not
 * exist on servers or React Native, where callers pass their own values.
 *
 * @type {import('./WebAuthnP256Type.js').BrowserGlobals}
 */
export const browser = /** @type {never} */ (globalThis);
