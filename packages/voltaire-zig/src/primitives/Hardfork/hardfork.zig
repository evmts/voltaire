//! Ethereum Hardfork Management
//!
//! This module provides hardfork identifiers and version comparison utilities
//! for Ethereum protocol upgrades. Each hardfork represents a protocol upgrade
//! that changes EVM behavior, gas costs, or adds new features.
//!
//! ## Usage
//!
//! ### Basic Version Comparison
//! ```zig
//! const hardfork = @import("primitives");
//!
//! const current = hardfork.Hardfork.CANCUN;
//! if (current.isAtLeast(.SHANGHAI)) {
//!     // PUSH0 opcode is available
//! }
//! ```
//!
//! ### Fork Transitions
//! ```zig
//! // Parse a transition like "ShanghaiToCancunAtTime15000"
//! const transition = hardfork.ForkTransition.fromString("ShanghaiToCancunAtTime15000");
//! const active = transition.?.getActiveFork(block_number, timestamp);
//! ```
//!
//! ## Hardfork Timeline
//!
//! Each hardfork builds upon previous ones:
//! - **FRONTIER** (July 2015): Original Ethereum launch
//! - **HOMESTEAD** (March 2016): Added DELEGATECALL
//! - **BYZANTIUM** (October 2017): Added REVERT, STATICCALL
//! - **CONSTANTINOPLE** (February 2019): Added CREATE2, shift opcodes
//! - **ISTANBUL** (December 2019): Added CHAINID, SELFBALANCE
//! - **BERLIN** (April 2021): Gas cost changes for cold/warm access
//! - **LONDON** (August 2021): EIP-1559 fee market reform
//! - **MERGE** (September 2022): Proof of Stake transition
//! - **SHANGHAI** (April 2023): Added PUSH0 opcode
//! - **CANCUN** (March 2024): Proto-danksharding with blobs
//! - **PRAGUE** (May 2025): BLS12-381 precompiles, EIP-7702
//! - **OSAKA** (December 2025): ModExp improvements and RLP block size limit
//! - **AMSTERDAM** (upcoming): Amsterdam execution fork (Glamsterdam)
//! - **BOGOTA** (upcoming): Bogotá execution fork (Hegotá: EIP-8141, EIP-8250, EIP-8288)

/// DAO hard fork (EIP-779) constants: fork block, extra-data range, refund
/// contract, and the drain list.
pub const Dao = @import("Dao.zig");

