//! Multi-threaded, seeded, leak-checked havoc fuzz campaign over Voltaire's
//! RLP, ABI, Keccak, secp256k1, BN254, BLS12-381, SSZ, Hex, transaction,
//! access-list, trie, EIP-712, MODEXP and hash-precompile code.
//!
//!   zig build fuzz-campaign -Doptimize=ReleaseSafe -- --threads 4 --iters 20000 --seed 1
//!   zig build fuzz-campaign -- --target rlp --seconds 30
//!
//! Each worker owns a PRNG stream (seed XOR thread id), a corpus ring per
//! target, and a fresh `std.heap.DebugAllocator` per iteration: any leak or
//! double free fails the run and prints the reproducing input. With `--iters`
//! the per-target counts are a pure function of (seed, threads, iters).
//! `--seconds` bounds wall time instead (counts then depend on speed).
//!
//! Output (stdout, machine-readable):
//!   target <name> <iterations> <ok> <rejected>
//!   total <iterations> <ok> <rejected>
//!   threads <n> / seed <s> / iters_per_thread <n> / wall_ms <ms> / failures <n> / leaks <n>
//! Exit status is non-zero on any invariant violation, error, or leak; a
//! crash prints target, seed, thread, iteration and input hex first.

const std = @import("std");
const t = @import("targets.zig");

pub const std_options: std.Options = .{ .log_level = .err };

pub const panic = std.debug.FullPanic(campaignPanic);

fn campaignPanic(msg: []const u8, first_trace_addr: ?usize) noreturn {
    if (t.current) |ctx| {
        std.debug.print("\n[CRASH] target={s} thread={d} seed={d} iter={d}: {s}\n", .{ ctx.target, ctx.thread, ctx.seed, ctx.iter, msg });
        t.dumpHex(ctx.input());
    }
    std.debug.defaultPanic(msg, first_trace_addr);
}

const N = t.targets.len;

const Stats = struct {
    iterations: [N]u64 = @splat(0),
    ok: [N]u64 = @splat(0),
    rejected: [N]u64 = @splat(0),
    failures: u64 = 0,
    leaks: u64 = 0,
};

const Config = struct {
    thread: usize,
    seed: u64,
    iters: u64,
    deadline_ns: ?i96,
    filter: ?[]const u8,
    io: std.Io,
    stop: *std.atomic.Value(bool),
    stats: *Stats,
};

fn nowNs(io: std.Io) i96 {
    return std.Io.Timestamp.now(io, .awake).nanoseconds;
}

fn worker(cfg: Config) void {
    var prng = std.Random.DefaultPrng.init(cfg.seed ^ (@as(u64, cfg.thread) *% 0x9e3779b97f4a7c15));
    const rng = prng.random();
    const rings = std.heap.page_allocator.alloc(t.Ring, N) catch {
        cfg.stats.failures += 1;
        cfg.stop.store(true, .release);
        return;
    };
    defer std.heap.page_allocator.free(rings);
    for (rings) |*r| r.count = 0;
    const buf = std.heap.page_allocator.create([t.MAX_INPUT]u8) catch {
        cfg.stats.failures += 1;
        return;
    };
    defer std.heap.page_allocator.destroy(buf);

    var active: [N]usize = undefined;
    var n_active: usize = 0;
    var total_weight: u32 = 0;
    for (t.targets, 0..) |tg, i| {
        if (cfg.filter) |f| if (std.mem.indexOf(u8, tg.name, f) == null) continue;
        active[n_active] = i;
        n_active += 1;
        total_weight += tg.weight;
    }
    if (n_active == 0) return;

    var iter: u64 = 0;
    while (!cfg.stop.load(.acquire)) : (iter += 1) {
        if (cfg.iters > 0 and iter >= cfg.iters) break;
        if (cfg.deadline_ns) |d| if (iter & 0x1f == 0 and nowNs(cfg.io) >= d) break;
        var pick = rng.uintLessThan(u32, total_weight);
        var idx = active[0];
        for (active[0..n_active]) |i| {
            if (pick < t.targets[i].weight) {
                idx = i;
                break;
            }
            pick -= t.targets[i].weight;
        }
        if (!runOne(cfg, rng, buf, &rings[idx], idx, iter)) {
            cfg.stop.store(true, .release);
            return;
        }
    }
}

/// One iteration under a fresh leak-checking allocator. Returns false on
/// any failure (already reported).
fn runOne(cfg: Config, rng: std.Random, buf: *[t.MAX_INPUT]u8, ring: *t.Ring, idx: usize, iter: u64) bool {
    var gpa: std.heap.DebugAllocator(.{ .thread_safe = false }) = .init;
    var ctx = t.Ctx{ .gpa = gpa.allocator(), .rng = rng, .buf = buf, .ring = ring, .target = t.targets[idx].name, .seed = cfg.seed, .thread = cfg.thread, .iter = iter };
    t.current = &ctx;
    defer t.current = null;
    const outcome = t.targets[idx].run(&ctx);
    const leaked = gpa.deinit() == .leak;
    cfg.stats.iterations[idx] += 1;
    if (leaked) {
        cfg.stats.leaks += 1;
        _ = ctx.fail("memory leak", .{}) catch {};
        return false;
    }
    const o = outcome catch |err| {
        cfg.stats.failures += 1;
        if (err != error.InvariantViolation) _ = ctx.fail("unexpected error {s}", .{@errorName(err)}) catch {};
        return false;
    };
    switch (o) {
        .ok => {
            cfg.stats.ok[idx] += 1;
            if (rng.uintLessThan(u8, 8) == 0) ctx.retain();
        },
        .rejected => cfg.stats.rejected[idx] += 1,
    }
    return true;
}

