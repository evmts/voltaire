//! Microarchitecture Cache-Pressure, Branch-Prediction & Constant-Time Regression Suite for Voltaire.
//!
//! Measures architectural bottlenecks directly on Apple Silicon (M3/arm64) and x86_64 (EPYC/Zen/Skylake):
//!   1. Compile-time hot-struct cache-line layout gates (64B x86 / 128B Apple Silicon).
//!   2. L1d -> L2 -> L3 working-set ladders (pointer chase, Keccak-256 buffer sweep, Hex decode).
//!   3. Predictable vs chaotic 50/50 branch-prediction pairs (RLP decode, Hex parse).
//!   4. Cryptographic constant-time side-channel branch-insensitivity invariant (`constant_time`).
//!   5. Hardware PMU counters (`perf_event_open(2)` on Linux, `getrusage` + `CNTVCT_EL0`/`RDTSC`).

const std = @import("std");
const builtin = @import("builtin");
const pmu = @import("pmu");
const primitives = @import("primitives");
const crypto = @import("crypto");

const Address = primitives.Address.Address;
const Hash = primitives.Hash.Hash;
const Hex = primitives.Hex;
const Rlp = primitives.Rlp;
const StorageKey = primitives.StorageKey;
const ct = crypto.constant_time;

pub const StructBudget = struct {
    name: []const u8,
    size_bytes: usize,
    alignment: usize,
    max_bytes: usize,
    cache_lines_64b: usize,
    cache_lines_128b: usize,
};

fn makeBudget(comptime name: []const u8, comptime T: type, comptime max_bytes: usize) StructBudget {
    const sz = @sizeOf(T);
    const al = @alignOf(T);
    if (sz > max_bytes) {
        @compileError(std.fmt.comptimePrint(
            "Voltaire hot struct {s} grew to {d} bytes (budget <= {d} bytes)",
            .{ name, sz, max_bytes },
        ));
    }
    return .{
        .name = name,
        .size_bytes = sz,
        .alignment = al,
        .max_bytes = max_bytes,
        .cache_lines_64b = (sz + 63) / 64,
        .cache_lines_128b = (sz + 127) / 128,
    };
}

pub const hot_struct_budgets = [_]StructBudget{
    makeBudget("primitives.Address", Address, 20),
    makeBudget("primitives.Hash", Hash, 32),
    makeBudget("primitives.StorageKey", StorageKey, 64),
    makeBudget("primitives.GasUsed", primitives.GasUsed, 16),
    makeBudget("primitives.Uint256", primitives.Uint(256, 4), 32),
    makeBudget("primitives.Rlp.Data", Rlp.Data, 32),
    makeBudget("primitives.AccountState", primitives.AccountState.AccountState, 128),
    makeBudget("primitives.BlockHeader", primitives.BlockHeader.BlockHeader, 768),
};

const CaseResult = struct {
    name: []const u8,
    category: []const u8,
    ops_per_iter: usize,
    iterations: usize,
    samples_ns: []u64,
    p50_ns: f64,
    mean_ns: f64,
    p95_ns: f64,
    ns_per_op: f64,
    pmu_sample: pmu.Sample,
    backend: []const u8,

    fn deinit(self: *const CaseResult, allocator: std.mem.Allocator) void {
        allocator.free(self.samples_ns);
    }
};