/// Ethereum hardfork identifiers.
///
/// Hardforks represent protocol upgrades that change EVM behavior,
/// gas costs, or add new features. Each hardfork builds upon the
/// previous ones while adding improvements.
pub const Hardfork = enum {
    /// Original Ethereum launch (July 2015).
    /// Base EVM with fundamental opcodes.
    FRONTIER,
    /// First planned hardfork (March 2016).
    /// Added DELEGATECALL and fixed critical issues.
    HOMESTEAD,
    /// Emergency fork for DAO hack (July 2016).
    /// No EVM changes, only state modifications.
    DAO,
    /// Gas repricing fork (October 2016).
    /// EIP-150: Increased gas costs for IO-heavy operations.
    TANGERINE_WHISTLE,
    /// State cleaning fork (November 2016).
    /// EIP-161: Removed empty accounts.
    SPURIOUS_DRAGON,
    /// Major feature fork (October 2017).
    /// Added REVERT, RETURNDATASIZE, RETURNDATACOPY, STATICCALL.
    BYZANTIUM,
    /// Efficiency improvements (February 2019).
    /// Added CREATE2, shift opcodes, EXTCODEHASH.
    CONSTANTINOPLE,
    /// Quick fix fork (February 2019).
    /// Removed EIP-1283 due to reentrancy concerns.
    PETERSBURG,
    /// Gas optimization fork (December 2019).
    /// EIP-2200: Rebalanced SSTORE costs.
    /// Added CHAINID and SELFBALANCE.
    ISTANBUL,
    /// Difficulty bomb delay (January 2020).
    /// No EVM changes.
    MUIR_GLACIER,
    /// Access list fork (April 2021).
    /// EIP-2929: Gas cost for cold/warm access.
    /// EIP-2930: Optional access lists.
    BERLIN,
    /// Fee market reform (August 2021).
    /// EIP-1559: Base fee and new transaction types.
    /// Added BASEFEE opcode.
    LONDON,
    /// Difficulty bomb delay (December 2021).
    /// No EVM changes.
    ARROW_GLACIER,
    /// Difficulty bomb delay (June 2022).
    /// No EVM changes.
    GRAY_GLACIER,
    /// Proof of Stake transition (September 2022).
    /// Replaced DIFFICULTY with PREVRANDAO.
    MERGE,
    /// Withdrawal enabling fork (April 2023).
    /// EIP-3855: PUSH0 opcode.
    SHANGHAI,
    /// Proto-danksharding fork (March 2024).
    /// EIP-4844: Blob transactions.
    /// EIP-1153: Transient storage (TLOAD/TSTORE).
    /// EIP-5656: MCOPY opcode.
    CANCUN,
    /// Prague-Electra fork (May 2025).
    /// EIP-2537: BLS12-381 precompiles.
    /// EIP-7702: Set EOA account code for one transaction.
    /// EIP-7251: Increase max effective balance.
    /// EIP-7002: Execution layer triggerable exits.
    PRAGUE,
    /// Osaka execution fork (Fusaka), activated on December 3, 2025 at 21:49:11 UTC.
    /// EIP-7883: ModExp gas increase.
    /// EIP-7823: ModExp upper bounds.
    /// EIP-7825: Transaction gas limit cap.
    /// EIP-7934: Block RLP limit.
    OSAKA,
    /// Upcoming Amsterdam execution fork (Glamsterdam).
    AMSTERDAM,
    /// Upcoming Bogotá execution fork (Hegotá): EIP-8141 Frame Transactions, EIP-8250 Keyed Nonces, EIP-8288.
    BOGOTA,

    /// Default hardfork for new chains.
    /// Set to the latest stable fork (currently OSAKA).
    pub const DEFAULT = Hardfork.OSAKA;

    /// Convert hardfork to its numeric representation for version comparisons
    pub fn toInt(self: Hardfork) u32 {
        return @backingInt(self);
    }

    /// Check if this hardfork is at least the specified version
    pub fn isAtLeast(self: Hardfork, target: Hardfork) bool {
        return self.toInt() >= target.toInt();
    }

    /// Check if this hardfork is before the specified version
    pub fn isBefore(self: Hardfork, target: Hardfork) bool {
        return self.toInt() < target.toInt();
    }

    /// Check if this hardfork is after the specified version
    pub fn isAfter(self: Hardfork, target: Hardfork) bool {
        return self.toInt() > target.toInt();
    }

    /// Check if this hardfork is equal to the specified version
    pub fn isEqual(self: Hardfork, other: Hardfork) bool {
        return self == other;
    }

    /// Compare two hardforks
    /// Returns negative if a < b, zero if a == b, positive if a > b
    pub fn compare(a: Hardfork, b: Hardfork) i32 {
        const a_val: i32 = @intCast(a.toInt());
        const b_val: i32 = @intCast(b.toInt());
        return a_val - b_val;
    }

    /// Greater than or equal comparison
    pub fn gte(self: Hardfork, target: Hardfork) bool {
        return self.toInt() >= target.toInt();
    }

    /// Less than comparison
    pub fn lt(self: Hardfork, target: Hardfork) bool {
        return self.toInt() < target.toInt();
    }

    /// Greater than comparison
    pub fn gt(self: Hardfork, target: Hardfork) bool {
        return self.toInt() > target.toInt();
    }

    /// Less than or equal comparison
    pub fn lte(self: Hardfork, target: Hardfork) bool {
        return self.toInt() <= target.toInt();
    }

    /// Alias for isEqual
    pub fn equals(self: Hardfork, other: Hardfork) bool {
        return self.isEqual(other);
    }

    /// Get minimum hardfork from slice
    pub fn min(forks: []const Hardfork) ?Hardfork {
        if (forks.len == 0) return null;
        var minimum = forks[0];
        for (forks[1..]) |fork| {
            if (fork.toInt() < minimum.toInt()) {
                minimum = fork;
            }
        }
        return minimum;
    }

    /// Get maximum hardfork from slice
    pub fn max(forks: []const Hardfork) ?Hardfork {
        if (forks.len == 0) return null;
        var maximum = forks[0];
        for (forks[1..]) |fork| {
            if (fork.toInt() > maximum.toInt()) {
                maximum = fork;
            }
        }
        return maximum;
    }

    /// Get range of hardforks between start and end (inclusive)
    /// Returns null if memory allocation fails
    pub fn range(allocator: std.mem.Allocator, start: Hardfork, end: Hardfork) ![]Hardfork {
        const start_idx = start.toInt();
        const end_idx = end.toInt();

        if (start_idx == end_idx) {
            const result = try allocator.alloc(Hardfork, 1);
            result[0] = start;
            return result;
        }

        if (start_idx < end_idx) {
            // Ascending order
            const count = end_idx - start_idx + 1;
            const result = try allocator.alloc(Hardfork, count);
            var i: u32 = 0;
            while (i < count) : (i += 1) {
                result[i] = @fromBackingInt(@intCast(start_idx + i));
            }
            return result;
        } else {
            // Descending order
            const count = start_idx - end_idx + 1;
            const result = try allocator.alloc(Hardfork, count);
            var i: u32 = 0;
            while (i < count) : (i += 1) {
                result[i] = @fromBackingInt(@intCast(start_idx - i));
            }
            return result;
        }
    }

    /// Convert hardfork to its string name
    pub fn toString(self: Hardfork) []const u8 {
        return switch (self) {
            .FRONTIER => "frontier",
            .HOMESTEAD => "homestead",
            .DAO => "dao",
            .TANGERINE_WHISTLE => "tangerinewhistle",
            .SPURIOUS_DRAGON => "spuriousdragon",
            .BYZANTIUM => "byzantium",
            .CONSTANTINOPLE => "constantinople",
            .PETERSBURG => "petersburg",
            .ISTANBUL => "istanbul",
            .MUIR_GLACIER => "muirglacier",
            .BERLIN => "berlin",
            .LONDON => "london",
            .ARROW_GLACIER => "arrowglacier",
            .GRAY_GLACIER => "grayglacier",
            .MERGE => "merge",
            .SHANGHAI => "shanghai",
            .CANCUN => "cancun",
            .PRAGUE => "prague",
            .OSAKA => "osaka",
            .AMSTERDAM => "amsterdam",
            .BOGOTA => "bogota",
        };
    }

    /// Check if a string is a valid hardfork name
    pub fn isValidName(name: []const u8) bool {
        return fromString(name) != null;
    }

    /// Get all hardfork names
    pub fn allNames() [21][]const u8 {
        return [_][]const u8{
            "frontier",
            "homestead",
            "dao",
            "tangerinewhistle",
            "spuriousdragon",
            "byzantium",
            "constantinople",
            "petersburg",
            "istanbul",
            "muirglacier",
            "berlin",
            "london",
            "arrowglacier",
            "grayglacier",
            "merge",
            "shanghai",
            "cancun",
            "prague",
            "osaka",
            "amsterdam",
            "bogota",
        };
    }

    /// Get all hardfork enum values
    pub fn allIds() [21]Hardfork {
        return [_]Hardfork{
            .FRONTIER,
            .HOMESTEAD,
            .DAO,
            .TANGERINE_WHISTLE,
            .SPURIOUS_DRAGON,
            .BYZANTIUM,
            .CONSTANTINOPLE,
            .PETERSBURG,
            .ISTANBUL,
            .MUIR_GLACIER,
            .BERLIN,
            .LONDON,
            .ARROW_GLACIER,
            .GRAY_GLACIER,
            .MERGE,
            .SHANGHAI,
            .CANCUN,
            .PRAGUE,
            .OSAKA,
            .AMSTERDAM,
            .BOGOTA,
        };
    }

    // Feature detection convenience methods

    /// Check if EIP-1559 is active (London+)
    pub fn hasEIP1559(self: Hardfork) bool {
        return self.isAtLeast(.LONDON);
    }

    /// Alias for hasEIP1559
    pub fn supportsEIP1559(self: Hardfork) bool {
        return self.hasEIP1559();
    }

    /// Check if EIP-3855 (PUSH0) is active (Shanghai+)
    pub fn hasEIP3855(self: Hardfork) bool {
        return self.isAtLeast(.SHANGHAI);
    }

    /// Alias for hasEIP3855
    pub fn supportsPUSH0(self: Hardfork) bool {
        return self.hasEIP3855();
    }

    /// Check if EIP-4844 (blobs) is active (Cancun+)
    pub fn hasEIP4844(self: Hardfork) bool {
        return self.isAtLeast(.CANCUN);
    }

    /// Alias for hasEIP4844
    pub fn supportsBlobs(self: Hardfork) bool {
        return self.hasEIP4844();
    }

    /// Check if EIP-1153 (transient storage) is active (Cancun+)
    pub fn hasEIP1153(self: Hardfork) bool {
        return self.isAtLeast(.CANCUN);
    }

    /// Alias for hasEIP1153
    pub fn supportsTransientStorage(self: Hardfork) bool {
        return self.hasEIP1153();
    }

    /// Check if hardfork is post-merge (Merge+)
    pub fn isPostMerge(self: Hardfork) bool {
        return self.isAtLeast(.MERGE);
    }

    /// Alias for isPostMerge
    pub fn isPoS(self: Hardfork) bool {
        return self.isPostMerge();
    }

    /// Mainnet activation block numbers for each hardfork
    /// Returns null if hardfork hasn't been activated yet or is network-specific
    pub fn mainnetActivationBlock(self: Hardfork) ?u64 {
        return switch (self) {
            .FRONTIER => 0,
            .HOMESTEAD => 1150000,
            .DAO => 1920000,
            .TANGERINE_WHISTLE => 2463000,
            .SPURIOUS_DRAGON => 2675000,
            .BYZANTIUM => 4370000,
            .CONSTANTINOPLE => 7280000,
            .PETERSBURG => 7280000,
            .ISTANBUL => 9069000,
            .MUIR_GLACIER => 9200000,
            .BERLIN => 12244000,
            .LONDON => 12965000,
            .ARROW_GLACIER => 13773000,
            .GRAY_GLACIER => 15050000,
            .MERGE => 15537394,
            .SHANGHAI => 17034870,
            .CANCUN => 19426587,
            .PRAGUE => 22431084, // May 7, 2025 at 10:05:11 UTC
            .OSAKA, .AMSTERDAM, .BOGOTA => null, // Timestamp-based forks
        };
    }

    /// Mainnet activation timestamps for post-Merge hardforks
    /// Returns null if hardfork is pre-Merge or hasn't been activated yet
    pub fn mainnetActivationTimestamp(self: Hardfork) ?u64 {
        return switch (self) {
            .FRONTIER, .HOMESTEAD, .DAO, .TANGERINE_WHISTLE, .SPURIOUS_DRAGON, .BYZANTIUM, .CONSTANTINOPLE, .PETERSBURG, .ISTANBUL, .MUIR_GLACIER, .BERLIN, .LONDON, .ARROW_GLACIER, .GRAY_GLACIER => null,
            .MERGE => 1663224162,
            .SHANGHAI => 1681338455,
            .CANCUN => 1710338135,
            .PRAGUE => 1746612311, // May 7, 2025 at 10:05:11 UTC
            .OSAKA => 1764798551, // December 3, 2025 at 21:49:11 UTC
            .AMSTERDAM, .BOGOTA => null,
        };
    }

    /// Alias for the mainnet activation timestamp.
    pub const activationTimestamp = mainnetActivationTimestamp;

    /// Check if a specific EIP number is active in this hardfork
    /// This delegates to the Eips struct for the actual EIP tracking
    pub fn isEipActive(self: Hardfork, eip: u16) bool {
        const Eips = @import("./Eips.zig").Eips;
        const eips = Eips{ .hardfork = self };
        return eips.is_eip_active(eip);
    }

    /// Parse hardfork from string name (case-insensitive)
    /// Supports both standard names and common variations
    pub fn fromString(name: []const u8) ?Hardfork {
        // Handle comparisons like ">=Cancun" or ">Berlin"
        var clean_name = name;
        if (name.len > 0 and (name[0] == '>' or name[0] == '<')) {
            var start: usize = 1;
            if (name.len > 1 and name[1] == '=') {
                start = 2;
            }
            clean_name = name[start..];
        }

        // Case-insensitive comparison
        if (std.ascii.eqlIgnoreCase(clean_name, "Frontier")) return .FRONTIER;
        if (std.ascii.eqlIgnoreCase(clean_name, "Homestead")) return .HOMESTEAD;
        if (std.ascii.eqlIgnoreCase(clean_name, "DAO")) return .DAO;
        if (std.ascii.eqlIgnoreCase(clean_name, "TangerineWhistle")) return .TANGERINE_WHISTLE;
        if (std.ascii.eqlIgnoreCase(clean_name, "SpuriousDragon")) return .SPURIOUS_DRAGON;
        if (std.ascii.eqlIgnoreCase(clean_name, "Byzantium")) return .BYZANTIUM;
        if (std.ascii.eqlIgnoreCase(clean_name, "Constantinople")) return .CONSTANTINOPLE;
        if (std.ascii.eqlIgnoreCase(clean_name, "Petersburg")) return .PETERSBURG;
        if (std.ascii.eqlIgnoreCase(clean_name, "ConstantinopleFix")) return .PETERSBURG; // Alias for Petersburg
        if (std.ascii.eqlIgnoreCase(clean_name, "Istanbul")) return .ISTANBUL;
        if (std.ascii.eqlIgnoreCase(clean_name, "MuirGlacier")) return .MUIR_GLACIER;
        if (std.ascii.eqlIgnoreCase(clean_name, "Berlin")) return .BERLIN;
        if (std.ascii.eqlIgnoreCase(clean_name, "London")) return .LONDON;
        if (std.ascii.eqlIgnoreCase(clean_name, "ArrowGlacier")) return .ARROW_GLACIER;
        if (std.ascii.eqlIgnoreCase(clean_name, "GrayGlacier")) return .GRAY_GLACIER;
        if (std.ascii.eqlIgnoreCase(clean_name, "Merge")) return .MERGE;
        if (std.ascii.eqlIgnoreCase(clean_name, "Paris")) return .MERGE; // Alias for Merge
        if (std.ascii.eqlIgnoreCase(clean_name, "Shanghai")) return .SHANGHAI;
        if (std.ascii.eqlIgnoreCase(clean_name, "Cancun")) return .CANCUN;
        if (std.ascii.eqlIgnoreCase(clean_name, "Prague")) return .PRAGUE;
        if (std.ascii.eqlIgnoreCase(clean_name, "Osaka")) return .OSAKA;
        if (std.ascii.eqlIgnoreCase(clean_name, "Amsterdam")) return .AMSTERDAM;
        if (std.ascii.eqlIgnoreCase(clean_name, "Glamsterdam")) return .AMSTERDAM; // Alias for Amsterdam
        if (std.ascii.eqlIgnoreCase(clean_name, "Bogota")) return .BOGOTA;
        if (std.ascii.eqlIgnoreCase(clean_name, "Hegota")) return .BOGOTA; // Alias for Bogota

        return null;
    }
};

