import { describe, expect, it } from "vitest";
import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { decode as rlpDecode } from "../Rlp/decode.js";
import { encode as rlpEncode } from "../Rlp/encode.js";
import { HashNode } from "./hashNode.js";
import { init } from "./init.js";
import { Prove } from "./prove.js";
import { Put } from "./put.js";
import { RootHash } from "./rootHash.js";
import { Verify } from "./verify.js";

const hashNode = HashNode({ keccak256, rlpEncode });
const put = Put({ hashNode });
const prove = Prove({ rlpEncode });
const rootHash = RootHash({ keccak256, rlpEncode });
const verify = Verify({ keccak256, rlpDecode });

describe("verify", () => {
	it("returns invalid for empty proof", () => {
		const result = verify(new Uint8Array(32), new Uint8Array([0x01]), []);
		expect(result.valid).toBe(false);
	});

	it("verifies a valid proof for existing key", () => {
		let trie = init();
		trie = put(trie, new Uint8Array([0x01]), new Uint8Array([0xaa]));
		const root = rootHash(trie);
		const p = prove(trie, new Uint8Array([0x01]));
		const result = verify(root, new Uint8Array([0x01]), p.proof);
		expect(result.valid).toBe(true);
		expect(result.value).toEqual(new Uint8Array([0xaa]));
	});

	it("verifies proof for missing key (exclusion proof)", () => {
		let trie = init();
		trie = put(trie, new Uint8Array([0x01]), new Uint8Array([0xaa]));
		trie = put(trie, new Uint8Array([0x02]), new Uint8Array([0xbb]));
		const root = rootHash(trie);
		const p = prove(trie, new Uint8Array([0x03]));
		const result = verify(root, new Uint8Array([0x03]), p.proof);
		expect(result.valid).toBe(true);
		expect(result.value).toBe(null);
	});

	it("rejects proof against wrong root hash", () => {
		let trie = init();
		trie = put(trie, new Uint8Array([0x01]), new Uint8Array([0xaa]));
		const wrongRoot = new Uint8Array(32).fill(0xff);
		const p = prove(trie, new Uint8Array([0x01]));
		const result = verify(wrongRoot, new Uint8Array([0x01]), p.proof);
		expect(result.valid).toBe(false);
	});

	it("verifies proof with multiple keys in trie", () => {
		let trie = init();
		trie = put(trie, new Uint8Array([0x10]), new Uint8Array([1]));
		trie = put(trie, new Uint8Array([0x20]), new Uint8Array([2]));
		trie = put(trie, new Uint8Array([0x30]), new Uint8Array([3]));
		const root = rootHash(trie);

		for (const [key, val] of [
			[new Uint8Array([0x10]), new Uint8Array([1])],
			[new Uint8Array([0x20]), new Uint8Array([2])],
			[new Uint8Array([0x30]), new Uint8Array([3])],
		]) {
			const p = prove(trie, key);
			const result = verify(root, key, p.proof);
			expect(result.valid).toBe(true);
			expect(result.value).toEqual(val);
		}
	});

	it("rejects forged short (<32B) child leaf when parent references a 32-byte hash", () => {
		// Create a trie whose branch child is >= 32 bytes (so parent stores its 32-byte hash)
		let trie = init();
		const keyA = new Uint8Array([0x10]);
		const keyB = new Uint8Array([0x20]);
		trie = put(trie, keyA, new Uint8Array(40).fill(0xaa));
		trie = put(trie, keyB, new Uint8Array(40).fill(0xbb));
		const root = rootHash(trie);

		const legitProof = prove(trie, keyA).proof;
		expect(legitProof.length).toBeGreaterThanOrEqual(2);

		// Forge a short (<32B) RLP leaf for remaining nibble [0] with fake value [0xde, 0xad]
		// HP([0], leaf=true) = 0x30 (odd leaf with nibble 0); RLP([0x30, 0xdead]) = [0xc4, 0x30, 0x82, 0xde, 0xad]
		const forgedLeaf = rlpEncode([
			new Uint8Array([0x30]),
			new Uint8Array([0xde, 0xad]),
		]);
		expect(forgedLeaf.length).toBeLessThan(32);

		const forgedProof = [legitProof[0], forgedLeaf];
		const res = verify(root, keyA, forgedProof);
		expect(res.valid).toBe(false);
		expect(res.value).toBe(null);
	});

	it("rejects proofs with extra trailing nodes or truncated RLP", () => {
		let trie = init();
		const key = new Uint8Array([0x01]);
		trie = put(trie, key, new Uint8Array([0xaa]));
		const root = rootHash(trie);
		const legitProof = prove(trie, key).proof;

		const withTrailing = [...legitProof, new Uint8Array([0xc0])];
		expect(verify(root, key, withTrailing).valid).toBe(false);

		// Truncated RLP node whose hash is used as rootHash
		const truncatedNode = new Uint8Array([0xc5, 0x83, 0x01]);
		const fakeRoot = keccak256(truncatedNode);
		expect(verify(fakeRoot, key, [truncatedNode]).valid).toBe(false);
	});

	it("put clones caller value so external mutation does not corrupt trie", () => {
		let trie = init();
		const key = new Uint8Array([0x01]);
		const value = new Uint8Array([0xaa, 0xbb]);
		trie = put(trie, key, value);
		const rootBefore = rootHash(trie);
		value[0] = 0xff;
		const p = prove(trie, key);
		const res = verify(rootBefore, key, p.proof);
		expect(res.valid).toBe(true);
		expect(res.value).toEqual(new Uint8Array([0xaa, 0xbb]));
	});
});
