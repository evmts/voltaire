/**
 * Rate Limiting Utilities
 *
 * Utilities for rate limiting, throttling, and debouncing function calls.
 * Essential for managing API rate limits, preventing request spam, and
 * optimizing performance in Ethereum applications.
 *
 * @module utils/rateLimit
 */

import type { RateLimiterOptions } from "./types.js";

/**
 * Throttle a function to execute at most once per specified wait time
 *
 * The first call executes immediately, subsequent calls within the wait
 * period are ignored. Useful for rate-limiting user actions or events.
 *
 * @template TArgs - Function argument types
 * @template TReturn - Function return type
 * @param fn - Function to throttle
 * @param wait - Wait time in milliseconds
 * @returns Throttled function
 *
 * @example
 * ```typescript
 * // Throttle RPC calls
 * const getBalance = throttle(
 *   (address: string) => provider.eth_getBalance(address),
 *   1000 // Max once per second
 * );
 *
 * // Multiple rapid calls - only first executes
 * getBalance('0x123...'); // Executes immediately
 * getBalance('0x456...'); // Ignored (within 1s)
 * getBalance('0x789...'); // Ignored (within 1s)
 * ```
 */
export function throttle<TArgs extends unknown[], TReturn>(
	fn: (...args: TArgs) => TReturn,
	wait: number,
): (...args: TArgs) => TReturn | undefined {
	let lastCallTime = Number.NEGATIVE_INFINITY;
	let lastResult: TReturn | undefined;

	return (...args: TArgs): TReturn | undefined => {
		const now = Date.now();
		const timeSinceLastCall = now - lastCallTime;

		if (timeSinceLastCall >= wait) {
			lastCallTime = now;
			lastResult = fn(...args);
			return lastResult;
		}

		return lastResult;
	};
}

/**
 * Debounce a function to execute only after calls have stopped for specified wait time
 *
 * Delays execution until the function hasn't been called for the wait period.
 * Useful for expensive operations triggered by rapid events (search, resize, etc).
 *
 * @template TArgs - Function argument types
 * @template TReturn - Function return type
 * @param fn - Function to debounce
 * @param wait - Wait time in milliseconds
 * @returns Debounced function with cancel method
 *
 * @example
 * ```typescript
 * // Debounce search queries
 * const searchBlocks = debounce(
 *   (query: string) => provider.eth_getBlockByNumber(query),
 *   500 // Wait 500ms after last keystroke
 * );
 *
 * // Rapid calls - only last executes after 500ms
 * searchBlocks('latest');  // Cancelled
 * searchBlocks('pending'); // Cancelled
 * searchBlocks('0x123');   // Executes after 500ms
 *
 * // Cancel pending execution
 * searchBlocks.cancel();
 * ```
 */
export function debounce<TArgs extends unknown[], TReturn>(
	fn: (...args: TArgs) => TReturn,
	wait: number,
): ((...args: TArgs) => void) & { cancel: () => void } {
	let timeoutId: ReturnType<typeof setTimeout> | undefined;

	const debounced = (...args: TArgs): void => {
		if (timeoutId !== undefined) {
			clearTimeout(timeoutId);
		}

		timeoutId = setTimeout(() => {
			timeoutId = undefined;
			fn(...args);
		}, wait);
	};

	debounced.cancel = () => {
		if (timeoutId !== undefined) {
			clearTimeout(timeoutId);
			timeoutId = undefined;
		}
	};

	return debounced;
}

/**
 * Token Bucket Rate Limiter
 *
 * Implements token bucket algorithm for rate limiting. Requests consume tokens
 * from a bucket that refills over time. When bucket is empty, requests are queued,
 * rejected, or dropped based on strategy.
 *
 * @example
 * ```typescript
 * // Limit to 10 requests per second
 * const limiter = new RateLimiter({
 *   maxRequests: 10,
 *   interval: 1000,
 *   strategy: 'queue'
 * });
 *
 * // Execute with rate limit
 * const result = await limiter.execute(() => provider.eth_blockNumber());
 *
 * // Wrap function with rate limiter
 * const getBalance = limiter.wrap(
 *   (address: string) => provider.eth_getBalance(address)
 * );
 * const balance = await getBalance('0x123...');
 * ```
 */
export class RateLimiter {
	private readonly maxRequests: number;
	/** Bucket size. A request costs one token, so smaller buckets never fill. */
	private readonly capacity: number;
	private readonly interval: number;
	private readonly strategy: "queue" | "reject" | "drop";
	private tokens: number;
	private lastRefill: number;
	private queue: Array<{
		fn: () => Promise<unknown>;
		resolve: (value: unknown) => void;
		reject: (error: unknown) => void;
	}> = [];
	private queueHead = 0;
	private processing = false;