/// Represents a fork transition (e.g., ShanghaiToCancunAtTime15k)
pub const ForkTransition = struct {
    from_fork: Hardfork,
    to_fork: Hardfork,
    at_block: ?u64,
    at_timestamp: ?u64,

    /// Parse a case-insensitive transition name such as "ShanghaiToCancunAtTime15k".
    pub fn fromString(name: []const u8) ?ForkTransition {
        // Look for "To" pattern
        const to_index = std.ascii.findIgnoreCase(name, "To") orelse return null;

        // Extract "from" fork
        const from_str = name[0..to_index];
        const from_fork = Hardfork.fromString(from_str) orelse return null;

        // Find "At" pattern
        const at_index = std.ascii.findIgnoreCase(name[to_index..], "At") orelse return null;
        const at_pos = to_index + at_index;

        // Extract "to" fork
        const to_str = name[to_index + 2 .. at_pos];
        const to_fork = Hardfork.fromString(to_str) orelse return null;

        // Parse the transition point
        const transition_str = name[at_pos + 2 ..];

        // Check if it's a timestamp (contains "Time") or block number
        if (std.ascii.findIgnoreCase(transition_str, "Time") != null) {
            // Extract number from "Time15k" -> "15k"
            const time_index = std.ascii.findIgnoreCase(transition_str, "Time") orelse return null;
            const num_str = transition_str[time_index + 4 ..];
            const timestamp = parseNumber(num_str) catch return null;
            return ForkTransition{
                .from_fork = from_fork,
                .to_fork = to_fork,
                .at_block = null,
                .at_timestamp = timestamp,
            };
        } else {
            // It's a block number
            const block = parseNumber(transition_str) catch return null;
            return ForkTransition{
                .from_fork = from_fork,
                .to_fork = to_fork,
                .at_block = block,
                .at_timestamp = null,
            };
        }
    }

    /// Get the active fork at the given block number and timestamp
    pub fn getActiveFork(self: ForkTransition, block_number: u64, timestamp: u64) Hardfork {
        if (self.at_block) |at_block| {
            return if (block_number >= at_block) self.to_fork else self.from_fork;
        } else if (self.at_timestamp) |at_timestamp| {
            return if (timestamp >= at_timestamp) self.to_fork else self.from_fork;
        }
        return self.to_fork;
    }
};

/// Errors that can occur when parsing numbers
pub const ParseNumberError = error{
    EmptyString,
    InvalidFormat,
};

/// Parse a number from a string like "15k" or "5"
fn parseNumber(str: []const u8) ParseNumberError!u64 {
    if (str.len == 0) return error.EmptyString;

    // Check for 'k' suffix (multiply by 1000)
    if (str[str.len - 1] == 'k') {
        const num_str = str[0 .. str.len - 1];
        const base = std.fmt.parseInt(u64, num_str, 10) catch return error.InvalidFormat;
        return base * 1000;
    }

    return std.fmt.parseInt(u64, str, 10) catch error.InvalidFormat;
}

// Tests
const std = @import("std");
const testing = std.testing;

test "Hardfork version comparison" {
    const frontier = Hardfork.FRONTIER;
    const homestead = Hardfork.HOMESTEAD;
    const cancun = Hardfork.CANCUN;

    try testing.expect(frontier.isBefore(homestead));
    try testing.expect(homestead.isAtLeast(frontier));
    try testing.expect(cancun.isAtLeast(homestead));
    try testing.expect(!cancun.isBefore(homestead));
}

test "Hardfork fromString" {
    try testing.expectEqual(Hardfork.FRONTIER, Hardfork.fromString("Frontier").?);
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString("cancun").?);
    try testing.expectEqual(Hardfork.SHANGHAI, Hardfork.fromString("Shanghai").?);
    try testing.expectEqual(Hardfork.MERGE, Hardfork.fromString("Paris").?); // Alias
    try testing.expectEqual(Hardfork.PETERSBURG, Hardfork.fromString("ConstantinopleFix").?); // Alias

    // With comparison operators
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString(">=Cancun").?);
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.fromString(">Berlin").?);

    // Invalid
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.fromString("InvalidFork"));
}

test "ForkTransition fromString with block number" {
    const transition = ForkTransition.fromString("BerlinToLondonAt12965000").?;

    try testing.expectEqual(Hardfork.BERLIN, transition.from_fork);
    try testing.expectEqual(Hardfork.LONDON, transition.to_fork);
    try testing.expectEqual(@as(?u64, 12965000), transition.at_block);
    try testing.expectEqual(@as(?u64, null), transition.at_timestamp);
}

test "ForkTransition fromString with timestamp" {
    const transition = ForkTransition.fromString("ShanghaiToCancunAtTime15k").?;

    try testing.expectEqual(Hardfork.SHANGHAI, transition.from_fork);
    try testing.expectEqual(Hardfork.CANCUN, transition.to_fork);
    try testing.expectEqual(@as(?u64, null), transition.at_block);
    try testing.expectEqual(@as(?u64, 15000), transition.at_timestamp);
}

