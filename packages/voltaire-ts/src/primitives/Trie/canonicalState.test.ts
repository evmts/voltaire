/**
 * Canonical-state coverage for the Merkle Patricia Trie.
 *
 * A trie root is a commitment to the key/value set only: it must not depend on
 * the puts and deletes that produced the set. These tests check that contract
 * against fixed ethereum/tests vectors and against an independent reference
 * root built recursively from the sorted entries (Yellow Paper Appendix D),
 * using viem for RLP and keccak256.
 */

import {
	bytesToHex,
	type Hex,
	hexToBytes,
	keccak256,
	size,
	stringToHex,
	toRlp,
} from "viem";
import { describe, expect, it } from "vitest";
import { Trie, type TrieType } from "./index.js";

// ---------------------------------------------------------------------------
// Independent reference: root of a key/value set, with no incremental updates
// ---------------------------------------------------------------------------

/** Key nibbles as a hex string (no prefix) mapped to the value. */
type Entries = ReadonlyArray<readonly [nibbles: string, value: Hex]>;
type RlpTree = Hex | RlpTree[];

function hexPrefix(nibbles: string, isLeaf: boolean): Hex {
	const flag = isLeaf ? 2 : 0;
	return nibbles.length % 2 === 1
		? `0x${flag + 1}${nibbles}`
		: `0x${flag}0${nibbles}`;
}

function sharedPrefix(entries: Entries): string {
	let prefix = entries[0]?.[0] ?? "";
	for (const [nibbles] of entries) {
		while (!nibbles.startsWith(prefix)) prefix = prefix.slice(0, -1);
	}
	return prefix;
}

/** The structural node for a set, with children nested or hashed. */
function referenceNode(entries: Entries): RlpTree {
	const [first] = entries;
	if (first === undefined) return "0x";
	if (entries.length === 1) return [hexPrefix(first[0], true), first[1]];

	const prefix = sharedPrefix(entries);
	if (prefix.length > 0) {
		const rest = entries.map(([k, v]) => [k.slice(prefix.length), v] as const);
		return [hexPrefix(prefix, false), referenceChild(rest)];
	}

	const slots = [..."0123456789abcdef"].map((digit) =>
		referenceChild(
			entries
				.filter(([k]) => k.startsWith(digit))
				.map(([k, v]) => [k.slice(1), v] as const),
		),
	);
	return [...slots, entries.find(([k]) => k === "")?.[1] ?? "0x"];
}

/** Nodes shorter than 32 encoded bytes are embedded, others are hashed. */
function referenceChild(entries: Entries): RlpTree {
	const node = referenceNode(entries);
	const encoded = toRlp(node);
	return size(encoded) < 32 ? node : keccak256(encoded);
}

function referenceRoot(contents: ReadonlyMap<Hex, Hex>): Hex {
	const entries = [...contents].map(([k, v]) => [k.slice(2), v] as const);
	return keccak256(toRlp(referenceNode(entries)));
}

// ---------------------------------------------------------------------------
// Hex views of the trie under test
// ---------------------------------------------------------------------------

const put = (trie: TrieType, key: Hex, value: Hex) =>
	Trie.put(trie, hexToBytes(key), hexToBytes(value));
const del = (trie: TrieType, key: Hex) => Trie.del(trie, hexToBytes(key));
const root = (trie: TrieType) => bytesToHex(Trie.rootHash(trie));
const get = (trie: TrieType, key: Hex) => {
	const value = Trie.get(trie, hexToBytes(key));
	return value === null ? null : bytesToHex(value);
};

describe("Trie ethereum/tests vectors", () => {
	// TrieTests/trietest.json: ordered operations, null deletes the key.
	const ordered: Array<{
		name: string;
		ops: Array<[key: string, value: string | null]>;
		root: Hex;
	}> = [
		{
			name: "emptyValues",
			ops: [
				["do", "verb"],
				["ether", "wookiedoo"],
				["horse", "stallion"],
				["shaman", "horse"],
				["doge", "coin"],
				["ether", null],
				["dog", "puppy"],
				["shaman", null],
			],
			root: "0x5991bb8c6514148a29db676a14ac506cd2cd5775ace63c30a4fe457715e9ac84",
		},
		{
			name: "branch-value-update",
			ops: [
				["abc", "123"],
				["abcd", "abcd"],
				["abc", "abc"],
			],
			root: "0x7a320748f780ad9ad5b0837302075ce0eeba6c26e3d8562c67ccc0f1b273298a",
		},
	];

	for (const vector of ordered) {
		it(`${vector.name} reaches the published root`, () => {
			let trie = Trie.init();
			const contents = new Map<Hex, Hex>();
			for (const [k, v] of vector.ops) {
				const key = stringToHex(k);
				if (v === null) {
					trie = del(trie, key);
					contents.delete(key);
				} else {
					trie = put(trie, key, stringToHex(v));
					contents.set(key, stringToHex(v));
				}
			}
			expect(root(trie)).toBe(vector.root);
			expect(referenceRoot(contents)).toBe(vector.root);
		});
	}

	// TrieTests/trieanyorder.json: also anchors the reference implementation on
	// prefix keys, embedded (< 32 byte) children, and extension nodes.
	const anyOrder: Array<{
		name: string;
		entries: Array<[string, string]>;
		root: Hex;
	}> = [
		{
			name: "foo",
			entries: [
				["foo", "bar"],
				["food", "bass"],
			],
			root: "0x17beaa1648bafa633cda809c90c04af50fc8aed3cb40d16efbddee6fdf63c4c3",
		},
		{
			name: "smallValues",
			entries: [
				["be", "e"],
				["dog", "puppy"],
				["bed", "d"],
			],
			root: "0x3f67c7a47520f79faa29255d2d3c084a7a6df0453116ed7232ff10277a8be68b",
		},
		{
			name: "testy",
			entries: [
				["test", "test"],
				["te", "testy"],
			],
			root: "0x8452568af70d8d140f58d941338542f645fcca50094b20f3c3d8c3df49337928",
		},
	];

	for (const vector of anyOrder) {
		it(`${vector.name} reaches the published root in either order`, () => {
			const entries = vector.entries.map(
				([k, v]) => [stringToHex(k), stringToHex(v)] as const,
			);
			for (const order of [entries, [...entries].reverse()]) {
				let trie = Trie.init();
				for (const [k, v] of order) trie = put(trie, k, v);
				expect(root(trie)).toBe(vector.root);
			}
			expect(referenceRoot(new Map(entries))).toBe(vector.root);
		});
	}
});