const DerivedPair = struct {
    name: []const u8,
    kind: []const u8,
    baseline_case: []const u8,
    stress_case: []const u8,
    ratio: f64,
    penalty_ns_per_op: f64,
    max_ratio_warn: f64,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn buildPointerChaseRing(allocator: std.mem.Allocator, count: usize) ![]u32 {
    const ring = try allocator.alloc(u32, count);
    const perm = try allocator.alloc(u32, count);
    defer allocator.free(perm);
    for (perm, 0..) |*p, i| p.* = @intCast(i);
    var rng: u64 = 0x517cc1b727220a95 ^ @as(u64, count);
    var i: usize = count - 1;
    while (i > 0) : (i -= 1) {
        const j: usize = @intCast(splitmix64(&rng) % (i + 1));
        std.mem.swap(u32, &perm[i], &perm[j]);
    }
    for (0..count) |k| {
        ring[perm[k]] = perm[(k + 1) % count];
    }
    return ring;
}

fn measureCase(
    allocator: std.mem.Allocator,
    io: std.Io,
    col: *pmu.Collector,
    name: []const u8,
    category: []const u8,
    ops_per_iter: usize,
    warmup: usize,
    iterations: usize,
    ctx: anytype,
    comptime hotLoop: fn (@TypeOf(ctx)) anyerror!u64,
) !CaseResult {
    for (0..warmup) |_| {
        var sink = try hotLoop(ctx);
        std.mem.doNotOptimizeAway(&sink);
    }
    const samples = try allocator.alloc(u64, iterations);
    errdefer allocator.free(samples);

    var sum_ns: f64 = 0;
    var pmu_mid = pmu.Sample{};
    for (0..iterations) |idx| {
        col.start();
        const start_ts = std.Io.Timestamp.now(io, .awake);
        var sink = try hotLoop(ctx);
        const dt = start_ts.durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds;
        const ps = col.stop();
        std.mem.doNotOptimizeAway(&sink);
        const ns: u64 = @intCast(@max(dt, 1));
        samples[idx] = ns;
        sum_ns += @floatFromInt(ns);
        if (idx == iterations / 2) pmu_mid = ps;
    }

    const sorted = try allocator.dupe(u64, samples);
    defer allocator.free(sorted);
    std.mem.sort(u64, sorted, {}, std.sort.asc(u64));
    const p50_ns: f64 = @floatFromInt(sorted[sorted.len / 2]);
    const p95_ns: f64 = @floatFromInt(sorted[@min(sorted.len - 1, (sorted.len * 95) / 100)]);
    const mean_ns = sum_ns / @as(f64, @floatFromInt(iterations));
    const ns_per_op = p50_ns / @as(f64, @floatFromInt(ops_per_iter));

    return .{
        .name = name,
        .category = category,
        .ops_per_iter = ops_per_iter,
        .iterations = iterations,
        .samples_ns = samples,
        .p50_ns = p50_ns,
        .mean_ns = mean_ns,
        .p95_ns = p95_ns,
        .ns_per_op = ns_per_op,
        .pmu_sample = pmu_mid,
        .backend = col.backend.name(),
    };
}

fn findCase(results: []const CaseResult, name: []const u8) ?CaseResult {
    for (results) |r| {
        if (std.mem.eql(u8, r.name, name)) return r;
    }
    return null;
}

fn writeJsonReport(
    _: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    results: []const CaseResult,
    pairs: []const DerivedPair,
) !void {
    if (std.fs.path.dirname(path)) |dir| {
        std.Io.Dir.cwd().createDirPath(io, dir) catch {};
    }
    const file = try std.Io.Dir.cwd().createFile(io, path, .{ .truncate = true });
    defer file.close(io);
    var out_buf: [32768]u8 = undefined;
    var fw = file.writer(io, &out_buf);
    const w = &fw.interface;

    try w.print(
        "{{\n  \"schema\": \"voltaire-microarch.v1\",\n  \"arch\": \"{s}\",\n  \"os\": \"{s}\",\n  \"optimize\": \"{s}\",\n  \"zig_version\": \"{s}\",\n  \"struct_layouts\": [\n",
        .{ @tagName(builtin.cpu.arch), @tagName(builtin.os.tag), @tagName(builtin.mode), builtin.zig_version_string },
    );
    for (hot_struct_budgets, 0..) |sb, idx| {
        const comma = if (idx + 1 < hot_struct_budgets.len) "," else "";
        try w.print(
            "    {{\"name\": \"{s}\", \"size_bytes\": {d}, \"alignment\": {d}, \"max_bytes\": {d}, \"cache_lines_64b\": {d}, \"cache_lines_128b\": {d}}}{s}\n",
            .{ sb.name, sb.size_bytes, sb.alignment, sb.max_bytes, sb.cache_lines_64b, sb.cache_lines_128b, comma },
        );
    }
    try w.writeAll("  ],\n  \"derived_pairs\": [\n");
    for (pairs, 0..) |dp, idx| {
        const comma = if (idx + 1 < pairs.len) "," else "";
        try w.print(
            "    {{\"name\": \"{s}\", \"kind\": \"{s}\", \"baseline_case\": \"{s}\", \"stress_case\": \"{s}\", \"ratio\": {d:.4}, \"penalty_ns_per_op\": {d:.4}, \"max_ratio_warn\": {d:.2}}}{s}\n",
            .{ dp.name, dp.kind, dp.baseline_case, dp.stress_case, dp.ratio, dp.penalty_ns_per_op, dp.max_ratio_warn, comma },
        );
    }
    try w.writeAll("  ],\n  \"benchmarks\": [\n");
    for (results, 0..) |r, idx| {
        const comma = if (idx + 1 < results.len) "," else "";
        try w.print(
            "    {{\n      \"name\": \"{s}\",\n      \"category\": \"{s}\",\n      \"ops_per_iter\": {d},\n      \"iterations\": {d},\n      \"p50_ns\": {d:.2},\n      \"mean_ns\": {d:.2},\n      \"p95_ns\": {d:.2},\n      \"ns_per_op\": {d:.4},\n      \"pmu_backend\": \"{s}\",\n      \"samples_ns\": [",
            .{ r.name, r.category, r.ops_per_iter, r.iterations, r.p50_ns, r.mean_ns, r.p95_ns, r.ns_per_op, r.backend },
        );
        for (r.samples_ns, 0..) |s, si| {
            if (si > 0) try w.writeAll(", ");
            try w.print("{d}", .{s});
        }
        try w.print(
            "],\n      \"pmu\": {{\"hw_ticks\": {d}, \"minor_faults\": {d}, \"major_faults\": {d}, \"voluntary_csw\": {d}, \"involuntary_csw\": {d}}}\n    }}{s}\n",
            .{ r.pmu_sample.hw_ticks, r.pmu_sample.minor_faults, r.pmu_sample.major_faults, r.pmu_sample.voluntary_csw, r.pmu_sample.involuntary_csw, comma },
        );
    }
    try w.writeAll("  ]\n}\n");
    try w.flush();
}

fn run(io: std.Io, process_args: std.process.Args) !void {
    const allocator = std.heap.smp_allocator;
    const args = try process_args.toSlice(allocator);
    defer allocator.free(args);

    var iterations: usize = 15;
    var warmup: usize = 3;
    var filter: ?[]const u8 = null;
    var json_out: ?[]const u8 = null;
    var check_invariants = false;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.startsWith(u8, a, "--iterations=")) {
            iterations = try std.fmt.parseInt(usize, a["--iterations=".len..], 10);
        } else if (std.mem.startsWith(u8, a, "--warmup=")) {
            warmup = try std.fmt.parseInt(usize, a["--warmup=".len..], 10);
        } else if (std.mem.startsWith(u8, a, "--filter=")) {
            filter = a["--filter=".len..];
        } else if (std.mem.startsWith(u8, a, "--json=")) {
            json_out = a["--json=".len..];
        } else if (std.mem.eql(u8, a, "--json") and i + 1 < args.len) {
            i += 1;
            json_out = args[i];
        } else if (std.mem.eql(u8, a, "--check-invariants")) {
            check_invariants = true;
        }
    }

    var col = pmu.Collector.init();
    defer col.deinit();

    var results: std.ArrayList(CaseResult) = .empty;
    defer {
        for (results.items) |*r| r.deinit(allocator);
        results.deinit(allocator);
    }

    // 1. Hardware L1 -> L2 -> L3 pointer-chase ladder
    const chase_tiers = [_]struct { name: []const u8, bytes: usize }{
        .{ .name = "cache/pointer_chase_16kb", .bytes = 16 * 1024 },
        .{ .name = "cache/pointer_chase_256kb", .bytes = 256 * 1024 },
        .{ .name = "cache/pointer_chase_4mb", .bytes = 4 * 1024 * 1024 },
    };
    for (chase_tiers) |tier| {
        if (filter) |flt| if (std.mem.indexOf(u8, tier.name, flt) == null) continue;
        const ring = try buildPointerChaseRing(allocator, tier.bytes / @sizeOf(u32));
        defer allocator.free(ring);
        const Ctx = struct { ring: []const u32, steps: usize };
        const steps: usize = 65_536;
        try results.append(allocator, try measureCase(
            allocator,
            io,
            &col,
            tier.name,
            "cache_ladder",
            steps,
            warmup,
            iterations,
            Ctx{ .ring = ring, .steps = steps },
            struct {
                fn loop(c: Ctx) !u64 {
                    var idx: u32 = 0;
                    for (0..c.steps) |_| idx = c.ring[idx];
                    return idx;
                }
            }.loop,
        ));
    }

    // 2. Keccak-256 random 64-byte slot hashing over L1 / L2 / L3 working sets
    const keccak_tiers = [_]struct { name: []const u8, items: usize }{
        .{ .name = "cache/keccak_slots_l1_64", .items = 64 },
        .{ .name = "cache/keccak_slots_l2_4096", .items = 4096 },
        .{ .name = "cache/keccak_slots_l3_65536", .items = 65536 },
    };
    for (keccak_tiers) |tier| {
        if (filter) |flt| if (std.mem.indexOf(u8, tier.name, flt) == null) continue;
        const buf = try allocator.alloc([64]u8, tier.items);
        defer allocator.free(buf);
        var rng: u64 = 0xabcdef1234567890 ^ @as(u64, tier.items);
        for (buf) |*slot| {
            for (slot) |*b| b.* = @truncate(splitmix64(&rng));
        }
        const Ctx = struct { buf: []const [64]u8, mask: usize, ops: usize };
        const ops: usize = 4096;
        try results.append(allocator, try measureCase(
            allocator,
            io,
            &col,
            tier.name,
            "cache_ladder",
            ops,
            warmup,
            iterations,
            Ctx{ .buf = buf, .mask = tier.items - 1, .ops = ops },
            struct {
                fn loop(c: Ctx) !u64 {
                    var acc: u64 = 0x1337;
                    var out: [32]u8 = undefined;
                    for (0..c.ops) |k| {
                        const idx = @as(usize, @truncate((acc ^ (k *% 0x9e3779b97f4a7c15)) & c.mask));
                        crypto.Keccak256_Accel.Keccak256_Accel.hash(&c.buf[idx], &out);
                        acc +%= std.mem.readInt(u64, out[0..8], .little);
                    }
                    return acc;
                }
            }.loop,
        ));
    }

    // 3. Branch prediction: RLP decode predictable vs chaotic 50/50 payload types
    inline for (.{ .{ "branch/rlp_decode_predictable", false }, .{ "branch/rlp_decode_chaotic", true } }) |entry| {
        const name = entry[0];
        const chaotic = entry[1];
        const skip = if (filter) |flt| std.mem.indexOf(u8, name, flt) == null else false;
        if (!skip) {
            // Two canonical RLP payloads: 1-byte scalar vs short list of two short strings
            const p_scalar = [_]u8{0x42};
            const p_list = [_]u8{ 0xc8, 0x83, 'c', 'a', 't', 0x83, 'd', 'o', 'g' };
            const n: usize = 2048;
            const flags = try allocator.alloc(bool, n);
            defer allocator.free(flags);
            var rng: u64 = 0xdeadbeef01234567;
            for (flags, 0..) |*f, idx| {
                f.* = if (chaotic) (splitmix64(&rng) & 1) == 1 else (idx < n / 2);
            }
            const Ctx = struct { allocator: std.mem.Allocator, flags: []const bool, p_scalar: []const u8, p_list: []const u8 };
            try results.append(allocator, try measureCase(
                allocator,
                io,
                &col,
                name,
                "branch_prediction",
                n,
                warmup,
                iterations,
                Ctx{ .allocator = allocator, .flags = flags, .p_scalar = &p_scalar, .p_list = &p_list },
                struct {
                    fn loop(c: Ctx) !u64 {
                        var acc: u64 = 0;
                        for (c.flags) |is_list| {
                            const dec = try Rlp.decode(c.allocator, if (is_list) c.p_list else c.p_scalar, false);
                            defer dec.data.deinit(c.allocator);
                            switch (dec.data) {
                                .String => |s| acc +%= s.len + 1,
                                .List => |items| acc +%= items.len * 3,
                            }
                        }
                        return acc;
                    }
                }.loop,
            ));
        }
    }

    // 4. Branch prediction: Hex.hexToBytesFixed predictable lowercase vs chaotic mixed-case
    inline for (.{ .{ "branch/hex_parse_predictable", false }, .{ "branch/hex_parse_chaotic", true } }) |entry| {
        const name = entry[0];
        const chaotic = entry[1];
        const skip = if (filter) |flt| std.mem.indexOf(u8, name, flt) == null else false;
        if (!skip) {
            const hex_lo = "0x0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
            const hex_hi = "0x0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF";
            const n: usize = 8192;
            const inputs = try allocator.alloc([]const u8, n);
            defer allocator.free(inputs);
            var rng: u64 = 0xfeedface99887766;
            for (inputs, 0..) |*inp, idx| {
                const hi = if (chaotic) (splitmix64(&rng) & 1) == 1 else (idx < n / 2);
                inp.* = if (hi) hex_hi else hex_lo;
            }
            const Ctx = struct { inputs: []const []const u8 };
            try results.append(allocator, try measureCase(
                allocator,
                io,
                &col,
                name,
                "branch_prediction",
                n,
                warmup,
                iterations,
                Ctx{ .inputs = inputs },
                struct {
                    fn loop(c: Ctx) !u64 {
                        var acc: u64 = 0;
                        for (c.inputs) |h| {
                            const out = try Hex.hexToBytesFixed(32, h);
                            acc +%= out[31];
                        }
                        return acc;
                    }
                }.loop,
            ));
        }
    }

    // 5. Cryptographic Constant-Time Side-Channel Invariant (early-mismatch vs late-mismatch)
    inline for (.{ .{ "branch/ct_eq_early_mismatch", false }, .{ "branch/ct_eq_chaotic_mismatch", true } }) |entry| {
        const name = entry[0];
        const chaotic = entry[1];
        const skip = if (filter) |flt| std.mem.indexOf(u8, name, flt) == null else false;
        if (!skip) {
            const n: usize = 16_384;
            const a_arr = try allocator.alloc([32]u8, n);
            defer allocator.free(a_arr);
            const b_arr = try allocator.alloc([32]u8, n);
            defer allocator.free(b_arr);
            var rng: u64 = 0x7777666655554444;
            for (0..n) |idx| {
                @memset(&a_arr[idx], 0xaa);
                @memset(&b_arr[idx], 0xaa);
                if (chaotic) {
                    const pos: usize = @intCast(splitmix64(&rng) & 31);
                    if ((splitmix64(&rng) & 1) == 1) b_arr[idx][pos] ^= 0x01;
                } else {
                    if (idx < n / 2) b_arr[idx][0] ^= 0x01;
                }
            }
            const Ctx = struct { a: []const [32]u8, b: []const [32]u8 };
            try results.append(allocator, try measureCase(
                allocator,
                io,
                &col,
                name,
                "constant_time",
                n,
                warmup,
                iterations,
                Ctx{ .a = a_arr, .b = b_arr },
                struct {
                    fn loop(c: Ctx) !u64 {
                        var acc: u64 = 0;
                        for (c.a, c.b) |lhs, rhs| {
                            acc +%= @intFromBool(ct.constantTimeEqBytes(&lhs, &rhs));
                        }
                        return acc;
                    }
                }.loop,
            ));
        }
    }

    // 6. Cryptographic Constant-Time u256 LTE Invariant (predictable vs chaotic)
    inline for (.{ .{ "branch/ct_u256_lte_predictable", false }, .{ "branch/ct_u256_lte_chaotic", true } }) |entry| {
        const name = entry[0];
        const chaotic = entry[1];
        const skip = if (filter) |flt| std.mem.indexOf(u8, name, flt) == null else false;
        if (!skip) {
            const n: usize = 16_384;
            const a_arr = try allocator.alloc(u256, n);
            defer allocator.free(a_arr);
            const b_arr = try allocator.alloc(u256, n);
            defer allocator.free(b_arr);
            var rng: u64 = 0x123456789abcdef0;
            for (0..n) |idx| {
                const hi: u256 = splitmix64(&rng);
                const lo: u256 = splitmix64(&rng);
                const val: u256 = (hi << 128) | lo;
                a_arr[idx] = val;
                if (chaotic) {
                    b_arr[idx] = if ((splitmix64(&rng) & 1) == 1) val +% 1 else val -% 1;
                } else {
                    b_arr[idx] = if (idx < n / 2) val +% 1 else val -% 1;
                }
            }
            const Ctx = struct { a: []const u256, b: []const u256 };
            try results.append(allocator, try measureCase(
                allocator,
                io,
                &col,
                name,
                "constant_time",
                n,
                warmup,
                iterations,
                Ctx{ .a = a_arr, .b = b_arr },
                struct {
                    fn loop(c: Ctx) !u64 {
                        var acc: u64 = 0;
                        for (c.a, c.b) |lhs, rhs| {
                            acc +%= ct.constantTimeLteU256(lhs, rhs);
                        }
                        return acc;
                    }
                }.loop,
            ));
        }
    }

    const pair_specs = [_]struct { name: []const u8, kind: []const u8, base: []const u8, stress: []const u8, warn: f64 }{
        .{ .name = "knee/pointer_chase_4mb_vs_16kb", .kind = "cache_knee", .base = "cache/pointer_chase_16kb", .stress = "cache/pointer_chase_4mb", .warn = 15.0 },
        .{ .name = "knee/keccak_l3_vs_l1", .kind = "cache_knee", .base = "cache/keccak_slots_l1_64", .stress = "cache/keccak_slots_l3_65536", .warn = 4.0 },
        .{ .name = "penalty/rlp_decode_branch", .kind = "branch_penalty", .base = "branch/rlp_decode_predictable", .stress = "branch/rlp_decode_chaotic", .warn = 4.0 },
        .{ .name = "penalty/hex_parse_branch", .kind = "branch_penalty", .base = "branch/hex_parse_predictable", .stress = "branch/hex_parse_chaotic", .warn = 3.0 },
        .{ .name = "invariant/constant_time_eq", .kind = "side_channel", .base = "branch/ct_eq_early_mismatch", .stress = "branch/ct_eq_chaotic_mismatch", .warn = 1.25 },
        .{ .name = "invariant/constant_time_u256_lte", .kind = "side_channel", .base = "branch/ct_u256_lte_predictable", .stress = "branch/ct_u256_lte_chaotic", .warn = 1.25 },
    };
    var pairs: std.ArrayList(DerivedPair) = .empty;
    defer pairs.deinit(allocator);
    var invariant_failures: usize = 0;
    for (pair_specs) |ps| {
        const b = findCase(results.items, ps.base) orelse continue;
        const s = findCase(results.items, ps.stress) orelse continue;
        const ratio = if (b.ns_per_op > 0) s.ns_per_op / b.ns_per_op else 0;
        const min_ratio = if (ps.warn > 0) 1.0 / ps.warn else 0;
        if (check_invariants and std.mem.eql(u8, ps.kind, "side_channel") and (ratio > ps.warn or ratio < min_ratio)) {
            invariant_failures += 1;
        }
        try pairs.append(allocator, .{
            .name = ps.name,
            .kind = ps.kind,
            .baseline_case = ps.base,
            .stress_case = ps.stress,
            .ratio = ratio,
            .penalty_ns_per_op = s.ns_per_op - b.ns_per_op,
            .max_ratio_warn = ps.warn,
        });
    }

    var out_buf: [16384]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;
    try w.print("\n=== Voltaire Microarchitecture Suite ({s}-{s}, {s}, zig {s}, pmu={s}) ===\n", .{
        @tagName(builtin.cpu.arch),
        @tagName(builtin.os.tag),
        @tagName(builtin.mode),
        builtin.zig_version_string,
        col.backend.name(),
    });
    for (hot_struct_budgets) |sb| {
        try w.print("  {s:<24} size={d:>3}B align={d:>2}B budget<={d:>3}B ({d}x64B)\n", .{
            sb.name, sb.size_bytes, sb.alignment, sb.max_bytes, sb.cache_lines_64b,
        });
    }
    try w.writeAll("\n| Microarch Probe | p50 (us) | p95 (us) | ns/op |\n|---|---:|---:|---:|\n");
    for (results.items) |r| {
        try w.print("| {s} | {d:.2} | {d:.2} | {d:.2} |\n", .{ r.name, r.p50_ns / 1000.0, r.p95_ns / 1000.0, r.ns_per_op });
    }
    try w.writeAll("\n| Derived Metric | Kind | Ratio | Delta ns/op | Status |\n|---|---|---:|---:|---|\n");
    for (pairs.items) |dp| {
        const sign = if (dp.penalty_ns_per_op >= 0) "+" else "";
        const is_side_channel = std.mem.eql(u8, dp.kind, "side_channel");
        const out_of_bounds = dp.ratio > dp.max_ratio_warn or (is_side_channel and dp.max_ratio_warn > 0 and dp.ratio < (1.0 / dp.max_ratio_warn));
        const status = if (out_of_bounds) "WARN" else "OK";
        try w.print("| {s} | {s} | {d:.2}x | {s}{d:.2} | {s} |\n", .{
            dp.name, dp.kind, dp.ratio, sign, dp.penalty_ns_per_op, status,
        });
    }
    try w.flush();

    if (json_out) |p| {
        try writeJsonReport(allocator, io, p, results.items, pairs.items);
    }
    if (invariant_failures > 0) return error.ConstantTimeInvariantViolated;
}

