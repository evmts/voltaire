/**
 * Access key types. The index is the value on the wire.
 *
 * @type {readonly import('./KeyAuthorizationType.js').KeyAuthorizationType["type"][]}
 */
export const KEY_TYPES = Object.freeze(["secp256k1", "p256", "webAuthn"]);