// ---------------------------------------------------------------------------
// Every one-step transition between every subset of a structured key set
// ---------------------------------------------------------------------------

/**
 * Chosen so the subsets contain every node shape a delete can collapse:
 * a key that is a prefix of others (branch values), nested extensions, a
 * one-nibble divergence, and siblings at the root.
 */
const KEYS: Hex[] = [
	"0xab",
	"0xab12",
	"0xab1230",
	"0xab1240",
	"0xab9000",
	"0xac00",
	"0x1000",
	"0x1001",
];
const FULL = 2 ** KEYS.length - 1;

/** Value lengths per key; 28/29 straddle the 31/32 byte embedding limit. */
const VALUE_SIZES = {
	"embedded children": () => 1,
	"children around the 32-byte limit": (i: number) => 28 + (i % 2),
	"hashed children": () => 40,
};

for (const [layout, sizeOf] of Object.entries(VALUE_SIZES)) {
	describe(`Trie state transitions with ${layout}`, () => {
		const valueAt = (i: number): Hex =>
			`0x${(i + 1).toString(16).padStart(2, "0").repeat(sizeOf(i))}`;
		const contentsOf = (set: number) =>
			new Map(
				KEYS.flatMap((key, i) =>
					set & (1 << i) ? [[key, valueAt(i)] as const] : [],
				),
			);
		const roots = Array.from({ length: FULL + 1 }, (_, set) =>
			referenceRoot(contentsOf(set)),
		);
		const label = (set: number) => `{${[...contentsOf(set).keys()].join()}}`;

		/** tries[set] is reached from the full set using deletes only. */
		function deleteDown(): TrieType[] {
			let full = Trie.init();
			KEYS.forEach((key, i) => {
				full = put(full, key, valueAt(i));
			});
			const tries: TrieType[] = [];
			tries[FULL] = full;
			for (let set = FULL - 1; set >= 0; set--) {
				const i = KEYS.findIndex((_, bit) => !(set & (1 << bit)));
				const parent = tries[set | (1 << i)] as TrieType;
				tries[set] = del(parent, KEYS[i] as Hex);
			}
			return tries;
		}

		function expectContents(trie: TrieType, set: number, message: string) {
			expect(root(trie), `root: ${message}`).toBe(roots[set]);
			const contents = contentsOf(set);
			for (const key of KEYS) {
				expect(get(trie, key), `get ${key}: ${message}`).toBe(
					contents.get(key) ?? null,
				);
			}
		}

		it("put, overwrite and del give the root of the resulting set", () => {
			const tries = deleteDown();
			for (let set = 0; set <= FULL; set++) {
				const trie = tries[set] as TrieType;
				KEYS.forEach((key, i) => {
					const step = `${key} on ${label(set)}`;
					const added = put(trie, key, valueAt(i));
					expectContents(added, set | (1 << i), `put ${step}`);
					// For an absent key this is a no-op and must keep the root.
					const removed = del(trie, key);
					expectContents(removed, set & ~(1 << i), `del ${step}`);

					const changed = put(trie, key, "0xfe");
					const expected = contentsOf(set).set(key, "0xfe");
					expect(root(changed), `overwrite ${step}`).toBe(
						referenceRoot(expected),
					);
					expect(get(changed, key), `overwrite ${step}`).toBe("0xfe");
				});
			}
			// Each trie was the source of 24 updates; none may have altered it.
			for (let set = 0; set <= FULL; set++) {
				expectContents(tries[set] as TrieType, set, `reused ${label(set)}`);
			}
		});

		it("proofs taken after deletes match the resulting set", () => {
			const tries = deleteDown();
			// Set 0 is skipped: an empty trie has no nodes to prove against.
			for (let set = 1; set <= FULL; set++) {
				const contents = contentsOf(set);
				const rootBytes = hexToBytes(roots[set] as Hex);
				KEYS.forEach((key, i) => {
					const message = `${key} on ${label(set)}`;
					const keyBytes = hexToBytes(key);
					const { proof } = Trie.prove(tries[set] as TrieType, keyBytes);
					const result = Trie.verify(rootBytes, keyBytes, proof);
					expect(result.valid, message).toBe(true);
					expect(result.value && bytesToHex(result.value), message).toBe(
						contents.get(key) ?? null,
					);

					// The same proof must not hold once the key's presence flips.
					const flipped = hexToBytes(roots[set ^ (1 << i)] as Hex);
					expect(Trie.verify(flipped, keyBytes, proof), message).toEqual({
						value: null,
						valid: false,
					});
				});
			}
		});
	});
}
