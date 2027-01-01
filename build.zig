const std = @import("std");
const lib_build = @import("packages/voltaire-zig/lib/c_libs.zig");
const kzg_setup_format = @import("packages/voltaire-zig/lib/kzg_setup_format.zig");
const kzg_setup_path = "packages/voltaire-zig/lib/c-kzg-4844/bindings/zig/trusted_setup.txt";

const RustCrypto = struct {
    lib_path: std.Build.LazyPath,
    build_step: *std.Build.Step,
};

fn linkOptionalRustCrypto(
    b: *std.Build,
    compile: *std.Build.Step.Compile,
    target: std.Build.ResolvedTarget,
    rust_crypto: ?RustCrypto,
) void {
    if (rust_crypto) |rc| {
        compile.root_module.addObjectFile(rc.lib_path);
        linkRustCryptoDeps(compile.root_module, target);
        compile.root_module.addIncludePath(b.path("packages/voltaire-zig/lib"));
        compile.step.dependOn(rc.build_step);
    }
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    // Optional: build benchmarks only when requested
    const with_benches = b.option(bool, "with-benches", "Build and install benchmark executables") orelse false;
    // Optional: build C API (requires libwally-core with secp256k1 sources)
    // Default to false until libwally-core dependency is fixed
    const with_c_api = b.option(bool, "with-c-api", "Build C API library (requires libwally-core)") orelse false;
    // Optional: link Rust arkworks/keccak-asm crypto_wrappers (default: false — zero-Rust build!)
    const with_rust = b.option(bool, "with-rust", "Link optional Rust arkworks/keccak-asm crypto_wrappers (default: false)") orelse false;

    const build_options = b.addOptions();
    build_options.addOption(bool, "with_rust", with_rust);
    const build_options_mod = build_options.createModule();

    // Disk-backed StateBackend support in the state-manager module. When false,
    // JournaledState's backend fields are `void` and every backend branch is
    // comptime-dead, so light builds pay nothing for it.
    const state_backend = b.option(bool, "state-backend", "Enable StateBackend (disk-backed state) support in state-manager (default: true)") orelse true;
    const voltaire_build_options = b.addOptions();
    voltaire_build_options.addOption(bool, "state_backend", state_backend);
    const voltaire_build_options_mod = voltaire_build_options.createModule();

    // STEP 1: Verify vendored dependencies exist
    lib_build.checkVendoredDeps(b);

    // STEP 2-3 (opt-in only): Build Rust crate (crypto_wrappers: bn254 + keccak FFI)
    const rust_crypto: ?RustCrypto = if (with_rust) blk: {
        lib_build.checkCargoInstalled(b);
        const cargo_build_step = lib_build.createCargoBuildStep(b, optimize, target);
        // Exported modules must carry the Cargo dependency, including when this
        // package is consumed by another build rather than built on its own.
        const rust_crypto_files = b.addWriteFiles();
        rust_crypto_files.step.dependOn(cargo_build_step);
        const lib_path = rust_crypto_files.addCopyFile(
            lib_build.Bn254Lib.getRustLibraryPath(b, target),
            if (target.result.os.tag == .windows and target.result.abi == .msvc) "crypto_wrappers.lib" else "libcrypto_wrappers.a",
        );
        break :blk .{
            .lib_path = lib_path,
            .build_step = cargo_build_step,
        };
    } else null;

    // Build crypto C libraries that primitives + crypto depend on (compiled directly by Zig)
    const blst_lib = lib_build.BlstLib.createBlstLibrary(b, target, optimize);
    const c_kzg_lib = lib_build.CKzgLib.createCKzgLibrary(b, target, optimize, blst_lib);

    // Install crypto libraries
    b.installArtifact(blst_lib);
    b.installArtifact(c_kzg_lib);

    // Create c_kzg module with proper bindings root (via addTranslateC)
    const kzg_setup_binary = writeKzgSetupBinary(b);
    const c_kzg_mod = createCKzgModule(b, "c_kzg", target, optimize, c_kzg_lib, blst_lib, kzg_setup_binary);

    // Crypto module - export for external packages
    const crypto_mod = b.addModule("crypto", .{
        .root_source_file = b.path("packages/voltaire-zig/src/crypto/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    crypto_mod.addImport("c_kzg", c_kzg_mod);
    crypto_mod.addImport("build_options", build_options_mod);
    if (with_rust) {
        addCryptoCImports(b, crypto_mod, target, optimize);
        crypto_mod.addIncludePath(b.path("packages/voltaire-zig/lib")); // For keccak_wrapper.h
    }

    // z-ens-normalize module
    const z_ens_normalize_dep = b.dependency("z_ens_normalize", .{
        .target = target,
        .optimize = optimize,
    });
    const z_ens_normalize_mod = z_ens_normalize_dep.module("z_ens_normalize");

    // libwally-core library (optional - only needed for C API)
    const libwally_core_lib = if (with_c_api)
        lib_build.WallyLib.createWallyLibrary(b, target, optimize)
    else
        null;

    // Primitives module - export for external packages (includes Hardfork)
    const primitives_mod = b.addModule("primitives", .{
        .root_source_file = b.path("packages/voltaire-zig/src/primitives/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    primitives_mod.addImport("crypto", crypto_mod);
    primitives_mod.addImport("z_ens_normalize", z_ens_normalize_mod);
    primitives_mod.addImport("primitives", primitives_mod);

    // JSON-RPC module - Ethereum JSON-RPC type system (65 methods)
    const jsonrpc_mod = b.addModule("jsonrpc", .{
        .root_source_file = b.path("packages/voltaire-zig/src/jsonrpc/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    // jsonrpc types.zig uses hand-written types (Address, Hash, Quantity, BlockTag, BlockSpec)
    // that are self-contained — no import of primitives or crypto is needed
    // jsonrpc_mod is exported for external packages and zbench targets

    // Now add primitives to crypto (circular dependency resolved by Zig's lazy evaluation)
    crypto_mod.addImport("primitives", primitives_mod);

    // State manager module
    const state_manager_mod = b.addModule("state-manager", .{
        .root_source_file = b.path("packages/voltaire-zig/src/state-manager/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    state_manager_mod.addImport("primitives", primitives_mod);
    state_manager_mod.addImport("crypto", crypto_mod);
    state_manager_mod.addImport("voltaire_build_options", voltaire_build_options_mod);

    // Blockchain module
    const blockchain_mod = b.addModule("blockchain", .{
        .root_source_file = b.path("packages/voltaire-zig/src/blockchain/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    blockchain_mod.addImport("primitives", primitives_mod);

    // Provider module: JSON-RPC over HTTP and WebSocket
    const provider_mod = b.addModule("provider", .{
        .root_source_file = b.path("packages/voltaire-zig/src/provider/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    provider_mod.addImport("primitives", primitives_mod);

    // Block module: block fetching and streaming over a provider
    const block_mod = b.addModule("block", .{
        .root_source_file = b.path("packages/voltaire-zig/src/block/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    block_mod.addImport("primitives", primitives_mod);
    block_mod.addImport("provider", provider_mod);

    // State manager tests
    const state_manager_tests = b.addTest(.{
        .name = "state-manager-tests",
        .root_module = state_manager_mod,
    });

    // Blockchain tests
    const blockchain_tests = b.addTest(.{
        .name = "blockchain-tests",
        .root_module = blockchain_mod,
    });
    blockchain_tests.root_module.linkLibrary(c_kzg_lib);
    blockchain_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, blockchain_tests, target, rust_crypto);
    blockchain_tests.root_module.link_libc = true;

    // Provider tests
    const provider_tests = b.addTest(.{
        .name = "provider-tests",
        .root_module = provider_mod,
    });
    provider_tests.root_module.linkLibrary(c_kzg_lib);
    provider_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, provider_tests, target, rust_crypto);
    provider_tests.root_module.link_libc = true;

    // Block stream tests
    const block_tests = b.addTest(.{
        .name = "block-tests",
        .root_module = block_mod,
    });
    block_tests.root_module.linkLibrary(c_kzg_lib);
    block_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, block_tests, target, rust_crypto);
    block_tests.root_module.link_libc = true;

    // Primitives tests
    const primitives_tests = b.addTest(.{
        .name = "primitives-tests",
        .root_module = primitives_mod,
    });
    primitives_tests.root_module.linkLibrary(c_kzg_lib);
    primitives_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, primitives_tests, target, rust_crypto);
    primitives_tests.root_module.link_libc = true;

    // Crypto tests
    const crypto_tests = b.addTest(.{
        .name = "crypto-tests",
        .root_module = crypto_mod,
    });
    crypto_tests.root_module.linkLibrary(c_kzg_lib);
    crypto_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, crypto_tests, target, rust_crypto);
    crypto_tests.root_module.link_libc = true;

    // Precompiles module - export for external packages
    const precompiles_mod = b.addModule("precompiles", .{
        .root_source_file = b.path("packages/voltaire-zig/src/evm/precompiles/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    precompiles_mod.addImport("primitives", primitives_mod);
    precompiles_mod.addImport("crypto", crypto_mod);

    const precompiles_tests = b.addTest(.{
        .name = "precompiles-tests",
        .root_module = precompiles_mod,
    });
    precompiles_tests.root_module.linkLibrary(c_kzg_lib);
    precompiles_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, precompiles_tests, target, rust_crypto);
    precompiles_tests.root_module.link_libc = true;

    const run_primitives_tests = b.addRunArtifact(primitives_tests);
    const run_crypto_tests = b.addRunArtifact(crypto_tests);
    const run_precompiles_tests = b.addRunArtifact(precompiles_tests);

    const test_step = b.step("test", "Run all tests (primitives + crypto + precompiles + state-manager + blockchain + provider + block)");
    test_step.dependOn(&run_primitives_tests.step);
    test_step.dependOn(&run_crypto_tests.step);
    test_step.dependOn(&run_precompiles_tests.step);

    const run_state_manager_tests = b.addRunArtifact(state_manager_tests);
    const state_manager_test_step = b.step("test-state-manager", "Run state-manager unit tests");
    state_manager_test_step.dependOn(&run_state_manager_tests.step);
    test_step.dependOn(&run_state_manager_tests.step);

    const run_blockchain_tests = b.addRunArtifact(blockchain_tests);
    test_step.dependOn(&run_blockchain_tests.step);

    const run_provider_tests = b.addRunArtifact(provider_tests);
    const provider_test_step = b.step("test-provider", "Run JSON-RPC provider tests");
    provider_test_step.dependOn(&run_provider_tests.step);
    test_step.dependOn(&run_provider_tests.step);

    const run_block_tests = b.addRunArtifact(block_tests);
    const block_test_step = b.step("test-block", "Run block stream tests");
    block_test_step.dependOn(&run_block_tests.step);
    test_step.dependOn(&run_block_tests.step);

    // Extra primitives boundary tests (separate test runner that imports primitives)
    const primitives_extra_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/src/primitives/tests_runner.zig"),
        .target = target,
        .optimize = optimize,
    });
    primitives_extra_mod.addImport("primitives", primitives_mod);
    const primitives_extra_tests = b.addTest(.{
        .name = "primitives-extra-tests",
        .root_module = primitives_extra_mod,
    });
    primitives_extra_tests.root_module.linkLibrary(c_kzg_lib);
    primitives_extra_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, primitives_extra_tests, target, rust_crypto);
    primitives_extra_tests.root_module.link_libc = true;

    const run_primitives_extra_tests = b.addRunArtifact(primitives_extra_tests);
    test_step.dependOn(&run_primitives_extra_tests.step);

    // Dedicated fuzz step (runs corpus regression by default; pass `--fuzz` for continuous fuzzing)
    const primitives_fuzz_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/src/primitives/fuzz_test.zig"),
        .target = target,
        .optimize = optimize,
    });
    primitives_fuzz_mod.addImport("primitives", primitives_mod);
    const primitives_fuzz_tests = b.addTest(.{
        .name = "primitives-fuzz-tests",
        .root_module = primitives_fuzz_mod,
    });
    primitives_fuzz_tests.root_module.linkLibrary(c_kzg_lib);
    primitives_fuzz_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, primitives_fuzz_tests, target, rust_crypto);
    primitives_fuzz_tests.root_module.link_libc = true;
    const run_primitives_fuzz = b.addRunArtifact(primitives_fuzz_tests);

    const crypto_fuzz_tests = b.addTest(.{
        .name = "crypto-fuzz-tests",
        .root_module = crypto_mod,
        .filters = &.{"fuzz"},
    });
    crypto_fuzz_tests.root_module.linkLibrary(c_kzg_lib);
    crypto_fuzz_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, crypto_fuzz_tests, target, rust_crypto);
    crypto_fuzz_tests.root_module.link_libc = true;
    const run_crypto_fuzz = b.addRunArtifact(crypto_fuzz_tests);

    const fuzz_step = b.step("fuzz", "Run Zig fuzz corpus tests (pass --fuzz for continuous fuzzing)");
    fuzz_step.dependOn(&run_primitives_fuzz.step);
    fuzz_step.dependOn(&run_crypto_fuzz.step);
    test_step.dependOn(&run_primitives_fuzz.step);

    // OOM sweep suite + multi-threaded havoc campaign (packages/voltaire-zig/fuzz).
    // Native-only: uses threads and DebugAllocator; skipped for wasm targets.
    if (target.result.cpu.arch != .wasm32 and target.result.os.tag != .wasi and target.result.os.tag != .freestanding) {
        const fuzz_dir_mods = [_]struct { []const u8, *std.Build.Module }{
            .{ "primitives", primitives_mod },   .{ "crypto", crypto_mod },
            .{ "precompiles", precompiles_mod }, .{ "build_options", build_options_mod },
        };
        const oom_mod = b.createModule(.{ .root_source_file = b.path("packages/voltaire-zig/fuzz/root.zig"), .target = target, .optimize = optimize });
        const campaign_mod = b.createModule(.{ .root_source_file = b.path("packages/voltaire-zig/fuzz/havoc_campaign.zig"), .target = target, .optimize = optimize });
        for (fuzz_dir_mods) |m| {
            oom_mod.addImport(m[0], m[1]);
            campaign_mod.addImport(m[0], m[1]);
        }
        const oom_tests = b.addTest(.{ .name = "fuzz-oom-tests", .root_module = oom_mod });
        const campaign_exe = b.addExecutable(.{ .name = "voltaire-fuzz-campaign", .root_module = campaign_mod });
        for ([_]*std.Build.Step.Compile{ oom_tests, campaign_exe }) |c| {
            c.root_module.linkLibrary(c_kzg_lib);
            c.root_module.linkLibrary(blst_lib);
            linkOptionalRustCrypto(b, c, target, rust_crypto);
            c.root_module.link_libc = true;
        }
        const run_oom = b.addRunArtifact(oom_tests);
        b.step("fuzz-oom", "Run exhaustive FailingAllocator OOM sweeps + campaign target regression pass").dependOn(&run_oom.step);
        fuzz_step.dependOn(&run_oom.step);
        const run_campaign = b.addRunArtifact(campaign_exe);
        run_campaign.addPassthruArgs();
        b.step("fuzz-campaign", "Run the multi-threaded havoc fuzz campaign (args after --: --threads N --iters M --seed S [--target T] [--seconds S])").dependOn(&run_campaign.step);
    }

    // TypeScript build steps (typecheck + build)
    const bun_typecheck = b.addSystemCommand(&[_][]const u8{ "bun", "run", "typecheck" });
    bun_typecheck.setName("bun-typecheck");
    const bun_build = b.addSystemCommand(&[_][]const u8{ "bun", "run", "build:dist" });
    bun_build.setName("bun-build");
    bun_build.step.dependOn(&bun_typecheck.step);

    // Create a step for full build with TypeScript (separate from default install)
    const build_with_ts_step = b.step("build-with-ts", "Build Zig + TypeScript distribution");
    build_with_ts_step.dependOn(b.getInstallStep());
    build_with_ts_step.dependOn(&bun_build.step);

    // Example: Keccak-256 hashing demonstration
    const keccak256_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/keccak256.zig"),
        .target = target,
        .optimize = optimize,
    });
    keccak256_example_mod.addImport("crypto", crypto_mod);

    const keccak256_example = b.addExecutable(.{
        .name = "keccak256_example",
        .root_module = keccak256_example_mod,
    });
    keccak256_example.root_module.linkLibrary(c_kzg_lib);
    keccak256_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, keccak256_example, target, rust_crypto);
    keccak256_example.root_module.link_libc = true;

    const run_keccak256_example = b.addRunArtifact(keccak256_example);
    const example_keccak256_step = b.step("example-keccak256", "Run the Keccak-256 hashing example");
    example_keccak256_step.dependOn(&run_keccak256_example.step);

    // ABI encoding/decoding example
    const abi_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/abi.zig"),
        .target = target,
        .optimize = optimize,
    });
    abi_example_mod.addImport("primitives", primitives_mod);

    const abi_example = b.addExecutable(.{
        .name = "abi_example",
        .root_module = abi_example_mod,
    });
    abi_example.root_module.linkLibrary(c_kzg_lib);
    abi_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, abi_example, target, rust_crypto);
    abi_example.root_module.link_libc = true;

    const run_abi_example = b.addRunArtifact(abi_example);
    const example_abi_step = b.step("example-abi", "Run the ABI encoding/decoding example");
    example_abi_step.dependOn(&run_abi_example.step);

    // secp256k1 ECDSA signature operations example
    const secp256k1_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/secp256k1.zig"),
        .target = target,
        .optimize = optimize,
    });
    secp256k1_example_mod.addImport("crypto", crypto_mod);
    secp256k1_example_mod.addImport("primitives", primitives_mod);

    const secp256k1_example = b.addExecutable(.{
        .name = "secp256k1_example",
        .root_module = secp256k1_example_mod,
    });
    secp256k1_example.root_module.linkLibrary(c_kzg_lib);
    secp256k1_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, secp256k1_example, target, rust_crypto);
    secp256k1_example.root_module.link_libc = true;

    const run_secp256k1_example = b.addRunArtifact(secp256k1_example);
    const example_secp256k1_step = b.step("example-secp256k1", "Run the secp256k1 ECDSA signature operations example");
    example_secp256k1_step.dependOn(&run_secp256k1_example.step);

    // Address primitive example
    const address_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/address.zig"),
        .target = target,
        .optimize = optimize,
    });
    address_example_mod.addImport("primitives", primitives_mod);

    const address_example = b.addExecutable(.{
        .name = "address_example",
        .root_module = address_example_mod,
    });
    address_example.root_module.linkLibrary(c_kzg_lib);
    address_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, address_example, target, rust_crypto);
    address_example.root_module.link_libc = true;

    const run_address_example = b.addRunArtifact(address_example);
    const example_address_step = b.step("example-address", "Run the Address primitive example");
    example_address_step.dependOn(&run_address_example.step);

    // Hex utilities example
    const hex_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/hex.zig"),
        .target = target,
        .optimize = optimize,
    });
    hex_example_mod.addImport("primitives", primitives_mod);

    const hex_example = b.addExecutable(.{
        .name = "hex_example",
        .root_module = hex_example_mod,
    });
    hex_example.root_module.linkLibrary(c_kzg_lib);
    hex_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, hex_example, target, rust_crypto);
    hex_example.root_module.link_libc = true;

    const run_hex_example = b.addRunArtifact(hex_example);
    const example_hex_step = b.step("example-hex", "Run the Hex utilities example");
    example_hex_step.dependOn(&run_hex_example.step);

    // RLP encoding/decoding example
    const rlp_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/rlp.zig"),
        .target = target,
        .optimize = optimize,
    });
    rlp_example_mod.addImport("primitives", primitives_mod);

    const rlp_example = b.addExecutable(.{
        .name = "rlp_example",
        .root_module = rlp_example_mod,
    });
    rlp_example.root_module.linkLibrary(c_kzg_lib);
    rlp_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, rlp_example, target, rust_crypto);
    rlp_example.root_module.link_libc = true;

    const run_rlp_example = b.addRunArtifact(rlp_example);
    const example_rlp_step = b.step("example-rlp", "Run the RLP encoding/decoding example");
    example_rlp_step.dependOn(&run_rlp_example.step);

    // EIP-712 typed data signing example
    const eip712_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/eip712.zig"),
        .target = target,
        .optimize = optimize,
    });
    eip712_example_mod.addImport("crypto", crypto_mod);
    eip712_example_mod.addImport("primitives", primitives_mod);

    const eip712_example = b.addExecutable(.{
        .name = "eip712_example",
        .root_module = eip712_example_mod,
    });
    eip712_example.root_module.linkLibrary(c_kzg_lib);
    eip712_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, eip712_example, target, rust_crypto);
    eip712_example.root_module.link_libc = true;

    const run_eip712_example = b.addRunArtifact(eip712_example);
    const example_eip712_step = b.step("example-eip712", "Run the EIP-712 typed data signing example");
    example_eip712_step.dependOn(&run_eip712_example.step);

    // Transaction operations example
    const transaction_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/transaction.zig"),
        .target = target,
        .optimize = optimize,
    });
    transaction_example_mod.addImport("primitives", primitives_mod);
    transaction_example_mod.addImport("crypto", crypto_mod);

    const transaction_example = b.addExecutable(.{
        .name = "transaction_example",
        .root_module = transaction_example_mod,
    });
    transaction_example.root_module.linkLibrary(c_kzg_lib);
    transaction_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, transaction_example, target, rust_crypto);
    transaction_example.root_module.link_libc = true;

    const run_transaction_example = b.addRunArtifact(transaction_example);
    const example_transaction_step = b.step("example-transaction", "Run the transaction operations example");
    example_transaction_step.dependOn(&run_transaction_example.step);

    // EIP-4844 blob transaction example
    const eip4844_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/eip4844_blob_transaction.zig"),
        .target = target,
        .optimize = optimize,
    });
    eip4844_example_mod.addImport("primitives", primitives_mod);
    eip4844_example_mod.addImport("crypto", crypto_mod);

    const eip4844_example = b.addExecutable(.{
        .name = "eip4844_example",
        .root_module = eip4844_example_mod,
    });
    eip4844_example.root_module.linkLibrary(c_kzg_lib);
    eip4844_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, eip4844_example, target, rust_crypto);
    eip4844_example.root_module.link_libc = true;

    const run_eip4844_example = b.addRunArtifact(eip4844_example);
    const example_eip4844_step = b.step("example-eip4844", "Run the EIP-4844 blob transaction example");
    example_eip4844_step.dependOn(&run_eip4844_example.step);

    // EIP-7702 authorization transaction example
    const eip7702_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/eip7702_authorization.zig"),
        .target = target,
        .optimize = optimize,
    });
    eip7702_example_mod.addImport("primitives", primitives_mod);
    eip7702_example_mod.addImport("crypto", crypto_mod);

    const eip7702_example = b.addExecutable(.{
        .name = "eip7702_example",
        .root_module = eip7702_example_mod,
    });
    eip7702_example.root_module.linkLibrary(c_kzg_lib);
    eip7702_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, eip7702_example, target, rust_crypto);
    eip7702_example.root_module.link_libc = true;

    const run_eip7702_example = b.addRunArtifact(eip7702_example);
    const example_eip7702_step = b.step("example-eip7702", "Run the EIP-7702 authorization transaction example");
    example_eip7702_step.dependOn(&run_eip7702_example.step);

    // ABI workflow example
    const abi_workflow_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/abi_workflow.zig"),
        .target = target,
        .optimize = optimize,
    });
    abi_workflow_example_mod.addImport("primitives", primitives_mod);
    abi_workflow_example_mod.addImport("crypto", crypto_mod);

    const abi_workflow_example = b.addExecutable(.{
        .name = "abi_workflow_example",
        .root_module = abi_workflow_example_mod,
    });
    abi_workflow_example.root_module.linkLibrary(c_kzg_lib);
    abi_workflow_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, abi_workflow_example, target, rust_crypto);
    abi_workflow_example.root_module.link_libc = true;

    const run_abi_workflow_example = b.addRunArtifact(abi_workflow_example);
    const example_abi_workflow_step = b.step("example-abi-workflow", "Run the comprehensive ABI workflow example");
    example_abi_workflow_step.dependOn(&run_abi_workflow_example.step);

    // Signature recovery workflow example
    const sig_recovery_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/signature_recovery.zig"),
        .target = target,
        .optimize = optimize,
    });
    sig_recovery_example_mod.addImport("primitives", primitives_mod);
    sig_recovery_example_mod.addImport("crypto", crypto_mod);

    const sig_recovery_example = b.addExecutable(.{
        .name = "signature_recovery_example",
        .root_module = sig_recovery_example_mod,
    });
    sig_recovery_example.root_module.linkLibrary(c_kzg_lib);
    sig_recovery_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, sig_recovery_example, target, rust_crypto);
    sig_recovery_example.root_module.link_libc = true;

    const run_sig_recovery_example = b.addRunArtifact(sig_recovery_example);
    const example_sig_recovery_step = b.step("example-signature-recovery", "Run the signature recovery workflow example");
    example_sig_recovery_step.dependOn(&run_sig_recovery_example.step);

    // BLS12-381 operations example
    const bls_operations_example_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/examples/bls_operations.zig"),
        .target = target,
        .optimize = optimize,
    });
    bls_operations_example_mod.addImport("crypto", crypto_mod);
    bls_operations_example_mod.addImport("primitives", primitives_mod);

    const bls_operations_example = b.addExecutable(.{
        .name = "bls_operations_example",
        .root_module = bls_operations_example_mod,
    });
    bls_operations_example.root_module.linkLibrary(c_kzg_lib);
    bls_operations_example.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, bls_operations_example, target, rust_crypto);
    bls_operations_example.root_module.link_libc = true;

    const run_bls_operations_example = b.addRunArtifact(bls_operations_example);
    const example_bls_operations_step = b.step("example-bls", "Run the BLS12-381 operations example");
    example_bls_operations_step.dependOn(&run_bls_operations_example.step);

    // Generate C header from c_api.zig
    const generate_header = b.addExecutable(.{
        .name = "generate_c_header",
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/scripts/generate_c_header.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const run_generate_header = b.addRunArtifact(generate_header);

    const generate_header_step = b.step("generate-header", "Generate primitives.h from c_api.zig");
    generate_header_step.dependOn(&run_generate_header.step);

    // Generate JSON-RPC types from OpenRPC spec
    const generate_jsonrpc = b.addExecutable(.{
        .name = "generate_jsonrpc",
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/tools/jsonrpc/generate.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const run_generate_jsonrpc = b.addRunArtifact(generate_jsonrpc);

    const generate_jsonrpc_step = b.step("generate-jsonrpc", "Generate JSON-RPC types from OpenRPC spec");
    generate_jsonrpc_step.dependOn(&run_generate_jsonrpc.step);

    // Clean generated JSON-RPC files
    const clean_jsonrpc = b.addExecutable(.{
        .name = "clean_jsonrpc",
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/tools/jsonrpc/clean.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const run_clean_jsonrpc = b.addRunArtifact(clean_jsonrpc);

    const clean_jsonrpc_step = b.step("clean-jsonrpc", "Clean generated JSON-RPC files (preserves types/)");
    clean_jsonrpc_step.dependOn(&run_clean_jsonrpc.step);

    // C API library - skip for WASM targets and when with_c_api is false
    const is_wasm = target.result.cpu.arch == .wasm32 or target.result.cpu.arch == .wasm64;
    if (!is_wasm and with_c_api) {
        // C API library
        const c_api_lib = b.addLibrary(.{
            .name = "primitives_c",
            .linkage = .static,
            .root_module = b.createModule(.{
                .root_source_file = b.path("packages/voltaire-zig/src/c_api.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        c_api_lib.root_module.addImport("primitives", primitives_mod);
        c_api_lib.root_module.addImport("crypto", crypto_mod);
        c_api_lib.root_module.addImport("state-manager", state_manager_mod);
        c_api_lib.root_module.addImport("blockchain", blockchain_mod);
        c_api_lib.root_module.linkLibrary(c_kzg_lib);
        c_api_lib.root_module.linkLibrary(blst_lib);
        linkOptionalRustCrypto(b, c_api_lib, target, rust_crypto);
        c_api_lib.root_module.linkLibrary(libwally_core_lib.?);
        c_api_lib.step.dependOn(&run_generate_header.step); // Auto-generate header
        c_api_lib.root_module.link_libc = true;

        b.installArtifact(c_api_lib);

        // C API shared library for FFI (TypeScript/Bun)
        const c_api_shared = b.addLibrary(.{
            .name = "primitives_c",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("packages/voltaire-zig/src/c_api.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        c_api_shared.root_module.addImport("primitives", primitives_mod);
        c_api_shared.root_module.addImport("crypto", crypto_mod);
        c_api_shared.root_module.addImport("state-manager", state_manager_mod);
        c_api_shared.root_module.addImport("blockchain", blockchain_mod);
        c_api_shared.root_module.linkLibrary(c_kzg_lib);
        c_api_shared.root_module.linkLibrary(blst_lib);
        linkOptionalRustCrypto(b, c_api_shared, target, rust_crypto);
        c_api_shared.root_module.linkLibrary(libwally_core_lib.?);
        c_api_shared.step.dependOn(&run_generate_header.step); // Auto-generate header
        c_api_shared.root_module.link_libc = true;

        b.installArtifact(c_api_shared);

        // Install C API header for external consumers (depends on generation)
        const install_header = b.addInstallFile(b.path("packages/voltaire-zig/src/primitives.h"), "include/primitives.h");
        install_header.step.dependOn(&run_generate_header.step);
        b.getInstallStep().dependOn(&install_header.step);

        // C example executable
        const c_example = b.addExecutable(.{
            .name = "c_example",
            .root_module = b.createModule(.{
                .target = target,
                .optimize = optimize,
            }),
        });
        c_example.root_module.addCSourceFile(.{
            .file = b.path("packages/voltaire-zig/examples/c/basic_usage.c"),
        });
        c_example.root_module.addIncludePath(b.path("packages/voltaire-zig/src")); // For primitives.h
        c_example.root_module.linkLibrary(c_api_lib);
        c_example.root_module.link_libc = true;

        const install_c_example = b.addInstallArtifact(c_example, .{});

        const run_c_example = b.addRunArtifact(c_example);
        run_c_example.step.dependOn(&install_c_example.step);

        const c_example_step = b.step("example-c", "Run the C API example");
        c_example_step.dependOn(&run_c_example.step);

        // C API inline unit tests (includes KZG dynamic setup, BN254, ModExp, BLS12-381 exports)
        const c_api_test_mod = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/src/c_api.zig"),
            .target = target,
            .optimize = optimize,
        });
        c_api_test_mod.addImport("primitives", primitives_mod);
        c_api_test_mod.addImport("crypto", crypto_mod);
        c_api_test_mod.addImport("state-manager", state_manager_mod);
        c_api_test_mod.addImport("blockchain", blockchain_mod);
        const c_api_tests = b.addTest(.{
            .name = "c-api-tests",
            .root_module = c_api_test_mod,
        });
        c_api_tests.root_module.linkLibrary(c_kzg_lib);
        c_api_tests.root_module.linkLibrary(blst_lib);
        linkOptionalRustCrypto(b, c_api_tests, target, rust_crypto);
        c_api_tests.root_module.linkLibrary(libwally_core_lib.?);
        c_api_tests.root_module.link_libc = true;
        const run_c_api_tests = b.addRunArtifact(c_api_tests);
        const test_c_api_step = b.step("test-c-api", "Run C API inline unit tests");
        test_c_api_step.dependOn(&run_c_api_tests.step);
    }

    const test_ffi_step = b.step("test-ffi", "Run the state-manager and blockchain C API tests");
    test_step.dependOn(test_ffi_step);

    // State Manager FFI library (shared library for TypeScript/Bun native-loader)
    if (!is_wasm) {
        const state_manager_lib = b.addLibrary(.{
            .name = "voltaire_state_manager",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("packages/voltaire-zig/src/state-manager/c_api.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        state_manager_lib.root_module.addImport("primitives", primitives_mod);
        state_manager_lib.root_module.addImport("crypto", crypto_mod);
        state_manager_lib.root_module.addImport("state-manager", state_manager_mod);
        state_manager_lib.root_module.linkLibrary(c_kzg_lib);
        state_manager_lib.root_module.linkLibrary(blst_lib);
        linkOptionalRustCrypto(b, state_manager_lib, target, rust_crypto);
        state_manager_lib.root_module.link_libc = true;

        b.installArtifact(state_manager_lib);

        const state_manager_c_api_tests = b.addTest(.{
            .name = "state-manager-c-api-tests",
            .root_module = state_manager_lib.root_module,
        });
        test_ffi_step.dependOn(&b.addRunArtifact(state_manager_c_api_tests).step);
    }

    // Blockchain FFI library (shared library for TypeScript/Bun native-loader)
    if (!is_wasm) {
        const blockchain_lib = b.addLibrary(.{
            .name = "voltaire_blockchain",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("packages/voltaire-zig/src/blockchain/c_api.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        blockchain_lib.root_module.addImport("primitives", primitives_mod);
        blockchain_lib.root_module.addImport("blockchain", blockchain_mod);
        blockchain_lib.root_module.linkLibrary(c_kzg_lib);
        blockchain_lib.root_module.linkLibrary(blst_lib);
        linkOptionalRustCrypto(b, blockchain_lib, target, rust_crypto);
        blockchain_lib.root_module.link_libc = true;

        b.installArtifact(blockchain_lib);

        const blockchain_c_api_tests = b.addTest(.{
            .name = "blockchain-c-api-tests",
            .root_module = blockchain_lib.root_module,
        });
        test_ffi_step.dependOn(&b.addRunArtifact(blockchain_c_api_tests).step);
    }

    // NOTE: WASM builds are supported with all features (zero-Rust by default)!
    // - blst: built with __BLST_PORTABLE__ and __BLST_NO_ASM__ (C-only, no assembly)
    // - c-kzg-4844: works in WASM as pure C (trusted_setup.txt omitted from wasm32 binary)
    // - All Zig crypto: fully compatible
    // - Optional Rust crypto_wrappers: only built if -Dwith-rust=true
    // C API library is skipped for WASM (dynamic linking not supported)
    // For JavaScript/TypeScript: use native libprimitives_c with FFI, or compile to WASM for browser

    // TypeScript/JavaScript FFI builds with optimized configurations
    if (!is_wasm and with_c_api) {
        // Native TypeScript bindings - ReleaseFast for maximum performance
        const ts_native_target = b.resolveTargetQuery(.{});

        // Cross-platform native builds for distribution
        addCrossPlatformNativeBuilds(b, with_rust, build_options_mod, primitives_mod, crypto_mod, state_manager_mod, blockchain_mod, c_kzg_lib, blst_lib, rust_crypto, voltaire_build_options_mod, kzg_setup_binary);
        _ = addTypeScriptNativeBuild(b, ts_native_target, primitives_mod, crypto_mod, state_manager_mod, blockchain_mod, c_kzg_lib, blst_lib, rust_crypto);
    }

    // WASM TypeScript bindings - ReleaseSmall for minimal bundle size
    // Note: Must use wasi (not freestanding) when linking with C libraries that require libc
    const wasm_target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .wasi,
    });

    // Optional WASM-specific cargo build step (only when -Dwith-rust=true)
    const wasm_rust_crypto: ?RustCrypto = if (with_rust) .{
        .lib_path = lib_build.Bn254Lib.getRustLibraryPath(b, wasm_target),
        .build_step = lib_build.createCargoBuildStep(b, .ReleaseSmall, wasm_target),
    } else null;

    // Build WASM-targeted versions of crypto libraries (native libs won't link to WASM)
    const wasm_blst_lib = lib_build.BlstLib.createBlstLibrary(b, wasm_target, .ReleaseSmall);
    const wasm_c_kzg_lib = lib_build.CKzgLib.createCKzgLibrary(b, wasm_target, .ReleaseSmall, wasm_blst_lib);

    // Create WASM-targeted c_kzg module
    const wasm_c_kzg_mod = createCKzgModule(b, "c_kzg_wasm", wasm_target, .ReleaseSmall, wasm_c_kzg_lib, wasm_blst_lib, kzg_setup_binary);

    // Create WASM-targeted crypto module
    const wasm_crypto_mod = b.addModule("crypto_wasm", .{
        .root_source_file = b.path("packages/voltaire-zig/src/crypto/root.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
        .single_threaded = true,
        .strip = true,
    });
    wasm_crypto_mod.addImport("c_kzg", wasm_c_kzg_mod);
    wasm_crypto_mod.addImport("build_options", build_options_mod);
    if (with_rust) {
        addCryptoCImports(b, wasm_crypto_mod, wasm_target, .ReleaseSmall);
        wasm_crypto_mod.addIncludePath(b.path("packages/voltaire-zig/lib"));
    }

    const wasm_z_ens_normalize_dep = b.dependency("z_ens_normalize", .{
        .target = wasm_target,
        .optimize = .ReleaseSmall,
    });
    const wasm_z_ens_normalize_mod = wasm_z_ens_normalize_dep.module("z_ens_normalize");

    // Create WASM-targeted primitives module
    const wasm_primitives_mod = b.addModule("primitives_wasm", .{
        .root_source_file = b.path("packages/voltaire-zig/src/primitives/root.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
        .single_threaded = true,
        .strip = true,
    });
    wasm_primitives_mod.addImport("crypto", wasm_crypto_mod);
    wasm_primitives_mod.addImport("z_ens_normalize", wasm_z_ens_normalize_mod);
    wasm_primitives_mod.addImport("primitives", wasm_primitives_mod);

    // Circular dep: crypto needs primitives
    wasm_crypto_mod.addImport("primitives", wasm_primitives_mod);

    const wasm_state_manager_mod = b.addModule("state_manager_wasm", .{
        .root_source_file = b.path("packages/voltaire-zig/src/state-manager/root.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
        .single_threaded = true,
        .strip = true,
    });
    wasm_state_manager_mod.addImport("primitives", wasm_primitives_mod);
    wasm_state_manager_mod.addImport("crypto", wasm_crypto_mod);
    wasm_state_manager_mod.addImport("voltaire_build_options", voltaire_build_options_mod);

    const wasm_blockchain_mod = b.addModule("blockchain_wasm", .{
        .root_source_file = b.path("packages/voltaire-zig/src/blockchain/root.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
        .single_threaded = true,
        .strip = true,
    });
    wasm_blockchain_mod.addImport("primitives", wasm_primitives_mod);

    addTypeScriptWasmBuild(b, wasm_target, wasm_primitives_mod, wasm_crypto_mod, wasm_state_manager_mod, wasm_blockchain_mod, wasm_c_kzg_lib, wasm_blst_lib, wasm_rust_crypto);

    // Individual crypto WASM modules for treeshaking
    addCryptoWasmBuilds(b, wasm_target, wasm_primitives_mod, wasm_crypto_mod, wasm_c_kzg_lib, wasm_blst_lib, wasm_rust_crypto);

    // Microarchitecture cache-pressure, branch-prediction & constant-time regression suite
    const pmu_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/src/pmu.zig"),
        .target = target,
        .optimize = optimize,
    });
    const microarch_mod = b.createModule(.{
        .root_source_file = b.path("packages/voltaire-zig/src/microarch_bench.zig"),
        .target = target,
        .optimize = optimize,
    });
    microarch_mod.addImport("pmu", pmu_mod);
    microarch_mod.addImport("primitives", primitives_mod);
    microarch_mod.addImport("crypto", crypto_mod);

    const microarch_exe = b.addExecutable(.{
        .name = "voltaire-microarch-bench",
        .root_module = microarch_mod,
    });
    microarch_exe.root_module.linkLibrary(c_kzg_lib);
    microarch_exe.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, microarch_exe, target, rust_crypto);
    microarch_exe.root_module.link_libc = true;
    const install_microarch = b.addInstallArtifact(microarch_exe, .{});
    const run_microarch = b.addRunArtifact(microarch_exe);
    b.step("bench-microarch-build", "Build voltaire-microarch-bench executable").dependOn(&install_microarch.step);
    b.step("bench-microarch", "Run Voltaire cache-pressure, branch & constant-time microarch suite").dependOn(&run_microarch.step);

    const pmu_tests = b.addTest(.{ .name = "voltaire-pmu-tests", .root_module = pmu_mod });
    pmu_tests.root_module.link_libc = true;
    const microarch_tests = b.addTest(.{ .name = "voltaire-microarch-tests", .root_module = microarch_mod });
    microarch_tests.root_module.linkLibrary(c_kzg_lib);
    microarch_tests.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, microarch_tests, target, rust_crypto);
    microarch_tests.root_module.link_libc = true;
    const test_microarch_step = b.step("test-microarch", "Run Voltaire PMU, struct-layout, and constant-time microarch tests");
    test_microarch_step.dependOn(&b.addRunArtifact(pmu_tests).step);
    test_microarch_step.dependOn(&b.addRunArtifact(microarch_tests).step);

    // Benchmark executables for WASM size and performance measurement (optional)
    if (with_benches) {
        const bench_filter = b.option([]const u8, "bench-filter", "Pattern to filter benchmarks (default: \"*\")") orelse "*";
        buildBenchmarks(b, target, optimize, bench_filter, primitives_mod, crypto_mod, precompiles_mod, c_kzg_lib, blst_lib, rust_crypto);

        // zbench performance benchmarks colocated with source code
        const zbench_filter = b.option([]const u8, "filter", "Pattern to filter zbench benchmarks (default: \"*\")") orelse "*";
        buildZBenchmarks(b, target, optimize, zbench_filter, primitives_mod, crypto_mod, precompiles_mod, state_manager_mod, blockchain_mod, jsonrpc_mod, c_kzg_lib, blst_lib, rust_crypto);
    }

    // TypeScript comparisons benchmark runner (generates BENCHMARKS.md files)
    const with_ts_bench = b.option(bool, "with-ts-bench", "Run TS benchmarks and generate BENCHMARKS.md") orelse false;
    if (with_ts_bench) {
        const run_benchmarks = b.addSystemCommand(&[_][]const u8{ "bun", "run", "scripts/run-benchmarks.ts" });
        run_benchmarks.setName("bench-ts");
        const bench_ts_step = b.step("bench-ts", "Run TS benchmarks and generate BENCHMARKS.md");
        bench_ts_step.dependOn(&run_benchmarks.step);
    }

    // clean: Clean build artifacts (keeps node_modules)
    const clean_step = b.step("clean", "Clean build artifacts (keeps node_modules)");
    const clean_cmd = b.addSystemCommand(&[_][]const u8{
        "sh",
        "-c",
        "rm -rf zig-out zig-cache .zig-cache dist types target",
    });
    clean_cmd.setName("clean");
    clean_step.dependOn(&clean_cmd.step);

    // lean-diff-oracle: Zig side of the Lean/Zig/TS differential oracle
    // (verify/zig/oracle_diff.zig). Not part of the default install step.
    const oracle_mod = b.createModule(.{
        .root_source_file = b.path("verify/zig/oracle_diff.zig"),
        .target = target,
        .optimize = optimize,
    });
    oracle_mod.addImport("primitives", primitives_mod);
    oracle_mod.addImport("crypto", crypto_mod);
    const oracle_exe = b.addExecutable(.{
        .name = "voltaire-oracle-zig",
        .root_module = oracle_mod,
    });
    oracle_exe.root_module.linkLibrary(c_kzg_lib);
    oracle_exe.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, oracle_exe, target, rust_crypto);
    oracle_exe.root_module.link_libc = true;
    const lean_diff_oracle_step = b.step("lean-diff-oracle", "Build the Zig differential oracle (zig-out/bin/voltaire-oracle-zig)");
    lean_diff_oracle_step.dependOn(&b.addInstallArtifact(oracle_exe, .{}).step);
}

fn buildBenchmarks(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filter: []const u8,
    primitives_mod: *std.Build.Module,
    crypto_mod: *std.Build.Module,
    precompiles_mod: *std.Build.Module,
    c_kzg_lib: *std.Build.Step.Compile,
    blst_lib: *std.Build.Step.Compile,
    rust_crypto: ?RustCrypto,
) void {
    // Try to open bench directory
    var bench_dir = std.Io.Dir.cwd().openDir(b.graph.io, "packages/voltaire-zig/bench", .{ .iterate = true }) catch return;
    defer bench_dir.close(b.graph.io);
    var walker = bench_dir.walk(b.allocator) catch return;
    defer walker.deinit();

    while (walker.next(b.graph.io) catch null) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.basename, ".zig")) continue;

        // Check if benchmark matches filter
        if (!std.mem.eql(u8, filter, "*") and std.mem.indexOf(u8, entry.basename, filter) == null) {
            continue;
        }

        // Build path: bench/[path].zig
        const bench_path = b.fmt("packages/voltaire-zig/bench/{s}", .{entry.path});
        const bench_name_raw = entry.basename[0 .. entry.basename.len - 4]; // Remove .zig
        const bench_name = b.fmt("bench-{s}", .{bench_name_raw});

        // Create benchmark module
        const bench_mod = b.createModule(.{
            .root_source_file = b.path(bench_path),
            .target = target,
            .optimize = optimize,
        });
        bench_mod.addImport("primitives", primitives_mod);
        bench_mod.addImport("crypto", crypto_mod);
        bench_mod.addImport("precompiles", precompiles_mod);

        // Create benchmark executable
        const bench_exe = b.addExecutable(.{
            .name = bench_name,
            .root_module = bench_mod,
        });
        bench_exe.root_module.linkLibrary(c_kzg_lib);
        bench_exe.root_module.linkLibrary(blst_lib);
        linkOptionalRustCrypto(b, bench_exe, target, rust_crypto);
        bench_exe.root_module.link_libc = true;
        b.installArtifact(bench_exe);
    }
}

fn buildZBenchmarks(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    filter: []const u8,
    primitives_mod: *std.Build.Module,
    crypto_mod: *std.Build.Module,
    precompiles_mod: *std.Build.Module,
    state_manager_mod: *std.Build.Module,
    blockchain_mod: *std.Build.Module,
    jsonrpc_mod: *std.Build.Module,
    c_kzg_lib: *std.Build.Step.Compile,
    blst_lib: *std.Build.Step.Compile,
    rust_crypto: ?RustCrypto,
) void {
    // Import zbench dependency
    const zbench_dep = b.dependency("zbench", .{
        .target = target,
        .optimize = optimize,
    });
    const zbench_mod = zbench_dep.module("zbench");

    // Create bench step to run all benchmarks
    const bench_step = b.step("bench", "Run zbench performance benchmarks");

    // Recursively find all *.bench.zig files in src/
    var src_dir = std.Io.Dir.cwd().openDir(b.graph.io, "packages/voltaire-zig/src", .{ .iterate = true }) catch return;
    defer src_dir.close(b.graph.io);
    var walker = src_dir.walk(b.allocator) catch return;
    defer walker.deinit();

    var bench_count: u32 = 0;
    while (walker.next(b.graph.io) catch null) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.basename, ".bench.zig")) continue;

        // Check if benchmark matches filter
        if (!std.mem.eql(u8, filter, "*") and std.mem.indexOf(u8, entry.basename, filter) == null) {
            continue;
        }

        // Build path: src/[path].bench.zig
        const bench_path = b.fmt("packages/voltaire-zig/src/{s}", .{entry.path});
        const bench_name_raw = entry.basename[0 .. entry.basename.len - 10]; // Remove .bench.zig
        const bench_name = b.fmt("zbench-{s}", .{bench_name_raw});

        // Create benchmark module
        const bench_mod = b.createModule(.{
            .root_source_file = b.path(bench_path),
            .target = target,
            .optimize = optimize,
        });
        bench_mod.addImport("primitives", primitives_mod);
        bench_mod.addImport("crypto", crypto_mod);
        bench_mod.addImport("precompiles", precompiles_mod);
        bench_mod.addImport("state-manager", state_manager_mod);
        bench_mod.addImport("blockchain", blockchain_mod);
        bench_mod.addImport("jsonrpc", jsonrpc_mod);
        bench_mod.addImport("zbench", zbench_mod);

        // Create benchmark executable
        const bench_exe = b.addExecutable(.{
            .name = bench_name,
            .root_module = bench_mod,
        });
        bench_exe.root_module.linkLibrary(c_kzg_lib);
        bench_exe.root_module.linkLibrary(blst_lib);
        linkOptionalRustCrypto(b, bench_exe, target, rust_crypto);
        bench_exe.root_module.link_libc = true;
        b.installArtifact(bench_exe);

        // Add run step for this benchmark
        const run_bench = b.addRunArtifact(bench_exe);
        bench_step.dependOn(&run_bench.step);
        bench_count += 1;
    }

    // Add informational message if no benchmarks found
    if (bench_count == 0) {
        const no_bench_msg = if (std.mem.eql(u8, filter, "*"))
            "No benchmarks found"
        else
            b.fmt("No benchmarks found matching filter: {s}", .{filter});

        const echo_step = b.addSystemCommand(&[_][]const u8{ "echo", no_bench_msg });
        bench_step.dependOn(&echo_step.step);
    }
}

fn addTypeScriptNativeBuild(
    b: *std.Build,
    ts_target: std.Build.ResolvedTarget,
    primitives_mod: *std.Build.Module,
    crypto_mod: *std.Build.Module,
    state_manager_mod: *std.Build.Module,
    blockchain_mod: *std.Build.Module,
    c_kzg_lib: *std.Build.Step.Compile,
    blst_lib: *std.Build.Step.Compile,
    rust_crypto: ?RustCrypto,
) *std.Build.Step {
    const build_ts_native_step = b.step("build-ts-native", "Build native TypeScript FFI bindings with ReleaseFast");

    // Build libwally-core directly from vendored amalgamation (Zig 0.17 compatible)
    const libwally_core_lib = lib_build.WallyLib.createWallyLibrary(b, ts_target, .ReleaseFast);

    // Native TypeScript FFI library with ReleaseFast optimization
    const ts_native_lib = b.addLibrary(.{
        .name = "primitives_ts_native",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/src/c_api.zig"),
            .target = ts_target,
            .optimize = .ReleaseFast, // Maximum performance for native
        }),
    });
    ts_native_lib.root_module.addImport("primitives", primitives_mod);
    ts_native_lib.root_module.addImport("crypto", crypto_mod);
    ts_native_lib.root_module.addImport("state-manager", state_manager_mod);
    ts_native_lib.root_module.addImport("blockchain", blockchain_mod);
    ts_native_lib.root_module.linkLibrary(c_kzg_lib);
    ts_native_lib.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, ts_native_lib, ts_target, rust_crypto);
    ts_native_lib.root_module.linkLibrary(libwally_core_lib);
    ts_native_lib.root_module.addIncludePath(b.path("packages/voltaire-zig/lib/libwally-core/include"));
    ts_native_lib.root_module.link_libc = true;

    // Install to native/ directory
    const install_native = b.addInstallArtifact(ts_native_lib, .{
        .dest_dir = .{ .override = .{ .custom = "native" } },
    });

    build_ts_native_step.dependOn(&install_native.step);
    return build_ts_native_step;
}

fn addTypeScriptWasmBuild(
    b: *std.Build,
    wasm_target: std.Build.ResolvedTarget,
    primitives_mod: *std.Build.Module,
    crypto_mod: *std.Build.Module,
    state_manager_mod: *std.Build.Module,
    blockchain_mod: *std.Build.Module,
    c_kzg_lib: *std.Build.Step.Compile,
    blst_lib: *std.Build.Step.Compile,
    rust_crypto: ?RustCrypto,
) void {
    // WASM TypeScript executable with ReleaseSmall optimization
    // Note: WASM must be built as executable, not library (no dynamic linking in WASM)
    const ts_wasm_exe = b.addExecutable(.{
        .name = "primitives_ts_wasm",
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/src/c_api.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall, // Minimal size for WASM
            .single_threaded = true,
            .strip = true,
        }),
    });
    ts_wasm_exe.link_gc_sections = true;
    ts_wasm_exe.lto = .full;
    ts_wasm_exe.root_module.addImport("primitives", primitives_mod);
    ts_wasm_exe.root_module.addImport("crypto", crypto_mod);
    ts_wasm_exe.root_module.linkLibrary(c_kzg_lib);
    ts_wasm_exe.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, ts_wasm_exe, wasm_target, rust_crypto);
    ts_wasm_exe.entry = .disabled; // WASM reactor (no main)
    ts_wasm_exe.rdynamic = true; // Export all symbols

    // Install to wasm/ directory with .wasm extension
    const install_wasm = b.addInstallArtifact(ts_wasm_exe, .{
        .dest_dir = .{ .override = .{ .custom = "wasm" } },
    });

    const build_ts_wasm_step = b.step("build-ts-wasm", "Build WASM TypeScript bindings with ReleaseSmall");
    build_ts_wasm_step.dependOn(&install_wasm.step);

    // Also copy the emitted .wasm into the repository's wasm/ folder for loader.js
    // The install above places it under zig-out/wasm; mirror to ./wasm/primitives.wasm for consumers
    const copy_wasm = b.addSystemCommand(&[_][]const u8{
        "sh",
        "-c",
        "set -eu; mkdir -p wasm; cp zig-out/wasm/primitives_ts_wasm.wasm wasm/primitives.wasm",
    });
    copy_wasm.step.dependOn(&install_wasm.step);
    build_ts_wasm_step.dependOn(&copy_wasm.step);

    const state_manager_wasm_exe = b.addExecutable(.{
        .name = "state_manager_wasm",
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/src/state-manager/c_api.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall,
            .single_threaded = true,
            .strip = true,
        }),
    });
    state_manager_wasm_exe.link_gc_sections = true;
    state_manager_wasm_exe.lto = .full;
    state_manager_wasm_exe.root_module.addImport("primitives", primitives_mod);
    state_manager_wasm_exe.root_module.addImport("crypto", crypto_mod);
    state_manager_wasm_exe.root_module.addImport("state-manager", state_manager_mod);
    state_manager_wasm_exe.root_module.linkLibrary(c_kzg_lib);
    state_manager_wasm_exe.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, state_manager_wasm_exe, wasm_target, rust_crypto);
    state_manager_wasm_exe.entry = .disabled; // WASM reactor (no main)
    state_manager_wasm_exe.rdynamic = true;

    const install_state_manager_wasm = b.addInstallArtifact(state_manager_wasm_exe, .{
        .dest_dir = .{ .override = .{ .custom = "wasm" } },
    });

    const copy_state_manager_wasm = b.addSystemCommand(&[_][]const u8{
        "sh",
        "-c",
        "set -eu; src=$(ls zig-out/wasm/state_manager_wasm* 2>/dev/null | head -n1); mkdir -p wasm; cp \"$src\" wasm/state-manager.wasm",
    });
    copy_state_manager_wasm.step.dependOn(&install_state_manager_wasm.step);
    build_ts_wasm_step.dependOn(&copy_state_manager_wasm.step);

    const blockchain_wasm_exe = b.addExecutable(.{
        .name = "blockchain_wasm",
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/src/blockchain/c_api.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall,
            .single_threaded = true,
            .strip = true,
        }),
    });
    blockchain_wasm_exe.link_gc_sections = true;
    blockchain_wasm_exe.lto = .full;
    blockchain_wasm_exe.root_module.addImport("primitives", primitives_mod);
    blockchain_wasm_exe.root_module.addImport("blockchain", blockchain_mod);
    blockchain_wasm_exe.root_module.linkLibrary(c_kzg_lib);
    blockchain_wasm_exe.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, blockchain_wasm_exe, wasm_target, rust_crypto);
    blockchain_wasm_exe.entry = .disabled; // WASM reactor (no main)
    blockchain_wasm_exe.rdynamic = true;

    const install_blockchain_wasm = b.addInstallArtifact(blockchain_wasm_exe, .{
        .dest_dir = .{ .override = .{ .custom = "wasm" } },
    });

    const copy_blockchain_wasm = b.addSystemCommand(&[_][]const u8{
        "sh",
        "-c",
        "set -eu; src=$(ls zig-out/wasm/blockchain_wasm* 2>/dev/null | head -n1); mkdir -p wasm; cp \"$src\" wasm/blockchain.wasm",
    });
    copy_blockchain_wasm.step.dependOn(&install_blockchain_wasm.step);
    build_ts_wasm_step.dependOn(&copy_blockchain_wasm.step);

    // Build WASM with ReleaseFast optimization for performance benchmarking
    const ts_wasm_fast_exe = b.addExecutable(.{
        .name = "primitives_ts_wasm_fast",
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/voltaire-zig/src/c_api.zig"),
            .target = wasm_target,
            .optimize = .ReleaseFast, // Maximum performance for benchmarking
            .single_threaded = true,
            .strip = true,
        }),
    });
    ts_wasm_fast_exe.link_gc_sections = true;
    ts_wasm_fast_exe.root_module.addImport("primitives", primitives_mod);
    ts_wasm_fast_exe.root_module.addImport("crypto", crypto_mod);
    ts_wasm_fast_exe.root_module.linkLibrary(c_kzg_lib);
    ts_wasm_fast_exe.root_module.linkLibrary(blst_lib);
    linkOptionalRustCrypto(b, ts_wasm_fast_exe, wasm_target, rust_crypto);
    ts_wasm_fast_exe.entry = .disabled; // WASM reactor (no main)
    ts_wasm_fast_exe.rdynamic = true;

    const install_wasm_fast = b.addInstallArtifact(ts_wasm_fast_exe, .{
        .dest_dir = .{ .override = .{ .custom = "wasm" } },
    });

    const build_ts_wasm_fast_step = b.step("build-ts-wasm-fast", "Build WASM TypeScript bindings with ReleaseFast");
    build_ts_wasm_fast_step.dependOn(&install_wasm_fast.step);

    const copy_wasm_fast = b.addSystemCommand(&[_][]const u8{
        "sh",
        "-c",
        "set -eu; src=$(ls zig-out/wasm/primitives_ts_wasm_fast* 2>/dev/null | head -n1); mkdir -p wasm; cp \"$src\" wasm/primitives-fast.wasm",
    });
    copy_wasm_fast.step.dependOn(&install_wasm_fast.step);
    build_ts_wasm_fast_step.dependOn(&copy_wasm_fast.step);
}

