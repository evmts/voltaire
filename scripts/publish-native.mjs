import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { PLATFORM_SPECS } from "./package-native-platforms.mjs";

async function registryIntegrity(name, version) {
	const url = `https://registry.npmjs.org/${encodeURIComponent(name)}/${encodeURIComponent(version)}`;
	let response;
	try {
		response = await fetch(url, { signal: AbortSignal.timeout(20_000) });
	} catch (cause) {
		throw Object.assign(
			new Error(
				`Registry request failed for ${name}@${version}: ${cause.message}`,
				{ cause },
			),
			{ retryable: true },
		);
	}
	if (response.status === 404) return undefined;
	if (!response.ok) {
		throw Object.assign(
			new Error(
				`Registry returned HTTP ${response.status} for ${name}@${version}.`,
			),
			{
				retryable:
					response.status === 408 ||
					response.status === 429 ||
					response.status >= 500,
			},
		);
	}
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
	now = Date.now,
	report = console.log,
}) {
	// npm can accept an upload several minutes before its exact version is visible.
	// Every successful submission shares one window, regardless of platform count.
	async function verifyVisible(packages, timeout) {
		const deadline = now() + timeout;
		let nextReport = 0;
		let pending = packages;
		const failures = new Map();
		while (pending.length) {
			const visible = await Promise.all(
				pending.map(async (pkg) => {
					try {
						const actual = await readIntegrity(pkg.name, version);
						failures.delete(pkg.name);
						if (actual === undefined) return false;
						if (actual !== pkg.integrity) {
							throw new Error(
								`Registry integrity for ${pkg.name}@${version} differs from the verified archive: expected ${pkg.integrity}, received ${actual}.`,
							);
						}
						return true;
					} catch (error) {
						if (!error.retryable) throw error;
						failures.set(pkg.name, error.message);
						return false;
					}
				}),
			);
			pending = pending.filter((pkg, index) => !visible[index]);
			if (!pending.length) return;
			const remaining = deadline - now();
			const names = pending
				.map((pkg) =>
					failures.has(pkg.name)
						? `${pkg.name}@${version} (${failures.get(pkg.name)})`
						: `${pkg.name}@${version}`,
				)
				.join(", ");
			if (remaining <= 0) {
				throw new Error(
					`Timed out waiting for packages on the public registry: ${names}. The parent was withheld.`,
				);
			}
			if (now() >= nextReport) {
				report(`Waiting for npm registry verification: ${names}`);
				nextReport = now() + 5 * 60_000;
			}
			await wait(Math.min(30_000, remaining));
		}
	}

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
					// A version conflict or a lost response can follow an accepted upload.
					// Wait briefly for proof of that exact write before surfacing the error.
					try {
						await verifyVisible([pkg], 10 * 60_000);
					} catch (verificationError) {
						throw new AggregateError(
							[error, verificationError],
							`Failed to publish ${pkg.name}@${version}: ${error.message} Registry verification: ${verificationError.message}`,
						);
					}
				}
			}

			await verifyVisible(needed, 90 * 60_000);
		}
		return Object.fromEntries(packages.map(({ name }) => [name, version]));
	} finally {
		rmSync(temporary, { recursive: true, force: true });
	}
}
