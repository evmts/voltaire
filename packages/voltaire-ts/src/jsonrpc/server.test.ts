import { once } from "node:events";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createJsonRpcServer, type JsonRpcServerConfig } from "./server.js";
import { JsonRpcErrorCode, type RpcHandler } from "./types.js";

type RpcObserver = NonNullable<JsonRpcServerConfig["onRpcComplete"]>;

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
		config: JsonRpcServerConfig = {},
	): Promise<{ url: string; port: number }> {
		const instance = createJsonRpcServer(handler, {
			...config,
			port: 0,
			host: "127.0.0.1",
		});
		closeServer = instance.close;
		await once(instance.server, "listening");
		return { url: instance.url, port: instance.port };
	}

	it("preserves explicit RPC errors and hides private exception details", async () => {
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

		const boomRes = await fetch(url, {
			method: "POST",
			body: JSON.stringify({ jsonrpc: "2.0", id: 3, method: "boom" }),
		});
		const boomJson = (await boomRes.json()) as {
			error: { code: number; message: string; data?: unknown };
		};
		expect(boomJson.error).toEqual({
			code: JsonRpcErrorCode.INTERNAL_ERROR,
			message: "Internal error",
		});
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

	it("reports only bounded outcomes and timing per dispatched batch member", async () => {
		const onRpcComplete = vi.fn<RpcObserver>();
		const error = { code: -32001, message: "private", data: ["detail"] };
		const { url } = await startServer(
			{
				async handle(method) {
					if (method === "fail") throw error;
					return "private result";
				},
			},
			{ onRpcComplete },
		);
		const call = { jsonrpc: "2.0", method: "echo", params: ["private input"] };
		const response = await fetch(url, {
			method: "POST",
			body: JSON.stringify([
				{ ...call, id: null },
				{ ...call, method: "fail", id: "private id" },
				call,
				{ ...call, method: "fail" },
				null,
			]),
		});
		expect(await response.json()).toEqual([
			{ jsonrpc: "2.0", id: null, result: "private result" },
			{ jsonrpc: "2.0", id: "private id", error },
			{
				jsonrpc: "2.0",
				id: null,
				error: { code: -32600, message: "Invalid request format" },
			},
		]);

		const calls = onRpcComplete.mock.calls;
		expect(calls).toHaveLength(4);
		for (const [event] of calls) {
			expect(Number.isFinite(event.durationMs)).toBe(true);
			expect(event.durationMs).toBeGreaterThanOrEqual(0);
		}
		const durationMs = expect.any(Number);
		expect(calls).toEqual(
			expect.arrayContaining([
				[{ notification: false, outcome: "success", durationMs }],
				[{ notification: false, outcome: "error", durationMs }],
				[{ notification: true, outcome: "success", durationMs }],
				[{ notification: true, outcome: "error", durationMs }],
			]),
		);
	});

	it("counts only the final outcome when encoding a mixed batch", async () => {
		const onRpcComplete = vi.fn<RpcObserver>();
		const toJSON = vi.fn(() => undefined);
		const data: Record<string, unknown> = {};
		data.self = data;
		const { url } = await startServer(
			{
				async handle(method) {
					if (method === "good") return "ok";
					if (method === "fail") {
						throw { code: -32000, message: "private", data };
					}
					return { toJSON };
				},
			},
			{ onRpcComplete },
		);
		const call = { jsonrpc: "2.0", method: "omitted" };
		const response = await fetch(url, {
			method: "POST",
			body: JSON.stringify([
				{ ...call, id: 0 },
				{ ...call, id: 1, method: "good" },
				{ ...call, id: 2, method: "fail" },
				call,
				{ ...call, method: "fail" },
			]),
		});
		const error = { code: -32603, message: "Internal error" };
		expect(await response.json()).toEqual([
			{ jsonrpc: "2.0", id: 0, error },
			{ jsonrpc: "2.0", id: 1, result: "ok" },
			{ jsonrpc: "2.0", id: 2, error },
		]);
		expect(toJSON).toHaveBeenCalledTimes(1);
		const events = onRpcComplete.mock.calls.map(([event]) => event);
		const outcomes = (notification: boolean) =>
			events
				.filter((event) => event.notification === notification)
				.map((event) => event.outcome)
				.sort();
		expect(outcomes(false)).toEqual(["error", "error", "success"]);
		expect(outcomes(true)).toEqual(["error", "success"]);
	});

	it("reports one error for an unencodable reply and excludes encoding time", async () => {
		let now = 0;
		const onRpcComplete = vi.fn<RpcObserver>();
		const toJSON = vi.fn(() => {
			now += 100;
			throw new Error("private");
		});
		const { url } = await startServer(
			{
				async handle() {
					now += 2;
					return { toJSON };
				},
			},
			{ onRpcComplete },
		);
		const clock = vi.spyOn(performance, "now").mockImplementation(() => now);
		try {
			const response = await fetch(url, {
				method: "POST",
				body: JSON.stringify({ jsonrpc: "2.0", method: "bad", id: null }),
			});
			expect(await response.json()).toEqual({
				jsonrpc: "2.0",
				id: null,
				error: { code: -32603, message: "Internal error" },
			});
			expect(toJSON).toHaveBeenCalledTimes(1);
			expect(onRpcComplete).toHaveBeenCalledExactlyOnceWith({
				notification: false,
				outcome: "error",
				durationMs: 2,
			});
		} finally {
			clock.mockRestore();
		}
	});

	it("measures handler time through async settlement, excluding observer work", async () => {
		let now = 100;
		const observe = vi.fn<RpcObserver>(() => {
			now += 50;
		});
		const { url } = await startServer(
			{
				async handle() {
					await Promise.resolve();
					now += 3.25;
					return "ok";
				},
			},
			{ onRpcComplete: observe },
		);
		const clock = vi.spyOn(performance, "now").mockImplementation(() => now);
		try {
			const response = await fetch(url, {
				method: "POST",
				body: JSON.stringify({ jsonrpc: "2.0", method: "echo", id: 1 }),
			});
			expect(await response.json()).toEqual({
				jsonrpc: "2.0",
				id: 1,
				result: "ok",
			});
			expect(observe).toHaveBeenCalledExactlyOnceWith({
				notification: false,
				outcome: "success",
				durationMs: 3.25,
			});
		} finally {
			clock.mockRestore();
		}
	});

	it("isolates throwing, rejecting and pending observers from RPC responses", async () => {
		const onRpcComplete = vi
			.fn<RpcObserver>()
			.mockImplementationOnce(() => {
				throw new Error("observer threw");
			})
			.mockRejectedValueOnce(new Error("observer rejected"))
			.mockImplementationOnce(() => Promise.race([]));
		const { url } = await startServer(
			{
				async handle(method) {
					if (method === "fail") throw new Error("handler failed");
					return "ok";
				},
			},
			{ onRpcComplete },
		);
		const post = (method: string, id?: number) =>
			fetch(url, {
				method: "POST",
				body: JSON.stringify({ jsonrpc: "2.0", method, id }),
			});
		const success = await post("echo", 1);
		expect(await success.json()).toEqual({
			jsonrpc: "2.0",
			id: 1,
			result: "ok",
		});
		const failure = await post("fail", 2);
		expect(await failure.json()).toEqual({
			jsonrpc: "2.0",
			id: 2,
			error: {
				code: JsonRpcErrorCode.INTERNAL_ERROR,
				message: "Internal error",
			},
		});
		const notification = await post("fail");
		expect(notification.status).toBe(204);
		expect(await notification.text()).toBe("");
		expect(onRpcComplete).toHaveBeenCalledTimes(3);
	});

	it("keeps a listener failure separate from dispatch outcomes", async () => {
		const handler = { handle: async () => "ok" };
		const { port } = await startServer(handler);
		const onRpcComplete = vi.fn();
		const onError = vi.fn();
		const contender = createJsonRpcServer(handler, {
			port,
			host: "127.0.0.1",
			onError,
			onRpcComplete,
		});
		try {
			const [error] = await once(contender.server, "error");
			expect(error).toMatchObject({ code: "EADDRINUSE" });
			expect(onError).toHaveBeenCalledExactlyOnceWith(error);
			expect(contender.port).toBe(port);
			expect(onRpcComplete).not.toHaveBeenCalled();
		} finally {
			await contender.close();
		}
	});

	it("redacts failed body reads and still observes the next dispatch", async () => {
		const onRpcComplete = vi.fn();
		const handler = { handle: vi.fn(async () => "ok") };
		const instance = createJsonRpcServer(handler, {
			port: 0,
			host: "127.0.0.1",
			onRpcComplete,
		});
		closeServer = instance.close;
		await once(instance.server, "listening");
		// Inject a read error while keeping the socket available to inspect the reply.
		instance.server.once("request", (req) => {
			req.emit("error", new Error("private transport detail"));
			req.emit("error", new Error("connection closed"));
		});
		const post = () =>
			fetch(instance.url, {
				method: "POST",
				body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "echo" }),
			});
		expect(await (await post()).json()).toEqual({
			jsonrpc: "2.0",
			id: null,
			error: { code: JsonRpcErrorCode.PARSE_ERROR, message: "Parse error" },
		});
		expect(handler.handle).not.toHaveBeenCalled();
		expect(onRpcComplete).not.toHaveBeenCalled();
		// The next request may already be in text mode when a host sets the encoding.
		instance.server.prependOnceListener("request", (req) =>
			req.setEncoding("utf8"),
		);
		expect(await (await post()).json()).toEqual({
			jsonrpc: "2.0",
			id: 1,
			result: "ok",
		});
		expect(onRpcComplete).toHaveBeenCalledExactlyOnceWith({
			notification: false,
			outcome: "success",
			durationMs: expect.any(Number),
		});
	});

	it("counts only dispatched notifications in an all-notification batch", async () => {
		const onRpcComplete = vi.fn();
		const { url } = await startServer(
			{
				handle: async (method) => {
					if (method === "fail") throw new Error("detail");
					return 1n;
				},
			},
			{ onRpcComplete },
		);
		const response = await fetch(url, {
			method: "POST",
			body: JSON.stringify([
				{ jsonrpc: "2.0", method: "ok" },
				{ jsonrpc: "2.0", method: "fail" },
			]),
		});
		expect(response.status).toBe(204);
		expect(await response.text()).toBe("");
		expect(onRpcComplete).toHaveBeenCalledTimes(2);
		for (const outcome of ["success", "error"])
			expect(onRpcComplete).toHaveBeenCalledWith({
				notification: true,
				outcome,
				durationMs: expect.any(Number),
			});
	});

	it("does not report requests rejected before dispatch", async () => {
		const onRpcComplete = vi.fn();
		const { url } = await startServer(
			{ handle: async () => "ok" },
			{ maxRequestSize: 64, onRpcComplete },
		);

		const getRes = await fetch(url, { method: "GET" });
		expect(getRes.status).toBe(405);
		expect((await fetch(url, { method: "OPTIONS" })).status).toBe(204);
		for (const body of [
			"{",
			"[]",
			'{"jsonrpc":"2.0","method":""}',
			'{"jsonrpc":"1.0","method":"x","id":1}',
			'{"jsonrpc":"2.0","method":"x","id":{}}',
			'{"jsonrpc":"2.0","method":"x","params":null}',
			'{"jsonrpc":"2.0","method":"x","params":0}',
		]) {
			const response = await fetch(url, { method: "POST", body });
			expect(response.status).toBe(200);
			await response.text();
		}

		const invalidMethod = await fetch(url, {
			method: "POST",
			body: JSON.stringify({ jsonrpc: "2.0", method: "", id: "retry-1" }),
		});
		expect(await invalidMethod.json()).toMatchObject({
			id: "retry-1",
			error: { code: JsonRpcErrorCode.INVALID_REQUEST },
		});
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
		expect(onRpcComplete).not.toHaveBeenCalled();
	});
});
