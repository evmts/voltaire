import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { PLATFORM_SPECS } from "./package-native-platforms.mjs";

async function registryIntegrity(name, version) {
	const url = `https://registry.npmjs.org/${encodeURIComponent(name)}/${encodeURIComponent(version)}`;
	const response = await fetch(url, { signal: AbortSignal.timeout(20_000) });
	if (response.status === 404) return undefined;
	if (!response.ok)
		throw new Error(
			`Registry returned HTTP ${response.status} for ${name}@${version}.`,
		);
	const manifest = await response.json();
	if (
		manifest.name !== name ||
		manifest.version !== version ||
		!manifest.dist?.integrity
	) {
		throw new Error(`Invalid registry metadata for ${name}@${version}.`);
	}
	return manifest.dist.integrity;
}

/** Pack all supported targets before writing. Return only dependencies whose
 * public contents match the exact archives for this parent release. */
export async function publishNativeDependencies({
	directory,
	version,
	dryRun,
	publish,
	readIntegrity = registryIntegrity,
	wait = sleep,
}) {
	if (dryRun && !existsSync(directory)) return {};
	const temporary = mkdtempSync(path.join(tmpdir(), "voltaire-native-npm-"));
	try {
		const packages = Object.keys(PLATFORM_SPECS).map((platform) => {
			const name = `@tevm/voltaire-${platform}`;
			const cwd = path.join(directory, `voltaire-${platform}`);
			const output = execFileSync(
				"npm",
				["pack", "--json", "--ignore-scripts", "--pack-destination", temporary],
				{ cwd, encoding: "utf8" },
			);
			const [packed] = JSON.parse(output);
			if (
				packed.name !== name ||
				packed.version !== version ||
				!packed.integrity?.startsWith("sha512-")
			) {
				throw new Error(
					`Expected ${name}@${version} with a SHA-512 integrity in ${cwd}.`,
				);
			}
			return {
				name,
				integrity: packed.integrity,
				tarball: path.join(temporary, packed.filename),
			};
		});
		if (!dryRun) {
			const needed = [];
			for (const pkg of packages) {
				const actual = await readIntegrity(pkg.name, version);
				if (actual === undefined) needed.push(pkg);
				else if (actual !== pkg.integrity)
					throw new Error(
						`Existing ${pkg.name}@${version} differs from the verified archive.`,
					);
			}
			for (const pkg of needed) {
				try {
					await publish(pkg.name, version, pkg.tarball);
				} catch (error) {
					// A registry write can succeed even when npm loses the response.
					if ((await readIntegrity(pkg.name, version)) === pkg.integrity)
						continue;
					throw error;
				}
				let actual = await readIntegrity(pkg.name, version);
				for (let attempt = 1; actual === undefined && attempt < 6; attempt++) {
					await wait(3000);
					actual = await readIntegrity(pkg.name, version);
				}
				if (actual !== pkg.integrity)
					throw new Error(
						`Registry integrity for ${pkg.name}@${version} differs from the verified archive.`,
					);
			}
		}
		return Object.fromEntries(packages.map(({ name }) => [name, version]));
	} finally {
		rmSync(temporary, { recursive: true, force: true });
	}
}
