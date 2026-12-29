//! WebSocket framing for the client side of a connection (RFC 6455 section 5).

const std = @import("std");
const Allocator = std.mem.Allocator;
const Reader = std.Io.Reader;
const Writer = std.Io.Writer;
const wire = std.http.Server.WebSocket;

pub const Opcode = wire.Opcode;

const max_control_payload = 125;

/// The claimed length of a frame is not trusted: memory grows as data arrives.
const read_step = 64 * 1024;

/// Larger buffers are freed after the message is read.
const max_retained_capacity = 1024 * 1024;

/// Write one unfragmented frame. Clients must mask every frame with a fresh
/// random key. Does not flush.
pub fn write(writer: *Writer, opcode: Opcode, payload: []const u8, mask: [4]u8) Writer.Error!void {
    try writer.writeByte(@bitCast(wire.Header0{ .opcode = opcode, .fin = true }));
    switch (payload.len) {
        0...125 => |len| try writer.writeByte(@bitCast(wire.Header1{
            .payload_len = @fromBackingInt(@intCast(len)),
            .mask = true,
        })),
        126...0xffff => |len| {
            try writer.writeByte(@bitCast(wire.Header1{ .payload_len = .len16, .mask = true }));
            try writer.writeInt(u16, @intCast(len), .big);
        },
        else => |len| {
            try writer.writeByte(@bitCast(wire.Header1{ .payload_len = .len64, .mask = true }));
            try writer.writeInt(u64, len, .big);
        },
    }
    try writer.writeAll(&mask);
    var offset: usize = 0;
    while (offset < payload.len) {
        var chunk: [1024]u8 = undefined;
        const len = @min(chunk.len, payload.len - offset);
        for (chunk[0..len], payload[offset..][0..len], offset..) |*masked, byte, index| {
            masked.* = byte ^ mask[index % 4];
        }
        try writer.writeAll(chunk[0..len]);
        offset += len;
    }
}

pub const Message = struct {
    /// `text`, `binary`, `ping`, `pong` or `connection_close`.
    opcode: Opcode,
    /// Points into the `MessageReader` until the next read.
    payload: []const u8,
};

pub const ReadError = Reader.Error || Allocator.Error || error{
    /// The server broke the protocol.
    ProtocolViolation,
    MessageTooLarge,
};

/// Reads messages and joins fragments. Control frames can arrive between the
/// fragments of a message; they are returned as soon as they arrive.
pub const MessageReader = struct {
    message: std.ArrayList(u8) = .empty,
    /// Opcode of the fragmented message being received.
    fragmented: ?Opcode = null,
    control: [max_control_payload]u8 = undefined,
    max_message_size: usize,
    returned: bool = false,

    pub fn deinit(self: *MessageReader, gpa: Allocator) void {
        self.message.deinit(gpa);
    }

    pub fn next(self: *MessageReader, gpa: Allocator, reader: *Reader) ReadError!Message {
        if (self.returned) {
            if (self.message.capacity > max_retained_capacity) {
                self.message.clearAndFree(gpa);
            } else {
                self.message.clearRetainingCapacity();
            }
            self.returned = false;
        }
        while (true) {
            const bytes = try reader.takeArray(2);
            const header0: wire.Header0 = @bitCast(bytes[0]);
            const header1: wire.Header1 = @bitCast(bytes[1]);
            if (header0.rsv1 != 0 or header0.rsv2 != 0 or header0.rsv3 != 0 or header1.mask) {
                return error.ProtocolViolation;
            }
            const len: u64 = switch (header1.payload_len) {
                .len16 => try reader.takeInt(u16, .big),
                .len64 => try reader.takeInt(u64, .big),
                else => |short| @backingInt(short),
            };
            switch (header0.opcode) {
                .ping, .pong, .connection_close => {
                    if (!header0.fin or len > max_control_payload) return error.ProtocolViolation;
                    const payload = self.control[0..@intCast(len)];
                    try reader.readSliceAll(payload);
                    return .{ .opcode = header0.opcode, .payload = payload };
                },
                .text, .binary => if (self.fragmented != null) return error.ProtocolViolation,
                .continuation => if (self.fragmented == null) return error.ProtocolViolation,
                _ => return error.ProtocolViolation,
            }
            if (len > self.max_message_size - self.message.items.len) return error.MessageTooLarge;
            var remaining: usize = @intCast(len);
            while (remaining > 0) {
                const step = @min(remaining, read_step);
                try reader.readSliceAll(try self.message.addManyAsSlice(gpa, step));
                remaining -= step;
            }

            const opcode = self.fragmented orelse header0.opcode;
            self.fragmented = if (header0.fin) null else opcode;
            if (!header0.fin) continue;
            self.returned = true;
            return .{ .opcode = opcode, .payload = self.message.items };
        }
    }
};

