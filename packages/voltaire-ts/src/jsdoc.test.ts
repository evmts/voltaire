/**
 * Keeps the JSDoc of finished modules complete.
 *
 * To finish another module, complete the JSDoc of its exported functions and
 * add it to `COMPLETE_MODULES`.
 */
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const COMPLETE_MODULES = [
	"primitives/AccessList",
	"primitives/Address",
	"primitives/Authorization",
	"primitives/BeaconBlockRoot",
	"primitives/Chain",
	"primitives/Epoch",
	"primitives/Hash",
	"primitives/Hex",
	"primitives/PrivateKey",
	"primitives/PublicKey",
	"primitives/Rlp",
	"primitives/Signature",
	"primitives/Slot",
	"primitives/Uint",
	"primitives/ValidatorIndex",
	"primitives/Withdrawal",
	"primitives/WithdrawalIndex",
	"crypto/AesGcm",
	"crypto/Bip39",
	"crypto/ChaCha20Poly1305",
	"crypto/ConstantTime",
	"crypto/EIP712",
	"crypto/Ed25519",
	"crypto/HMAC",
	"crypto/Keccak256",
	"crypto/P256",
	"crypto/Ripemd160",
	"crypto/SHA256",
	"crypto/Secp256k1",
	"crypto/X25519",
	"crypto/bn254",
	"crypto/signers",
];

const REQUIRED_TAGS = ["param", "returns", "throws", "example", "see"];

const SRC = dirname(fileURLToPath(import.meta.url));
const SOURCE_FILE = /\.(js|ts)$/;
const NOT_SOURCE = /\.(test|bench|fuzz|test-d|d)\./;
const EXPORTED_FUNCTION =
	/^export (?:async )?function\*? (\w+)\s*(?:<[^(]*>)?\(\s*(\))?/gm;
/** The last JSDoc block before a function. Lint comments can follow it. */
const PRECEDING_JSDOC = /\/\*\*(?:(?!\*\/)[\s\S])*\*\/\s*(?:\/\/[^\n]*\s*)*$/;

/** Describes each exported function in `source` that lacks a required tag. */
function findGaps(source: string): string[] {
	const gaps: string[] = [];
	for (const match of source.matchAll(EXPORTED_FUNCTION)) {
		const [, name, noParameters] = match;
		const doc = PRECEDING_JSDOC.exec(source.slice(0, match.index))?.[0] ?? "";
		const missing = REQUIRED_TAGS.filter(
			(tag) =>
				!(tag === "param" && noParameters) &&
				!new RegExp(`^\\s*(?:/\\*)?\\* ?@${tag}(?:\\s|$)`, "m").test(doc),
		);
		if (missing.length > 0) gaps.push(`${name}: @${missing.join(", @")}`);
	}
	return gaps;
}

function sourceFiles(module: string): string[] {
	return readdirSync(join(SRC, module), {
		recursive: true,
		withFileTypes: true,
	})
		.filter((entry) => entry.isFile())
		.filter(({ name }) => SOURCE_FILE.test(name) && !NOT_SOURCE.test(name))
		.map((entry) => join(entry.parentPath, entry.name));
}

describe("JSDoc", () => {
	it.each(COMPLETE_MODULES)(
		"%s documents every exported function",
		(module) => {
			const files = sourceFiles(module);
			expect(files.length).toBeGreaterThan(0);
			const gaps = files.flatMap((file) =>
				findGaps(readFileSync(file, "utf8")).map(
					(gap) => `${relative(SRC, file)} ${gap}`,
				),
			);
			expect(gaps).toEqual([]);
		},
	);

	it("reports missing tags", () => {
		const complete =
			"/**\n * @param a\n * @returns b\n * @throws {never}\n * @example c\n * @see d\n */\n";
		const declaration = "export function f(a) {}\n";
		expect(findGaps(complete + declaration)).toEqual([]);
		expect(
			findGaps(`${complete}// biome-ignore lint: x\n${declaration}`),
		).toEqual([]);
		expect(findGaps(declaration)).toEqual([
			"f: @param, @returns, @throws, @example, @see",
		]);
		// A block that belongs to something else does not count.
		expect(findGaps(`${complete}const x = 1;\n${declaration}`)).toHaveLength(1);
		// A malformed tag, or one inside other text, does not count.
		expect(
			findGaps(complete.replace("@param a", "@param{T} a") + declaration),
		).toEqual(["f: @param"]);
		expect(
			findGaps(complete.replace("@see", "Uses @see") + declaration),
		).toEqual(["f: @see"]);
		expect(
			findGaps("/** @see x */\nexport async function g<T>() {}\n"),
		).toEqual(["g: @returns, @throws, @example"]);
	});
});
