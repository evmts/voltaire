import { describe, expect, it, vi } from "vitest";
import { AsyncQueue, BatchQueue } from "./batch.js";
import { poll } from "./poll.js";
import { debounce, RateLimiter, throttle } from "./rateLimit.js";
import { retryWithBackoff } from "./retryWithBackoff.js";
import { sleep, TimeoutError, withTimeout } from "./timeout.js";

describe("Wave 6A utils concurrency & memory-safety regressions", () => {
	it("withTimeout does not trigger unhandledRejection when inner promise rejects before or after timeout", async () => {
		const unhandled: unknown[] = [];
		const onUnhandled = (reason: unknown) => unhandled.push(reason);
		process.on("unhandledRejection", onUnhandled);
		try {
			await expect(
				withTimeout(Promise.reject(new Error("boom")), { ms: 500 }),
			).rejects.toThrow("boom");

			const lateReject = new Promise<string>((_, reject) => {
				setTimeout(() => reject(new Error("late boom")), 25);
			});
			await expect(withTimeout(lateReject, { ms: 5 })).rejects.toBeInstanceOf(
				TimeoutError,
			);

			await sleep(50);
			expect(unhandled).toEqual([]);
		} finally {
			process.off("unhandledRejection", onUnhandled);
		}
	});

	it("withTimeout & sleep remove AbortSignal listeners when settled normally", async () => {
		const controller = new AbortController();
		const removeSpy = vi.spyOn(controller.signal, "removeEventListener");

		const res = await withTimeout(Promise.resolve("ok"), {
			ms: 1000,
			signal: controller.signal,
		});
		expect(res).toBe("ok");
		await sleep(5, controller.signal);

		expect(removeSpy).toHaveBeenCalledTimes(2);
	});

	it("RateLimiter.clearQueue rejects waiting callers instead of hanging forever", async () => {
		const limiter = new RateLimiter({
			maxRequests: 1,
			interval: 5000,
			strategy: "queue",
		});
		await limiter.execute(async () => "first");
		const queued = limiter.execute(async () => "second");
		limiter.clearQueue();
		await expect(queued).rejects.toThrow("Rate limiter queue cleared");
		expect(limiter.getQueueLength()).toBe(0);
	});

	it("RateLimiter validates options and dispatches queued items concurrently up to token budget", async () => {
		expect(() => new RateLimiter({ maxRequests: 0, interval: 100 })).toThrow(
			RangeError,
		);
		expect(() => new RateLimiter({ maxRequests: 1, interval: -5 })).toThrow(
			RangeError,
		);

		const limiter = new RateLimiter({
			maxRequests: 2,
			interval: 40,
			strategy: "queue",
		});
		// Consume initial 2 tokens
		await Promise.all([
			limiter.execute(async () => 1),
			limiter.execute(async () => 2),
		]);
		let active = 0;
		let peak = 0;
		const slow = async () => {
			active++;
			peak = Math.max(peak, active);
			await sleep(30);
			active--;
			return "ok";
		};
		const results = await Promise.all([
			limiter.execute(slow),
			limiter.execute(slow),
		]);
		expect(results).toEqual(["ok", "ok"]);
		expect(peak).toBe(2);
	});

	it("BatchQueue rejects on result length mismatch and isolates throwing onError", async () => {
		const mismatchQueue = new BatchQueue<number, number>({
			maxBatchSize: 2,
			maxWaitTime: 10,
			processBatch: async () => [42], // Only 1 result for 2 items
		});
		await expect(
			Promise.all([mismatchQueue.add(1), mismatchQueue.add(2)]),
		).rejects.toThrow("returned 1 results for 2 items");

		const throwingOnErrorQueue = new BatchQueue<number, number>({
			maxBatchSize: 2,
			maxWaitTime: 10,
			processBatch: async () => {
				throw new Error("batch failed");
			},
			onError: () => {
				throw new Error("onError exploded");
			},
		});
		await expect(
			Promise.all([throwingOnErrorQueue.add(1), throwingOnErrorQueue.add(2)]),
		).rejects.toThrow("batch failed");

		expect(
			() => new AsyncQueue(async (x: number) => x, { concurrency: 0 }),
		).toThrow(RangeError);
	});

	it("poll and retryWithBackoff support AbortSignal, preserve error cause, and cap jitter <= maxDelay", async () => {
		const controller = new AbortController();
		setTimeout(() => controller.abort(), 15);
		await expect(
			poll(async () => null, {
				interval: 5000,
				timeout: 10000,
				signal: controller.signal,
			}),
		).rejects.toThrow("Operation aborted");

		const causeErr = new Error("upstream 503");
		try {
			await poll(
				async () => {
					throw causeErr;
				},
				{ interval: 5, timeout: 25 },
			);
			expect.unreachable();
		} catch (e) {
			expect((e as Error).cause).toBe(causeErr);
		}

		// Jitter strictly <= maxDelay
		const observedDelays: number[] = [];
		await expect(
			retryWithBackoff(
				async () => {
					throw new Error("fail");
				},
				{
					maxRetries: 5,
					initialDelay: 20,
					maxDelay: 20,
					jitter: true,
					onRetry: (_err, _attempt, delay) => observedDelays.push(delay),
				},
			),
		).rejects.toThrow("fail");
		for (const d of observedDelays) {
			expect(d).toBeLessThanOrEqual(20);
		}

		// Negative maxRetries rejected cleanly
		await expect(
			retryWithBackoff(async () => "x", { maxRetries: -1 }),
		).rejects.toThrow(RangeError);
	});

	it("debounce resets timer before invoking fn and throttle works cleanly", async () => {
		let count = 0;
		const debounced = debounce(() => {
			count++;
			if (count === 1) debounced();
		}, 15);
		debounced();
		await sleep(50);
		expect(count).toBe(2);

		const throttled = throttle((x: number) => x * 2, 1000);
		expect(throttled(7)).toBe(14);
	});
});
