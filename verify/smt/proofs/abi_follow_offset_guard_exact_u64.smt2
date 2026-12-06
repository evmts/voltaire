;; ==========================================================================
;; Theorem : abi_follow_offset_guard_exact_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u256 offset words, 64-bit base and data.len: Cursor.followOffset
;;   (std.math.cast to usize, checked add, `target > data.len`) succeeds EXACTLY when
;;   base + offset <= data.len over exact 258-bit integers, and then the new cursor position
;;   is exactly base + offset.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:145 (Cursor.followOffset)
;;   |     pub fn followOffset(self: *Cursor, base: usize) AbiError!Cursor {
;;   |         const offset = try self.readU256Word();
;;   |         const offset_usize = std.math.cast(usize, offset) orelse return AbiError.OutOfBounds;
;;   |         const target = std.math.add(usize, base, offset_usize) catch return AbiError.OutOfBounds;
;;   |         if (target > self.data.len) return AbiError.OutOfBounds;
;;   |         return self.atPosition(target);
;;   |     }
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:133 (Cursor.readU256Word)
;;   |     pub fn readU256Word(self: *Cursor) AbiError!u256 {
;;   |         const bytes = try self.readBytes(32);
;;   |         return std.mem.readInt(u256, bytes[0..32], .big);
;;   |     }
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:153 (Cursor.atPosition)
;;   |     pub fn atPosition(self: *const Cursor, pos: usize) Cursor {
;;   |         return Cursor{
;;   |             .data = self.data,
;;   |             .position = pos,
;;   |             .budget = self.budget,
;;   |         };
;;   |     }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const off Word)
(declare-const base (_ BitVec 64))
(declare-const dlen (_ BitVec 64))
(define-fun castOk () Bool (bvule off #x000000000000000000000000000000000000000000000000ffffffffffffffff))
(define-fun offU () (_ BitVec 64) ((_ extract 63 0) off))
(define-fun addOk () Bool (bvule ((_ zero_extend 1) base) (bvsub (_ bv18446744073709551615 65) ((_ zero_extend 1) offU))))
(define-fun target () (_ BitVec 64) (bvadd base offU))
(define-fun ok () Bool (and castOk addOk (not (bvugt target dlen))))
(define-fun exact () (_ BitVec 258) (bvadd ((_ zero_extend 194) base) ((_ zero_extend 2) off)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= ok (bvule exact ((_ zero_extend 194) dlen)))
    (=> ok (= ((_ zero_extend 194) target) exact)))))
(check-sat)
(exit)
