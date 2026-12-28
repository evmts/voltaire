export * from "./constants.js";
export * from "./Uint256Type.js";

// Import core methods
import { bitLength } from "./bitLength.js";
import { bitwiseAnd } from "./bitwiseAnd.js";
import { bitwiseNot } from "./bitwiseNot.js";
import { bitwiseOr } from "./bitwiseOr.js";
import { bitwiseXor } from "./bitwiseXor.js";
import { MAX, MIN, ONE, SIZE, ZERO } from "./constants.js";
import { dividedBy } from "./dividedBy.js";
import { equals } from "./equals.js";
import { from } from "./from.js";
import { fromAbiEncoded } from "./fromAbiEncoded.js";
import { fromBigInt } from "./fromBigInt.js";
import { fromBytes } from "./fromBytes.js";
import { fromHex } from "./fromHex.js";
import { fromNumber } from "./fromNumber.js";
import { greaterThan } from "./greaterThan.js";
import { greaterThanOrEqual } from "./greaterThanOrEqual.js";
import { isValid } from "./isValid.js";
import { isZero } from "./isZero.js";
import { leadingZeros } from "./leadingZeros.js";
import { lessThan } from "./lessThan.js";
import { lessThanOrEqual } from "./lessThanOrEqual.js";
import { maximum } from "./maximum.js";
import { minimum } from "./minimum.js";
import { minus } from "./minus.js";
import { minusChecked } from "./minusChecked.js";
import { minusWrapping } from "./minusWrapping.js";
import { modulo } from "./modulo.js";
import { notEquals } from "./notEquals.js";
import { plus } from "./plus.js";
import { plusChecked } from "./plusChecked.js";
import { plusWrapping } from "./plusWrapping.js";
import { popCount } from "./popCount.js";
import { shiftLeft } from "./shiftLeft.js";
import { shiftRight } from "./shiftRight.js";
import { times } from "./times.js";
import { timesChecked } from "./timesChecked.js";
import { timesWrapping } from "./timesWrapping.js";
import { toAbiEncoded } from "./toAbiEncoded.js";
import { toBigInt } from "./toBigInt.js";
import { toBytes } from "./toBytes.js";
import { toHex } from "./toHex.js";
import { toNumber } from "./toNumber.js";
import { toPower } from "./toPower.js";
// biome-ignore lint/suspicious/noShadowRestrictedNames: toString is the intended API name for this primitive
import { toString } from "./toString.js";
import { tryFrom } from "./tryFrom.js";

// Export individual functions
export {
	bitLength,
	bitwiseAnd,
	bitwiseNot,
	bitwiseOr,
	bitwiseXor,
	dividedBy,
	equals,
	from,
	fromAbiEncoded,
	fromBigInt,
	fromBytes,
	fromHex,
	fromNumber,
	greaterThan,
	greaterThanOrEqual,
	isValid,
	isZero,
	leadingZeros,
	lessThan,
	lessThanOrEqual,
	maximum,
	minimum,
	minus,
	minusChecked,
	minusWrapping,
	modulo,
	notEquals,
	plus,
	plusChecked,
	plusWrapping,
	popCount,
	shiftLeft,
	shiftRight,
	times,
	timesChecked,
	timesWrapping,
	toAbiEncoded,
	toBigInt,
	toBytes,
	toHex,
	toNumber,
	toPower,
	toString,
	tryFrom,
};

/**
 * @typedef {import('./Uint256Type.js').Uint256Type} Uint256Type
 * @typedef {import('./UintConstructor.js').UintConstructor} UintConstructor
 */

/**
 * Factory function for creating Uint instances
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @param {bigint | number | string} value - bigint, integer number, or decimal/hex string
 * @returns {Uint256Type} Uint256 value
 * @throws {import('../errors/index.js').InvalidFormatError} If value is not a valid integer
 * @throws {import('../errors/index.js').IntegerUnderflowError} If value is negative
 * @throws {import('../errors/index.js').IntegerOverflowError} If value exceeds 2^256-1
 * @example
 * ```javascript
 * import { Uint } from './primitives/Uint/Uint.js';
 * const a = Uint(255n);
 * const b = Uint('0xff');
 * Uint.equals(a, b); // true
 * ```
 */
export function Uint(value) {
	return from(value);
}

/** @param {bigint | number | string} value */
Uint.from = (value) => from(value);
/** @param {string} value */
Uint.fromHex = (value) => fromHex(value);
/** @param {bigint} value */
Uint.fromBigInt = (value) => fromBigInt(value);
/** @param {number} value */
Uint.fromNumber = (value) => fromNumber(value);
/** @param {Uint8Array} value */
Uint.fromBytes = (value) => fromBytes(value);
/** @param {Uint8Array} value */
Uint.fromAbiEncoded = (value) => fromAbiEncoded(value);

