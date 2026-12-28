import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const work = process.argv[2];
const local = "packages/voltaire-zig/src/jsonrpc";
const reference = join(work, "reference/src");
const generated = join(work, "voltaire/src");
const upstream = join(work, "json-rpc/src");

function methods(root) {
	return readdirSync(root, { recursive: true })
		.filter((path) => /^[a-z]+\/\w+\/\w+_\w+\.zig$/.test(path))
		.sort();
}

function withoutComments(input) {
	return input
		.split("\n")
		.map((line) => line.trim())
		.filter((line) => line && !line.startsWith("//"))
		.join("\n");
}

const files = methods(local);
assert.equal(files.length, 65);
for (const root of [reference, generated, upstream]) {
	assert.deepEqual(methods(root), files, `Method path drift in ${root}`);
}

const exact = [];
const comments = [];
const regenerated = [];
for (const file of files) {
	const read = (root) => readFileSync(join(root, file), "utf8");
	const current = read(local);
	const checkedIn = read(reference);
	const candidate = read(generated);
	const method = file.split("/").at(-1).slice(0, -4);
	assert.equal(candidate, read(upstream), `Generated Zig differs between specifications for ${method}`);
	for (const source of [current, checkedIn, candidate]) {
		assert.ok(source.includes(`pub const method = "${method}";`), `Incorrect method in ${file}`);
	}
	if (current === checkedIn) exact.push(method);
	else if (withoutComments(current) === withoutComments(checkedIn)) comments.push(method);
	if (withoutComments(current) === withoutComments(candidate)) regenerated.push(method);
}

// The checked-in upstream wrappers predate the current generator. Track the
// original common subset separately from fresh generation against both inputs.
assert.deepEqual(exact, [
	"debug_getRawBlock",
	"debug_getRawHeader",
	"debug_getRawReceipts",
	"debug_getRawTransaction",
	"engine_exchangeCapabilities",
	"engine_exchangeTransitionConfigurationV1",
	"engine_forkchoiceUpdatedV1",
	"engine_forkchoiceUpdatedV2",
	"engine_forkchoiceUpdatedV3",
	"engine_getBlobsV1",
	"engine_getBlobsV2",
	"engine_getPayloadBodiesByHashV1",
	"engine_getPayloadBodiesByRangeV1",
	"engine_getPayloadV1",
	"engine_getPayloadV2",
	"engine_getPayloadV3",
	"engine_getPayloadV4",
	"engine_getPayloadV5",
	"engine_getPayloadV6",
	"engine_newPayloadV1",
	"engine_newPayloadV2",
	"engine_newPayloadV3",
	"engine_newPayloadV4",
	"engine_newPayloadV5",
]);
assert.equal(comments.length, 11);
assert.deepEqual(regenerated, ["eth_getBalance", "eth_getTransactionCount"]);
console.log(`Both specifications produced the same ${files.length} Zig method files.`);
console.log(`Checked-in matches: ${exact.length} exact and ${comments.length} comment/spacing only.`);
console.log(`Regenerated matches ignoring comments and spacing: ${regenerated.join(", ")}.`);
