//! NIST FIPS-203 ML-KEM (Module-Lattice-Based Key-Encapsulation Mechanism)
//!
//! Pure-Zig post-quantum key encapsulation backed by Zig's `std.crypto.kem.ml_kem`:
//! - `MLKem512`  (NIST Category 1: pk 800 B, sk 1632 B, ct 768 B, ss 32 B)
//! - `MLKem768`  (NIST Category 3: pk 1184 B, sk 2400 B, ct 1088 B, ss 32 B)
//! - `MLKem1024` (NIST Category 5: pk 1568 B, sk 3168 B, ct 1568 B, ss 32 B)

const std = @import("std");
const ml_kem_std = std.crypto.kem.ml_kem;

pub const Error = error{
    NonCanonicalKey,
    DecapsulationFailed,
};

fn Scheme(comptime Impl: type) type {
    return struct {
        pub const public_key_length: usize = Impl.PublicKey.encoded_length;
        pub const secret_key_length: usize = Impl.SecretKey.encoded_length;
        pub const ciphertext_length: usize = Impl.ciphertext_length;
        pub const shared_secret_length: usize = Impl.shared_length;
        pub const seed_length: usize = Impl.seed_length;
        pub const encaps_seed_length: usize = Impl.encaps_seed_length;

        pub const KeyPair = struct {
            public_key: [public_key_length]u8,
            secret_key: [secret_key_length]u8,

            pub fn deinit(self: *KeyPair) void {
                std.crypto.secureZero(u8, &self.secret_key);
            }
        };

        pub const Encapsulation = struct {
            ciphertext: [ciphertext_length]u8,
            shared_secret: [shared_secret_length]u8,

            pub fn deinit(self: *Encapsulation) void {
                std.crypto.secureZero(u8, &self.shared_secret);
            }
        };

        /// Deterministically derive an ML-KEM key pair from a 64-byte seed `(d || z)`.
        pub fn keyGenFromSeed(seed: [seed_length]u8) Error!KeyPair {
            var seed_copy = seed;
            defer std.crypto.secureZero(u8, &seed_copy);
            var kp = Impl.KeyPair.generateDeterministic(seed_copy) catch return error.NonCanonicalKey;
            defer std.crypto.secureZero(u8, std.mem.asBytes(&kp.secret_key));
            return .{
                .public_key = kp.public_key.toBytes(),
                .secret_key = kp.secret_key.toBytes(),
            };
        }

        /// Generate a random ML-KEM key pair using `std.Io`.
        pub fn keyGen(io: std.Io) KeyPair {
            var kp = Impl.KeyPair.generate(io);
            defer std.crypto.secureZero(u8, std.mem.asBytes(&kp.secret_key));
            return .{
                .public_key = kp.public_key.toBytes(),
                .secret_key = kp.secret_key.toBytes(),
            };
        }

        /// Encapsulate a fresh shared secret to `public_key` using `std.Io`.
        pub fn encaps(public_key: *const [public_key_length]u8, io: std.Io) Error!Encapsulation {
            const pk = Impl.PublicKey.fromBytes(public_key) catch return error.NonCanonicalKey;
            const res = pk.encaps(io);
            return .{
                .ciphertext = res.ciphertext,
                .shared_secret = res.shared_secret,
            };
        }

        /// Deterministically encapsulate a shared secret using a 32-byte seed `m`.
        pub fn encapsDeterministic(
            public_key: *const [public_key_length]u8,
            seed: *const [encaps_seed_length]u8,
        ) Error!Encapsulation {
            const pk = Impl.PublicKey.fromBytes(public_key) catch return error.NonCanonicalKey;
            const res = pk.encapsDeterministic(seed);
            return .{
                .ciphertext = res.ciphertext,
                .shared_secret = res.shared_secret,
            };
        }

        /// Decapsulate `ciphertext` using `secret_key` (implicit rejection on tampered ct per FIPS-203).
        pub fn decaps(
            ciphertext: *const [ciphertext_length]u8,
            secret_key: *const [secret_key_length]u8,
        ) Error![shared_secret_length]u8 {
            var sk = Impl.SecretKey.fromBytes(secret_key) catch return error.NonCanonicalKey;
            defer std.crypto.secureZero(u8, std.mem.asBytes(&sk));
            return sk.decaps(ciphertext) catch return error.DecapsulationFailed;
        }
    };
}

pub const MLKem512 = Scheme(ml_kem_std.MLKem512);
pub const MLKem768 = Scheme(ml_kem_std.MLKem768);
pub const MLKem1024 = Scheme(ml_kem_std.MLKem1024);

test "ML-KEM-512, 768, 1024 deterministic encaps/decaps roundtrip" {
    const testing = std.testing;
    inline for (.{ MLKem512, MLKem768, MLKem1024 }) |Kem| {
        const seed: [Kem.seed_length]u8 = @splat(0x55);
        const kp = try Kem.keyGenFromSeed(seed);
        const m: [Kem.encaps_seed_length]u8 = @splat(0xAA);
        const enc = try Kem.encapsDeterministic(&kp.public_key, &m);
        const dec = try Kem.decaps(&enc.ciphertext, &kp.secret_key);
        try testing.expectEqualSlices(u8, &enc.shared_secret, &dec);

        var bad_ct = enc.ciphertext;
        bad_ct[0] ^= 0xff;
        const bad_dec = try Kem.decaps(&bad_ct, &kp.secret_key);
        try testing.expect(!std.mem.eql(u8, &enc.shared_secret, &bad_dec));
        // Implicit rejection is deterministic for the same (ciphertext, secret_key)
        const bad_dec2 = try Kem.decaps(&bad_ct, &kp.secret_key);
        try testing.expectEqualSlices(u8, &bad_dec, &bad_dec2);
    }
}

test "ML-KEM-512, 768, 1024 randomized keyGen and encaps roundtrip and key isolation" {
    const testing = std.testing;
    inline for (.{ MLKem512, MLKem768, MLKem1024 }) |Kem| {
        const kp_a = Kem.keyGen(testing.io);
        const kp_b = Kem.keyGen(testing.io);
        try testing.expect(!std.mem.eql(u8, &kp_a.public_key, &kp_b.public_key));

        const enc = try Kem.encaps(&kp_a.public_key, testing.io);
        const dec_a = try Kem.decaps(&enc.ciphertext, &kp_a.secret_key);
        try testing.expectEqualSlices(u8, &enc.shared_secret, &dec_a);

        // Decapsulating with a different secret key yields implicit rejection != shared_secret
        const dec_b = try Kem.decaps(&enc.ciphertext, &kp_b.secret_key);
        try testing.expect(!std.mem.eql(u8, &enc.shared_secret, &dec_b));
    }
}