test "ForkTransition getActiveFork by block" {
    const transition = ForkTransition{
        .from_fork = .BERLIN,
        .to_fork = .LONDON,
        .at_block = 12965000,
        .at_timestamp = null,
    };

    try testing.expectEqual(Hardfork.BERLIN, transition.getActiveFork(12964999, 0));
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(12965000, 0));
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(12965001, 0));
}

test "ForkTransition getActiveFork by timestamp" {
    const transition = ForkTransition{
        .from_fork = .SHANGHAI,
        .to_fork = .CANCUN,
        .at_block = null,
        .at_timestamp = 15000,
    };

    try testing.expectEqual(Hardfork.SHANGHAI, transition.getActiveFork(0, 14999));
    try testing.expectEqual(Hardfork.CANCUN, transition.getActiveFork(0, 15000));
    try testing.expectEqual(Hardfork.CANCUN, transition.getActiveFork(0, 15001));
}

test "parseNumber" {
    try testing.expectEqual(@as(u64, 42), try parseNumber("42"));
    try testing.expectEqual(@as(u64, 15000), try parseNumber("15k"));
    try testing.expectEqual(@as(u64, 1000), try parseNumber("1k"));
    try testing.expectError(error.EmptyString, parseNumber(""));
    try testing.expectError(error.InvalidFormat, parseNumber("invalid"));
}

test "Hardfork DEFAULT constant" {
    try testing.expectEqual(Hardfork.OSAKA, Hardfork.DEFAULT);
}

test "all hardfork variants exist" {
    // Test that each hardfork can be created and has a valid integer value
    const frontier = Hardfork.FRONTIER;
    const homestead = Hardfork.HOMESTEAD;
    const dao = Hardfork.DAO;
    const tangerine = Hardfork.TANGERINE_WHISTLE;
    const spurious = Hardfork.SPURIOUS_DRAGON;
    const byzantium = Hardfork.BYZANTIUM;
    const constantinople = Hardfork.CONSTANTINOPLE;
    const petersburg = Hardfork.PETERSBURG;
    const istanbul = Hardfork.ISTANBUL;
    const muir = Hardfork.MUIR_GLACIER;
    const berlin = Hardfork.BERLIN;
    const london = Hardfork.LONDON;
    const arrow = Hardfork.ARROW_GLACIER;
    const gray = Hardfork.GRAY_GLACIER;
    const merge = Hardfork.MERGE;
    const shanghai = Hardfork.SHANGHAI;
    const cancun = Hardfork.CANCUN;
    const prague = Hardfork.PRAGUE;
    const osaka = Hardfork.OSAKA;
    const amsterdam = Hardfork.AMSTERDAM;
    const bogota = Hardfork.BOGOTA;

    // Verify each has a valid integer representation
    try testing.expectEqual(@as(u32, 0), frontier.toInt());
    try testing.expectEqual(@as(u32, 1), homestead.toInt());
    try testing.expectEqual(@as(u32, 2), dao.toInt());
    try testing.expectEqual(@as(u32, 3), tangerine.toInt());
    try testing.expectEqual(@as(u32, 4), spurious.toInt());
    try testing.expectEqual(@as(u32, 5), byzantium.toInt());
    try testing.expectEqual(@as(u32, 6), constantinople.toInt());
    try testing.expectEqual(@as(u32, 7), petersburg.toInt());
    try testing.expectEqual(@as(u32, 8), istanbul.toInt());
    try testing.expectEqual(@as(u32, 9), muir.toInt());
    try testing.expectEqual(@as(u32, 10), berlin.toInt());
    try testing.expectEqual(@as(u32, 11), london.toInt());
    try testing.expectEqual(@as(u32, 12), arrow.toInt());
    try testing.expectEqual(@as(u32, 13), gray.toInt());
    try testing.expectEqual(@as(u32, 14), merge.toInt());
    try testing.expectEqual(@as(u32, 15), shanghai.toInt());
    try testing.expectEqual(@as(u32, 16), cancun.toInt());
    try testing.expectEqual(@as(u32, 17), prague.toInt());
    try testing.expectEqual(@as(u32, 18), osaka.toInt());
    try testing.expectEqual(@as(u32, 19), amsterdam.toInt());
    try testing.expectEqual(@as(u32, 20), bogota.toInt());
}

test "hardfork ordering is sequential" {
    // Verify that hardforks are in chronological order
    try testing.expect(Hardfork.FRONTIER.isBefore(.HOMESTEAD));
    try testing.expect(Hardfork.HOMESTEAD.isBefore(.DAO));
    try testing.expect(Hardfork.DAO.isBefore(.TANGERINE_WHISTLE));
    try testing.expect(Hardfork.TANGERINE_WHISTLE.isBefore(.SPURIOUS_DRAGON));
    try testing.expect(Hardfork.SPURIOUS_DRAGON.isBefore(.BYZANTIUM));
    try testing.expect(Hardfork.BYZANTIUM.isBefore(.CONSTANTINOPLE));
    try testing.expect(Hardfork.CONSTANTINOPLE.isBefore(.PETERSBURG));
    try testing.expect(Hardfork.PETERSBURG.isBefore(.ISTANBUL));
    try testing.expect(Hardfork.ISTANBUL.isBefore(.MUIR_GLACIER));
    try testing.expect(Hardfork.MUIR_GLACIER.isBefore(.BERLIN));
    try testing.expect(Hardfork.BERLIN.isBefore(.LONDON));
    try testing.expect(Hardfork.LONDON.isBefore(.ARROW_GLACIER));
    try testing.expect(Hardfork.ARROW_GLACIER.isBefore(.GRAY_GLACIER));
    try testing.expect(Hardfork.GRAY_GLACIER.isBefore(.MERGE));
    try testing.expect(Hardfork.MERGE.isBefore(.SHANGHAI));
    try testing.expect(Hardfork.SHANGHAI.isBefore(.CANCUN));
    try testing.expect(Hardfork.CANCUN.isBefore(.PRAGUE));
    try testing.expect(Hardfork.PRAGUE.isBefore(.OSAKA));
    try testing.expect(Hardfork.OSAKA.isBefore(.AMSTERDAM));
    try testing.expect(Hardfork.AMSTERDAM.isBefore(.BOGOTA));
}

test "isAtLeast with same hardfork" {
    // A hardfork should be considered at least itself
    try testing.expect(Hardfork.FRONTIER.isAtLeast(.FRONTIER));
    try testing.expect(Hardfork.HOMESTEAD.isAtLeast(.HOMESTEAD));
    try testing.expect(Hardfork.CANCUN.isAtLeast(.CANCUN));
    try testing.expect(Hardfork.PRAGUE.isAtLeast(.PRAGUE));
    try testing.expect(Hardfork.OSAKA.isAtLeast(.OSAKA));
}

test "isAtLeast across range" {
    // Test that later hardforks are at least earlier ones
    try testing.expect(Hardfork.OSAKA.isAtLeast(.FRONTIER));
    try testing.expect(Hardfork.OSAKA.isAtLeast(.HOMESTEAD));
    try testing.expect(Hardfork.OSAKA.isAtLeast(.CANCUN));
    try testing.expect(Hardfork.OSAKA.isAtLeast(.PRAGUE));
    try testing.expect(!Hardfork.FRONTIER.isAtLeast(.OSAKA));
}

test "isBefore across range" {
    // Test that earlier hardforks are before later ones
    try testing.expect(Hardfork.FRONTIER.isBefore(.OSAKA));
    try testing.expect(Hardfork.HOMESTEAD.isBefore(.OSAKA));
    try testing.expect(Hardfork.CANCUN.isBefore(.OSAKA));
    try testing.expect(Hardfork.PRAGUE.isBefore(.OSAKA));
    try testing.expect(!Hardfork.OSAKA.isBefore(.FRONTIER));
}