/// Add cross-platform native builds for distribution (Bun FFI + Node-API)
/// Builds shared libraries for all supported platforms with ReleaseFast optimization
/// Note: Each platform builds ALL dependencies from scratch to ensure correct architecture
fn addCrossPlatformNativeBuilds(
    b: *std.Build,
    with_rust: bool,
    build_options_mod: *std.Build.Module,
    primitives_mod: *std.Build.Module,
    crypto_mod: *std.Build.Module,
    state_manager_mod: *std.Build.Module,
    blockchain_mod: *std.Build.Module,
    c_kzg_lib: *std.Build.Step.Compile,
    blst_lib: *std.Build.Step.Compile,
    rust_crypto: ?RustCrypto,
    voltaire_build_options_mod: *std.Build.Module,
    kzg_setup_binary: std.Build.LazyPath,
) void {
    // These params are kept for API compatibility but not used for cross-compilation
    // Cross-compilation requires rebuilding all libraries for each target
    _ = primitives_mod;
    _ = crypto_mod;
    _ = state_manager_mod;
    _ = blockchain_mod;
    _ = c_kzg_lib;
    _ = blst_lib;
    _ = rust_crypto;

    // Define target platforms for cross-compilation
    const platforms = [_]struct {
        cpu_arch: std.Target.Cpu.Arch,
        os_tag: std.Target.Os.Tag,
        abi: ?std.Target.Abi = null,
        name: []const u8,
    }{
        .{ .cpu_arch = .aarch64, .os_tag = .macos, .name = "darwin-arm64" },
        .{ .cpu_arch = .x86_64, .os_tag = .macos, .name = "darwin-x64" },
        .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .gnu, .name = "linux-arm64" },
        .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu, .name = "linux-x64" },
        .{ .cpu_arch = .x86_64, .os_tag = .windows, .name = "win32-x64" },
    };

    // Create step to build all platforms
    const build_native_all = b.step("build-native-all", "Build native bindings for all platforms");

    inline for (platforms) |platform| {
        const target = b.resolveTargetQuery(.{
            .cpu_arch = platform.cpu_arch,
            .os_tag = platform.os_tag,
            .abi = platform.abi,
        });

        // Build ALL crypto libraries for this specific target
        const target_blst_lib = lib_build.BlstLib.createBlstLibrary(b, target, .ReleaseFast);
        const target_c_kzg_lib = lib_build.CKzgLib.createCKzgLibrary(b, target, .ReleaseFast, target_blst_lib);
        const target_rust_crypto: ?RustCrypto = if (with_rust) .{
            .lib_path = lib_build.Bn254Lib.getRustLibraryPath(b, target),
            .build_step = lib_build.createCargoBuildStep(b, .ReleaseFast, target),
        } else null;

        // Create target-specific c_kzg module
        const target_c_kzg_mod = createCKzgModule(b, b.fmt("c_kzg_{s}", .{platform.name}), target, .ReleaseFast, target_c_kzg_lib, target_blst_lib, kzg_setup_binary);

        // Create target-specific crypto module
        const target_crypto_mod = b.addModule(b.fmt("crypto_{s}", .{platform.name}), .{
            .root_source_file = b.path("packages/voltaire-zig/src/crypto/root.zig"),
            .target = target,
            .optimize = .ReleaseFast,
        });
        target_crypto_mod.addImport("c_kzg", target_c_kzg_mod);
        target_crypto_mod.addImport("build_options", build_options_mod);
        if (with_rust) {
            addCryptoCImports(b, target_crypto_mod, target, .ReleaseFast);
            target_crypto_mod.addIncludePath(b.path("packages/voltaire-zig/lib"));
        }

        // z-ens-normalize module for this target
        const z_ens_normalize_dep = b.dependency("z_ens_normalize", .{
            .target = target,
            .optimize = .ReleaseFast,
        });
        const target_z_ens_normalize_mod = z_ens_normalize_dep.module("z_ens_normalize");

        // Create target-specific primitives module
        const target_primitives_mod = b.addModule(b.fmt("primitives_{s}", .{platform.name}), .{
            .root_source_file = b.path("packages/voltaire-zig/src/primitives/root.zig"),
            .target = target,
            .optimize = .ReleaseFast,
        });
        target_primitives_mod.addImport("crypto", target_crypto_mod);
        target_primitives_mod.addImport("z_ens_normalize", target_z_ens_normalize_mod);
        target_primitives_mod.addImport("primitives", target_primitives_mod);

        // Circular dep: crypto needs primitives
        target_crypto_mod.addImport("primitives", target_primitives_mod);

        // Create target-specific state-manager module
        const target_state_manager_mod = b.addModule(b.fmt("state-manager_{s}", .{platform.name}), .{
            .root_source_file = b.path("packages/voltaire-zig/src/state-manager/root.zig"),
            .target = target,
            .optimize = .ReleaseFast,
        });
        target_state_manager_mod.addImport("primitives", target_primitives_mod);
        target_state_manager_mod.addImport("crypto", target_crypto_mod);
        target_state_manager_mod.addImport("voltaire_build_options", voltaire_build_options_mod);

        // Create target-specific blockchain module
        const target_blockchain_mod = b.addModule(b.fmt("blockchain_{s}", .{platform.name}), .{
            .root_source_file = b.path("packages/voltaire-zig/src/blockchain/root.zig"),
            .target = target,
            .optimize = .ReleaseFast,
        });
        target_blockchain_mod.addImport("primitives", target_primitives_mod);

        // Build libwally-core for this target directly from vendored amalgamation
        {
            const libwally_core_lib = lib_build.WallyLib.createWallyLibrary(b, target, .ReleaseFast);

            // Build shared library with ReleaseFast
            const native_lib = b.addLibrary(.{
                .name = "voltaire_native",
                .linkage = .dynamic,
                .root_module = b.createModule(.{
                    .root_source_file = b.path("packages/voltaire-zig/src/c_api.zig"),
                    .target = target,
                    .optimize = .ReleaseFast,
                }),
            });
            native_lib.root_module.addImport("primitives", target_primitives_mod);
            native_lib.root_module.addImport("crypto", target_crypto_mod);
            native_lib.root_module.addImport("state-manager", target_state_manager_mod);
            native_lib.root_module.addImport("blockchain", target_blockchain_mod);
            native_lib.root_module.linkLibrary(target_c_kzg_lib);
            native_lib.root_module.linkLibrary(target_blst_lib);
            linkOptionalRustCrypto(b, native_lib, target, target_rust_crypto);
            native_lib.root_module.linkLibrary(libwally_core_lib);
            native_lib.root_module.addIncludePath(b.path("packages/voltaire-zig/lib/libwally-core/include"));
            native_lib.root_module.link_libc = true;

            // Install to native/{platform}/ directory
            const install_dir = b.fmt("native/{s}", .{platform.name});
            const install_native = b.addInstallArtifact(native_lib, .{
                .dest_dir = .{ .override = .{ .custom = install_dir } },
            });

            // Create individual build step for this platform
            const step_name = b.fmt("build-native-{s}", .{platform.name});
            const step_desc = b.fmt("Build native bindings for {s}", .{platform.name});
            const platform_step = b.step(step_name, step_desc);
            platform_step.dependOn(&install_native.step);

            // Add to build-native-all
            build_native_all.dependOn(&install_native.step);
        }
    }
}

