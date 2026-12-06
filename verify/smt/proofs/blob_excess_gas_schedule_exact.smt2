;; ==========================================================================
;; Theorem : blob_excess_gas_schedule_exact
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u64 parent excess blob gas, parent blob gas used and schedule targets:
;;   calculateExcessBlobGasForSchedule's u128 sums cannot overflow and the result equals the
;;   EIP-4844 / EIP-7691 excess max(0, excess + used - GAS_PER_BLOB * target), saturated to
;;   maxInt(u64).
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Blob/blob.zig:232 (calculateExcessBlobGasForSchedule)
;;   | pub fn calculateExcessBlobGasForSchedule(
;;   |     parent_excess_blob_gas: u64,
;;   |     parent_blob_gas_used: u64,
;;   |     schedule: BlobSchedule,
;;   | ) u64 {
;;   |     const parent_blob_gas: u128 = @as(u128, parent_excess_blob_gas) + parent_blob_gas_used;
;;   |     const target_blob_gas: u128 = @as(u128, BLOB_GAS_PER_BLOB) * schedule.target;
;;   |     if (parent_blob_gas < target_blob_gas) return 0;
;;   |     return std.math.cast(u64, parent_blob_gas - target_blob_gas) orelse std.math.maxInt(u64);
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Blob/blob.zig:147 (calculateExcessBlobGas)
;;   | pub fn calculateExcessBlobGas(parent_excess_blob_gas: u64, parent_blob_gas_used: u64) u64 {
;;   |     return calculateExcessBlobGasForSchedule(parent_excess_blob_gas, parent_blob_gas_used, BlobSchedule.cancun);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const excess (_ BitVec 64))
(declare-const used (_ BitVec 64))
(declare-const target (_ BitVec 64))
(define-fun parentGas () (_ BitVec 128) (bvadd ((_ zero_extend 64) excess) ((_ zero_extend 64) used)))
(define-fun targetGas () (_ BitVec 128) (bvmul #x00000000000000000000000000020000 ((_ zero_extend 64) target)))
(define-fun result () (_ BitVec 64)
  (ite (bvult parentGas targetGas) #x0000000000000000
  (let ((d (bvsub parentGas targetGas)))
    (ite (bvule d #x0000000000000000ffffffffffffffff) ((_ extract 63 0) d) #xffffffffffffffff))))
(define-fun exactPos () (_ BitVec 200)
  (bvsub (bvadd ((_ zero_extend 136) excess) ((_ zero_extend 136) used)) (bvmul #x00000000000000000000000000000000000000000000020000 ((_ zero_extend 136) target))))
(define-fun exactNeg () Bool
  (bvult (bvadd ((_ zero_extend 136) excess) ((_ zero_extend 136) used)) (bvmul #x00000000000000000000000000000000000000000000020000 ((_ zero_extend 136) target))))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= ((_ zero_extend 72) parentGas) (bvadd ((_ zero_extend 136) excess) ((_ zero_extend 136) used)))
    (= ((_ zero_extend 72) targetGas) (bvmul #x00000000000000000000000000000000000000000000020000 ((_ zero_extend 136) target)))
    (= result (ite exactNeg #x0000000000000000 (ite (bvule exactPos ((_ zero_extend 136) #xffffffffffffffff)) ((_ extract 63 0) exactPos) #xffffffffffffffff))))))
(check-sat)
(exit)
