;; ==========================================================================
;; Theorem : eip1559_fee_delta_bound_w8
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   At reduced width (8-bit u64 stand-ins, 16-bit stand-in for u128), for ALL fee, target
;;   > 0 and gas deltas <= target (the EIP-1559 elasticity bound: gas used <= 2 * target):
;;   calculateFeeDelta(fee, delta, target, 8) <= fee / 8, so one block moves the base fee by at
;;   most 12.5% and the below-target `parent -| delta` never actually saturates.
;; Notes   :
;;   Reduced-width model: division by a symbolic divisor of a symbolic product times out
;;   at 16 bits; the formula is width-generic (u64 operands, u128 intermediate).
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/FeeMarket/fee_market.zig:9 (calculateFeeDelta)
;;   | fn calculateFeeDelta(fee: u64, gas_delta: u64, gas_target: u64, denominator: u64) u64 {
;;   |     // Using u128 for intermediate calculation to avoid overflow
;;   |     const intermediate: u128 = @as(u128, fee) * @as(u128, gas_delta);
;;   |     // Avoid division by zero
;;   |     const divisor: u128 = @max(1, @as(u128, gas_target) * @as(u128, denominator));
;;   |     return @intCast(@min(@as(u128, std.math.maxInt(u64)), intermediate / divisor));
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/FeeMarket/fee_market.zig:56 (nextBaseFee)
;;   | pub fn nextBaseFee(parent_base_fee: u64, parent_gas_used: u64, parent_gas_target: u64) u64 {
;;   |     var new_base_fee = parent_base_fee;
;;   | 
;;   |     if (parent_gas_used == parent_gas_target) {
;;   |         // At target: base fee unchanged
;;   |     } else if (parent_gas_used > parent_gas_target) {
;;   |         const gas_used_delta = parent_gas_used - parent_gas_target;
;;   |         // Upward adjustment is at least 1 wei (EIP-1559)
;;   |         const base_fee_delta = @max(1, calculateFeeDelta(parent_base_fee, gas_used_delta, parent_gas_target, BASE_FEE_CHANGE_DENOMINATOR));
;;   |         // Sum in u128 and saturate at maxInt(u64): a fee that cannot be
;;   |         // represented still rises to the ceiling instead of freezing at parent.
;;   |         const raised: u128 = @as(u128, parent_base_fee) + @as(u128, base_fee_delta);
;;   |         new_base_fee = @intCast(@min(raised, @as(u128, std.math.maxInt(u64))));
;;   |     } else {
;;   |         // Below target (an empty parent block included): no minimum delta
;;   |         const gas_used_delta = parent_gas_target - parent_gas_used;
;;   |         const base_fee_delta = calculateFeeDelta(parent_base_fee, gas_used_delta, parent_gas_target, BASE_FEE_CHANGE_DENOMINATOR);
;;   |         new_base_fee = parent_base_fee -| base_fee_delta;
;;   |     }
;;   | 
;;   |     return new_base_fee;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const fee (_ BitVec 8))
(declare-const gd (_ BitVec 8))
(declare-const gt (_ BitVec 8))
(define-fun delta () (_ BitVec 8)
  (let ((inter (bvmul ((_ zero_extend 8) fee) ((_ zero_extend 8) gd)))
        (div0 (bvmul ((_ zero_extend 8) gt) #x0008)))
  (let ((divisor (ite (bvult div0 #x0001) #x0001 div0)))
  (let ((q (bvudiv inter divisor)))
  ((_ extract 7 0) (ite (bvult #x00ff q) #x00ff q))))))

;; ---- Hypotheses
; gas target > 0
(assert (not (= gt #x00)))
; |gas used - target| <= target
(assert (bvule gd gt))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and (bvule delta (bvudiv fee #x08)) (bvule delta fee))))
(check-sat)
(exit)