/// Add individual crypto WASM compilation targets for tree-shaking
/// Each crypto module is compiled as a separate WASM file for optimal bundle size
/// Note: These modules must be self-contained with minimal dependencies for WASM
fn addCryptoWasmBuilds(
    b: *std.Build,
    wasm_target: std.Build.ResolvedTarget,
    primitives_mod: *std.Build.Module,
    crypto_mod: *std.Build.Module,
    c_kzg_lib: *std.Build.Step.Compile,
    blst_lib: *std.Build.Step.Compile,
    rust_crypto: ?RustCrypto,
) void {
    _ = primitives_mod;
    _ = crypto_mod;
    _ = c_kzg_lib;
    _ = blst_lib;
    _ = rust_crypto;

    // Define crypto modules to compile to WASM
    // Note: Only including modules that are self-contained without heavy dependencies
    const crypto_modules = [_]struct {
        name: []const u8,
        source: []const u8,
        description: []const u8,
        needs_crypto: bool, // Whether module needs full crypto dependencies
    }{
        .{ .name = "keccak256", .source = "packages/voltaire-zig/src/crypto/keccak256_c.zig", .description = "Keccak-256 hashing", .needs_crypto = false },
        .{ .name = "blake2", .source = "packages/voltaire-zig/src/crypto/blake2_c.zig", .description = "BLAKE2b hashing", .needs_crypto = false },
        .{ .name = "address", .source = "packages/voltaire-zig/src/primitives/Address/address_c.zig", .description = "Address operations", .needs_crypto = false },
        .{ .name = "ripemd160", .source = "packages/voltaire-zig/src/crypto/ripemd160_c.zig", .description = "RIPEMD-160 hashing", .needs_crypto = false },
        .{ .name = "secp256k1", .source = "packages/voltaire-zig/src/crypto/secp256k1_c.zig", .description = "secp256k1 ECDSA operations", .needs_crypto = true },
        .{ .name = "bn254", .source = "packages/voltaire-zig/src/crypto/bn254_c.zig", .description = "BN254 elliptic curve operations", .needs_crypto = true },
    };

    // Create a step to build all crypto WASM modules
    const crypto_wasm_step = b.step("crypto-wasm", "Build all individual crypto WASM modules for tree-shaking");

    // Build each crypto module as individual WASM executable (reactor pattern)
    inline for (crypto_modules) |module| {
        // For now, only build simple hash modules that don't need complex dependencies
        // Future work: refactor _c.zig files to be standalone WASM modules
        if (!module.needs_crypto) {
            const wasm_exe = b.addExecutable(.{
                .name = module.name,
                .root_module = b.createModule(.{
                    .root_source_file = b.path(module.source),
                    .target = wasm_target,
                    .optimize = .ReleaseSmall, // Minimize WASM size
                    .single_threaded = true,
                    .strip = true,
                }),
            });
            wasm_exe.link_gc_sections = true;

            // Configure for WASM reactor pattern (no main() required)
            wasm_exe.entry = .disabled; // No entry point needed for WASM reactor
            wasm_exe.rdynamic = true; // Export all symbols

            // Install to zig-out/wasm/crypto/
            const install_wasm = b.addInstallArtifact(wasm_exe, .{
                .dest_dir = .{ .override = .{ .custom = "wasm/crypto" } },
            });

            // Copy to repository wasm/crypto/ folder with .wasm extension
            const wasm_name = b.fmt("{s}.wasm", .{module.name});
            const copy_wasm = b.addSystemCommand(&[_][]const u8{
                "sh",
                "-c",
                b.fmt("set -eu; src=$(ls zig-out/wasm/crypto/{s}* 2>/dev/null | head -n1); mkdir -p wasm/crypto; cp \"$src\" wasm/crypto/{s}", .{ module.name, wasm_name }),
            });
            copy_wasm.step.dependOn(&install_wasm.step);

            // Create individual build step for each module
            const module_step_name = b.fmt("{s}-wasm", .{module.name});
            const module_step_desc = b.fmt("Build {s} WASM module", .{module.description});
            const module_step = b.step(module_step_name, module_step_desc);
            module_step.dependOn(&copy_wasm.step);

            // Add to crypto-wasm step
            crypto_wasm_step.dependOn(&copy_wasm.step);
        }
    }

    // Add informational message about complex modules
    const echo_msg = b.addSystemCommand(&[_][]const u8{
        "echo",
        "Note: Complex crypto modules (secp256k1, bn254, ripemd160) require refactoring for standalone WASM builds.",
    });
    crypto_wasm_step.dependOn(&echo_msg.step);
}

