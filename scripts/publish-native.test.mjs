import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import {
	mkdirSync,
	mkdtempSync,
	readFileSync,
	rmSync,
	writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import test from "node:test";
import { PLATFORM_SPECS } from "./package-native-platforms.mjs";
import { publishNativeDependencies } from "./publish-native.mjs";

function setup(t) {
	const directory = mkdtempSync(path.join(tmpdir(), "voltaire-release-test-"));
	t.after(() => rmSync(directory, { recursive: true, force: true }));
	const version = "0.7.0";
	const registry = new Map();
	const platforms = Object.keys(PLATFORM_SPECS);
	for (const platform of platforms) {
		const cwd = path.join(directory, `voltaire-${platform}`);
		mkdirSync(cwd);
		writeFileSync(
			path.join(cwd, "package.json"),
			JSON.stringify({ name: `@tevm/voltaire-${platform}`, version }),
		);
		writeFileSync(path.join(cwd, "native.bin"), platform);
	}
	const writes = [];
	const options = {
		directory,
		version,
		readIntegrity(name) {
			return registry.get(name);
		},
		publish(name, publishedVersion, archive) {
			assert.equal(publishedVersion, version);
			assert.ok(path.isAbsolute(archive));
			writes.push(name);
			registry.set(
				name,
				`sha512-${createHash("sha512").update(readFileSync(archive)).digest("base64")}`,
			);
		},
		wait() {},
	};
	return { options, platforms, registry, writes };
}

test("all targets are packed before publishing and every public tarball matches", async (t) => {
	const { options, platforms, writes } = setup(t);
	const expected = Object.fromEntries(
		platforms.map((p) => [`@tevm/voltaire-${p}`, options.version]),
	);
	assert.deepEqual(
		await publishNativeDependencies({ ...options, dryRun: true }),
		expected,
	);
	assert.equal(writes.length, 0);
	assert.deepEqual(await publishNativeDependencies(options), expected);
	assert.equal(writes.length, platforms.length);
	assert.deepEqual(await publishNativeDependencies(options), expected);
	assert.equal(writes.length, platforms.length);
	writeFileSync(
		path.join(options.directory, `voltaire-${platforms.at(-1)}`, "native.bin"),
		"changed",
	);
	await assert.rejects(
		publishNativeDependencies(options),
		/Existing .* differs/,
	);
	assert.equal(writes.length, platforms.length);
});

test("missing staged platforms prevent all registry writes", async (t) => {
	const { options, platforms, writes } = setup(t);
	rmSync(path.join(options.directory, `voltaire-${platforms.at(-1)}`), {
		recursive: true,
	});
	await assert.rejects(publishNativeDependencies(options));
	assert.equal(writes.length, 0);
	assert.deepEqual(
		await publishNativeDependencies({
			...options,
			directory: path.join(options.directory, "absent"),
			dryRun: true,
		}),
		{},
	);
});

test("retries resume a verified partial release and accept a committed write after a lost response", async (t) => {
	const { options, registry, platforms, writes } = setup(t);
	const failAfter = 2;
	await assert.rejects(
		publishNativeDependencies({
			...options,
			publish(name, version, archive) {
				if (writes.length === failAfter) throw new Error("permission denied");
				options.publish(name, version, archive);
			},
		}),
		/permission denied/,
	);
	assert.equal(registry.size, failAfter);
	await publishNativeDependencies({
		...options,
		publish(name, version, archive) {
			options.publish(name, version, archive);
			throw new Error("connection lost");
		},
	});
	assert.equal(writes.length, platforms.length);
	assert.equal(registry.size, platforms.length);
});

test("the parent cannot proceed after a successful npm response with missing or wrong public bytes", async (t) => {
	const { options } = setup(t);
	await assert.rejects(
		publishNativeDependencies({ ...options, publish() {} }),
		/did not appear after 60 reads/,
	);
	let written = false;
	await assert.rejects(
		publishNativeDependencies({
			...options,
			publish() {
				written = true;
			},
			readIntegrity() {
				return written ? "sha512-wrong" : undefined;
			},
		}),
		/differs from the verified archive/,
	);
});

test("a newly published target that npm serves only after a delay still verifies", async (t) => {
	const { options, registry, platforms, writes } = setup(t);
	const hiddenReads = new Map();
	const waits = [];
	const expected = await publishNativeDependencies({
		...options,
		readIntegrity(name) {
			if (!registry.has(name)) return undefined;
			// The real registry served darwin-arm64@0.7.0 about 150 s after publish.
			const reads = (hiddenReads.get(name) ?? 0) + 1;
			hiddenReads.set(name, reads);
			return reads <= 15 ? undefined : registry.get(name);
		},
		wait(ms) {
			waits.push(ms);
		},
	});
	assert.equal(Object.keys(expected).length, platforms.length);
	assert.equal(writes.length, platforms.length);
	assert.equal(waits.length, platforms.length * 15);
	assert.ok(waits.every((ms) => ms === 10_000));
});

test("a target npm never serves stops the parent with a resumable error", async (t) => {
	const { options } = setup(t);
	await assert.rejects(
		publishNativeDependencies({
			...options,
			publish() {},
			visibilityAttempts: 3,
		}),
		/did not appear after 3 reads; rerun Release to resume/,
	);
});

test("a rerun inside the visibility lag waits out the version conflict and transient read errors", async (t) => {
	const { options, registry, platforms } = setup(t);
	// The previous attempt already wrote every target, but npm still hides them.
	await publishNativeDependencies(options);
	const reads = new Map();
	const expected = await publishNativeDependencies({
		...options,
		readIntegrity(name) {
			const count = (reads.get(name) ?? 0) + 1;
			reads.set(name, count);
			if (count === 2) throw new Error("Registry returned HTTP 503");
			return count <= 4 ? undefined : registry.get(name);
		},
		publish() {
			throw new Error(
				"You cannot publish over the previously published versions",
			);
		},
	});
	assert.equal(Object.keys(expected).length, platforms.length);
});

test("a failed publish whose version never appears reports the publish error", async (t) => {
	const { options } = setup(t);
	await assert.rejects(
		publishNativeDependencies({
			...options,
			publish() {
				throw new Error("permission denied");
			},
			visibilityAttempts: 2,
		}),
		/permission denied/,
	);
});
