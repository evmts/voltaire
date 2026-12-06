;; ==========================================================================
;; Theorem : eip1559_next_base_fee_direction
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u64 parent base fee, gas used and gas target (no clamp assumed): nextBaseFee
;;   leaves the fee unchanged at target; above target returns exactly
;;   min(parent + max(1, delta), maxInt(u64)), which is strictly greater than parent unless
;;   parent is already maxInt(u64) (never frozen); below target returns parent -| delta <= parent.
;;   The u128 sum and the saturating cast cannot overflow.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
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
;; --- [zig] packages/voltaire-zig/src/primitives/FeeMarket/fee_market.zig:9 (calculateFeeDelta)
;;   | fn calculateFeeDelta(fee: u64, gas_delta: u64, gas_target: u64, denominator: u64) u64 {
;;   |     // Using u128 for intermediate calculation to avoid overflow
;;   |     const intermediate: u128 = @as(u128, fee) * @as(u128, gas_delta);
;;   |     // Avoid division by zero
;;   |     const divisor: u128 = @max(1, @as(u128, gas_target) * @as(u128, denominator));
;;   |     return @intCast(@min(@as(u128, std.math.maxInt(u64)), intermediate / divisor));
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const parent (_ BitVec 64))
(declare-const used (_ BitVec 64))
(declare-const target (_ BitVec 64))
; fee_market.zig calculateFeeDelta: min(maxInt(u64), fee * delta / max(1, target * denominator)) in u128
(define-fun feeDelta ((fee (_ BitVec 64)) (gd (_ BitVec 64)) (gt (_ BitVec 64))) (_ BitVec 64)
  (let ((inter (bvmul ((_ zero_extend 64) fee) ((_ zero_extend 64) gd)))
        (div0 (bvmul ((_ zero_extend 64) gt) #x00000000000000000000000000000008)))
  (let ((divisor (ite (bvult div0 #x00000000000000000000000000000001) #x00000000000000000000000000000001 div0)))
  (let ((q (bvudiv inter divisor)))
  ((_ extract 63 0) (ite (bvult #x0000000000000000ffffffffffffffff q) #x0000000000000000ffffffffffffffff q))))))
(define-fun MAXU64 () (_ BitVec 64) #xffffffffffffffff)
(define-fun upDelta () (_ BitVec 64)
  (let ((d (feeDelta parent (bvsub used target) target))) (ite (bvult #x0000000000000001 d) d #x0000000000000001)))
(define-fun raised () (_ BitVec 128) (bvadd ((_ zero_extend 64) parent) ((_ zero_extend 64) upDelta)))
(define-fun downDelta () (_ BitVec 64) (feeDelta parent (bvsub target used) target))
(define-fun nextBaseFee () (_ BitVec 64)
  (ite (= used target) parent
  (ite (bvugt used target)
       ((_ extract 63 0) (ite (bvult raised #x0000000000000000ffffffffffffffff) raised #x0000000000000000ffffffffffffffff))
       (ite (bvuge parent downDelta) (bvsub parent downDelta) #x0000000000000000))))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> (= used target) (= nextBaseFee parent))
    (=> (bvugt used target) (bvult raised #x00000000000000020000000000000000))
    (=> (bvugt used target) (or (bvugt nextBaseFee parent) (= parent MAXU64)))
    (=> (and (bvugt used target) (= parent MAXU64)) (= nextBaseFee MAXU64))
    (=> (bvult used target) (bvule nextBaseFee parent)))))
(check-sat)
(exit)
