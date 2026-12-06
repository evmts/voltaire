// TypeScript oracle for the Workstream L three-way differential protocol.
// Speaks the line protocol in verify/diff (one request line in, one response
// line out). Only parsing and formatting live here: every operation calls the
// production source under packages/voltaire-ts/src directly.
// Run: bun verify/diff/ts_oracle.ts
import { writeSync } from "node:fs";
import { createInterface } from "node:readline";
import { hash as keccak256 } from "../../packages/voltaire-ts/src/crypto/Keccak256/hash.js";
import { isValidSignature } from "../../packages/voltaire-ts/src/crypto/Secp256k1/isValidSignature.js";
import { addmod } from "../../packages/voltaire-ts/src/evm/arithmetic/0x08_ADDMOD.js";
import { mulmod } from "../../packages/voltaire-ts/src/evm/arithmetic/0x09_MULMOD.js";
import { from as frameFrom } from "../../packages/voltaire-ts/src/evm/Frame/from.js";
import { encodeParameters } from "../../packages/voltaire-ts/src/primitives/Abi/encodeParameters.js";
import type { AddressType } from "../../packages/voltaire-ts/src/primitives/Address/AddressType.js";
import { fromAbiEncoded } from "../../packages/voltaire-ts/src/primitives/Address/fromAbiEncoded.js";
import { toAbiEncoded } from "../../packages/voltaire-ts/src/primitives/Address/toAbiEncoded.js";
import type { HashType } from "../../packages/voltaire-ts/src/primitives/Hash/HashType.js";
import { fromBytes as hexFromBytes } from "../../packages/voltaire-ts/src/primitives/Hex/fromBytes.js";
import { toBytes as hexToBytes } from "../../packages/voltaire-ts/src/primitives/Hex/toBytes.js";
import { decode as rlpDecode } from "../../packages/voltaire-ts/src/primitives/Rlp/decode.js";
import { encode as rlpEncode } from "../../packages/voltaire-ts/src/primitives/Rlp/encode.js";
import type {
	BrandedRlp,
	Encodable,
} from "../../packages/voltaire-ts/src/primitives/Rlp/RlpType.js";
import { fromSecp256k1 } from "../../packages/voltaire-ts/src/primitives/Signature/fromSecp256k1.js";
import { getS } from "../../packages/voltaire-ts/src/primitives/Signature/getS.js";
import { isCanonical } from "../../packages/voltaire-ts/src/primitives/Signature/isCanonical.js";
import { normalize } from "../../packages/voltaire-ts/src/primitives/Signature/normalize.js";
import { minusWrapping } from "../../packages/voltaire-ts/src/primitives/Uint/minusWrapping.js";
import { plusWrapping } from "../../packages/voltaire-ts/src/primitives/Uint/plusWrapping.js";
import { timesWrapping } from "../../packages/voltaire-ts/src/primitives/Uint/timesWrapping.js";
import type { Uint256Type } from "../../packages/voltaire-ts/src/primitives/Uint/Uint256Type.js";

class BadRequest extends Error {}

const TWO_256 = 1n << 256n;
const ABI_TYPES = new Set(["uint256", "address", "bool", "bytes", "string"]);

// encodeParameters is typed with abitype generics over literal parameter
// tuples; the protocol builds parameter lists at runtime.
const encodeAbi = encodeParameters as unknown as (
	params: readonly { type: string }[],
	values: readonly unknown[],
) => Uint8Array;

function parseBytes(token: string): Uint8Array {
	if (token === "-") return new Uint8Array(0);
	if (!/^(?:[0-9a-f]{2})+$/.test(token)) throw new BadRequest(token);
	const out = new Uint8Array(token.length / 2);
	for (let i = 0; i < out.length; i++) {
		out[i] = Number.parseInt(token.slice(i * 2, i * 2 + 2), 16);
	}
	return out;
}

