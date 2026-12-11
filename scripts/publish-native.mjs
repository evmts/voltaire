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
	// npm can take minutes to serve a new version after `npm publish` returns.
	visibilityAttempts = 60,
	visibilityIntervalMs = 10_000,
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
			// Poll until npm serves the version. Treat read errors as not yet
			// visible so one transient failure cannot abort a release.
			const awaitIntegrity = async (name) => {
				let lastError;
				for (let attempt = 0; attempt < visibilityAttempts; attempt++) {
					if (attempt > 0) await wait(visibilityIntervalMs);
					try {
						const actual = await readIntegrity(name, version);
						if (actual !== undefined) return actual;
					} catch (error) {
						lastError = error;
					}
				}
				throw new Error(
					`Registry integrity for ${name}@${version} did not appear after ${visibilityAttempts} reads; rerun Release to resume.`,
					{ cause: lastError },
				);
			};
			for (const pkg of needed) {
				// A registry write can succeed even when npm loses the response, and
				// a rerun inside npm's visibility lag gets a version conflict.
				let publishError;
				try {
					await publish(pkg.name, version, pkg.tarball);
				} catch (error) {
					publishError = error;
				}
				let actual;
				try {
					actual = await awaitIntegrity(pkg.name);
				} catch (error) {
					throw publishError ?? error;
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
