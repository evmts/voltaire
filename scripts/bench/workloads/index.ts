import type { Env } from "../env.ts";
import type { AnyWorkload } from "../types.ts";
import { addressChecksumWorkload, addressFromPublicKeyWorkload } from "./address.ts";
import { bytecodeJumpdestWorkload, bytecodeScanWorkload } from "./bytecode.ts";
import { eip712Workload } from "./eip712.ts";
import { abiLogWorkload, abiTransferWorkload } from "./encoding.ts";
import { hashingWorkloads } from "./hashing.ts";
import { hexDecodeWorkload, hexEncodeWorkload, rlpBytesWorkload, rlpEip1559Workload } from "./rlp-hex.ts";
import { recoverWorkload, signWorkload, verifyWorkload } from "./secp256k1.ts";
import { signatureCompactWorkload, signatureSerializeWorkload } from "./signature.ts";
import { txEip1559Workload } from "./tx.ts";

/** Builders keyed by workload id so `--only` / cold children construct just what they need. */
const BUILDERS: [string, (env: Env) => AnyWorkload[]][] = [
	["hashing", hashingWorkloads],
	["address-checksum-batch-1000", (e) => [addressChecksumWorkload(e)]],
	["address-from-public-key", (e) => [addressFromPublicKeyWorkload(e)]],
	["secp256k1-recover-batch-100", (e) => [recoverWorkload(e)]],
	["secp256k1-sign-batch-100", (e) => [signWorkload(e)]],
	["secp256k1-verify-batch-100", (e) => [verifyWorkload(e)]],
	["signature-serialize-65", (e) => [signatureSerializeWorkload(e)]],
	["signature-compact-eip2098", (e) => [signatureCompactWorkload(e)]],
	["abi-erc20-transfer-batch-1000", (e) => [abiTransferWorkload(e)]],
	["abi-erc20-log-decode-batch-1000", (e) => [abiLogWorkload(e)]],
	["rlp-eip1559-batch-1000", (e) => [rlpEip1559Workload(e)]],
	["rlp-encode-bytes", (e) => [rlpBytesWorkload(e)]],
	["hex-encode-batch-1000", (e) => [hexEncodeWorkload(e)]],
	["hex-decode-batch-1000", (e) => [hexDecodeWorkload(e)]],
	["tx-eip1559-serialize-hash-batch-100", (e) => [txEip1559Workload(e)]],
	["eip712-hash-batch-100", (e) => [eip712Workload(e)]],
	["bytecode-jumpdest", (e) => [bytecodeJumpdestWorkload(e)]],
	["bytecode-scan", (e) => [bytecodeScanWorkload(e)]],
];

/**
 * Build workloads whose id contains `only` (substring, like the historical
 * `--only=` flag) or equals `exact`. Throws on duplicate impl keys within a
 * workload and when a filter matches nothing.
 */
export function buildWorkloads(env: Env, filter: { only?: string; exact?: string } = {}): AnyWorkload[] {
	const out: AnyWorkload[] = [];
	for (const [group, build] of BUILDERS) {
		const wanted = (id: string) => (filter.exact ? id === filter.exact : !filter.only || id.includes(filter.only));
		if (group !== "hashing" && !wanted(group)) continue;
		for (const w of build(env)) if (wanted(w.id)) out.push(w);
	}
	for (const w of out) {
		const keys = w.impls.map((s) => s.key);
		if (new Set(keys).size !== keys.length) throw new Error(`${w.id}: duplicate implementation keys ${keys.join(",")}`);
		if (w.corpus.length === 0 || w.bench.length === 0 || w.bench.some((b) => b.length === 0)) {
			throw new Error(`${w.id}: empty corpus or bench batch`);
		}
	}
	if (out.length === 0) throw new Error(`no workload matches ${JSON.stringify(filter)}`);
	return out;
}