fn writeKzgSetupBinary(b: *std.Build) std.Build.LazyPath {
    b.dependOnFileContents(b.path(kzg_setup_path));
    const input = b.root.join(b.allocator, kzg_setup_path) catch @panic("out of memory");
    const text = input.root_dir.handle.readFileAlloc(b.graph.io, input.sub_path, b.allocator, .limited(1024 * 1024)) catch |err|
        std.debug.panic("cannot read KZG ceremony setup: {s}", .{@errorName(err)});
    defer b.allocator.free(text);

    const bytes = b.allocator.create([kzg_setup_format.binary_len]u8) catch @panic("out of memory");
    kzg_setup_format.encodeBinary(text, bytes) catch @panic("invalid embedded KZG ceremony setup");
    return b.addWriteFiles().add("trusted_setup_bin", bytes);
}

fn createCKzgModule(
    b: *std.Build,
    name: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    c_kzg_lib: *std.Build.Step.Compile,
    blst_lib: *std.Build.Step.Compile,
    kzg_setup_binary: std.Build.LazyPath,
) *std.Build.Module {
    const ckzg_c = b.addTranslateC(.{
        .root_source_file = b.path("packages/voltaire-zig/lib/c-kzg-4844/src/ckzg.h"),
        .target = target,
        .optimize = optimize,
    });
    ckzg_c.addIncludePath(b.path("packages/voltaire-zig/lib/c-kzg-4844/src"));
    ckzg_c.addIncludePath(b.path("packages/voltaire-zig/lib/c-kzg-4844/blst/bindings"));

    const blst_c = b.addTranslateC(.{
        .root_source_file = b.path("packages/voltaire-zig/lib/c-kzg-4844/blst/bindings/blst.h"),
        .target = target,
        .optimize = optimize,
    });
    blst_c.addIncludePath(b.path("packages/voltaire-zig/lib/c-kzg-4844/blst/bindings"));

    const is_wasm = target.result.cpu.arch == .wasm32 or target.result.cpu.arch == .wasm64;
    const c_kzg_mod = b.addModule(name, .{
        .root_source_file = b.path("packages/voltaire-zig/lib/c_kzg_root.zig"),
        .target = target,
        .optimize = optimize,
        .single_threaded = if (is_wasm) true else null,
        .strip = if (is_wasm) true else null,
    });
    c_kzg_mod.addImport("ckzg_c", ckzg_c.createModule());
    c_kzg_mod.addImport("blst_c", blst_c.createModule());
    if (target.result.cpu.arch != .wasm32) {
        c_kzg_mod.addAnonymousImport("trusted_setup.txt", .{ .root_source_file = b.path(kzg_setup_path) });
    }
    c_kzg_mod.addAnonymousImport("trusted_setup_bin", .{ .root_source_file = kzg_setup_binary });
    c_kzg_mod.linkLibrary(c_kzg_lib);
    c_kzg_mod.linkLibrary(blst_lib);
    c_kzg_mod.addIncludePath(b.path("packages/voltaire-zig/lib/c-kzg-4844/src"));
    c_kzg_mod.addIncludePath(b.path("packages/voltaire-zig/lib/c-kzg-4844/blst/bindings"));
    return c_kzg_mod;
}

