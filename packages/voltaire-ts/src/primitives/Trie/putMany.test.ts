import { describe, expect, it } from "vitest";
import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { encode as rlpEncode } from "../Rlp/encode.js";
import { InvalidTrieKeyError, Trie, type TrieType } from "./index.js";

type Entry = readonly [key: Uint8Array, value: Uint8Array];
const { init, putMany } = Trie;
const unhex = (hex: string) => new Uint8Array(Buffer.from(hex, "hex"));
const putEach = (trie: TrieType, entries: Entry[]) =>
	entries.reduce((next, [key, value]) => Trie.put(next, key, value), trie);

/** Entries with 32-byte hashed keys, like Ethereum's state trie. */
const hashed = (count: number) =>
	Array.from({ length: count }, (_, i): Entry => {
		const key = keccak256(new Uint8Array([i >> 8, i & 255]));
		return [key, keccak256(key)];
	});

describe("putMany", () => {
	it("matches the state root in the Sepolia genesis header", () => {
		// Address and balance of every account in block 0 of chain 11155111.
		const alloc = `0000006916a87b82333f4245046623b23794c65c 084595161401484a000000
10f5d45854e038071485ac9e402308cf80d2d2fe 52b7d2dcc80cd2e4000000
799d329e5f583419167cd722962485926e338f4a 0de0b6b3a7640000
7cf5b79bfe291a67ab02b393e456ccc4c266f753 d3c21bcecceda1000000
8b7f0977bb4f0fbe7076fa22bc24aca043583f5e d3c21bcecceda1000000
a2a6d93439144ffe4d27c9e088dcd8b783946263 d3c21bcecceda1000000
aaec86394441f915bce3e6ab399977e9906f3b69 d3c21bcecceda1000000
b21c33de1fab3fa15499c62b59fe0cc3250020d1 52b7d2dcc80cd2e4000000
bc11295936aa79d594139de1b2e12629414f3bdb d3c21bcecceda1000000
beef32ca5b9a198d27b4e02f4c70439fe60356cf d3c21bcecceda1000000
d7d76c58b3a519e9fa6cc4d22dc017259bc49f1e 52b7d2dcc80cd2e4000000
d7eddb78ed295b3c9629240e8924fb8d8874ddd8 d3c21bcecceda1000000
d9a5179f091d85051d3c982785efd1455cec8699 d3c21bcecceda1000000
e2e2659028143784d557bcec6ff3a0721048880a d3c21bcecceda1000000
f47cae1cf79ca6758bfc787dbd21e6bdbe7112b8 d3c21bcecceda1000000`;
		const accounts = alloc.split("\n").map((line): Entry => {
			const [address = "", balance = ""] = line.split(" ");
			return [
				keccak256(unhex(address)),
				rlpEncode([
					unhex(""),
					unhex(balance),
					Trie.EMPTY_ROOT_HASH,
					keccak256(unhex("")),
				]),
			];
		});
		expect(Trie.rootHash(putMany(init(), accounts))).toEqual(
			unhex("5eb6e371a698b8d68f665192350ffcecbbbf322916f4b51bd79bb6887da3f494"),
		);
	});

	it("gives the same trie as put for 300 generated updates", () => {
		let seed = 1;
		const below = (limit: number) => {
			seed = (Math.imul(seed, 1103515245) + 12345) >>> 0;
			return (seed >>> 8) % limit;
		};
		// Short keys that clash, repeat and extend each other; inline and hashed nodes.
		const entries = () =>
			Array.from(
				{ length: below(20) },
				(): Entry => [
					Uint8Array.from({ length: below(5) }, () => below(20)),
					new Uint8Array(below(40)).fill(below(256)),
				],
			);
		for (let round = 0; round < 300; round++) {
			const base = putEach(init(), entries());
			const batch = entries();
			expect(putMany(base, batch)).toEqual(putEach(base, batch));
		}
	});

	it("does not copy the node table for every key", () => {
		const { set } = Map.prototype;
		let writes = 0;
		Map.prototype.set = function (key, value) {
			writes++;
			return set.call(this, key, value);
		};
		try {
			putMany(init(), hashed(1000));
		} finally {
			Map.prototype.set = set;
		}
		// About five nodes change per key. One copy per key takes over 2,000,000 writes.
		expect(writes).toBeLessThan(10_000);
	});

	it("accepts any iterable and leaves the input trie unchanged", () => {
		const base = putMany(init(), new Map(hashed(20)));
		const copy = { root: base.root, nodes: new Map(base.nodes) };
		expect(putMany(base, [])).toEqual(copy);
		expect(putMany(base, hashed(40).values())).toEqual(
			putEach(base, hashed(40)),
		);
		expect(base).toEqual(copy);
	});

	it("copies keys and values, including Node.js Buffers", () => {
		const key = Buffer.from("1234", "hex");
		const value = Buffer.from("aabb", "hex");
		const trie = putMany(init(), [[key, value]]);
		key.fill(0);
		value.fill(0);
		expect(Trie.get(trie, unhex("1234"))).toEqual(unhex("aabb"));
	});

	it("names the entry when a key or value is not a Uint8Array", () => {
		const good = unhex("12");
		const bad = "0x12" as unknown as Uint8Array;
		expect(() =>
			putMany(init(), [
				[good, good],
				[bad, good],
			]),
		).toThrow(InvalidTrieKeyError);
		expect(() =>
			putMany(init(), [
				[good, good],
				[good, bad],
			]),
		).toThrow("Trie value at entry 1 must be a Uint8Array");
	});
});
