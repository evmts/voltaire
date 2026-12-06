;; ==========================================================================
;; Theorem : rust_keccak_ffi_return_codes
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL pointer nullness flags, lengths, output sizes, batch counts and indices on a
;;   64-bit usize, keccak256 / keccak256_batch / input_bytes (keccak and bn254 wrappers):
;;     keccak256 returns Success EXACTLY when output is non-null, output_len >= 32 and the
;;       input is (null, 0), (non-null, 0) or (non-null, len > 0); on Success the 32-byte
;;       output slice fits in output_len, and slice::from_raw_parts was only called with a
;;       non-null pointer and len > 0 (zero length never touches the pointer);
;;     InvalidInput and InvalidOutputSize are returned exactly in the complementary cases;
;;     keccak256_batch builds its three `count`-element slices only when count > 0 and all
;;       three pointers are non-null, and returns Success without touching any pointer when
;;       count == 0; each index i < count is in bounds and i + 1 cannot overflow.
;; Notes   :
;;   Pointer validity for the stated lengths (hence len * size_of::<T>() <= isize::MAX)
;;   is the documented caller contract of every extern "C" function; the model checks the
;;   null/length guard order the code itself enforces.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [rust] packages/voltaire-zig/src/crypto/keccak_wrapper.rs:56 (input_bytes)
;;   | unsafe fn input_bytes<'a>(ptr: *const u8, len: usize) -> Option<&'a [u8]> {
;;   |     if len == 0 {
;;   |         return Some(&[]);
;;   |     }
;;   |     if ptr.is_null() {
;;   |         return None;
;;   |     }
;;   |     Some(std::slice::from_raw_parts(ptr, len))
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/keccak_wrapper.rs:84 (keccak256)
;;   | pub unsafe extern "C" fn keccak256(
;;   |     input: *const u8,
;;   |     input_len: usize,
;;   |     output: *mut u8,
;;   |     output_len: usize,
;;   | ) -> KeccakResult {
;;   |     if output.is_null() {
;;   |         return KeccakResult::InvalidInput;
;;   |     }
;;   | 
;;   |     if output_len < 32 {
;;   |         return KeccakResult::InvalidOutputSize;
;;   |     }
;;   | 
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) => bytes,
;;   |         None => return KeccakResult::InvalidInput,
;;   |     };
;;   |     let output_slice = std::slice::from_raw_parts_mut(output, 32);
;;   | 
;;   |     hash_into(input_slice, output_slice);
;;   | 
;;   |     KeccakResult::Success
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/keccak_wrapper.rs:121 (keccak256_batch)
;;   | pub unsafe extern "C" fn keccak256_batch(
;;   |     inputs: *const *const u8,
;;   |     input_lens: *const usize,
;;   |     outputs: *mut *mut u8,
;;   |     count: usize,
;;   | ) -> KeccakResult {
;;   |     if count == 0 {
;;   |         return KeccakResult::Success;
;;   |     }
;;   | 
;;   |     if inputs.is_null() || input_lens.is_null() || outputs.is_null() {
;;   |         return KeccakResult::InvalidInput;
;;   |     }
;;   | 
;;   |     let inputs_slice = std::slice::from_raw_parts(inputs, count);
;;   |     let lens_slice = std::slice::from_raw_parts(input_lens, count);
;;   |     let outputs_slice = std::slice::from_raw_parts_mut(outputs, count);
;;   | 
;;   |     for i in 0..count {
;;   |         if outputs_slice[i].is_null() {
;;   |             return KeccakResult::InvalidInput;
;;   |         }
;;   | 
;;   |         let input = match input_bytes(inputs_slice[i], lens_slice[i]) {
;;   |             Some(bytes) => bytes,
;;   |             None => return KeccakResult::InvalidInput,
;;   |         };
;;   |         let output = std::slice::from_raw_parts_mut(outputs_slice[i], 32);
;;   | 
;;   |         hash_into(input, output);
;;   |     }
;;   | 
;;   |     KeccakResult::Success
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:29 (input_bytes)
;;   | unsafe fn input_bytes<'a>(ptr: *const c_uchar, len: c_uint) -> Option<&'a [u8]> {
;;   |     if len == 0 {
;;   |         return Some(&[]);
;;   |     }
;;   |     if ptr.is_null() {
;;   |         return None;
;;   |     }
;;   |     Some(std::slice::from_raw_parts(ptr, len as usize))
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const inNull Bool)
(declare-const outNull Bool)
(declare-const len (_ BitVec 64))
(declare-const outLen (_ BitVec 64))
(declare-const count (_ BitVec 64))
(declare-const i (_ BitVec 64))
(declare-const insNull Bool)
(declare-const lensNull Bool)
(declare-const outsNull Bool)
; input_bytes: len == 0 -> Some(&[]); ptr.is_null() -> None; else Some(from_raw_parts(ptr, len))
(define-fun ibNone () Bool (and (not (= len #x0000000000000000)) inNull))
(define-fun ibCallsRaw () Bool (and (not (= len #x0000000000000000)) (not inNull)))
; keccak256 result codes: 0 Success, 1 InvalidInput, 2 InvalidOutputSize
(define-fun code () (_ BitVec 8)
  (ite outNull #x01 (ite (bvult outLen #x0000000000000020) #x02 (ite ibNone #x01 #x00))))
(define-fun rawReached () Bool (and (not outNull) (not (bvult outLen #x0000000000000020)) ibCallsRaw))
; keccak256_batch: count == 0 -> Success; any null -> InvalidInput; else three from_raw_parts
(define-fun bSlices () Bool (and (not (= count #x0000000000000000)) (not (or insNull lensNull outsNull))))
(define-fun bCode () (_ BitVec 8)
  (ite (= count #x0000000000000000) #x00 (ite (or insNull lensNull outsNull) #x01 #x00)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= (= code #x00) (and (not outNull) (bvuge outLen #x0000000000000020) (or (= len #x0000000000000000) (not inNull))))
    (= (= code #x02) (and (not outNull) (bvult outLen #x0000000000000020)))
    (= (= code #x01) (or outNull (and (bvuge outLen #x0000000000000020) inNull (not (= len #x0000000000000000)))))
    (=> (= code #x00) (bvule #x0000000000000020 outLen))
    (=> rawReached (and (not inNull) (bvugt len #x0000000000000000) (= code #x00)))
    (=> (= count #x0000000000000000) (and (= bCode #x00) (not bSlices)))
    (=> bSlices (and (not insNull) (not lensNull) (not outsNull)))
    (=> (and bSlices (bvult i count)) (and (bvule (bvadd i #x0000000000000001) count) (bvugt (bvadd i #x0000000000000001) i))))))
(check-sat)
(exit)
