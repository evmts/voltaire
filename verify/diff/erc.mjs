// Cross-check the Zig bindings against the TypeScript package's ethers dependency.
// Run with "node verify/diff/erc.mjs" after a frozen pnpm install.
import { execFileSync } from "node:child_process";
import { cpSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { join } from "node:path";

const require = createRequire(
	new URL("../../packages/voltaire-ts/package.json", import.meta.url),
);
const { Interface } = require("ethers");
const standards = new URL(
	"../../packages/voltaire-zig/src/primitives/Standards/",
	import.meta.url,
);
const fixture = mkdtempSync(join(tmpdir(), "voltaire-erc-"));
const a = `0x${"11".repeat(20)}`;
const b = `0x${"ab".repeat(20)}`;
const id = (1n << 255n) + 42n;
const payload = `0x${"cd".repeat(33)}`;
const tests = [
	["balanceOf(address)", [a], "ERC20.encodeBalanceOf(&out, a)"],
	["transfer(address,uint256)", [b, id], "ERC20.encodeTransfer(&out, b, id)"],
	[
		"transferFrom(address,address,uint256)",
		[a, b, id],
		"ERC20.encodeTransferFrom(&out, a, b, id)",
	],
	["approve(address,uint256)", [a, id], "ERC20.encodeApprove(&out, a, id)"],
	["allowance(address,address)", [b, a], "ERC20.encodeAllowance(&out, b, a)"],
	[
		"supportsInterface(bytes4)",
		["0xd9b67a26"],
		"ERC165.encodeSupportsInterface(&out, .{0xd9,0xb6,0x7a,0x26})",
	],
	["ownerOf(uint256)", [id], "ERC721.encodeOwnerOf(&out, id)"],
	["tokenURI(uint256)", [id], "ERC721.encodeTokenURI(&out, id)"],
	[
		"safeTransferFrom(address,address,uint256)",
		[a, b, id],
		"ERC721.encodeSafeTransferFrom(&out,a,b,id,null)",
	],
	[
		"safeTransferFrom(address,address,uint256,bytes)",
		[a, b, id, "0x"],
		'ERC721.encodeSafeTransferFrom(&out,a,b,id,"")',
	],
	[
		"safeTransferFrom(address,address,uint256,bytes)",
		[a, b, id, payload],
		"ERC721.encodeSafeTransferFrom(&out,a,b,id,&payload)",
	],
	["balanceOf(address,uint256)", [b, id], "ERC1155.encodeBalanceOf(&out,b,id)"],
	["uri(uint256)", [id], "ERC1155.encodeURI(&out,id)"],
	[
		"balanceOfBatch(address[],uint256[])",
		[
			[a, b],
			[0n, id],
		],
		"ERC1155.encodeBalanceOfBatch(&out,&.{a,b},&.{0,id})",
	],
	[
		"safeTransferFrom(address,address,uint256,uint256,bytes)",
		[b, a, id, 0n, payload],
		"ERC1155.encodeSafeTransferFrom(&out,b,a,id,0,&payload)",
	],
	[
		"safeBatchTransferFrom(address,address,uint256[],uint256[],bytes)",
		[b, a, [id, 1n], [2n, id], payload],
		"ERC1155.encodeSafeBatchTransferFrom(&out,b,a,&.{id,1},&.{2,id},&payload)",
	],
];

try {
	cpSync(standards, fixture, { recursive: true });
	const preamble = `
const std = @import("std");
const ERC20 = @import("ERC20.zig");
const ERC165 = @import("ERC165.zig");
const ERC721 = @import("ERC721.zig");
const ERC1155 = @import("ERC1155.zig");
const a: [20]u8 = @splat(0x11);
const b: [20]u8 = @splat(0xab);
const id: u256 = (1 << 255) + 42;
const payload: [33]u8 = @splat(0xcd);
`;
	const cases = tests.map(([signature, args, invoke], index) => {
		const iface = new Interface([`function ${signature}`]);
		const hex = iface.encodeFunctionData(signature, args).slice(2);
		return `
test "ethers ${index + 1} ${signature}" {
    var expected: [${hex.length / 2}]u8 = undefined;
    var out: [expected.len]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, "${hex}");
    try std.testing.expectEqualSlices(u8, &expected, try ${invoke});
}
`;
	});
	writeFileSync(join(fixture, "differential.zig"), preamble + cases.join(""));
	execFileSync("zig", ["test", "differential.zig"], {
		cwd: fixture,
		stdio: "inherit",
	});
} finally {
	rmSync(fixture, { recursive: true, force: true });
}