function parseSized(token: string, size: number): Uint8Array {
	const bytes = parseBytes(token);
	if (bytes.length !== size) throw new BadRequest(token);
	return bytes;
}

function formatBytes(bytes: Uint8Array): string {
	if (bytes.length === 0) return "-";
	let out = "";
	for (const b of bytes) out += b.toString(16).padStart(2, "0");
	return out;
}

function parseNum(token: string): bigint {
	if (!/^(?:0|[1-9a-f][0-9a-f]*)$/.test(token)) throw new BadRequest(token);
	const n = BigInt(`0x${token}`);
	if (n >= TWO_256) throw new BadRequest(token);
	return n;
}

function formatNum(n: bigint): string {
	return n.toString(16);
}

function word(n: bigint): Uint8Array {
	const out = new Uint8Array(32);
	let rest = n;
	for (let i = 31; i >= 0; i--) {
		out[i] = Number(rest & 0xffn);
		rest >>= 8n;
	}
	return out;
}

function wordToBig(bytes: Uint8Array): bigint {
	let n = 0n;
	for (const b of bytes) n = (n << 8n) | BigInt(b);
	return n;
}

// ITEM := "-" | HEX | "[]" | "[" ITEM ("," ITEM)* "]"
type Cursor = { text: string; pos: number };

function parseList(c: Cursor): Encodable[] {
	c.pos++; // "["
	const list: Encodable[] = [];
	if (c.text[c.pos] === "]") {
		c.pos++;
		return list;
	}
	for (;;) {
		list.push(parseNode(c));
		const sep = c.text[c.pos++];
		if (sep === "]") return list;
		if (sep !== ",") throw new BadRequest(c.text);
	}
}

function parseNode(c: Cursor): Encodable {
	if (c.text[c.pos] === "[") return parseList(c);
	let end = c.pos;
	while (end < c.text.length && c.text[end] !== "," && c.text[end] !== "]") {
		end++;
	}
	const token = c.text.slice(c.pos, end);
	if (token.length === 0) throw new BadRequest(c.text);
	c.pos = end;
	return parseBytes(token);
}

function parseItem(text: string): Encodable {
	const c = { text, pos: 0 };
	const out = parseNode(c);
	if (c.pos !== text.length) throw new BadRequest(text);
	return out;
}

function formatItem(item: BrandedRlp): string {
	if (item.type === "bytes") return formatBytes(item.value);
	return `[${item.value.map(formatItem).join(",")}]`;
}

function abiValue(type: string, token: string): unknown {
	if (type === "uint256") return parseNum(token);
	if (type === "address") {
		if (!/^[0-9a-f]{40}$/.test(token)) throw new BadRequest(token);
		return parseBytes(token) as AddressType;
	}
	if (type === "bool") {
		if (token !== "0" && token !== "1") throw new BadRequest(token);
		return token === "1";
	}
	if (type === "bytes") return parseBytes(token);
	if (type === "string") {
		return new TextDecoder("utf-8", { fatal: true }).decode(parseBytes(token));
	}
	throw new BadRequest(type);
}

function abiEncode(typesToken: string, valuesToken: string): string {
	const types = typesToken.split(",");
	const tokens = valuesToken.split(",");
	if (types.length !== tokens.length) throw new BadRequest(valuesToken);
	for (const t of types) if (!ABI_TYPES.has(t)) throw new BadRequest(t);
	const values = types.map((t, i) => abiValue(t, tokens[i] ?? ""));
	return formatBytes(
		encodeAbi(
			types.map((type) => ({ type })),
			values,
		),
	);
}

function modOp(op: "ADDMOD" | "MULMOD", args: string[]): string {
	const [a, b, m] = args.map(parseNum);
	if (a === undefined || b === undefined || m === undefined) {
		throw new BadRequest(op);
	}
	// Handlers pop a, then b, then m: the last array element is the top.
	const frame = frameFrom({ stack: [m, b, a] });
	const err = op === "ADDMOD" ? addmod(frame) : mulmod(frame);
	if (err !== null || frame.stack.length !== 1) return "ERR";
	const top = frame.stack[0];
	return top === undefined ? "ERR" : formatNum(top);
}

