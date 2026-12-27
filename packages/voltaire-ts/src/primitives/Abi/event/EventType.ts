import type { HashType } from "../../Hash/HashType.js";
import type { Parameter, ParametersToObject } from "../Parameter.js";

export type EventType<
	TName extends string = string,
	TInputs extends readonly Parameter[] = readonly Parameter[],
> = {
	type: "event";
	name: TName;
	inputs: TInputs;
	anonymous?: boolean;
};

export type EncodeTopicsArgs<TInputs extends readonly Parameter[]> = Partial<
	ParametersToObject<TInputs>
>;

type HashedInput = {
	readonly indexed: true;
	readonly type: "string" | "bytes" | "tuple" | `${string}]`;
};

export type DecodeLogResult<TInputs extends readonly Parameter[]> = {
	[K in keyof ParametersToObject<TInputs>]: K extends Extract<
		TInputs[number],
		HashedInput
	>["name"]
		? HashType
		: ParametersToObject<TInputs>[K];
};