test "isBefore with same hardfork" {
    // A hardfork should not be considered before itself
    try testing.expect(!Hardfork.FRONTIER.isBefore(.FRONTIER));
    try testing.expect(!Hardfork.HOMESTEAD.isBefore(.HOMESTEAD));
    try testing.expect(!Hardfork.CANCUN.isBefore(.CANCUN));
    try testing.expect(!Hardfork.PRAGUE.isBefore(.PRAGUE));
    try testing.expect(!Hardfork.OSAKA.isBefore(.OSAKA));
}

test "fromString case insensitivity" {
    // Test various case combinations
    try testing.expectEqual(Hardfork.FRONTIER, Hardfork.fromString("frontier").?);
    try testing.expectEqual(Hardfork.FRONTIER, Hardfork.fromString("FRONTIER").?);
    try testing.expectEqual(Hardfork.FRONTIER, Hardfork.fromString("FrOnTiEr").?);

    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString("cancun").?);
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString("CANCUN").?);
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString("CaNcUn").?);

    try testing.expectEqual(Hardfork.PRAGUE, Hardfork.fromString("prague").?);
    try testing.expectEqual(Hardfork.PRAGUE, Hardfork.fromString("PRAGUE").?);
    try testing.expectEqual(Hardfork.PRAGUE, Hardfork.fromString("PrAgUe").?);
}

test "fromString all hardforks" {
    // Test that all hardforks can be parsed from their names
    try testing.expectEqual(Hardfork.FRONTIER, Hardfork.fromString("Frontier").?);
    try testing.expectEqual(Hardfork.HOMESTEAD, Hardfork.fromString("Homestead").?);
    try testing.expectEqual(Hardfork.DAO, Hardfork.fromString("DAO").?);
    try testing.expectEqual(Hardfork.TANGERINE_WHISTLE, Hardfork.fromString("TangerineWhistle").?);
    try testing.expectEqual(Hardfork.SPURIOUS_DRAGON, Hardfork.fromString("SpuriousDragon").?);
    try testing.expectEqual(Hardfork.BYZANTIUM, Hardfork.fromString("Byzantium").?);
    try testing.expectEqual(Hardfork.CONSTANTINOPLE, Hardfork.fromString("Constantinople").?);
    try testing.expectEqual(Hardfork.PETERSBURG, Hardfork.fromString("Petersburg").?);
    try testing.expectEqual(Hardfork.ISTANBUL, Hardfork.fromString("Istanbul").?);
    try testing.expectEqual(Hardfork.MUIR_GLACIER, Hardfork.fromString("MuirGlacier").?);
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.fromString("Berlin").?);
    try testing.expectEqual(Hardfork.LONDON, Hardfork.fromString("London").?);
    try testing.expectEqual(Hardfork.ARROW_GLACIER, Hardfork.fromString("ArrowGlacier").?);
    try testing.expectEqual(Hardfork.GRAY_GLACIER, Hardfork.fromString("GrayGlacier").?);
    try testing.expectEqual(Hardfork.MERGE, Hardfork.fromString("Merge").?);
    try testing.expectEqual(Hardfork.SHANGHAI, Hardfork.fromString("Shanghai").?);
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString("Cancun").?);
    try testing.expectEqual(Hardfork.PRAGUE, Hardfork.fromString("Prague").?);
    try testing.expectEqual(Hardfork.OSAKA, Hardfork.fromString("Osaka").?);
    try testing.expectEqual(Hardfork.AMSTERDAM, Hardfork.fromString("Amsterdam").?);
    try testing.expectEqual(Hardfork.AMSTERDAM, Hardfork.fromString("Glamsterdam").?);
    try testing.expectEqualStrings("amsterdam", Hardfork.AMSTERDAM.toString());
    try testing.expectEqual(Hardfork.BOGOTA, Hardfork.fromString("Bogota").?);
    try testing.expectEqual(Hardfork.BOGOTA, Hardfork.fromString("Hegota").?);
    try testing.expectEqualStrings("bogota", Hardfork.BOGOTA.toString());
}

test "Hardfork total-order and string bijection invariants across all 21 forks" {
    const ids = Hardfork.allIds();
    const names = Hardfork.allNames();
    try testing.expectEqual(ids.len, names.len);

    for (ids, 0..) |a, i| {
        try testing.expectEqualStrings(names[i], a.toString());
        try testing.expectEqual(a, Hardfork.fromString(a.toString()).?);
        try testing.expect(Hardfork.isValidName(names[i]));
        try testing.expectEqual(@as(u32, @intCast(i)), a.toInt());
        try testing.expect(a.isEqual(a));
        try testing.expect(a.isAtLeast(a));
        try testing.expect(!a.isBefore(a));
        try testing.expect(!a.isAfter(a));
        try testing.expectEqual(@as(i32, 0), Hardfork.compare(a, a));

        for (ids, 0..) |b, j| {
            const cmp_ab = Hardfork.compare(a, b);
            const cmp_ba = Hardfork.compare(b, a);
            try testing.expectEqual(-cmp_ba, cmp_ab);
            try testing.expectEqual(i < j, a.isBefore(b));
            try testing.expectEqual(i > j, a.isAfter(b));
            try testing.expectEqual(i >= j, a.isAtLeast(b));
            try testing.expectEqual(i <= j, a.lte(b));
            try testing.expectEqual(a.isBefore(b), b.isAfter(a));
        }
    }

    try testing.expectEqual(Hardfork.FRONTIER, Hardfork.min(&ids).?);
    try testing.expectEqual(Hardfork.BOGOTA, Hardfork.max(&ids).?);
}

test "fromString aliases" {
    // Test common aliases
    try testing.expectEqual(Hardfork.MERGE, Hardfork.fromString("Paris").?);
    try testing.expectEqual(Hardfork.PETERSBURG, Hardfork.fromString("ConstantinopleFix").?);

    // Test aliases with different cases
    try testing.expectEqual(Hardfork.MERGE, Hardfork.fromString("paris").?);
    try testing.expectEqual(Hardfork.MERGE, Hardfork.fromString("PARIS").?);
    try testing.expectEqual(Hardfork.PETERSBURG, Hardfork.fromString("constantinoplefix").?);
}

test "fromString with comparison operators" {
    // Test with >= operator
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString(">=Cancun").?);
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.fromString(">=Berlin").?);
    try testing.expectEqual(Hardfork.FRONTIER, Hardfork.fromString(">=Frontier").?);

    // Test with > operator
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.fromString(">Berlin").?);
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString(">Cancun").?);

    // Test with < operator
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.fromString("<Berlin").?);
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString("<Cancun").?);

    // Test with <= operator
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.fromString("<=Berlin").?);
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.fromString("<=Cancun").?);
}

test "fromString invalid inputs" {
    // Test various invalid inputs
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.fromString("InvalidFork"));
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.fromString(""));
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.fromString("Random"));
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.fromString("123"));
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.fromString("Frontier2"));
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.fromString("NotAFork"));
}

test "ForkTransition fromString all components" {
    // Test transition with lowercase
    const t1 = ForkTransition.fromString("berlintolondonat12965000");
    try testing.expect(t1 != null);
    try testing.expectEqual(Hardfork.BERLIN, t1.?.from_fork);
    try testing.expectEqual(Hardfork.LONDON, t1.?.to_fork);
    try testing.expectEqual(@as(?u64, 12965000), t1.?.at_block);

    // Test transition with mixed case
    const t2 = ForkTransition.fromString("BerlinToLondonAt12965000");
    try testing.expect(t2 != null);
    try testing.expectEqual(Hardfork.BERLIN, t2.?.from_fork);
    try testing.expectEqual(Hardfork.LONDON, t2.?.to_fork);
}

test "ForkTransition fromString with various numbers" {
    // Test with small block number
    const t1 = ForkTransition.fromString("FrontierToHomesteadAt1");
    try testing.expect(t1 != null);
    try testing.expectEqual(@as(?u64, 1), t1.?.at_block);

    // Test with large block number
    const t2 = ForkTransition.fromString("BerlinToLondonAt12965000");
    try testing.expect(t2 != null);
    try testing.expectEqual(@as(?u64, 12965000), t2.?.at_block);

    // Test with zero
    const t3 = ForkTransition.fromString("FrontierToHomesteadAt0");
    try testing.expect(t3 != null);
    try testing.expectEqual(@as(?u64, 0), t3.?.at_block);
}

