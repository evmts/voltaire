#!/usr/bin/env bun

import { mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, relative } from "node:path";
import { gzipSync } from "node:zlib";

interface WasmFile {
	path: string;
	size: number;
	gzipSize: number;
}

const MAX_PRIMITIVES_WASM_RAW = 400 * 1024; // 400 KiB raw budget
const MAX_PRIMITIVES_WASM_GZIP = 200 * 1024; // 200 KiB gzip budget

function findWasmFiles(dir: string, files: WasmFile[] = []): WasmFile[] {
	try {
		const entries = readdirSync(dir, { withFileTypes: true });

		for (const entry of entries) {
			const fullPath = join(dir, entry.name);

			if (entry.isDirectory()) {
				findWasmFiles(fullPath, files);
			} else if (entry.isFile() && entry.name.endsWith(".wasm")) {
				const stats = statSync(fullPath);
				const gzipSize = gzipSync(readFileSync(fullPath), { level: 9 }).length;
				files.push({
					path: fullPath,
					size: stats.size,
					gzipSize,
				});
			}
		}
	} catch (_error) {
		// Directory doesn't exist or not accessible
	}

	return files;
}

function formatBytes(bytes: number): string {
	if (bytes === 0) return "0 Bytes";

	const k = 1024;
	const sizes = ["Bytes", "KB", "MB", "GB"];
	const i = Math.floor(Math.log(bytes) / Math.log(k));

	return `${(bytes / k ** i).toFixed(2)} ${sizes[i]}`;
}

function main() {
	const wasmDir = "zig-out/wasm";
	const wasmFiles = findWasmFiles(wasmDir);

	if (wasmFiles.length === 0) {
		process.stderr.write(`No .wasm artifacts found under ${wasmDir}\n`);
		process.exit(1);
	}

	wasmFiles.sort((a, b) => a.path.localeCompare(b.path));

	let output = "WASM Bundle Sizes:\n";
	let totalSize = 0;
	let totalGzip = 0;
	const budgetErrors: string[] = [];

	for (const file of wasmFiles) {
		const relativePath = relative(wasmDir, file.path);
		output += `  ${relativePath}: ${formatBytes(file.size)} raw (${file.size.toLocaleString()} B), ${formatBytes(file.gzipSize)} gzip (${file.gzipSize.toLocaleString()} B)\n`;
		totalSize += file.size;
		totalGzip += file.gzipSize;

		if (relativePath === "primitives.wasm") {
			if (file.size > MAX_PRIMITIVES_WASM_RAW) {
				budgetErrors.push(
					`primitives.wasm raw size ${file.size} B exceeds budget ${MAX_PRIMITIVES_WASM_RAW} B`,
				);
			}
			if (file.gzipSize > MAX_PRIMITIVES_WASM_GZIP) {
				budgetErrors.push(
					`primitives.wasm gzip size ${file.gzipSize} B exceeds budget ${MAX_PRIMITIVES_WASM_GZIP} B`,
				);
			}
		}
	}

	output += `\nTotal: ${formatBytes(totalSize)} raw (${totalSize.toLocaleString()} B), ${formatBytes(totalGzip)} gzip (${totalGzip.toLocaleString()} B)\n`;

	mkdirSync("benchmarks", { recursive: true });
	const timestamp = new Date().toISOString();
	writeFileSync("benchmarks/wasm-size.txt", `Generated: ${timestamp}\n\n${output}`);
	process.stdout.write(output);

	if (budgetErrors.length > 0) {
		for (const err of budgetErrors) {
			process.stderr.write(`WASM BUDGET EXCEEDED: ${err}\n`);
		}
		process.exit(1);
	}
}

main();
