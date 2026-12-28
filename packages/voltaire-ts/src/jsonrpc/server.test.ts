import { once } from "node:events";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createJsonRpcServer } from "./server.js";
import { JsonRpcErrorCode, type RpcHandler } from "./types.js";

describe("createJsonRpcServer", () => {
	let closeServer: (() => Promise<void>) | undefined;

	afterEach(async () => {
		if (closeServer) {
			await closeServer();
			closeServer = undefined;
		}
	});

	async function startServer(
		handler: RpcHandler,
		maxRequestSize?: number,
	): Promise<{ url: string; port: number }> {
		const instance = createJsonRpcServer(handler, {
			port: 0,
			host: "127.0.0.1",
			maxRequestSize,
		});
		closeServer = instance.close;
		await once(instance.server, "listening");
		return { url: instance.url, port: instance.port };
	}

	it("handles valid requests, preserves custom RPC error codes, and never leaks stack traces", async () => {
		const handler: RpcHandler = {
			async handle(method, params) {
				if (method === "echo") return params;
				if (method === "missing") {
					throw {
						code: JsonRpcErrorCode.METHOD_NOT_FOUND,
						message: "Method not found",
					};
				}
				if (method === "boom") {
					throw new Error("Sensitive internal error");
				}
				return null;
			},
		};
		const { url, port } = await startServer(handler);
		expect(port).toBeGreaterThan(0);

		const okRes = await fetch(url, {
			method: "POST",
			headers: { "Content-Type": "application/json" },
			body: JSON.stringify({
				jsonrpc: "2.0",
				id: 1,
				method: "echo",
				params: ["héllo 🚀"],
			}),
		});
		expect(okRes.status).toBe(200);
		expect(await okRes.json()).toEqual({
			jsonrpc: "2.0",
			id: 1,
			result: ["héllo 🚀"],
		});

		// Preserves thrown RPC error code (-32601)
		const missingRes = await fetch(url, {
			method: "POST",
			body: JSON.stringify({ jsonrpc: "2.0", id: 2, method: "missing" }),
		});
		expect(await missingRes.json()).toEqual({
			jsonrpc: "2.0",
			id: 2,
			error: {
				code: JsonRpcErrorCode.METHOD_NOT_FOUND,
				message: "Method not found",
			},
		});

		// Does NOT leak stack traces on uncaught Error
		const boomRes = await fetch(url, {
			method: "POST",
			body: JSON.stringify({ jsonrpc: "2.0", id: 3, method: "boom" }),
		});
		const boomJson = (await boomRes.json()) as {
			error: { code: number; message: string; data?: unknown };
		};
		expect(boomJson.error.code).toBe(JsonRpcErrorCode.INTERNAL_ERROR);
		expect(boomJson.error.data).toBeUndefined();
	});

	it("handles null/primitive bodies, notifications (204), object params, and batch requests", async () => {
		const handleSpy = vi.fn(async (method: string, params: unknown) => ({
			method,
			params,
		}));
		const { url } = await startServer({ handle: handleSpy });

		// Null body must not crash the server
		const nullRes = await fetch(url, { method: "POST", body: "null" });
		expect(nullRes.status).toBe(200);
		expect(await nullRes.json()).toEqual({
			jsonrpc: "2.0",
			id: null,
			error: {
				code: JsonRpcErrorCode.INVALID_REQUEST,
				message: "Invalid request format",
			},
		});

		// Notification returns HTTP 204 No Content
		const notifRes = await fetch(url, {
			method: "POST",
			body: JSON.stringify({
				jsonrpc: "2.0",
				method: "notify",
				params: { a: 1 },
			}),
		});
		expect(notifRes.status).toBe(204);
		expect(await notifRes.text()).toBe("");
		expect(handleSpy).toHaveBeenCalledWith("notify", { a: 1 });

		// Empty batch returns INVALID_REQUEST
		const emptyBatchRes = await fetch(url, { method: "POST", body: "[]" });
		expect(await emptyBatchRes.json()).toEqual({
			jsonrpc: "2.0",
			id: null,
			error: {
				code: JsonRpcErrorCode.INVALID_REQUEST,
				message: "Invalid request format",
			},
		});

		// Mixed batch omits notification response
		const batchRes = await fetch(url, {
			method: "POST",
			body: JSON.stringify([
				{ jsonrpc: "2.0", id: 1, method: "m1", params: [1] },
				{ jsonrpc: "2.0", method: "m2" },
				{ jsonrpc: "2.0", id: "two", method: "m3", params: { k: "v" } },
			]),
		});
		expect(batchRes.status).toBe(200);
		expect(await batchRes.json()).toEqual([
			{ jsonrpc: "2.0", id: 1, result: { method: "m1", params: [1] } },
			{
				jsonrpc: "2.0",
				id: "two",
				result: { method: "m3", params: { k: "v" } },
			},
		]);
	});

	it("isolates unencodable results and error data by request ID", async () => {
		const cyclic: Record<string, unknown> = {};
		cyclic.self = cyclic;
		const { url } = await startServer({
			async handle(method) {
				if (method === "cycle") return cyclic;
				if (method === "empty") return undefined;
				if (method === "omitted") return { toJSON: () => undefined };
				if (method === "lazy") {
					throw {
						code: -32000,
						message: "failure",
						get data() {
							throw new Error("cannot read data");
						},
					};
				}
				if (method === "fail") {
					throw { code: -32000, message: "failure", data: cyclic };
				}
				return "ok";
			},
		});
		const send = async (request: unknown) => {
			const res = await fetch(url, {
				method: "POST",
				body: JSON.stringify(request),
			});
			expect(res.status).toBe(200);
			expect(res.headers.get("content-type")).toContain("application/json");
			return res.json();
		};
		const cycle = { jsonrpc: "2.0", id: "bad", method: "cycle" };
		const valid = { jsonrpc: "2.0", id: 1, method: "echo" };
		const error = {
			code: JsonRpcErrorCode.INTERNAL_ERROR,
			message: "Internal error",
		};
		const failure = { jsonrpc: "2.0", id: "bad", error };
		const success = { jsonrpc: "2.0", id: 1, result: "ok" };

		expect(await send(cycle)).toEqual(failure);
		expect(
			await send([
				cycle,
				valid,
				{ jsonrpc: "2.0", id: 0, method: "fail" },
				{ jsonrpc: "2.0", id: 2, method: "lazy" },
				{ jsonrpc: "2.0", id: 3, method: "empty" },
				{ jsonrpc: "2.0", id: 4, method: "omitted" },
				{ jsonrpc: "2.0", method: "cycle" },
			]),
		).toEqual([
			failure,
			success,
			{ jsonrpc: "2.0", id: 0, error },
			{ jsonrpc: "2.0", id: 2, error },
			{ jsonrpc: "2.0", id: 3, error },
			{ jsonrpc: "2.0", id: 4, error },
		]);
		expect(await send(valid)).toEqual(success);
	});

	it("returns HTTP 413 when payload exceeds maxRequestSize and 405 on GET", async () => {
		const { url } = await startServer({ handle: async () => "ok" }, 64);

		const getRes = await fetch(url, { method: "GET" });
		expect(getRes.status).toBe(405);

		const bigRes = await fetch(url, {
			method: "POST",
			body: JSON.stringify({
				jsonrpc: "2.0",
				id: 1,
				method: "x",
				params: ["a".repeat(200)],
			}),
		});
		expect(bigRes.status).toBe(413);
	});
});