fn expectWritten(expected: []const u8, opcode: Opcode, payload: []const u8, mask: [4]u8) !void {
    var buffer: [64]u8 = undefined;
    var writer: Writer = .fixed(&buffer);
    try write(&writer, opcode, payload, mask);
    try std.testing.expectEqualSlices(u8, expected, writer.buffered());
}

test "write produces the masked frames in RFC 6455 section 5.7" {
    const mask: [4]u8 = .{ 0x37, 0xfa, 0x21, 0x3d };
    const hello = [_]u8{ 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58 };
    try expectWritten(&([_]u8{0x81} ++ hello), .text, "Hello", mask);
    try expectWritten(&([_]u8{0x8a} ++ hello), .pong, "Hello", mask);
    try expectWritten(&.{ 0x88, 0x80, 1, 2, 3, 4 }, .connection_close, "", .{ 1, 2, 3, 4 });
}

test "write uses the shortest length encoding and masks across chunks" {
    const gpa = std.testing.allocator;
    const mask: [4]u8 = .{ 1, 2, 3, 4 };
    const Case = struct { usize, []const u8 };
    for ([_]Case{
        .{ 125, &.{0xfd} },
        .{ 126, &.{ 0xfe, 0, 126 } },
        .{ 0xffff, &.{ 0xfe, 0xff, 0xff } },
        .{ 0x10000, &.{ 0xff, 0, 0, 0, 0, 0, 1, 0, 0 } },
    }) |case| {
        const payload = try gpa.alloc(u8, case[0]);
        defer gpa.free(payload);
        for (payload, 0..) |*byte, index| byte.* = @truncate(index *% 7);
        var out: Writer.Allocating = .init(gpa);
        defer out.deinit();
        try write(&out.writer, .text, payload, mask);
        const written = out.written();
        try std.testing.expectEqualSlices(u8, case[1], written[1..][0..case[1].len]);
        const masked = written[1 + case[1].len + mask.len ..];
        try std.testing.expectEqual(payload.len, masked.len);
        for (masked, payload, 0..) |actual, byte, index| {
            try std.testing.expectEqual(byte ^ mask[index % 4], actual);
        }
    }
}

test "next joins fragments and returns control frames between them" {
    const gpa = std.testing.allocator;
    var reader: Reader = .fixed("\x01\x03Hel" ++ "\x89\x02hi" ++ "\x80\x02lo" ++ "\x82\x01\xff" ++ "\x81\x00" ++
        "\x88\x02\x03\xe8");
    var messages: MessageReader = .{ .max_message_size = 5 };
    defer messages.deinit(gpa);
    const expected = [_]struct { Opcode, []const u8 }{
        .{ .ping, "hi" },
        .{ .text, "Hello" },
        .{ .binary, "\xff" },
        .{ .text, "" },
        .{ .connection_close, "\x03\xe8" },
    };
    for (expected) |message| {
        const actual = try messages.next(gpa, &reader);
        try std.testing.expectEqual(message[0], actual.opcode);
        try std.testing.expectEqualSlices(u8, message[1], actual.payload);
    }
    try std.testing.expectError(error.EndOfStream, messages.next(gpa, &reader));
}

test "next rejects malformed frames" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { []const u8, ReadError }{
        .{ &.{ 0x81, 0x81, 0, 0, 0, 0, 0 }, error.ProtocolViolation }, // masked by the server
        .{ &.{ 0xc1, 0x00 }, error.ProtocolViolation }, // reserved bit
        .{ &.{ 0x83, 0x00 }, error.ProtocolViolation }, // reserved opcode
        .{ &.{ 0x80, 0x00 }, error.ProtocolViolation }, // continuation of nothing
        .{ &.{ 0x01, 0x00, 0x81, 0x00 }, error.ProtocolViolation }, // message inside a message
        .{ &.{ 0x09, 0x00 }, error.ProtocolViolation }, // fragmented ping
        .{ &.{ 0x89, 0x7e, 0x00, 0x7e }, error.ProtocolViolation }, // long ping
        .{ &.{ 0x81, 0x05 }, error.MessageTooLarge },
        .{ &.{ 0x81, 0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff }, error.MessageTooLarge },
        .{ &.{ 0x01, 0x03, 1, 2, 3, 0x80, 0x02 }, error.MessageTooLarge }, // limit covers all fragments
        .{ &.{ 0x81, 0x04, 1 }, error.EndOfStream },
        .{ &.{0x81}, error.EndOfStream },
    };
    for (cases) |case| {
        var reader: Reader = .fixed(case[0]);
        var messages: MessageReader = .{ .max_message_size = 4 };
        defer messages.deinit(gpa);
        try std.testing.expectError(case[1], messages.next(gpa, &reader));
    }
}