const Args = struct {
    threads: usize = 1,
    iters: u64 = 0,
    seconds: u64 = 0,
    seed: u64 = 1,
    filter: ?[]const u8 = null,
};

fn parseArgs(argv: []const [:0]const u8) !Args {
    var args = Args{};
    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const arg: []const u8 = argv[i];
        const eq = std.mem.indexOfScalar(u8, arg, '=');
        const name = if (eq) |e| arg[0..e] else arg;
        if (std.mem.eql(u8, name, "--help") or std.mem.eql(u8, name, "-h")) return error.Help;
        const value: []const u8 = if (eq) |e| arg[e + 1 ..] else blk: {
            i += 1;
            if (i >= argv.len) return error.MissingValue;
            break :blk argv[i];
        };
        if (std.mem.eql(u8, name, "--threads")) {
            args.threads = @max(1, try std.fmt.parseInt(usize, value, 10));
        } else if (std.mem.eql(u8, name, "--iters")) {
            args.iters = try std.fmt.parseInt(u64, value, 10);
        } else if (std.mem.eql(u8, name, "--seconds")) {
            args.seconds = try std.fmt.parseInt(u64, value, 10);
        } else if (std.mem.eql(u8, name, "--seed")) {
            args.seed = try std.fmt.parseInt(u64, value, 10);
        } else if (std.mem.eql(u8, name, "--target")) {
            args.filter = value;
        } else return error.UnknownArgument;
    }
    if (args.iters == 0 and args.seconds == 0) args.iters = 2000;
    return args;
}

fn usage() void {
    std.debug.print(
        \\voltaire fuzz-campaign [--threads N] [--iters M] [--seed S] [--target substr] [--seconds T]
        \\  --iters    iterations per thread (deterministic counts); default 2000 when --seconds is absent
        \\  --seconds  wall-clock bound (stops at whichever of iters/seconds comes first)
        \\targets:
        \\
    , .{});
    for (t.targets) |tg| std.debug.print("  {s} (weight {d})\n", .{ tg.name, tg.weight });
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    const args = parseArgs(argv) catch |err| {
        usage();
        if (err == error.Help) return;
        std.debug.print("error: {s}\n", .{@errorName(err)});
        std.process.exit(2);
    };

    const start = nowNs(io);
    const deadline: ?i96 = if (args.seconds > 0) start + @as(i96, args.seconds) * std.time.ns_per_s else null;
    var stop = std.atomic.Value(bool).init(false);
    const stats = try init.gpa.alloc(Stats, args.threads);
    defer init.gpa.free(stats);
    for (stats) |*s| s.* = .{};
    const handles = try init.gpa.alloc(std.Thread, args.threads);
    defer init.gpa.free(handles);
    for (handles, 0..) |*h, tid| {
        h.* = try std.Thread.spawn(.{ .stack_size = 16 * 1024 * 1024 }, worker, .{Config{
            .thread = tid,
            .seed = args.seed,
            .iters = args.iters,
            .deadline_ns = deadline,
            .filter = args.filter,
            .io = io,
            .stop = &stop,
            .stats = &stats[tid],
        }});
    }
    for (handles) |h| h.join();
    const wall_ms: u64 = @intCast(@divTrunc(nowNs(io) - start, std.time.ns_per_ms));

    var total = Stats{};
    for (stats) |s| {
        for (0..N) |i| {
            total.iterations[i] += s.iterations[i];
            total.ok[i] += s.ok[i];
            total.rejected[i] += s.rejected[i];
        }
        total.failures += s.failures;
        total.leaks += s.leaks;
    }
    var out_buf: [8192]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &out_buf);
    const out = &w.interface;
    var sum = [3]u64{ 0, 0, 0 };
    try out.print("# target name iterations ok rejected\n", .{});
    for (t.targets, 0..) |tg, i| {
        if (total.iterations[i] == 0 and args.filter != null) continue;
        try out.print("target {s} {d} {d} {d}\n", .{ tg.name, total.iterations[i], total.ok[i], total.rejected[i] });
        sum[0] += total.iterations[i];
        sum[1] += total.ok[i];
        sum[2] += total.rejected[i];
    }
    try out.print("total {d} {d} {d}\nthreads {d}\nseed {d}\niters_per_thread {d}\nwall_ms {d}\nfailures {d}\nleaks {d}\n", .{
        sum[0], sum[1], sum[2], args.threads, args.seed, args.iters, wall_ms, total.failures, total.leaks,
    });
    try out.flush();
    if (total.failures > 0 or total.leaks > 0) std.process.exit(1);
}
