;; ==========================================================================
;; Theorem : blob_eip7918_reserve_ceiling_equiv
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u256 parent base fees > 0 and true blob base fees (u256): the u512 ceiling
;;   reserve = (BLOB_BASE_COST * base + GAS_PER_BLOB - 1) / GAS_PER_BLOB is <= 2^252 (its
;;   @intCast to u256 cannot fail; the bound is attained at base = 2^256 - 15, so the source
;;   comment's strict `< 2^252` is off by one but harmless), and with fee = min(true_fee, reserve) (the
;;   fakeExponentialCapped cap contract) the test `fee < reserve` is EXACTLY the EELS
;;   reserve-price condition BLOB_BASE_COST * base > GAS_PER_BLOB * true_fee.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Blob/blob.zig:257 (calculateExcessBlobGasEip7918)
;;   | pub fn calculateExcessBlobGasEip7918(
;;   |     parent_excess_blob_gas: u64,
;;   |     parent_blob_gas_used: u64,
;;   |     parent_base_fee_per_gas: u256,
;;   |     schedule: BlobSchedule,
;;   | ) u64 {
;;   |     std.debug.assert(schedule.max != 0);
;;   |     std.debug.assert(schedule.target <= schedule.max);
;;   |     std.debug.assert(schedule.base_fee_update_fraction != 0);
;;   | 
;;   |     const target_blob_gas: u128 = @as(u128, BLOB_GAS_PER_BLOB) * schedule.target;
;;   |     const parent_blob_gas: u128 = @as(u128, parent_excess_blob_gas) + parent_blob_gas_used;
;;   |     if (parent_blob_gas < target_blob_gas) return 0;
;;   | 
;;   |     if (parent_base_fee_per_gas > 0) {
;;   |         // Exact strict '>' equivalence for positive integers:
;;   |         // BLOB_BASE_COST * base_fee > BLOB_GAS_PER_BLOB * fee
;;   |         //   <=> fee < ceil(BLOB_BASE_COST * base_fee / BLOB_GAS_PER_BLOB)
;;   |         // Since BLOB_BASE_COST (8192) < BLOB_GAS_PER_BLOB (131072), reserve < 2^252 <= maxInt(u256).
;;   |         const reserve: u256 = @intCast(
;;   |             (@as(u512, BLOB_BASE_COST) * parent_base_fee_per_gas + BLOB_GAS_PER_BLOB - 1) / BLOB_GAS_PER_BLOB,
;;   |         );
;;   |         const fee = fakeExponentialCapped(
;;   |             MIN_BLOB_BASE_FEE,
;;   |             parent_excess_blob_gas,
;;   |             schedule.base_fee_update_fraction,
;;   |             reserve,
;;   |         );
;;   |         if (fee < reserve) {
;;   |             const delta: u128 = schedule.max - schedule.target;
;;   |             const excess: u128 = @as(u128, parent_excess_blob_gas) + (@as(u128, parent_blob_gas_used) * delta) / schedule.max;
;;   |             return std.math.cast(u64, excess) orelse std.math.maxInt(u64);
;;   |         }
;;   |     }
;;   | 
;;   |     return std.math.cast(u64, parent_blob_gas - target_blob_gas) orelse std.math.maxInt(u64);
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Blob/blob.zig:78 (fakeExponentialCapped)
;;   | fn fakeExponentialCapped(factor: u64, numerator: u64, denominator: u64, max_result: u256) u256 {
;;   |     std.debug.assert(denominator != 0);
;;   |     const denom: u512 = denominator;
;;   |     const cap: u512 = @as(u512, max_result) * denom;
;;   | 
;;   |     var output: u512 = 0;
;;   |     var numerator_accum: u512 = @as(u512, factor) * denom;
;;   |     var i: u512 = 1;
;;   | 
;;   |     while (numerator_accum > 0) {
;;   |         output += numerator_accum;
;;   |         if (output >= cap) return max_result;
;;   |         numerator_accum = (numerator_accum * numerator) / (denom * i);
;;   |         i += 1;
;;   |     }
;;   | 
;;   |     return @intCast(output / denom);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const base Word)
(declare-const trueFee Word)
(define-fun w512 ((x Word)) (_ BitVec 512) ((_ zero_extend 256) x))
(define-fun reserve512 () (_ BitVec 512)
  (bvudiv (bvadd (bvmul #x00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000002000 (w512 base)) #x0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001ffff) #x00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000020000))
(define-fun reserve () Word ((_ extract 255 0) reserve512))
(define-fun fee () Word (ite (bvuge trueFee reserve) reserve trueFee))
(define-fun eels () Bool (bvugt (bvmul #x00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000002000 (w512 base)) (bvmul #x00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000020000 (w512 trueFee))))

;; ---- Hypotheses
; branch guard: parent_base_fee_per_gas > 0
(assert (bvugt base #x0000000000000000000000000000000000000000000000000000000000000000))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvule reserve512 #x00000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000000000000)
    (= (bvult fee reserve) eels))))
(check-sat)
(exit)
