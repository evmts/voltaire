import { afterEach, describe, expect, it, vi } from "vitest";
import { ProviderRpcError } from "./events/ProviderRpcError.js";
import { HttpProvider } from "./HttpProvider.js";

const request = { method: "eth_chainId" };

describe("HttpProvider error mapping", () => {
	const provider = new HttpProvider({
		url: "https://rpc.example.test",
		retry: 1,
		retryDelay: 0,
		timeout: 20,
	});

	afterEach(() => vi.unstubAllGlobals());

	it.each([200, 400, 500])(
		"preserves JSON-RPC errors on HTTP %i as ProviderRpcError without retrying",
		async (status) => {
			const error = {
				code: -32000,
				message: "Execution reverted",
				data: { reason: "0xdead" },
			};
			const fetch = vi.fn(async () =>
				Response.json({ jsonrpc: "2.0", id: 1, error }, { status }),
			);
			vi.stubGlobal("fetch", fetch);

			await expect(provider.request(request)).rejects.toSatisfy(
				(err: unknown) =>
					err instanceof ProviderRpcError &&
					err.code === error.code &&
					err.message === error.message &&
					JSON.stringify(err.data) === JSON.stringify(error.data),
			);
			expect(fetch).toHaveBeenCalledTimes(1);
		},
	);

	it.each([
		[401, "Unauthorized", 4100, 1],
		[429, "Too Many Requests", -32005, 2],
		[503, "Service Unavailable", -32002, 2],
		[500, "Internal Server Error", -32603, 1],
	])(
		"maps HTTP %i and preserves its body (calls=%i)",
		async (status, statusText, code, expectedCalls) => {
			const body = "Upstream diagnostic";
			const fetch = vi.fn(
				async () => new Response(body, { status, statusText }),
			);
			vi.stubGlobal("fetch", fetch);

			await expect(provider.request(request)).rejects.toMatchObject({
				name: "ProviderRpcError",
				code,
				message: `HTTP ${status}: ${statusText}`,
				data: { status, body },
			});
			expect(fetch).toHaveBeenCalledTimes(expectedCalls);
		},
	);

	it("retries transient HTTP 429 and succeeds on next attempt", async () => {
		let calls = 0;
		const fetch = vi.fn(async (_url: string, init?: RequestInit) => {
			calls++;
			if (calls === 1) {
				return new Response("Rate limited", {
					status: 429,
					statusText: "Too Many Requests",
				});
			}
			const parsed = JSON.parse(String(init?.body));
			return Response.json({ jsonrpc: "2.0", id: parsed.id, result: "0x1" });
		});
		vi.stubGlobal("fetch", fetch);

		await expect(provider.request(request)).resolves.toBe("0x1");
		expect(fetch).toHaveBeenCalledTimes(2);
	});

	it("reports invalid JSON on a successful HTTP response", async () => {
		const fetch = vi.fn(async () => new Response("not JSON"));
		vi.stubGlobal("fetch", fetch);

		await expect(provider.request(request)).rejects.toMatchObject({
			name: "ProviderRpcError",
			code: -32700,
		});
		expect(fetch).toHaveBeenCalledTimes(1);
	});

	it("reports a timeout while reading the response body and retries", async () => {
		const fetch = vi.fn(
			async (_url: string, { signal }: RequestInit) =>
				new Response(
					new ReadableStream({
						start(controller) {
							signal?.addEventListener("abort", () =>
								controller.error(signal.reason),
							);
						},
					}),
				),
		);
		vi.stubGlobal("fetch", fetch);

		await expect(provider.request(request)).rejects.toMatchObject({
			name: "ProviderRpcError",
			code: -32002,
			message: "Request timeout after 20ms",
		});
		expect(fetch).toHaveBeenCalledTimes(2);
	});

	it("reports disconnection after exhausting network retries", async () => {
		const fetch = vi.fn().mockRejectedValue(new TypeError("fetch failed"));
		vi.stubGlobal("fetch", fetch);

		await expect(provider.request(request)).rejects.toMatchObject({
			name: "ProviderRpcError",
			code: 4900,
			message: "fetch failed",
		});
		expect(fetch).toHaveBeenCalledTimes(2);
	});
});

describe("HttpProvider rate limits with a JSON-RPC error body", () => {
	afterEach(() => {
		vi.unstubAllGlobals();
	});

	const limited = () =>
		new Response(
			JSON.stringify({
				jsonrpc: "2.0",
				id: 1,
				error: { code: 429, message: "compute units exceeded" },
			}),
			{ status: 429 },
		);

	it("retries HTTP 429", async () => {
		const fetchMock = vi
			.fn()
			.mockResolvedValueOnce(limited())
			.mockResolvedValueOnce(
				new Response(JSON.stringify({ jsonrpc: "2.0", id: 1, result: "0x1" })),
			);
		vi.stubGlobal("fetch", fetchMock);
		const provider = new HttpProvider({
			url: "http://localhost:8545",
			retry: 1,
			retryDelay: 1,
		});
		await expect(provider.request({ method: "eth_chainId" })).resolves.toBe(
			"0x1",
		);
		expect(fetchMock).toHaveBeenCalledTimes(2);
	});

	it("keeps the server error after the last attempt", async () => {
		vi.stubGlobal(
			"fetch",
			vi.fn(async () => limited()),
		);
		const provider = new HttpProvider({
			url: "http://localhost:8545",
			retry: 1,
			retryDelay: 1,
		});
		await expect(
			provider.request({ method: "eth_chainId" }),
		).rejects.toMatchObject({ code: 429, message: "compute units exceeded" });
	});

	const failure = (status: number) =>
		new Response(
			JSON.stringify({
				jsonrpc: "2.0",
				id: 1,
				error: { code: -32000, message: "upstream timeout" },
			}),
			{ status },
		);
	const attempts = async (method: string, respond: () => Promise<Response>) => {
		const fetchMock = vi.fn(respond);
		vi.stubGlobal("fetch", fetchMock);
		const provider = new HttpProvider({
			url: "http://localhost:8545",
			timeout: 20,
			retry: 1,
			retryDelay: 0,
		});
		await expect(provider.request({ method })).rejects.toBeInstanceOf(
			ProviderRpcError,
		);
		return fetchMock.mock.calls.length;
	};

	it.each([408, 502, 503, 504])("retries reads on HTTP %i", async (status) => {
		expect(await attempts("eth_call", async () => failure(status))).toBe(2);
	});

	it.each([
		"eth_sendTransaction",
		"eth_sendRawTransaction",
		"eth_sendRawTransactionSync",
		"personal_sendTransaction",
		"wallet_sendCalls",
	])(
		"does not resend %s once the node may have accepted it",
		async (method) => {
			expect(
				await attempts(method, () => new Promise<Response>(() => {})),
			).toBe(1);
			expect(await attempts(method, async () => failure(504))).toBe(1);
			expect(
				await attempts(method, async () => new Response("", { status: 502 })),
			).toBe(1);
			expect(
				await attempts(method, async () => {
					throw new TypeError("fetch failed");
				}),
			).toBe(1);
			expect(await attempts(method, async () => limited())).toBe(2);
		},
	);
});
