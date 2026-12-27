import { describe, expect, it } from "vitest";
import {
	BlockRangeTooLargeError,
	BlockStreamAbortedError,
	EventStreamAbortedError,
	StreamAbortedError,
	UnrecoverableReorgError,
} from "./errors.js";

describe("stream/errors", () => {
	it("preserves inheritance hierarchy and error properties", () => {
		const base = new StreamAbortedError();
		expect(base).toBeInstanceOf(Error);
		expect(base.name).toBe("StreamAbortedError");

		const evAbort = new EventStreamAbortedError();
		expect(evAbort).toBeInstanceOf(StreamAbortedError);
		expect(evAbort.name).toBe("EventStreamAbortedError");

		const blkAbort = new BlockStreamAbortedError();
		expect(blkAbort).toBeInstanceOf(StreamAbortedError);
		expect(blkAbort.name).toBe("BlockStreamAbortedError");

		const cause = new Error("rpc limit");
		const rangeErr = new BlockRangeTooLargeError(10n, 200n, cause);
		expect(rangeErr).toBeInstanceOf(Error);
		expect(rangeErr.name).toBe("BlockRangeTooLargeError");
		expect(rangeErr.fromBlock).toBe(10n);
		expect(rangeErr.toBlock).toBe(200n);
		expect(rangeErr.cause).toBe(cause);

		const reorgErr = new UnrecoverableReorgError(60n, 50n);
		expect(reorgErr).toBeInstanceOf(Error);
		expect(reorgErr.name).toBe("UnrecoverableReorgError");
		expect(reorgErr.reorgDepth).toBe(60n);
		expect(reorgErr.trackedDepth).toBe(50n);
	});
});

it("reports large block range bounds without losing precision", () => {
	const rangeErr = new BlockRangeTooLargeError(
		9007199254740992n,
		9007199254740993n,
	);

	expect(rangeErr.message).toBe(
		"Block range too large: 9007199254740992 to 9007199254740993",
	);
});
