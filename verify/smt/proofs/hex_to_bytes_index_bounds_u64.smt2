;; ==========================================================================
;; Theorem : hex_to_bytes_index_bounds_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit hex string lengths and loop indices of hexToBytes past its guards
;;   (len >= 2, even digit count), hex_digits[i] and hex_digits[i + 1] are in bounds,
;;   bytes[i / 2] is inside the `digits / 2` allocation and `i += 2` cannot overflow; and for
;;   ALL hex-digit bytes c, hexCharToValue returns the digit value (<= 15, and c is recovered
;;   from it), so `high * 16 + low` fits u8 without wrapping.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Hex/Hex.zig:115 (hexToBytes)
;;   | pub fn hexToBytes(allocator: std.mem.Allocator, hex: []const u8) ![]u8 {
;;   |     if (hex.len < 2 or !std.mem.eql(u8, hex[0..2], "0x")) {
;;   |         return HexError.InvalidHexFormat;
;;   |     }
;;   | 
;;   |     const hex_digits = hex[2..];
;;   |     if (hex_digits.len % 2 != 0) {
;;   |         return HexError.OddLengthHex;
;;   |     }
;;   | 
;;   |     const bytes = try allocator.alloc(u8, hex_digits.len / 2);
;;   |     errdefer allocator.free(bytes);
;;   | 
;;   |     var i: usize = 0;
;;   |     while (i < hex_digits.len) : (i += 2) {
;;   |         const high = hexCharToValue(hex_digits[i]) orelse return HexError.InvalidHexCharacter;
;;   |         const low = hexCharToValue(hex_digits[i + 1]) orelse return HexError.InvalidHexCharacter;
;;   |         bytes[i / 2] = high * 16 + low;
;;   |     }
;;   | 
;;   |     return bytes;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Hex/Hex.zig:491 (hexCharToValue)
;;   | fn hexCharToValue(c: u8) ?u8 {
;;   |     return switch (c) {
;;   |         '0'...'9' => c - '0',
;;   |         'a'...'f' => c - 'a' + 10,
;;   |         'A'...'F' => c - 'A' + 10,
;;   |         else => null,
;;   |     };
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const L (_ BitVec 64))
(declare-const i (_ BitVec 64))
(declare-const c (_ BitVec 8))
(declare-const hi (_ BitVec 8))
(declare-const lo (_ BitVec 8))
(define-fun D () (_ BitVec 64) (bvsub L #x0000000000000002))
(define-fun isDigit () Bool (and (bvuge c #x30) (bvule c #x39)))
(define-fun isLower () Bool (and (bvuge c #x61) (bvule c #x66)))
(define-fun isUpper () Bool (and (bvuge c #x41) (bvule c #x46)))
(define-fun hexVal () (_ BitVec 8)
  (ite isDigit (bvsub c #x30) (ite isLower (bvadd (bvsub c #x61) #x0a) (bvadd (bvsub c #x41) #x0a))))

;; ---- Hypotheses
; guard: hex.len >= 2 (`0x` prefix)
(assert (bvuge L #x0000000000000002))
; guard: hex_digits.len % 2 == 0
(assert (= (bvurem D #x0000000000000002) #x0000000000000000))
; loop condition: i < hex_digits.len
(assert (bvult i D))
; loop invariant: i is even (i = 0, i += 2)
(assert (= (bvurem i #x0000000000000002) #x0000000000000000))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvult (bvadd i #x0000000000000001) D)
    (bvult (bvudiv i #x0000000000000002) (bvudiv D #x0000000000000002))
    (bvule (bvadd i #x0000000000000002) D)
    (bvugt (bvadd i #x0000000000000002) i)
    (=> (or isDigit isLower isUpper) (bvule hexVal #x0f))
    (=> (or isDigit isLower isUpper) (= (bvadd (ite isDigit #x30 (ite isLower #x57 #x37)) hexVal) c))
    (=> (and (bvule hi #x0f) (bvule lo #x0f)) (bvule (bvadd ((_ zero_extend 8) (bvmul hi #x10)) ((_ zero_extend 8) lo)) #x00ff))
    (=> (bvule hi #x0f) (= ((_ zero_extend 8) (bvmul hi #x10)) (bvmul ((_ zero_extend 8) hi) #x0010))))))
(check-sat)
(exit)
