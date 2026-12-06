;; ==========================================================================
;; Theorem : abi_cursor_read_bytes_guard_exact_u32
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 32-bit len, position and data.len: Cursor.readBytes' guard
;;   `len > data.len or position > data.len - len` (short-circuit, so `data.len - len` never
;;   underflows) passes EXACTLY when position + len <= data.len over exact integers; when it
;;   passes, position + len does not overflow and the new position stays <= data.len.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:116 (Cursor.readBytes)
;;   |     pub fn readBytes(self: *Cursor, len: usize) AbiError![]const u8 {
;;   |         if (len > self.data.len or self.position > self.data.len - len) return AbiError.OutOfBounds;
;;   |         const result = self.data[self.position .. self.position + len];
;;   |         self.position += len;
;;   |         return result;
;;   |     }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const len (_ BitVec 32))
(declare-const pos (_ BitVec 32))
(declare-const dlen (_ BitVec 32))
(define-fun fails () Bool (or (bvugt len dlen) (bvugt pos (bvsub dlen len))))
(define-fun exactEnd () (_ BitVec 33) (bvadd ((_ zero_extend 1) pos) ((_ zero_extend 1) len)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= (not fails) (bvule exactEnd ((_ zero_extend 1) dlen)))
    (=> (not fails) (and (= ((_ zero_extend 1) (bvadd pos len)) exactEnd) (bvule (bvadd pos len) dlen))))))
(check-sat)
(exit)
