;; ==========================================================================
;; Theorem : erc_batch_result_length_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For a 64-bit tail length of at least 32 bytes, a uint256 count
;;   passes readNumbers exactly when its length word and all elements fit.
;;   An accepted count survives narrowing and multiplying by 32 in usize.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Standards/abi.zig:136 (readNumbers)
;;   | pub fn readNumbers(tail: []const u8) Error!Numbers {
;;   |     if (tail.len < 32) return error.InvalidEncoding;
;;   |     const count = try uint(tail[0..32]);
;;   |     if (count > (tail.len - 32) / 32) return error.InvalidEncoding;
;;   |     return .{ .bytes = tail[32..][0 .. 32 * @as(usize, @intCast(count))] };
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const len (_ BitVec 64))
(declare-const count (_ BitVec 256))
(define-fun slots () (_ BitVec 64) (bvudiv (bvsub len #x0000000000000020) #x0000000000000020))
(define-fun fits () Bool (bvule count ((_ zero_extend 192) slots)))
(define-fun payload () (_ BitVec 262) (bvmul (_ bv32 262) ((_ zero_extend 6) count)))
(define-fun narrow () (_ BitVec 64) (bvmul #x0000000000000020 ((_ extract 63 0) count)))

;; ---- Hypotheses
; The length word is available.
(assert (bvuge len #x0000000000000020))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= fits (bvule (bvadd payload (_ bv32 262)) ((_ zero_extend 198) len)))
    (=> fits (= ((_ zero_extend 198) narrow) payload)))))
(check-sat)
(exit)