	constructor(options: RateLimiterOptions) {
		if (!Number.isFinite(options.maxRequests) || options.maxRequests <= 0) {
			throw new RangeError(
				`maxRequests must be a positive finite number, got ${options.maxRequests}`,
			);
		}
		if (!Number.isFinite(options.interval) || options.interval <= 0) {
			throw new RangeError(
				`interval must be a positive finite number, got ${options.interval}`,
			);
		}
		this.maxRequests = options.maxRequests;
		this.capacity = Math.max(1, options.maxRequests);
		this.interval = options.interval;
		this.strategy = options.strategy ?? "queue";
		this.tokens = this.capacity;
		this.lastRefill = Date.now();
	}

	/**
	 * Refill tokens based on elapsed time while preserving fractional remainder.
	 */
	private refill(): void {
		const now = Date.now();
		const elapsed = now - this.lastRefill;
		if (elapsed <= 0) return;

		const tokensToAdd = Math.floor(
			(elapsed / this.interval) * this.maxRequests,
		);
		if (tokensToAdd >= 1) {
			const nextTokens = Math.min(this.capacity, this.tokens + tokensToAdd);
			this.tokens = nextTokens;
			if (nextTokens >= this.capacity) {
				this.lastRefill = now;
			} else {
				this.lastRefill += (tokensToAdd * this.interval) / this.maxRequests;
			}
		}
	}

	private dequeue():
		| {
				fn: () => Promise<unknown>;
				resolve: (value: unknown) => void;
				reject: (error: unknown) => void;
		  }
		| undefined {
		if (this.queueHead >= this.queue.length) return undefined;
		const item = this.queue[this.queueHead++];
		if (this.queueHead > 64 && this.queueHead * 2 >= this.queue.length) {
			this.queue = this.queue.slice(this.queueHead);
			this.queueHead = 0;
		}
		return item;
	}

	/**
	 * Process queued requests concurrently up to available token budget.
	 */
	private async processQueue(): Promise<void> {
		if (this.processing || this.getQueueLength() === 0) {
			return;
		}

		this.processing = true;

		try {
			while (this.getQueueLength() > 0) {
				this.refill();

				if (this.tokens < 1) {
					const msPerToken = this.interval / this.maxRequests;
					const elapsed = Date.now() - this.lastRefill;
					const waitTime = Math.max(1, Math.ceil(msPerToken - elapsed));
					await new Promise((resolve) => setTimeout(resolve, waitTime));
					continue;
				}

				const item = this.dequeue();
				if (!item) break;

				this.tokens--;
				Promise.resolve()
					.then(() => item.fn())
					.then(item.resolve, item.reject);
			}
		} finally {
			this.processing = false;
			if (this.getQueueLength() > 0) {
				void this.processQueue();
			}
		}
	}

	/**
	 * Execute a function with rate limiting
	 *
	 * @template T - Return type
	 * @param fn - Async function to execute
	 * @returns Promise resolving to function result
	 * @throws Error if rate limit exceeded and strategy is 'reject'
	 */
	async execute<T>(fn: () => Promise<T>): Promise<T> {
		this.refill();

		// Preserve FIFO fairness: only bypass queue when nothing is already waiting
		if (this.tokens >= 1 && this.getQueueLength() === 0) {
			this.tokens--;
			return await fn();
		}

		// No tokens available (or requests already queued) - apply strategy
		switch (this.strategy) {
			case "queue":
				return new Promise<T>((resolve, reject) => {
					this.queue.push({
						fn: fn as () => Promise<unknown>,
						resolve: resolve as (value: unknown) => void,
						reject,
					});
					void this.processQueue();
				});

			case "reject":
				throw new Error(
					`Rate limit exceeded: ${this.maxRequests} requests per ${this.interval}ms`,
				);

			case "drop":
				// Silently drop request
				return Promise.resolve(undefined as T);
		}
	}

	/**
	 * Wrap a function with rate limiting
	 *
	 * @template TArgs - Function argument types
	 * @template TReturn - Function return type
	 * @param fn - Function to wrap
	 * @returns Rate-limited function
	 */
	wrap<TArgs extends unknown[], TReturn>(
		fn: (...args: TArgs) => Promise<TReturn>,
	): (...args: TArgs) => Promise<TReturn> {
		return (...args: TArgs) => this.execute(() => fn(...args));
	}

	/**
	 * Get current token count
	 */
	getTokens(): number {
		this.refill();
		return this.tokens;
	}

	/**
	 * Get queued request count
	 */
	getQueueLength(): number {
		return this.queue.length - this.queueHead;
	}

	/**
	 * Clear all queued requests and reject waiting callers
	 */
	clearQueue(): void {
		const pending = this.queue.slice(this.queueHead);
		this.queue = [];
		this.queueHead = 0;
		const err = new Error("Rate limiter queue cleared");
		for (const item of pending) {
			item.reject(err);
		}
	}
}