function wrapOp(a: bigint, b: bigint): string {
	const x = a as Uint256Type;
	const y = b as Uint256Type;
	return [plusWrapping(x, y), minusWrapping(x, y), timesWrapping(x, y)]
		.map(formatNum)
		.join(" ");
}

function sigCheck(rNum: bigint, sNum: bigint): string {
	const r = word(rNum);
	const s = word(sNum);
	const valid = isValidSignature({
		r: r as HashType,
		s: s as HashType,
		v: 27,
	});
	const lowS = isCanonical(fromSecp256k1(r, s));
	return `${valid ? 1 : 0} ${lowS ? 1 : 0}`;
}

function sigNorm(sNum: bigint, vNum: bigint): string {
	if (vNum > BigInt(Number.MAX_SAFE_INTEGER)) throw new BadRequest("v");
	const out = normalize(fromSecp256k1(word(1n), word(sNum), Number(vNum)));
	if (out.v === undefined) return "ERR";
	return `${formatNum(wordToBig(getS(out)))} ${formatNum(BigInt(out.v))}`;
}

// Ops whose response grammar includes ERR: production throws map to `ERR`.
function tryOk(run: () => string): string {
	try {
		return `OK ${run()}`;
	} catch {
		return "ERR";
	}
}

function arity(args: string[], n: number): void {
	if (args.length !== n) throw new BadRequest(`arity ${args.length}`);
}

function dispatch(op: string, args: string[]): string {
	const [x = "", y = "", z = ""] = args;
	switch (op) {
		case "PING":
			arity(args, 0);
			return "PONG";
		case "KECCAK":
			arity(args, 1);
			return formatBytes(keccak256(parseBytes(x)));
		case "HEX_ENC":
			arity(args, 1);
			return hexFromBytes(parseBytes(x));
		case "HEX_DEC":
			arity(args, 1);
			return tryOk(() => formatBytes(hexToBytes(x)));
		case "ADDR_ABI":
			arity(args, 1);
			return formatBytes(toAbiEncoded(parseSized(x, 20) as AddressType));
		case "ADDR_FROMABI": {
			arity(args, 1);
			const word32 = parseSized(x, 32);
			return tryOk(() => formatBytes(fromAbiEncoded(word32)));
		}
		case "RLP_ENC":
			arity(args, 1);
			return formatBytes(rlpEncode(parseItem(x)));
		case "RLP_DEC": {
			arity(args, 1);
			const input = parseBytes(x);
			return tryOk(() => formatItem(rlpDecode(input, false).data));
		}
		case "ABI_ENC":
			arity(args, 2);
			return abiEncode(x, y);
		case "U256_WRAP":
			arity(args, 2);
			return wrapOp(parseNum(x), parseNum(y));
		case "ADDMOD":
		case "MULMOD":
			arity(args, 3);
			return modOp(op, [x, y, z]);
		case "SIG_CHECK":
			arity(args, 2);
			return sigCheck(parseNum(x), parseNum(y));
		case "SIG_NORM":
			arity(args, 2);
			return sigNorm(parseNum(x), parseNum(y));
		default:
			// Includes SUBMOD and POWMOD, which the TS oracle does not serve.
			throw new BadRequest(op);
	}
}

function respond(line: string): string {
	const [op = "", ...args] = line.split(" ");
	try {
		return dispatch(op, args);
	} catch (e) {
		if (e instanceof BadRequest) return "ERR bad-request";
		// A production throw on an op without an ERR response is a finding.
		return "ERR";
	}
}

// writeSync to fd 1 is unbuffered: each response reaches the driver before
// the next request is read.
const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });
lines.on("line", (line) => {
	writeSync(1, `${respond(line)}\n`);
});
lines.on("close", () => process.exit(0));
