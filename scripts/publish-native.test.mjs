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
	let clock = 0;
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
		now: () => clock,
		wait(milliseconds) {
			clock += milliseconds;
		},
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
		publishNativeDependencies({ ...options, publish() {}, report() {} }),
		/Timed out.*public registry/,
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
		/Registry integrity/,
	);
});

test("accepted uploads process together and the parent waits through asynchronous registry reads", async (t) => {
	const { options, platforms, writes } = setup(t);
	let polls = 0;
	const messages = [];
	const result = await publishNativeDependencies({
		...options,
		readIntegrity(name) {
			return polls >= 9 ? options.readIntegrity(name) : undefined;
		},
		wait() {
			assert.equal(writes.length, platforms.length);
			polls++;
		},
		report(message) {
			messages.push(message);
		},
	});
	assert.equal(polls, 9);
	assert.equal(Object.keys(result).length, platforms.length);
	assert.ok(messages.some((line) => line.includes("darwin-arm64")));
});

test("a version conflict during npm processing resumes after a transient registry outage", async (t) => {
	const { options, platforms, registry } = setup(t);
	await publishNativeDependencies(options);
	const hidden = `@tevm/voltaire-${platforms[0]}`;
	let reads = 0;
	let writes = 0;
	const result = await publishNativeDependencies({
		...options,
		publish() {
			writes++;
			throw new Error("version already submitted");
		},
		readIntegrity(name) {
			if (name !== hidden) return registry.get(name);
			if (++reads === 1) return undefined;
			if (reads === 2)
				throw Object.assign(new Error("registry HTTP 503"), {
					retryable: true,
				});
			if (reads === 3) return undefined;
			return registry.get(name);
		},
		report() {},
	});
	assert.equal(writes, 1);
	assert.equal(Object.keys(result).length, platforms.length);
});

test("invalid registry metadata fails immediately and the original upload error is retained", async (t) => {
	const { options } = setup(t);
	let attempted = false;
	await assert.rejects(
		publishNativeDependencies({
			...options,
			publish() {
				attempted = true;
				throw new Error("registry denied write");
			},
			readIntegrity() {
				if (attempted) throw new Error("invalid registry metadata");
			},
			wait() {
				throw new Error("unexpected wait");
			},
		}),
		(error) =>
			error.message.includes("registry denied write") &&
			error.message.includes("invalid registry metadata"),
	);
});
