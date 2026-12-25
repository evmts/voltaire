#!/usr/bin/env node
/**
 * Checks the RLP functions in a built or published @tevm/voltaire, ESM and
 * CommonJS, against an independent reference. See README.md.
 *
 * Exit code: 0 all right, 1 a function is wrong, 2 the check could not run.
 */
import { readFileSync, realpathSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { inspect, isDeepStrictEqual, parseArgs } from "node:util";

const SELF = fileURLToPath(import.meta.url);
const STRING = 0x80;
const LIST = 0xc0;
const MAX_DEPTH = 32; // Voltaire's limit, counting the outermost item as 1.
const REJECT = "RlpDecodingError";

const join = (...parts) =>
	new Uint8Array(Buffer.concat(parts.map((part) => new Uint8Array(part))));

/** Header for `size` payload bytes. `width` forces a long form that wide. */
function header(kind, size, width = 0) {
	if (size <= 55 && !width) return [kind + size];
	const hex = size.toString(16);
	const digits = Math.max(hex.length + (hex.length % 2), 2 * width);
	const length = Buffer.from(hex.padStart(digits, "0"), "hex");
	return [kind + 55 + length.length, ...length];
}

function encode(value) {
	const list = Array.isArray(value);
	if (!list && value.length === 1 && value[0] < STRING) return value;
	const payload = list ? join(...value.map(encode)) : value;
	return join(header(list ? LIST : STRING, payload.length), payload);
}

/** Parses one item, accepting over-long forms. Null if it leaves `end`. */
function parse(bytes, at, end, depth) {
	if (at >= end || depth > MAX_DEPTH) return null;
	const prefix = bytes[at];
	if (prefix < STRING) return { value: bytes.slice(at, at + 1), end: at + 1 };
	const kind = prefix < LIST ? STRING : LIST;
	const start = at + 1 + Math.max(0, prefix - kind - 55);
	if (start > end) return null;
	// A double rounds sizes above 2^53, but never down to one that fits.
	let size = start === at + 1 ? prefix - kind : 0;
	for (let i = at + 1; i < start; i++) size = size * 256 + bytes[i];
	const stop = start + size;
	if (stop > end) return null;
	if (kind === STRING) return { value: bytes.slice(start, stop), end: stop };
	const value = [];
	for (let next = start; next < stop; ) {
		const item = parse(bytes, next, stop, depth + 1);
		if (item === null) return null;
		value.push(item.value);
		next = item.end;
	}
	return { value, end: stop };
}

/**
 * The canonical item at the start of `bytes`, or null. RLP has one encoding
 * per value, so an item is canonical when encoding its value reproduces it.
 * The shipped decoder instead has one check per rule.
 */
export function judge(bytes) {
	const item = parse(bytes, 0, bytes.length, 1);
	if (item === null) return null;
	return isDeepStrictEqual(encode(item.value), bytes.slice(0, item.end))
		? item
		: null;
}

const ALL_BYTES = [...Array(256).keys()];
// First and last byte of every prefix class, plus small lengths.
const EDGE_BYTES = [
	0, 1, 55, 56, 0x7f, 0x80, 0x81, 0x82, 0xb7, 0xb8, 0xb9, 0xbf, 0xc0, 0xc1,
	0xc2, 0xf7, 0xf8, 0xf9, 0xff,
];

/** Every string of `length` symbols. */
function* words(symbols, length) {
	const base = symbols.length;
	for (let n = 0; n < base ** length; n++) {
		yield Uint8Array.from(
			{ length },
			(_, i) => symbols[Math.floor(n / base ** i) % base],
		);
	}
}

/** A payload under its right header, wrong lengths and every long form. */
function* framings(kind, payload) {
	const size = payload.length;
	const item = join(header(kind, size), payload);
	yield* [item, item.subarray(0, -1), join(item, [0])];
	// The last two are right again if a decoder keeps only 8 or 32 bits.
	for (const declared of [size - 1, size + 1, size + 2 ** 8, size + 2 ** 32]) {
		yield join(header(kind, declared), payload);
	}
	for (let width = 1; width <= 8; width++) {
		if (size < 256 ** width) yield join(header(kind, size, width), payload);
	}
}

/**
 * Every string up to 2 bytes, every string of 3 to `longest` edge bytes, header
 * boundaries and nesting. The same inputs in the same order on every run.
 */
export function* corpus(longest = 4) {
	for (const length of [0, 1, 2]) yield* words(ALL_BYTES, length);
	for (let length = 3; length <= longest; length++)
		yield* words(EDGE_BYTES, length);
	for (const size of [1, 54, 55, 56, 57, 255, 256, 65_535, 65_536]) {
		const text = new Uint8Array(size).fill(0xaa);
		yield* framings(STRING, text);
		yield* framings(LIST, size > 256 ? encode(text) : new Uint8Array(size));
	}
	let item = new Uint8Array([LIST]);
	for (let depth = 2; depth <= MAX_DEPTH + 8; depth++) {
		item = join(header(LIST, item.length), item);
		yield item;
	}
}

const brand = (value) =>
	Array.isArray(value)
		? { type: "list", value: value.map(brand) }
		: { type: "bytes", value };

/** What each function must return, or REJECT if it must throw that error. */
function expectations(rlp, input, item) {
	const whole = item?.end === input.length;
	const decoded = item
		? { data: brand(item.value), remainder: input.slice(item.end) }
		: REJECT;
	const rows = [
		["decode", () => rlp.decode(input), whole ? decoded : REJECT],
		["decode stream", () => rlp.decode(input, true), decoded],
		["decodeValue", () => rlp.decodeValue(input), whole ? item.value : REJECT],
		["validate", () => rlp.validate(input), whole],
		["isCanonical", () => rlp.isCanonical(input), whole],
	];
	if (item) rows.push(["getLength", () => rlp.getLength(input), item.end]);
	if (whole) {
		rows.push([
			"getEncodedLength",
			() => rlp.getEncodedLength(item.value),
			input.length,
		]);
		rows.push(["encode", () => rlp.encode(item.value), input]);
		rows.push(["encode branded", () => rlp.encode(brand(item.value)), input]);
	}
	return rows;
}

function attempt(call) {
	try {
		return call();
	} catch (error) {
		return error?.name;
	}
}

const show = (value) =>
	inspect(value, { depth: 3, maxArrayLength: 8, breakLength: Infinity });

/** Runs every function on every input. Keeps the first failure of each. */
export function checkModule(rlp, inputs, reference = judge) {
	const failures = new Map();
	let count = 0;
	for (const input of inputs) {
		count++;
		for (const [name, call, want] of expectations(
			rlp,
			input,
			reference(input),
		)) {
			const got = attempt(call);
			if (isDeepStrictEqual(got, want)) continue;
			let row = failures.get(name);
			if (!row) {
				const first = `${show(input)}: expected ${show(want)}, got ${show(got)}`;
				row = { name, wrong: 0, first };
				failures.set(name, row);
			}
			row.wrong++;
		}
	}
	return { inputs: count, failures: [...failures.values()] };
}

/** One 2^31-byte string, where signed 32-bit arithmetic first goes wrong. */
export function checkLarge(rlp) {
	const longer = new Uint8Array(5 + 2 ** 31 + 1);
	longer.set([0xbb, 0x80]);
	const item = { value: longer.subarray(5, -1), end: longer.length - 1 };
	return checkModule(rlp, [longer.subarray(0, -1), longer], () => item);
}

async function main() {
	const { values } = parseArgs({
		options: {
			package: {
				type: "string",
				default: path.resolve(SELF, "../../../packages/voltaire-ts"),
			},
			entry: { type: "string", default: "./Rlp" },
			large: { type: "boolean", default: false },
			json: { type: "boolean", default: false },
		},
	});
	const manifest = path.resolve(values.package, "package.json");
	const { name, version, exports } = JSON.parse(readFileSync(manifest, "utf8"));
	Error.stackTraceLimit = 0; // Rejected inputs throw by design.
	const results = [];
	for (const condition of ["import", "require"]) {
		const target = exports?.[values.entry]?.[condition];
		if (typeof target !== "string")
			throw new Error(`${name} has no ${condition} file for ${values.entry}`);
		const file = path.resolve(values.package, target);
		const loaded =
			condition === "import"
				? await import(pathToFileURL(file).href)
				: createRequire(file)(file);
		const rlp = loaded.decode ? loaded : loaded.Rlp;
		const { inputs, failures } = checkModule(rlp, corpus());
		if (values.large) failures.push(...checkLarge(rlp).failures);
		results.push({ name, version, condition, file, inputs, failures });
	}
	const lines = results.flatMap(({ failures, ...row }) => [
		`${failures.length ? "FAIL" : "ok"} ${name} ${version} ${row.condition} ${row.file}: ${row.inputs} inputs`,
		...failures.map(
			(row) => `  ${row.name}: ${row.wrong} wrong, first ${row.first}`,
		),
	]);
	process.stdout.write(
		`${values.json ? JSON.stringify(results) : lines.join("\n")}\n`,
	);
	return results.some((row) => row.failures.length > 0) ? 1 : 0;
}

if (process.argv[1] && realpathSync(process.argv[1]) === SELF) {
	process.exitCode = await main().catch((error) => {
		process.stderr.write(`check-rlp: ${error?.message ?? error}\n`);
		return 2;
	});
}