test "ForkTransition fromString with timestamp suffixes" {
    // Test with 'k' suffix
    const t1 = ForkTransition.fromString("ShanghaiToCancunAtTime15k");
    try testing.expect(t1 != null);
    try testing.expectEqual(@as(?u64, 15000), t1.?.at_timestamp);

    // Test with large 'k' value
    const t2 = ForkTransition.fromString("BerlinToLondonAtTime100k");
    try testing.expect(t2 != null);
    try testing.expectEqual(@as(?u64, 100000), t2.?.at_timestamp);

    // Test with timestamp without 'k'
    const t3 = ForkTransition.fromString("ShanghaiToCancunAtTime15000");
    try testing.expect(t3 != null);
    try testing.expectEqual(@as(?u64, 15000), t3.?.at_timestamp);
}

test "ForkTransition fromString invalid formats" {
    // Missing "To"
    try testing.expectEqual(@as(?ForkTransition, null), ForkTransition.fromString("BerlinLondonAt5"));

    // Missing "At"
    try testing.expectEqual(@as(?ForkTransition, null), ForkTransition.fromString("BerlinToLondon5"));

    // Invalid from fork
    try testing.expectEqual(@as(?ForkTransition, null), ForkTransition.fromString("InvalidToLondonAt5"));

    // Invalid to fork
    try testing.expectEqual(@as(?ForkTransition, null), ForkTransition.fromString("BerlinToInvalidAt5"));

    // Empty string
    try testing.expectEqual(@as(?ForkTransition, null), ForkTransition.fromString(""));

    // Invalid number
    try testing.expectEqual(@as(?ForkTransition, null), ForkTransition.fromString("BerlinToLondonAtInvalid"));
}

test "ForkTransition getActiveFork block boundary" {
    const transition = ForkTransition{
        .from_fork = .BERLIN,
        .to_fork = .LONDON,
        .at_block = 100,
        .at_timestamp = null,
    };

    // Before transition
    try testing.expectEqual(Hardfork.BERLIN, transition.getActiveFork(0, 0));
    try testing.expectEqual(Hardfork.BERLIN, transition.getActiveFork(99, 0));

    // At transition
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(100, 0));

    // After transition
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(101, 0));
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(1000000, 0));
}

test "ForkTransition getActiveFork timestamp boundary" {
    const transition = ForkTransition{
        .from_fork = .SHANGHAI,
        .to_fork = .CANCUN,
        .at_block = null,
        .at_timestamp = 15000,
    };

    // Before transition
    try testing.expectEqual(Hardfork.SHANGHAI, transition.getActiveFork(0, 0));
    try testing.expectEqual(Hardfork.SHANGHAI, transition.getActiveFork(0, 14999));

    // At transition
    try testing.expectEqual(Hardfork.CANCUN, transition.getActiveFork(0, 15000));

    // After transition
    try testing.expectEqual(Hardfork.CANCUN, transition.getActiveFork(0, 15001));
    try testing.expectEqual(Hardfork.CANCUN, transition.getActiveFork(0, 1000000));
}

test "ForkTransition getActiveFork neither block nor timestamp" {
    // When neither at_block nor at_timestamp is set, should return to_fork
    const transition = ForkTransition{
        .from_fork = .BERLIN,
        .to_fork = .LONDON,
        .at_block = null,
        .at_timestamp = null,
    };

    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(0, 0));
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(100, 0));
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(0, 100));
    try testing.expectEqual(Hardfork.LONDON, transition.getActiveFork(100, 100));
}

test "parseNumber various formats" {
    // Plain numbers
    try testing.expectEqual(@as(u64, 0), try parseNumber("0"));
    try testing.expectEqual(@as(u64, 1), try parseNumber("1"));
    try testing.expectEqual(@as(u64, 42), try parseNumber("42"));
    try testing.expectEqual(@as(u64, 12965000), try parseNumber("12965000"));

    // Numbers with 'k' suffix
    try testing.expectEqual(@as(u64, 1000), try parseNumber("1k"));
    try testing.expectEqual(@as(u64, 15000), try parseNumber("15k"));
    try testing.expectEqual(@as(u64, 100000), try parseNumber("100k"));
}

test "parseNumber errors" {
    // Empty string
    try testing.expectError(ParseNumberError.EmptyString, parseNumber(""));

    // Invalid format
    try testing.expectError(ParseNumberError.InvalidFormat, parseNumber("invalid"));
    try testing.expectError(ParseNumberError.InvalidFormat, parseNumber("abc"));
    try testing.expectError(ParseNumberError.InvalidFormat, parseNumber("12x"));
    try testing.expectError(ParseNumberError.InvalidFormat, parseNumber("k"));
    try testing.expectError(ParseNumberError.InvalidFormat, parseNumber("1.5"));
}

test "hardfork comparison chain" {
    // Test a full comparison chain from oldest to newest
    const forks = [_]Hardfork{
        .FRONTIER,
        .HOMESTEAD,
        .DAO,
        .TANGERINE_WHISTLE,
        .SPURIOUS_DRAGON,
        .BYZANTIUM,
        .CONSTANTINOPLE,
        .PETERSBURG,
        .ISTANBUL,
        .MUIR_GLACIER,
        .BERLIN,
        .LONDON,
        .ARROW_GLACIER,
        .GRAY_GLACIER,
        .MERGE,
        .SHANGHAI,
        .CANCUN,
        .PRAGUE,
        .OSAKA,
        .AMSTERDAM,
    };

    // Each fork should be before all later forks
    for (forks, 0..) |fork1, i| {
        for (forks[i + 1 ..]) |fork2| {
            try testing.expect(fork1.isBefore(fork2));
            try testing.expect(!fork2.isBefore(fork1));
            try testing.expect(fork2.isAtLeast(fork1));
            try testing.expect(!fork1.isAtLeast(fork2));
        }
    }
}

test "ForkTransition comprehensive parsing" {
    // Test various realistic transitions
    const transitions = [_][]const u8{
        "FrontierToHomesteadAt1150000",
        "HomesteadToDAOAt1920000",
        "ByzantiumToConstantinopleAt7280000",
        "BerlinToLondonAt12965000",
        "ShanghaiToCancunAtTime1710338135",
        "CancunToPragueAtTime1740000000",
    };

    for (transitions) |transition_str| {
        const transition = ForkTransition.fromString(transition_str);
        try testing.expect(transition != null);
    }
}

test "toInt consistency" {
    // Verify that toInt returns consistent values
    const frontier = Hardfork.FRONTIER;
    const osaka = Hardfork.OSAKA;

    try testing.expectEqual(frontier.toInt(), frontier.toInt());
    try testing.expectEqual(osaka.toInt(), osaka.toInt());

    // Verify ordering through toInt
    try testing.expect(frontier.toInt() < osaka.toInt());
}

test "mainnet activation blocks" {
    try testing.expectEqual(@as(?u64, 0), Hardfork.FRONTIER.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 1150000), Hardfork.HOMESTEAD.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 1920000), Hardfork.DAO.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 2463000), Hardfork.TANGERINE_WHISTLE.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 2675000), Hardfork.SPURIOUS_DRAGON.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 4370000), Hardfork.BYZANTIUM.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 7280000), Hardfork.CONSTANTINOPLE.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 7280000), Hardfork.PETERSBURG.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 9069000), Hardfork.ISTANBUL.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 9200000), Hardfork.MUIR_GLACIER.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 12244000), Hardfork.BERLIN.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 12965000), Hardfork.LONDON.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 13773000), Hardfork.ARROW_GLACIER.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 15050000), Hardfork.GRAY_GLACIER.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 15537394), Hardfork.MERGE.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 17034870), Hardfork.SHANGHAI.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 19426587), Hardfork.CANCUN.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, 22431084), Hardfork.PRAGUE.mainnetActivationBlock());
    try testing.expectEqual(@as(?u64, null), Hardfork.OSAKA.mainnetActivationBlock());
}

