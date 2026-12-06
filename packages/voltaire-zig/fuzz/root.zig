//! Test root for `zig build fuzz-oom`: the exhaustive OOM sweeps plus a
//! fixed-seed regression pass over every havoc-campaign target, so the
//! campaign invariants also run (leak-checked by `std.testing.allocator`)
//! in the `zig build fuzz` gate.

const std = @import("std");
const t = @import("targets.zig");

test {
    _ = @import("oom_fuzz.zig");
}

test "campaign targets: fixed-seed regression pass" {
    const ring = try std.testing.allocator.create(t.Ring);
    defer std.testing.allocator.destroy(ring);
    const buf = try std.testing.allocator.create([t.MAX_INPUT]u8);
    defer std.testing.allocator.destroy(buf);
    for (t.targets) |tg| {
        ring.count = 0;
        var prng = std.Random.DefaultPrng.init(0xF022_0001);
        var ok: usize = 0;
        for (0..150) |iter| {
            var ctx = t.Ctx{ .gpa = std.testing.allocator, .rng = prng.random(), .buf = buf, .ring = ring, .target = tg.name, .seed = 0xF022_0001, .thread = 0, .iter = iter };
            switch (try tg.run(&ctx)) {
                .ok => {
                    ok += 1;
                    if (iter % 4 == 0) ctx.retain();
                },
                .rejected => {},
            }
        }
        // Every target must accept some inputs, or its invariants never run.
        try std.testing.expect(ok > 0);
    }
}

test "havoc mutator stays in bounds" {
    var prng = std.Random.DefaultPrng.init(7);
    const rng = prng.random();
    var ring = t.Ring{};
    var buf: [t.MAX_INPUT]u8 = undefined;
    var len: usize = 0;
    for (0..20_000) |_| {
        len = t.havoc(rng, &buf, len, &ring);
        try std.testing.expect(len <= t.MAX_INPUT);
        if (len > 3000) len = 0;
    }
}
