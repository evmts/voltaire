;; ==========================================================================
;; Theorem : erc_dynamic_tail_capacity_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For 64-bit byte counts with end <= out.len, the guard for one
;;   dynamic tail accepts exactly when a length word and tailWords payload words
;;   fit. In that case the updated end is representable and equals the exact end.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Standards/abi.zig:89 (call)
;;   | pub fn call(out: []u8, selector: u32, args: []const Arg) Error![]const u8 {
;;   |     if (out.len < 4 or args.len > (out.len - 4) / 32) return error.BufferTooSmall;
;;   |     var end = 4 + 32 * args.len;
;;   |     for (args) |arg| {
;;   |         if (arg == .fixed) continue;
;;   |         if (arg.tailWords() >= (out.len - end) / 32) return error.BufferTooSmall;
;;   |         end += (1 + arg.tailWords()) * 32;
;;   |     }
;;   |     std.mem.writeInt(u32, out[0..4], selector, .big);
;;   |     var cursor = 4 + 32 * args.len;
;;   |     for (args, 0..) |arg, i| {
;;   |         const slot = out[4 + 32 * i ..][0..32];
;;   |         switch (arg) {
;;   |             .fixed => |w| slot.* = w,
;;   |             else => {
;;   |                 slot.* = word(cursor - 4);
;;   |                 const next = cursor + (1 + arg.tailWords()) * 32;
;;   |                 arg.writeTail(out[cursor..next]);
;;   |                 cursor = next;
;;   |             },
;;   |         }
;;   |     }
;;   |     return out[0..end];
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const end (_ BitVec 64))
(declare-const capacity (_ BitVec 64))
(declare-const words (_ BitVec 64))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 70) ((_ zero_extend 6) x))
(define-fun fits () Bool (bvult words (bvudiv (bvsub capacity end) #x0000000000000020)))
(define-fun next () (_ BitVec 64) (bvadd end (bvmul #x0000000000000020 (bvadd words #x0000000000000001))))
(define-fun exact () (_ BitVec 70) (bvadd (wide end) (bvmul (_ bv32 70) (bvadd (wide words) (_ bv1 70)))))

;; ---- Hypotheses
; The head and preceding tails fit.
(assert (bvule end capacity))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= fits (bvule exact (wide capacity)))
    (=> fits (= (wide next) exact)))))
(check-sat)
(exit)