test "mainnet activation timestamps" {
    // Pre-Merge forks have no timestamp
    try testing.expectEqual(@as(?u64, null), Hardfork.FRONTIER.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, null), Hardfork.HOMESTEAD.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, null), Hardfork.BERLIN.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, null), Hardfork.LONDON.mainnetActivationTimestamp());

    // Post-Merge forks have timestamps
    try testing.expectEqual(@as(?u64, 1663224162), Hardfork.MERGE.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, 1681338455), Hardfork.SHANGHAI.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, 1710338135), Hardfork.CANCUN.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, 1746612311), Hardfork.PRAGUE.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, 1746612311), Hardfork.activationTimestamp(.PRAGUE));
    try testing.expectEqual(@as(?u64, 1764798551), Hardfork.OSAKA.mainnetActivationTimestamp());
    try testing.expectEqual(@as(?u64, 1764798551), Hardfork.activationTimestamp(.OSAKA));
    try testing.expectEqual(@as(?u64, null), Hardfork.AMSTERDAM.mainnetActivationTimestamp());
}

test "mainnet activation block ordering" {
    const frontier = Hardfork.FRONTIER.mainnetActivationBlock().?;
    const homestead = Hardfork.HOMESTEAD.mainnetActivationBlock().?;
    const berlin = Hardfork.BERLIN.mainnetActivationBlock().?;
    const london = Hardfork.LONDON.mainnetActivationBlock().?;
    const merge = Hardfork.MERGE.mainnetActivationBlock().?;
    const shanghai = Hardfork.SHANGHAI.mainnetActivationBlock().?;
    const cancun = Hardfork.CANCUN.mainnetActivationBlock().?;
    const prague = Hardfork.PRAGUE.mainnetActivationBlock().?;

    try testing.expect(frontier < homestead);
    try testing.expect(homestead < berlin);
    try testing.expect(berlin < london);
    try testing.expect(london < merge);
    try testing.expect(merge < shanghai);
    try testing.expect(shanghai < cancun);
    try testing.expect(cancun < prague);
}

test "mainnet activation timestamp ordering" {
    const merge = Hardfork.MERGE.mainnetActivationTimestamp().?;
    const shanghai = Hardfork.SHANGHAI.mainnetActivationTimestamp().?;
    const cancun = Hardfork.CANCUN.mainnetActivationTimestamp().?;
    const prague = Hardfork.PRAGUE.mainnetActivationTimestamp().?;
    const osaka = Hardfork.OSAKA.mainnetActivationTimestamp().?;

    try testing.expect(merge < shanghai);
    try testing.expect(shanghai < cancun);
    try testing.expect(cancun < prague);
    try testing.expect(prague < osaka);
}

test "isEipActive delegation" {
    try testing.expect(!Hardfork.FRONTIER.isEipActive(150));
    try testing.expect(Hardfork.TANGERINE_WHISTLE.isEipActive(150));

    try testing.expect(!Hardfork.ISTANBUL.isEipActive(2929));
    try testing.expect(Hardfork.BERLIN.isEipActive(2929));

    try testing.expect(!Hardfork.BERLIN.isEipActive(1559));
    try testing.expect(Hardfork.LONDON.isEipActive(1559));

    try testing.expect(!Hardfork.LONDON.isEipActive(3855));
    try testing.expect(Hardfork.SHANGHAI.isEipActive(3855));

    try testing.expect(!Hardfork.SHANGHAI.isEipActive(1153));
    try testing.expect(Hardfork.CANCUN.isEipActive(1153));
    try testing.expect(Hardfork.CANCUN.isEipActive(4844));
    try testing.expect(Hardfork.CANCUN.isEipActive(6780));

    try testing.expect(!Hardfork.CANCUN.isEipActive(7702));
    try testing.expect(Hardfork.PRAGUE.isEipActive(7702));
    try testing.expect(Hardfork.PRAGUE.isEipActive(2537));
    try testing.expect(Hardfork.PRAGUE.isEipActive(7002));

    try testing.expect(Hardfork.OSAKA.isEipActive(7883));
    try testing.expect(Hardfork.OSAKA.isEipActive(7823));
    try testing.expect(Hardfork.OSAKA.isEipActive(7702));
}

test "constantinople petersburg same block" {
    const constantinople_block = Hardfork.CONSTANTINOPLE.mainnetActivationBlock().?;
    const petersburg_block = Hardfork.PETERSBURG.mainnetActivationBlock().?;

    try testing.expectEqual(constantinople_block, petersburg_block);
}

// ============================================================================
// New API Tests - Comparison Operations
// ============================================================================

test "isAfter" {
    try testing.expect(Hardfork.CANCUN.isAfter(.SHANGHAI));
    try testing.expect(Hardfork.PRAGUE.isAfter(.BERLIN));
    try testing.expect(!Hardfork.BERLIN.isAfter(.LONDON));
    try testing.expect(!Hardfork.SHANGHAI.isAfter(.SHANGHAI));
}

test "isEqual" {
    try testing.expect(Hardfork.CANCUN.isEqual(.CANCUN));
    try testing.expect(Hardfork.FRONTIER.isEqual(.FRONTIER));
    try testing.expect(!Hardfork.CANCUN.isEqual(.SHANGHAI));
    try testing.expect(!Hardfork.BERLIN.isEqual(.LONDON));
}

test "compare" {
    try testing.expect(Hardfork.compare(.BERLIN, .LONDON) < 0);
    try testing.expect(Hardfork.compare(.FRONTIER, .CANCUN) < 0);
    try testing.expectEqual(@as(i32, 0), Hardfork.compare(.CANCUN, .CANCUN));
    try testing.expectEqual(@as(i32, 0), Hardfork.compare(.SHANGHAI, .SHANGHAI));
    try testing.expect(Hardfork.compare(.PRAGUE, .SHANGHAI) > 0);
    try testing.expect(Hardfork.compare(.LONDON, .BERLIN) > 0);
}

test "gte" {
    try testing.expect(Hardfork.CANCUN.gte(.SHANGHAI));
    try testing.expect(Hardfork.CANCUN.gte(.CANCUN));
    try testing.expect(!Hardfork.BERLIN.gte(.LONDON));
}

test "lt" {
    try testing.expect(Hardfork.BERLIN.lt(.LONDON));
    try testing.expect(!Hardfork.CANCUN.lt(.SHANGHAI));
    try testing.expect(!Hardfork.LONDON.lt(.LONDON));
}

test "gt" {
    try testing.expect(Hardfork.CANCUN.gt(.SHANGHAI));
    try testing.expect(!Hardfork.BERLIN.gt(.LONDON));
    try testing.expect(!Hardfork.BERLIN.gt(.BERLIN));
}

test "equals" {
    try testing.expect(Hardfork.CANCUN.equals(.CANCUN));
    try testing.expect(!Hardfork.CANCUN.equals(.SHANGHAI));
}

test "lte" {
    try testing.expect(Hardfork.SHANGHAI.lte(.CANCUN));
    try testing.expect(Hardfork.SHANGHAI.lte(.SHANGHAI));
    try testing.expect(!Hardfork.CANCUN.lte(.SHANGHAI));
}

test "min with valid forks" {
    const forks = [_]Hardfork{ .CANCUN, .BERLIN, .SHANGHAI };
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.min(&forks).?);

    const single = [_]Hardfork{.CANCUN};
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.min(&single).?);
}

test "min with empty array" {
    const empty: []const Hardfork = &[_]Hardfork{};
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.min(empty));
}

test "max with valid forks" {
    const forks = [_]Hardfork{ .CANCUN, .BERLIN, .SHANGHAI };
    try testing.expectEqual(Hardfork.CANCUN, Hardfork.max(&forks).?);

    const single = [_]Hardfork{.BERLIN};
    try testing.expectEqual(Hardfork.BERLIN, Hardfork.max(&single).?);
}

test "max with empty array" {
    const empty: []const Hardfork = &[_]Hardfork{};
    try testing.expectEqual(@as(?Hardfork, null), Hardfork.max(empty));
}