Uint.tryFrom = tryFrom;
Uint.isValid = isValid;
Uint.toHex = toHex;
Uint.toBigInt = toBigInt;
Uint.toNumber = toNumber;
Uint.toBytes = toBytes;
Uint.toAbiEncoded = toAbiEncoded;
Uint.toString = toString;
Uint.plus = plus;
Uint.minus = minus;
Uint.times = times;
Uint.plusChecked = plusChecked;
Uint.minusChecked = minusChecked;
Uint.timesChecked = timesChecked;
Uint.plusWrapping = plusWrapping;
Uint.minusWrapping = minusWrapping;
Uint.timesWrapping = timesWrapping;
Uint.dividedBy = dividedBy;
Uint.modulo = modulo;
Uint.toPower = toPower;
Uint.bitwiseAnd = bitwiseAnd;
Uint.bitwiseOr = bitwiseOr;
Uint.bitwiseXor = bitwiseXor;
Uint.bitwiseNot = bitwiseNot;
Uint.shiftLeft = shiftLeft;
Uint.shiftRight = shiftRight;
Uint.equals = equals;
Uint.notEquals = notEquals;
Uint.lessThan = lessThan;
Uint.lessThanOrEqual = lessThanOrEqual;
Uint.greaterThan = greaterThan;
Uint.greaterThanOrEqual = greaterThanOrEqual;
Uint.isZero = isZero;
Uint.minimum = minimum;
Uint.maximum = maximum;
Uint.bitLength = bitLength;
Uint.leadingZeros = leadingZeros;
Uint.popCount = popCount;
Uint.SIZE = SIZE;

Uint.prototype.toHex = Function.prototype.call.bind(toHex);
Uint.prototype.toBigInt = Function.prototype.call.bind(toBigInt);
Uint.prototype.toNumber = Function.prototype.call.bind(toNumber);
Uint.prototype.toBytes = Function.prototype.call.bind(toBytes);
Uint.prototype.toAbiEncoded = Function.prototype.call.bind(toAbiEncoded);
Uint.prototype.toString = Function.prototype.call.bind(toString);
Uint.prototype.plus = Function.prototype.call.bind(plus);
Uint.prototype.minus = Function.prototype.call.bind(minus);
Uint.prototype.times = Function.prototype.call.bind(times);
Uint.prototype.plusChecked = Function.prototype.call.bind(plusChecked);
Uint.prototype.minusChecked = Function.prototype.call.bind(minusChecked);
Uint.prototype.timesChecked = Function.prototype.call.bind(timesChecked);
Uint.prototype.plusWrapping = Function.prototype.call.bind(plusWrapping);
Uint.prototype.minusWrapping = Function.prototype.call.bind(minusWrapping);
Uint.prototype.timesWrapping = Function.prototype.call.bind(timesWrapping);
Uint.prototype.dividedBy = Function.prototype.call.bind(dividedBy);
Uint.prototype.modulo = Function.prototype.call.bind(modulo);
Uint.prototype.toPower = Function.prototype.call.bind(toPower);
Uint.prototype.bitwiseAnd = Function.prototype.call.bind(bitwiseAnd);
Uint.prototype.bitwiseOr = Function.prototype.call.bind(bitwiseOr);
Uint.prototype.bitwiseXor = Function.prototype.call.bind(bitwiseXor);
Uint.prototype.bitwiseNot = Function.prototype.call.bind(bitwiseNot);
Uint.prototype.shiftLeft = Function.prototype.call.bind(shiftLeft);
Uint.prototype.shiftRight = Function.prototype.call.bind(shiftRight);
Uint.prototype.equals = Function.prototype.call.bind(equals);
Uint.prototype.notEquals = Function.prototype.call.bind(notEquals);
Uint.prototype.lessThan = Function.prototype.call.bind(lessThan);
Uint.prototype.lessThanOrEqual = Function.prototype.call.bind(lessThanOrEqual);
Uint.prototype.greaterThan = Function.prototype.call.bind(greaterThan);
Uint.prototype.greaterThanOrEqual =
	Function.prototype.call.bind(greaterThanOrEqual);
Uint.prototype.isZero = Function.prototype.call.bind(isZero);
Uint.prototype.minimum = Function.prototype.call.bind(minimum);
Uint.prototype.maximum = Function.prototype.call.bind(maximum);
Uint.prototype.bitLength = Function.prototype.call.bind(bitLength);
Uint.prototype.leadingZeros = Function.prototype.call.bind(leadingZeros);
Uint.prototype.popCount = Function.prototype.call.bind(popCount);

// Attach constants
Uint.MAX = MAX;
Uint.MIN = MIN;
Uint.ZERO = ZERO;
Uint.ONE = ONE;
Uint.SIZE = SIZE;
