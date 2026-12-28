import { describe, expectTypeOf, it } from "vitest";
import type { toU256 } from "../Address/Address.wasm.js";
import type { Uint256Type } from "../Uint/Uint256Type.js";
import type { TransactionEIP1559 } from "./EIP1559/EIP1559.js";
import type { TransactionEIP1559Constructor } from "./EIP1559/TransactionEIP1559Constructor.js";
import type { TransactionEIP2930 } from "./EIP2930/EIP2930.js";
import type { TransactionEIP2930Constructor } from "./EIP2930/TransactionEIP2930Constructor.js";
import type { TransactionEIP4844 } from "./EIP4844/TransactionEIP4844.js";
import type { TransactionEIP4844Constructor } from "./EIP4844/TransactionEIP4844Constructor.js";
import type { TransactionEIP7702 } from "./EIP7702/TransactionEIP7702.js";
import type { TransactionEIP7702Constructor } from "./EIP7702/TransactionEIP7702Constructor.js";
import type { TransactionLegacy } from "./Legacy/TransactionLegacy.js";
import type { TransactionLegacyConstructor } from "./Legacy/TransactionLegacyConstructor.js";

// The JS factories must publish their declared constructor types on every
// supported TypeScript version, not types inferred from the implementation.
describe("transaction factory declarations", () => {
	it("EIP1559 publishes its constructor type", () => {
		expectTypeOf<
			typeof TransactionEIP1559
		>().toEqualTypeOf<TransactionEIP1559Constructor>();
	});

	it("EIP2930 publishes its constructor type", () => {
		expectTypeOf<
			typeof TransactionEIP2930
		>().toEqualTypeOf<TransactionEIP2930Constructor>();
	});

	it("EIP4844 publishes its constructor type", () => {
		expectTypeOf<
			typeof TransactionEIP4844
		>().toEqualTypeOf<TransactionEIP4844Constructor>();
	});

	it("EIP7702 publishes its constructor type", () => {
		expectTypeOf<
			typeof TransactionEIP7702
		>().toEqualTypeOf<TransactionEIP7702Constructor>();
	});

	it("Legacy publishes its constructor type", () => {
		expectTypeOf<
			typeof TransactionLegacy
		>().toEqualTypeOf<TransactionLegacyConstructor>();
	});

	it("accepts bytes in the blob transaction decoder", () => {
		expectTypeOf<typeof TransactionEIP4844.deserialize>()
			.parameter(0)
			.toEqualTypeOf<Uint8Array>();
	});

	it("retains the unsigned integer brand for WASM addresses", () => {
		expectTypeOf<typeof toU256>().returns.toEqualTypeOf<Uint256Type>();
	});
});
