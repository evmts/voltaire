import { describe, expectTypeOf, it } from "vitest";
import type { TransactionEIP1559Constructor } from "./EIP1559/TransactionEIP1559Constructor.js";
import type { TransactionEIP1559Type } from "./EIP1559/TransactionEIP1559Type.js";
import type { TransactionEIP2930Constructor } from "./EIP2930/TransactionEIP2930Constructor.js";
import type { TransactionEIP2930Type } from "./EIP2930/TransactionEIP2930Type.js";
import type { TransactionEIP4844Constructor } from "./EIP4844/TransactionEIP4844Constructor.js";
import type { TransactionEIP4844Type } from "./EIP4844/TransactionEIP4844Type.js";
import type { TransactionEIP7702Constructor } from "./EIP7702/TransactionEIP7702Constructor.js";
import type { TransactionEIP7702Type } from "./EIP7702/TransactionEIP7702Type.js";
import type { TransactionLegacyConstructor } from "./Legacy/TransactionLegacyConstructor.js";
import type { TransactionLegacyType } from "./Legacy/TransactionLegacyType.js";
import * as Transaction from "./Transaction.js";

// The factories are JavaScript. If their JSDoc stops applying, the input decays
// to `any`, accepts everything, and each `@ts-expect-error` below is unused.
// Vitest also runs this file, so nothing here may call a factory.
describe("transaction factories keep their input and result types", () => {
	it("Legacy", () => {
		const create = Transaction.Legacy.TransactionLegacy;
		const build = (tx: Parameters<TransactionLegacyConstructor>[0]) =>
			create(tx);
		expectTypeOf(build).returns.toEqualTypeOf<TransactionLegacyType>();
		// @ts-expect-error A transaction needs its fields.
		const _incomplete = () => create({});
	});

	it("EIP-1559", () => {
		const create = Transaction.EIP1559.TransactionEIP1559;
		const build = (tx: Parameters<TransactionEIP1559Constructor>[0]) =>
			create(tx);
		expectTypeOf(build).returns.toEqualTypeOf<TransactionEIP1559Type>();
		// @ts-expect-error A transaction needs its fields.
		const _incomplete = () => create({});
	});

	it("EIP-2930", () => {
		const create = Transaction.EIP2930.TransactionEIP2930;
		const build = (tx: Parameters<TransactionEIP2930Constructor>[0]) =>
			create(tx);
		expectTypeOf(build).returns.toEqualTypeOf<TransactionEIP2930Type>();
		// @ts-expect-error A transaction needs its fields.
		const _incomplete = () => create({});
	});

	it("EIP-4844", () => {
		const create = Transaction.EIP4844.TransactionEIP4844;
		const build = (tx: Parameters<TransactionEIP4844Constructor>[0]) =>
			create(tx);
		expectTypeOf(build).returns.toEqualTypeOf<TransactionEIP4844Type>();
		// @ts-expect-error A transaction needs its fields.
		const _incomplete = () => create({});
		const parse = (bytes: Uint8Array) => create.deserialize(bytes);
		expectTypeOf(parse).returns.toEqualTypeOf<TransactionEIP4844Type>();
		// @ts-expect-error Serialized transactions are bytes.
		const _hex = () => create.deserialize("0x03");
	});

	it("EIP-7702", () => {
		const create = Transaction.EIP7702.TransactionEIP7702;
		const build = (tx: Parameters<TransactionEIP7702Constructor>[0]) =>
			create(tx);
		expectTypeOf(build).returns.toEqualTypeOf<TransactionEIP7702Type>();
		// @ts-expect-error A transaction needs its fields.
		const _incomplete = () => create({});
	});
});