pub fn main(init: std.process.Init) void {
    run(init.io, init.minimal.args) catch |err| {
        var buf: [512]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buf);
        stderr.interface.print("voltaire-microarch-bench: {s}\n", .{@errorName(err)}) catch std.process.exit(2);
        stderr.interface.flush() catch std.process.exit(2);
        std.process.exit(1);
    };
}

test "voltaire microarch: hot struct cache-line budgets hold" {
    for (hot_struct_budgets) |sb| {
        try std.testing.expect(sb.size_bytes > 0);
        try std.testing.expect(sb.size_bytes <= sb.max_bytes);
    }
}

test "voltaire microarch: pointer chase ring is single cycle without leaks" {
    const allocator = std.testing.allocator;
    const n: usize = 256;
    const ring = try buildPointerChaseRing(allocator, n);
    defer allocator.free(ring);
    const seen = try allocator.alloc(bool, n);
    defer allocator.free(seen);
    @memset(seen, false);
    var idx: u32 = 0;
    for (0..n) |_| {
        try std.testing.expect(!seen[idx]);
        seen[idx] = true;
        idx = ring[idx];
    }
    try std.testing.expectEqual(@as(u32, 0), idx);
}

test "voltaire microarch: constant_time equality agrees on equal and mismatching buffers" {
    const a: [32]u8 = @splat(0xaa);
    var b = a;
    try std.testing.expect(ct.constantTimeEqBytes(&a, &b));
    b[31] ^= 1;
    try std.testing.expect(!ct.constantTimeEqBytes(&a, &b));
}
