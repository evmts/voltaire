;; ==========================================================================
;; Theorem : rust_bn254_ffi_bounds_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL c_uint input_len / output_len on a 64-bit usize:
;;     bn254_ecmul: `input_len as usize` is lossless; copy_len = min(len, 96) <= 96 and
;;       <= len, so padded_input[..copy_len] and input_slice[..copy_len] are in bounds.
;;     bn254_ecpairing / bn254_ecpairing_validate_input: when len % 192 == 0,
;;       num_pairs * 192 == len (chunks_exact leaves no remainder) and every chunk k < num_pairs
;;       spans [192k, 192k + 192) <= len without usize overflow.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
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
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:126 (bn254_ecmul)
;;   | pub unsafe extern "C" fn bn254_ecmul(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     if output.is_null() || output_len < 64 {
;;   |         return Bn254Result::InvalidInput as c_int;
;;   |     }
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) => bytes,
;;   |         None => return Bn254Result::InvalidInput as c_int,
;;   |     };
;;   | 
;;   |     // EIP-196: input is virtually right-padded with zeros to 96 bytes.
;;   |     let mut padded_input = [0u8; 96];
;;   |     let copy_len = std::cmp::min(input_slice.len(), 96);
;;   |     padded_input[..copy_len].copy_from_slice(&input_slice[..copy_len]);
;;   | 
;;   |     let point = match bn254_g1(&padded_input[0..64]) {
;;   |         Some(point) => point,
;;   |         None => return Bn254Result::InvalidPoint as c_int,
;;   |     };
;;   |     // Any 256-bit scalar is valid; reduction modulo the group order does not
;;   |     // change the product because G1 has prime order.
;;   |     let scalar = ark_bn254::Fr::from_be_bytes_mod_order(&padded_input[64..96]);
;;   | 
;;   |     let result = (point * scalar).into_affine();
;;   | 
;;   |     let output_slice = std::slice::from_raw_parts_mut(output, 64);
;;   |     output_slice.fill(0);
;;   |     if let Some((x, y)) = result.xy() {
;;   |         output_slice[0..32].copy_from_slice(&x.into_bigint().to_bytes_be());
;;   |         output_slice[32..64].copy_from_slice(&y.into_bigint().to_bytes_be());
;;   |     }
;;   | 
;;   |     Bn254Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:187 (bn254_ecpairing)
;;   | pub unsafe extern "C" fn bn254_ecpairing(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     if output.is_null() || output_len < 32 {
;;   |         return Bn254Result::InvalidInput as c_int;
;;   |     }
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) => bytes,
;;   |         None => return Bn254Result::InvalidInput as c_int,
;;   |     };
;;   | 
;;   |     // Input must be a multiple of 192 bytes
;;   |     if input_slice.len() % 192 != 0 {
;;   |         return Bn254Result::InvalidInput as c_int;
;;   |     }
;;   | 
;;   |     let num_pairs = input_slice.len() / 192;
;;   |     let mut g1_points = Vec::with_capacity(num_pairs);
;;   |     let mut g2_points = Vec::with_capacity(num_pairs);
;;   | 
;;   |     for pair in input_slice.chunks_exact(192) {
;;   |         let g1 = match bn254_g1(&pair[0..64]) {
;;   |             Some(point) => point,
;;   |             None => return Bn254Result::InvalidPoint as c_int,
;;   |         };
;;   |         let g2 = match bn254_g2(&pair[64..192]) {
;;   |             Some(point) => point,
;;   |             None => return Bn254Result::InvalidPoint as c_int,
;;   |         };
;;   |         g1_points.push(g1);
;;   |         g2_points.push(g2);
;;   |     }
;;   | 
;;   |     // The empty product is one, so empty input yields true (EIP-197).
;;   |     let is_one = Bn254::multi_pairing(&g1_points, &g2_points).0.is_one();
;;   | 
;;   |     let output_slice = std::slice::from_raw_parts_mut(output, 32);
;;   |     output_slice.fill(0);
;;   |     if is_one {
;;   |         output_slice[31] = 1;
;;   |     }
;;   | 
;;   |     Bn254Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:262 (bn254_ecpairing_validate_input)
;;   | pub extern "C" fn bn254_ecpairing_validate_input(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   | ) -> c_int {
;;   |     if input.is_null() && input_len != 0 {
;;   |         return Bn254Result::InvalidInput as c_int;
;;   |     }
;;   | 
;;   |     if input_len % 192 != 0 {
;;   |         return Bn254Result::InvalidInput as c_int;
;;   |     }
;;   | 
;;   |     Bn254Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:59 (bn254_g1)
;;   | fn bn254_g1(bytes: &[u8]) -> Option<G1Affine> {
;;   |     let x = bn254_fq(&bytes[0..32])?;
;;   |     let y = bn254_fq(&bytes[32..64])?;
;;   |     if x.is_zero() && y.is_zero() {
;;   |         return Some(G1Affine::zero());
;;   |     }
;;   |     let point = G1Affine::new_unchecked(x, y);
;;   |     if point.is_on_curve() && point.is_in_correct_subgroup_assuming_on_curve() {
;;   |         Some(point)
;;   |     } else {
;;   |         None
;;   |     }
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:76 (bn254_g2)
;;   | fn bn254_g2(bytes: &[u8]) -> Option<G2Affine> {
;;   |     let x_imag = bn254_fq(&bytes[0..32])?;
;;   |     let x_real = bn254_fq(&bytes[32..64])?;
;;   |     let y_imag = bn254_fq(&bytes[64..96])?;
;;   |     let y_real = bn254_fq(&bytes[96..128])?;
;;   |     let x = ark_bn254::Fq2::new(x_real, x_imag);
;;   |     let y = ark_bn254::Fq2::new(y_real, y_imag);
;;   |     if x.is_zero() && y.is_zero() {
;;   |         return Some(G2Affine::zero());
;;   |     }
;;   |     let point = G2Affine::new_unchecked(x, y);
;;   |     if point.is_on_curve() && point.is_in_correct_subgroup_assuming_on_curve() {
;;   |         Some(point)
;;   |     } else {
;;   |         None
;;   |     }
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const len (_ BitVec 32))
(declare-const k (_ BitVec 64))
(define-fun lenU () (_ BitVec 64) ((_ zero_extend 32) len))
(define-fun copyLen () (_ BitVec 64) (ite (bvult lenU #x0000000000000060) lenU #x0000000000000060))
(define-fun numPairs () (_ BitVec 64) (bvudiv lenU #x00000000000000c0))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 73) ((_ zero_extend 9) x))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= ((_ extract 31 0) lenU) len)
    (and (bvule copyLen #x0000000000000060) (bvule copyLen lenU))
    (=> (= (bvurem lenU #x00000000000000c0) #x0000000000000000) (= (bvmul numPairs #x00000000000000c0) lenU))
    (=> (and (= (bvurem lenU #x00000000000000c0) #x0000000000000000) (bvult k numPairs)) (bvule (bvadd (bvmul (wide k) (_ bv192 73)) (_ bv192 73)) (wide lenU))))))
(check-sat)
(exit)
