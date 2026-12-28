const std = @import("std");
const Io = std.Io;

/// Error set of `call` for a function that returns `Result`.
pub fn Error(comptime Result: type) type {
    return @typeInfo(Result).error_union.error_set || Io.Timeout.Error || Io.Cancelable || Io.ConcurrentError;
}

/// Run `function` in its own task and cancel it after `limit`.
///
/// Returns the value whenever `function` produced one, even if the time ran out
/// or the caller was canceled meanwhile, so the caller can release it. In the
/// second case, the next cancelation point of the caller reports the cancelation.
pub fn call(
    io: Io,
    limit: Io.Duration,
    function: anytype,
    args: std.meta.ArgsTuple(@TypeOf(function)),
) Error(ReturnType(@TypeOf(function)))!Payload(@TypeOf(function)) {
    const Runner = struct {
        fn run(done: *Io.Event, runner_io: Io, inner_args: @TypeOf(args)) ReturnType(@TypeOf(function)) {
            defer done.set(runner_io);
            return @call(.auto, function, inner_args);
        }
    };
    var done: Io.Event = .unset;
    var task = try io.concurrent(Runner.run, .{ &done, io, args });
    done.waitTimeout(io, .{ .duration = .{ .raw = limit, .clock = .awake } }) catch |err| {
        const value = task.cancel(io) catch return err;
        if (err == error.Canceled) io.recancel();
        return value;
    };
    return task.await(io);
}

fn ReturnType(comptime Function: type) type {
    return @typeInfo(Function).@"fn".return_type.?;
}

fn Payload(comptime Function: type) type {
    return @typeInfo(ReturnType(Function)).error_union.payload;
}

fn sleepThenReturn(io: Io, duration: Io.Duration) error{ Canceled, Failed }!u32 {
    try io.sleep(duration, .awake);
    return 7;
}

fn fail() error{Failed}!u32 {
    return error.Failed;
}

/// Finishes with a value although it is canceled.
fn ignoreCancel(io: Io) error{Failed}!u32 {
    io.sleep(.fromSeconds(60), .awake) catch {};
    return 7;
}

test "call returns the value, the error, or a timeout" {
    const io = std.testing.io;
    try std.testing.expectEqual(@as(u32, 7), try call(io, .fromSeconds(60), sleepThenReturn, .{ io, .zero }));
    try std.testing.expectError(error.Failed, call(io, .fromSeconds(60), fail, .{}));
    try std.testing.expectError(error.Timeout, call(io, .fromMilliseconds(5), sleepThenReturn, .{ io, .fromSeconds(60) }));
    try std.testing.expectEqual(@as(u32, 7), try call(io, .fromMilliseconds(5), ignoreCancel, .{io}));
}

fn callThenSleep(io: Io) !u32 {
    const value = try call(io, .fromSeconds(60), ignoreCancel, .{io});
    std.testing.expectError(error.Canceled, io.sleep(.fromSeconds(60), .awake)) catch return error.CancelationLost;
    return value;
}

test "canceling the caller keeps a finished value and the cancelation" {
    const io = std.testing.io;
    var task = try io.concurrent(callThenSleep, .{io});
    try io.sleep(.fromMilliseconds(20), .awake);
    try std.testing.expectEqual(@as(u32, 7), try task.cancel(io));

    var waiting = try io.concurrent(callSlowly, .{io});
    try io.sleep(.fromMilliseconds(20), .awake);
    try std.testing.expectError(error.Canceled, waiting.cancel(io));
}

fn callSlowly(io: Io) !u32 {
    return call(io, .fromSeconds(60), sleepThenReturn, .{ io, .fromSeconds(60) });
}
