import { expectTypeOf, it } from "vitest";
import {
	CANCUN,
	gte,
	Hardfork,
	type HardforkType,
	SHANGHAI,
	supportsBlobs,
} from "./index.js";

it("requires both branded operands for positional comparisons", () => {
	expectTypeOf(gte).parameters.toEqualTypeOf<[HardforkType, HardforkType]>();
	expectTypeOf(Hardfork.gte(CANCUN, SHANGHAI)).toBeBoolean();
	expectTypeOf(gte.call(CANCUN, SHANGHAI)).toBeBoolean();
});

it("requires a branded fork for positional feature checks", () => {
	expectTypeOf(supportsBlobs).parameters.toEqualTypeOf<[HardforkType]>();
	expectTypeOf(supportsBlobs(CANCUN)).toBeBoolean();
	expectTypeOf(Hardfork.supportsBlobs.call(CANCUN)).toBeBoolean();
});
