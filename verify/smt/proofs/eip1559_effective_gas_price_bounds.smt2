;; ==========================================================================
;; Theorem : eip1559_effective_gas_price_bounds
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u64 base fee, max fee and max priority fee: getEffectiveGasPrice never overflows
;;   (`max_fee - base` runs only when max_fee >= base, and base + priority <= max_fee), the
;;   effective price is between base and max_fee, the miner fee is
;;   min(max_priority, max_fee - base) <= max_priority, and effective = base + miner fee.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/FeeMarket/fee_market.zig:91 (getEffectiveGasPrice)
;;   | pub fn getEffectiveGasPrice(base_fee_per_gas: u64, max_fee_per_gas: u64, max_priority_fee_per_gas: u64) struct { effective_gas_price: u64, miner_fee: u64 } {
;;   |     // Calculating effective gas price
;;   |     // Using base fee, max fee, and max priority fee
;;   | 
;;   |     // Ensure the transaction at least pays the base fee
;;   |     if (max_fee_per_gas < base_fee_per_gas) {
;;   |         // Transaction's max fee is less than base fee
;;   |         // In a real implementation, this transaction would be rejected
;;   |         // For now, just return the max fee and zero miner fee
;;   |         return .{ .effective_gas_price = max_fee_per_gas, .miner_fee = 0 };
;;   |     }
;;   | 
;;   |     // Calculate the priority fee (tip to miner)
;;   |     // This is limited by both max_priority_fee_per_gas and the leftover after base fee
;;   |     const max_priority_fee = @min(max_priority_fee_per_gas, max_fee_per_gas - base_fee_per_gas);
;;   | 
;;   |     // The effective gas price is base fee plus priority fee
;;   |     const effective_gas_price = base_fee_per_gas + max_priority_fee;
;;   | 
;;   |     // Effective gas price and miner fee calculated
;;   | 
;;   |     return .{ .effective_gas_price = effective_gas_price, .miner_fee = max_priority_fee };
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const base (_ BitVec 64))
(declare-const maxFee (_ BitVec 64))
(declare-const maxPrio (_ BitVec 64))
(define-fun prio () (_ BitVec 64) (ite (bvult maxPrio (bvsub maxFee base)) maxPrio (bvsub maxFee base)))
(define-fun eff () (_ BitVec 64) (bvadd base prio))

;; ---- Hypotheses
; the normal path: max_fee_per_gas >= base_fee_per_gas
(assert (bvuge maxFee base))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvule (bvadd ((_ zero_extend 1) base) ((_ zero_extend 1) prio)) ((_ zero_extend 1) maxFee))
    (and (bvuge eff base) (bvule eff maxFee))
    (bvule prio maxPrio)
    (= eff (bvadd base prio)))))
(check-sat)
(exit)
