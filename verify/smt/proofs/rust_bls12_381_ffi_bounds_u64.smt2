;; ==========================================================================
;; Theorem : rust_bls12_381_ffi_bounds_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL c_uint input_len on a 64-bit usize, with EIP-2537 sizes G1 = 128, G2 = 256,
;;   scalar = 32 (constants pinned from source):
;;     g1_mul (len == 160) and g2_mul (len == 288) always reach their multiexp with exactly
;;       one pair; g1_add / g2_add (len == 256 / 512) split into two in-bounds points;
;;     g1_multiexp (pair 160), g2_multiexp (pair 288), pairing (pair 384): a non-empty
;;       multiple of the pair size has num_pairs >= 1, num_pairs * pair == len, and every
;;       chunk [pair*k, pair*k + pair) lies within len without usize overflow;
;;     bls_fp's value bytes [16..64] are exactly 6 limbs (48 == 6 * 8, the
;;       limbs_from_be::<6> debug_assert) and bn254_fq's 32 bytes are 4 limbs.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:401 (bls12_381_g1_add)
;;   | pub unsafe extern "C" fn bls12_381_g1_add(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     if output.is_null() || (output_len as usize) < BLS_G1_LEN {
;;   |         return Bls12381Result::InvalidInput as c_int;
;;   |     }
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) if bytes.len() == 2 * BLS_G1_LEN => bytes,
;;   |         _ => return Bls12381Result::InvalidInput as c_int,
;;   |     };
;;   | 
;;   |     let p1 = match bls_g1(&input_slice[0..128], Subgroup::Skip) {
;;   |         Some(point) => point,
;;   |         None => return Bls12381Result::InvalidPoint as c_int,
;;   |     };
;;   |     let p2 = match bls_g1(&input_slice[128..256], Subgroup::Skip) {
;;   |         Some(point) => point,
;;   |         None => return Bls12381Result::InvalidPoint as c_int,
;;   |     };
;;   | 
;;   |     let result = (p1 + p2).into_affine();
;;   |     write_bls_g1(std::slice::from_raw_parts_mut(output, BLS_G1_LEN), &result);
;;   | 
;;   |     Bls12381Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:446 (bls12_381_g1_mul)
;;   | pub unsafe extern "C" fn bls12_381_g1_mul(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     if input_len as usize != BLS_G1_LEN + BLS_SCALAR_LEN {
;;   |         return Bls12381Result::InvalidInput as c_int;
;;   |     }
;;   |     bls12_381_g1_multiexp(input, input_len, output, output_len)
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:476 (bls12_381_g1_multiexp)
;;   | pub unsafe extern "C" fn bls12_381_g1_multiexp(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     const PAIR_LEN: usize = BLS_G1_LEN + BLS_SCALAR_LEN;
;;   | 
;;   |     if output.is_null() || (output_len as usize) < BLS_G1_LEN {
;;   |         return Bls12381Result::InvalidInput as c_int;
;;   |     }
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) if !bytes.is_empty() && bytes.len() % PAIR_LEN == 0 => bytes,
;;   |         _ => return Bls12381Result::InvalidInput as c_int,
;;   |     };
;;   | 
;;   |     let num_pairs = input_slice.len() / PAIR_LEN;
;;   |     let mut points = Vec::with_capacity(num_pairs);
;;   |     let mut scalars = Vec::with_capacity(num_pairs);
;;   | 
;;   |     for pair in input_slice.chunks_exact(PAIR_LEN) {
;;   |         // Infinity is a valid subgroup member and contributes the identity.
;;   |         let point = match bls_g1(&pair[0..BLS_G1_LEN], Subgroup::Check) {
;;   |             Some(point) => point,
;;   |             None => return Bls12381Result::InvalidPoint as c_int,
;;   |         };
;;   |         points.push(point);
;;   |         scalars.push(bls_scalar(&pair[BLS_G1_LEN..PAIR_LEN]));
;;   |     }
;;   | 
;;   |     let result = match ark_bls12_381::G1Projective::msm(&points, &scalars) {
;;   |         Ok(sum) => sum.into_affine(),
;;   |         Err(_) => return Bls12381Result::ComputationFailed as c_int,
;;   |     };
;;   |     write_bls_g1(std::slice::from_raw_parts_mut(output, BLS_G1_LEN), &result);
;;   | 
;;   |     Bls12381Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:606 (bls12_381_g2_add)
;;   | pub unsafe extern "C" fn bls12_381_g2_add(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     if output.is_null() || (output_len as usize) < BLS_G2_LEN {
;;   |         return Bls12381Result::InvalidInput as c_int;
;;   |     }
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) if bytes.len() == 2 * BLS_G2_LEN => bytes,
;;   |         _ => return Bls12381Result::InvalidInput as c_int,
;;   |     };
;;   | 
;;   |     let p1 = match bls_g2(&input_slice[0..256], Subgroup::Skip) {
;;   |         Some(point) => point,
;;   |         None => return Bls12381Result::InvalidPoint as c_int,
;;   |     };
;;   |     let p2 = match bls_g2(&input_slice[256..512], Subgroup::Skip) {
;;   |         Some(point) => point,
;;   |         None => return Bls12381Result::InvalidPoint as c_int,
;;   |     };
;;   | 
;;   |     let result = (p1 + p2).into_affine();
;;   |     write_bls_g2(std::slice::from_raw_parts_mut(output, BLS_G2_LEN), &result);
;;   | 
;;   |     Bls12381Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:651 (bls12_381_g2_mul)
;;   | pub unsafe extern "C" fn bls12_381_g2_mul(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     if input_len as usize != BLS_G2_LEN + BLS_SCALAR_LEN {
;;   |         return Bls12381Result::InvalidInput as c_int;
;;   |     }
;;   |     bls12_381_g2_multiexp(input, input_len, output, output_len)
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:681 (bls12_381_g2_multiexp)
;;   | pub unsafe extern "C" fn bls12_381_g2_multiexp(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     const PAIR_LEN: usize = BLS_G2_LEN + BLS_SCALAR_LEN;
;;   | 
;;   |     if output.is_null() || (output_len as usize) < BLS_G2_LEN {
;;   |         return Bls12381Result::InvalidInput as c_int;
;;   |     }
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) if !bytes.is_empty() && bytes.len() % PAIR_LEN == 0 => bytes,
;;   |         _ => return Bls12381Result::InvalidInput as c_int,
;;   |     };
;;   | 
;;   |     let num_pairs = input_slice.len() / PAIR_LEN;
;;   |     let mut points = Vec::with_capacity(num_pairs);
;;   |     let mut scalars = Vec::with_capacity(num_pairs);
;;   | 
;;   |     for pair in input_slice.chunks_exact(PAIR_LEN) {
;;   |         // Infinity is a valid subgroup member and contributes the identity.
;;   |         let point = match bls_g2(&pair[0..BLS_G2_LEN], Subgroup::Check) {
;;   |             Some(point) => point,
;;   |             None => return Bls12381Result::InvalidPoint as c_int,
;;   |         };
;;   |         points.push(point);
;;   |         scalars.push(bls_scalar(&pair[BLS_G2_LEN..PAIR_LEN]));
;;   |     }
;;   | 
;;   |     let result = match ark_bls12_381::G2Projective::msm(&points, &scalars) {
;;   |         Ok(sum) => sum.into_affine(),
;;   |         Err(_) => return Bls12381Result::ComputationFailed as c_int,
;;   |     };
;;   |     write_bls_g2(std::slice::from_raw_parts_mut(output, BLS_G2_LEN), &result);
;;   | 
;;   |     Bls12381Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:533 (bls12_381_pairing)
;;   | pub unsafe extern "C" fn bls12_381_pairing(
;;   |     input: *const c_uchar,
;;   |     input_len: c_uint,
;;   |     output: *mut c_uchar,
;;   |     output_len: c_uint,
;;   | ) -> c_int {
;;   |     const PAIR_LEN: usize = BLS_G1_LEN + BLS_G2_LEN;
;;   | 
;;   |     if output.is_null() || output_len < 32 {
;;   |         return Bls12381Result::InvalidInput as c_int;
;;   |     }
;;   |     let input_slice = match input_bytes(input, input_len) {
;;   |         Some(bytes) if !bytes.is_empty() && bytes.len() % PAIR_LEN == 0 => bytes,
;;   |         _ => return Bls12381Result::InvalidInput as c_int,
;;   |     };
;;   | 
;;   |     let num_pairs = input_slice.len() / PAIR_LEN;
;;   |     let mut g1_points = Vec::with_capacity(num_pairs);
;;   |     let mut g2_points = Vec::with_capacity(num_pairs);
;;   | 
;;   |     for pair in input_slice.chunks_exact(PAIR_LEN) {
;;   |         let g1 = match bls_g1(&pair[0..BLS_G1_LEN], Subgroup::Check) {
;;   |             Some(point) => point,
;;   |             None => return Bls12381Result::InvalidPoint as c_int,
;;   |         };
;;   |         let g2 = match bls_g2(&pair[BLS_G1_LEN..PAIR_LEN], Subgroup::Check) {
;;   |             Some(point) => point,
;;   |             None => return Bls12381Result::InvalidPoint as c_int,
;;   |         };
;;   |         g1_points.push(g1);
;;   |         g2_points.push(g2);
;;   |     }
;;   | 
;;   |     let is_one = Bls12_381::multi_pairing(&g1_points, &g2_points).0.is_one();
;;   | 
;;   |     let output_slice = std::slice::from_raw_parts_mut(output, 32);
;;   |     output_slice.fill(0);
;;   |     if is_one {
;;   |         output_slice[31] = 1;
;;   |     }
;;   | 
;;   |     Bls12381Result::Success as c_int
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:303 (bls_fp)
;;   | fn bls_fp(bytes: &[u8]) -> Option<ark_bls12_381::Fq> {
;;   |     if bytes[..16].iter().any(|&b| b != 0) {
;;   |         return None;
;;   |     }
;;   |     // from_bigint returns None for a value >= MODULUS.
;;   |     ark_bls12_381::Fq::from_bigint(BigInt::<6>::new(limbs_from_be::<6>(&bytes[16..64])))
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:40 (limbs_from_be)
;;   | fn limbs_from_be<const N: usize>(bytes: &[u8]) -> [u64; N] {
;;   |     debug_assert_eq!(bytes.len(), N * 8);
;;   |     let mut limbs = [0u64; N];
;;   |     for (i, chunk) in bytes.rchunks(8).enumerate() {
;;   |         let mut word = [0u8; 8];
;;   |         word.copy_from_slice(chunk);
;;   |         limbs[i] = u64::from_be_bytes(word);
;;   |     }
;;   |     limbs
;;   | }
;; --- [rust] packages/voltaire-zig/src/crypto/bn254_wrapper.rs:53 (bn254_fq)
;;   | fn bn254_fq(bytes: &[u8]) -> Option<ark_bn254::Fq> {
;;   |     // from_bigint returns None for a value >= MODULUS.
;;   |     ark_bn254::Fq::from_bigint(BigInt::<4>::new(limbs_from_be::<4>(bytes)))
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const len (_ BitVec 32))
(declare-const k (_ BitVec 64))
(define-fun lenU () (_ BitVec 64) ((_ zero_extend 32) len))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 74) ((_ zero_extend 10) x))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> (= lenU #x00000000000000a0) (and (= (bvurem lenU #x00000000000000a0) #x0000000000000000) (= (bvudiv lenU #x00000000000000a0) #x0000000000000001)))
    (=> (= lenU #x0000000000000120) (and (= (bvurem lenU #x0000000000000120) #x0000000000000000) (= (bvudiv lenU #x0000000000000120) #x0000000000000001)))
    (=> (= lenU #x0000000000000100) (= (bvadd #x0000000000000080 #x0000000000000080) lenU))
    (=> (= lenU #x0000000000000200) (= (bvadd #x0000000000000100 #x0000000000000100) lenU))
    (= (bvsub #x0000000000000040 #x0000000000000010) (bvmul #x0000000000000006 #x0000000000000008))
    (= #x0000000000000020 (bvmul #x0000000000000004 #x0000000000000008))
    (=> (and (not (= lenU #x0000000000000000)) (= (bvurem lenU #x00000000000000a0) #x0000000000000000)) (and (bvuge (bvudiv lenU #x00000000000000a0) #x0000000000000001) (= (bvmul (bvudiv lenU #x00000000000000a0) #x00000000000000a0) lenU)))
    (=> (and (= (bvurem lenU #x00000000000000a0) #x0000000000000000) (bvult k (bvudiv lenU #x00000000000000a0))) (bvule (bvadd (bvmul (wide k) (_ bv160 74)) (_ bv160 74)) (wide lenU)))
    (=> (and (not (= lenU #x0000000000000000)) (= (bvurem lenU #x0000000000000120) #x0000000000000000)) (and (bvuge (bvudiv lenU #x0000000000000120) #x0000000000000001) (= (bvmul (bvudiv lenU #x0000000000000120) #x0000000000000120) lenU)))
    (=> (and (= (bvurem lenU #x0000000000000120) #x0000000000000000) (bvult k (bvudiv lenU #x0000000000000120))) (bvule (bvadd (bvmul (wide k) (_ bv288 74)) (_ bv288 74)) (wide lenU)))
    (=> (and (not (= lenU #x0000000000000000)) (= (bvurem lenU #x0000000000000180) #x0000000000000000)) (and (bvuge (bvudiv lenU #x0000000000000180) #x0000000000000001) (= (bvmul (bvudiv lenU #x0000000000000180) #x0000000000000180) lenU)))
    (=> (and (= (bvurem lenU #x0000000000000180) #x0000000000000000) (bvult k (bvudiv lenU #x0000000000000180))) (bvule (bvadd (bvmul (wide k) (_ bv384 74)) (_ bv384 74)) (wide lenU))))))
(check-sat)
(exit)