test "range ascending" {
    const r = try Hardfork.range(testing.allocator, .BERLIN, .SHANGHAI);
    defer testing.allocator.free(r);

    try testing.expectEqual(@as(usize, 6), r.len);
    try testing.expectEqual(Hardfork.BERLIN, r[0]);
    try testing.expectEqual(Hardfork.LONDON, r[1]);
    try testing.expectEqual(Hardfork.ARROW_GLACIER, r[2]);
    try testing.expectEqual(Hardfork.GRAY_GLACIER, r[3]);
    try testing.expectEqual(Hardfork.MERGE, r[4]);
    try testing.expectEqual(Hardfork.SHANGHAI, r[5]);
}

test "range descending" {
    const r = try Hardfork.range(testing.allocator, .SHANGHAI, .BERLIN);
    defer testing.allocator.free(r);

    try testing.expectEqual(@as(usize, 6), r.len);
    try testing.expectEqual(Hardfork.SHANGHAI, r[0]);
    try testing.expectEqual(Hardfork.MERGE, r[1]);
    try testing.expectEqual(Hardfork.GRAY_GLACIER, r[2]);
    try testing.expectEqual(Hardfork.ARROW_GLACIER, r[3]);
    try testing.expectEqual(Hardfork.LONDON, r[4]);
    try testing.expectEqual(Hardfork.BERLIN, r[5]);
}

test "range single element" {
    const r = try Hardfork.range(testing.allocator, .CANCUN, .CANCUN);
    defer testing.allocator.free(r);

    try testing.expectEqual(@as(usize, 1), r.len);
    try testing.expectEqual(Hardfork.CANCUN, r[0]);
}

test "range adjacent" {
    const r = try Hardfork.range(testing.allocator, .BERLIN, .LONDON);
    defer testing.allocator.free(r);

    try testing.expectEqual(@as(usize, 2), r.len);
    try testing.expectEqual(Hardfork.BERLIN, r[0]);
    try testing.expectEqual(Hardfork.LONDON, r[1]);
}

// ============================================================================
// New API Tests - String Conversion
// ============================================================================

test "toString" {
    try testing.expectEqualStrings("cancun", Hardfork.CANCUN.toString());
    try testing.expectEqualStrings("shanghai", Hardfork.SHANGHAI.toString());
    try testing.expectEqualStrings("london", Hardfork.LONDON.toString());
    try testing.expectEqualStrings("berlin", Hardfork.BERLIN.toString());
    try testing.expectEqualStrings("merge", Hardfork.MERGE.toString());
    try testing.expectEqualStrings("petersburg", Hardfork.PETERSBURG.toString());
}

test "toString all hardforks" {
    const ids = Hardfork.allIds();
    for (ids) |id| {
        const name = id.toString();
        try testing.expect(name.len > 0);
    }
}

test "toString roundtrip with fromString" {
    const ids = Hardfork.allIds();
    for (ids) |id| {
        const name = id.toString();
        const parsed = Hardfork.fromString(name);
        try testing.expectEqual(id, parsed.?);
    }
}

test "isValidName" {
    try testing.expect(Hardfork.isValidName("cancun"));
    try testing.expect(Hardfork.isValidName("shanghai"));
    try testing.expect(Hardfork.isValidName("paris"));
    try testing.expect(Hardfork.isValidName("constantinoplefix"));
    try testing.expect(Hardfork.isValidName("Cancun"));
    try testing.expect(Hardfork.isValidName("SHANGHAI"));
    try testing.expect(!Hardfork.isValidName("unknown"));
    try testing.expect(!Hardfork.isValidName(""));
    try testing.expect(!Hardfork.isValidName("not-a-fork"));
}

test "allNames" {
    const names = Hardfork.allNames();
    try testing.expectEqual(@as(usize, 21), names.len);
    try testing.expectEqualStrings("frontier", names[0]);
    try testing.expectEqualStrings("cancun", names[16]);
    try testing.expectEqualStrings("osaka", names[18]);
    try testing.expectEqualStrings("amsterdam", names[19]);
    try testing.expectEqualStrings("bogota", names[20]);

    // All names should be valid
    for (names) |name| {
        try testing.expect(Hardfork.isValidName(name));
    }
}

test "allIds" {
    const ids = Hardfork.allIds();
    try testing.expectEqual(@as(usize, 21), ids.len);
    try testing.expectEqual(Hardfork.FRONTIER, ids[0]);
    try testing.expectEqual(Hardfork.CANCUN, ids[16]);
    try testing.expectEqual(Hardfork.OSAKA, ids[18]);
    try testing.expectEqual(Hardfork.AMSTERDAM, ids[19]);
    try testing.expectEqual(Hardfork.BOGOTA, ids[20]);
}

// ============================================================================
// New API Tests - Feature Detection
// ============================================================================

test "hasEIP1559" {
    try testing.expect(Hardfork.LONDON.hasEIP1559());
    try testing.expect(Hardfork.MERGE.hasEIP1559());
    try testing.expect(Hardfork.SHANGHAI.hasEIP1559());
    try testing.expect(Hardfork.CANCUN.hasEIP1559());
    try testing.expect(Hardfork.PRAGUE.hasEIP1559());
    try testing.expect(!Hardfork.BERLIN.hasEIP1559());
    try testing.expect(!Hardfork.ISTANBUL.hasEIP1559());
    try testing.expect(!Hardfork.FRONTIER.hasEIP1559());
}

test "supportsEIP1559" {
    try testing.expect(Hardfork.LONDON.supportsEIP1559());
    try testing.expect(!Hardfork.BERLIN.supportsEIP1559());
}

test "hasEIP3855" {
    try testing.expect(Hardfork.SHANGHAI.hasEIP3855());
    try testing.expect(Hardfork.CANCUN.hasEIP3855());
    try testing.expect(Hardfork.PRAGUE.hasEIP3855());
    try testing.expect(!Hardfork.MERGE.hasEIP3855());
    try testing.expect(!Hardfork.LONDON.hasEIP3855());
    try testing.expect(!Hardfork.BERLIN.hasEIP3855());
}

test "supportsPUSH0" {
    try testing.expect(Hardfork.SHANGHAI.supportsPUSH0());
    try testing.expect(!Hardfork.MERGE.supportsPUSH0());
}

test "hasEIP4844" {
    try testing.expect(Hardfork.CANCUN.hasEIP4844());
    try testing.expect(Hardfork.PRAGUE.hasEIP4844());
    try testing.expect(Hardfork.OSAKA.hasEIP4844());
    try testing.expect(!Hardfork.SHANGHAI.hasEIP4844());
    try testing.expect(!Hardfork.MERGE.hasEIP4844());
    try testing.expect(!Hardfork.LONDON.hasEIP4844());
}

test "supportsBlobs" {
    try testing.expect(Hardfork.CANCUN.supportsBlobs());
    try testing.expect(!Hardfork.SHANGHAI.supportsBlobs());
}

test "hasEIP1153" {
    try testing.expect(Hardfork.CANCUN.hasEIP1153());
    try testing.expect(Hardfork.PRAGUE.hasEIP1153());
    try testing.expect(!Hardfork.SHANGHAI.hasEIP1153());
    try testing.expect(!Hardfork.MERGE.hasEIP1153());
}

test "supportsTransientStorage" {
    try testing.expect(Hardfork.CANCUN.supportsTransientStorage());
    try testing.expect(!Hardfork.SHANGHAI.supportsTransientStorage());
}

test "isPostMerge" {
    try testing.expect(Hardfork.MERGE.isPostMerge());
    try testing.expect(Hardfork.SHANGHAI.isPostMerge());
    try testing.expect(Hardfork.CANCUN.isPostMerge());
    try testing.expect(Hardfork.PRAGUE.isPostMerge());
    try testing.expect(!Hardfork.GRAY_GLACIER.isPostMerge());
    try testing.expect(!Hardfork.LONDON.isPostMerge());
    try testing.expect(!Hardfork.BERLIN.isPostMerge());
}

test "isPoS" {
    try testing.expect(Hardfork.MERGE.isPoS());
    try testing.expect(!Hardfork.LONDON.isPoS());
}

test "EIP-7939 activates at Osaka" {
    try std.testing.expect(!Hardfork.PRAGUE.isEipActive(7939));
    try std.testing.expect(Hardfork.OSAKA.isEipActive(7939));
}