fn addCryptoCImports(
    b: *std.Build,
    crypto_mod: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const bn254_c = b.addTranslateC(.{
        .root_source_file = b.path("packages/voltaire-zig/lib/bn254_wrapper.h"),
        .target = target,
        .optimize = optimize,
    });
    crypto_mod.addImport("bn254_c", bn254_c.createModule());

    if (target.result.cpu.arch != .wasm32) {
        const keccak_c = b.addTranslateC(.{
            .root_source_file = b.path("packages/voltaire-zig/lib/keccak_wrapper.h"),
            .target = target,
            .optimize = optimize,
        });
        crypto_mod.addImport("keccak_c", keccak_c.createModule());
    }
}

/// Links the system libraries that the Rust `crypto_wrappers` staticlib needs.
/// Rust std references `_Unwind_*` symbols (std::sys::personality::gcc) even
/// with panic=abort: on Linux glibc they live in libgcc_s, and on Windows GNU
/// they live in Zig's bundled libunwind alongside WaitOnAddress/WakeByAddress*
/// in api-ms-win-core-synch-l1-2-0.
fn linkRustCryptoDeps(mod: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    if (target.result.os.tag == .linux) {
        if (target.result.abi == .musl) {
            mod.linkSystemLibrary("unwind", .{});
        } else {
            mod.linkSystemLibrary("gcc_s", .{});
        }
    } else if (target.result.os.tag == .windows and target.result.abi != .msvc) {
        mod.linkSystemLibrary("unwind", .{});
        mod.linkSystemLibrary("api-ms-win-core-synch-l1-2-0", .{});
    }
}
