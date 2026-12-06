/**
 * BN254 and BLS12-381 Wrapper Library - C Header
 * 
 * C-compatible API for BN254 and BLS12-381 elliptic curve operations
 * Designed for integration with Zig code for Ethereum precompiles
 */

#ifndef BN254_WRAPPER_H
#define BN254_WRAPPER_H

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Result codes for BN254 operations
 */
typedef enum {
    BN254_SUCCESS = 0,
    BN254_INVALID_INPUT = 1,
    BN254_INVALID_POINT = 2,
    BN254_INVALID_SCALAR = 3,
    BN254_COMPUTATION_FAILED = 4,
} Bn254Result;

/**
 * Initialize the BN254 library
 * This function can be called multiple times safely
 * 
 * @return BN254_SUCCESS on success
 */
int bn254_init(void);

/**
 * Perform elliptic curve scalar multiplication (ECMUL, EIP-196)
 *
 * Input format (96 bytes; any input_len is accepted: shorter input is
 * right-padded with zeros and longer input is truncated, as EIP-196 requires):
 * - Bytes 0-31: x coordinate (big-endian, canonical)
 * - Bytes 32-63: y coordinate (big-endian, canonical)
 * - Bytes 64-95: scalar (big-endian, any 256-bit value)
 *
 * Output format (64 bytes):
 * - Bytes 0-31: result x coordinate (big-endian)
 * - Bytes 32-63: result y coordinate (big-endian)
 *
 * @param input Input data pointer
 * @param input_len Length of input data (any length; see padding above)
 * @param output Output buffer pointer
 * @param output_len Length of output buffer (must be >= 64)
 * @return BN254_SUCCESS on success, error code otherwise
 */
int bn254_ecmul(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Perform elliptic curve pairing check (ECPAIRING)
 * 
 * Input format (multiple of 192 bytes):
 * Each 192-byte group contains:
 * - Bytes 0-63: G1 point (x, y coordinates, 32 bytes each)
 * - Bytes 64-191: G2 point (x_imag, x_real, y_imag, y_real, 32 bytes each)
 *
 * Output format (32 bytes):
 * - 32-byte boolean result (0x00...00 for false, 0x00...01 for true)
 *
 * @param input Input data pointer
 * @param input_len Length of input data (must be multiple of 192)
 * @param output Output buffer pointer  
 * @param output_len Length of output buffer (must be >= 32)
 * @return BN254_SUCCESS on success, error code otherwise
 */
int bn254_ecpairing(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Get the expected output size for ECMUL
 * @return 64 bytes
 */
unsigned int bn254_ecmul_output_size(void);

/**
 * Get the expected output size for ECPAIRING  
 * @return 32 bytes
 */
unsigned int bn254_ecpairing_output_size(void);

/**
 * Validate ECMUL input format
 * @param input Input data pointer
 * @param input_len Length of input data
 * @return BN254_SUCCESS if valid, error code otherwise
 */
int bn254_ecmul_validate_input(
    const unsigned char* input,
    unsigned int input_len
);

/**
 * Validate ECPAIRING input format
 * @param input Input data pointer
 * @param input_len Length of input data
 * @return BN254_SUCCESS if valid, error code otherwise
 */
int bn254_ecpairing_validate_input(
    const unsigned char* input,
    unsigned int input_len
);

/**
 * Result codes for BLS12-381 operations
 */
typedef enum {
    BLS12_381_SUCCESS = 0,
    BLS12_381_INVALID_INPUT = 1,
    BLS12_381_INVALID_POINT = 2,
    BLS12_381_INVALID_SCALAR = 3,
    BLS12_381_COMPUTATION_FAILED = 4,
} Bls12381Result;

/*
 * BLS12-381 encoding (EIP-2537), used by every bls12_381_* function below:
 * - Fp element: 64 bytes = 16 zero bytes || 48-byte big-endian value, which
 *   must be strictly less than the field modulus.
 * - G1 point: 128 bytes = x (64) || y (64). All-zero is the point at infinity.
 * - Fp2 element: 128 bytes = c0 (64) || c1 (64).
 * - G2 point: 256 bytes = x (Fp2, 128) || y (Fp2, 128).
 * - Scalar: 32 bytes, big-endian, any value.
 * Packed 48-byte coordinates are rejected with BLS12_381_INVALID_POINT.
 */

/**
 * Perform BLS12-381 G1 addition (EIP-2537 BLS12_G1ADD)
 *
 * Input format (exactly 256 bytes): two G1 points, 128 bytes each.
 * Output format (128 bytes): the sum as a G1 point.
 * No subgroup check (EIP-2537); off-curve or non-canonical input returns
 * BLS12_381_INVALID_POINT.
 *
 * @param input Input data pointer
 * @param input_len Length of input data (must be exactly 256)
 * @param output Output buffer pointer
 * @param output_len Length of output buffer (must be >= 128)
 * @return BLS12_381_SUCCESS on success, error code otherwise
 */
int bls12_381_g1_add(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Perform BLS12-381 G1 scalar multiplication (single-pair BLS12_G1MSM)
 *
 * Input format (exactly 160 bytes): G1 point (128) || scalar (32).
 * Output format (128 bytes): the product as a G1 point.
 * The point must be in the order-r subgroup.
 *
 * @param input Input data pointer
 * @param input_len Length of input data (must be exactly 160)
 * @param output Output buffer pointer
 * @param output_len Length of output buffer (must be >= 128)
 * @return BLS12_381_SUCCESS on success, error code otherwise
 */
int bls12_381_g1_mul(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Perform BLS12-381 G1 multi-scalar multiplication (EIP-2537 BLS12_G1MSM)
 *
 * Input format (160 * k bytes, k >= 1): k slices of G1 point (128) || scalar (32).
 * Output format (128 bytes): the sum of the products as a G1 point.
 * Every point must be on the curve and in the order-r subgroup.
 *
 * @param input Input data pointer
 * @param input_len Length of input data (non-zero multiple of 160)
 * @param output Output buffer pointer
 * @param output_len Length of output buffer (must be >= 128)
 * @return BLS12_381_SUCCESS on success, error code otherwise
 */
int bls12_381_g1_multiexp(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Perform BLS12-381 pairing check
 * 
 * Input format (384 * k bytes, k >= 1): k slices of
 * G1 point (128 bytes) || G2 point (256 bytes), EIP-2537 encoding.
 *
 * Output format (32 bytes):
 * - 32-byte boolean result (0x00...00 for false, 0x00...01 for true)
 *
 * @param input Input data pointer
 * @param input_len Length of input data (non-zero multiple of 384)
 * @param output Output buffer pointer  
 * @param output_len Length of output buffer (must be >= 32)
 * @return BLS12_381_SUCCESS on success, error code otherwise
 */
int bls12_381_pairing(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Get the expected output size for BLS12-381 G1 operations
 * @return 128 bytes
 */
unsigned int bls12_381_g1_output_size(void);

/**
 * Get the expected output size for BLS12-381 pairing
 * @return 32 bytes
 */
unsigned int bls12_381_pairing_output_size(void);

/**
 * Perform BLS12-381 G2 addition (EIP-2537 BLS12_G2ADD)
 *
 * Input format (exactly 512 bytes): two G2 points, 256 bytes each.
 * Output format (256 bytes): the sum as a G2 point.
 * No subgroup check (EIP-2537); off-curve or non-canonical input returns
 * BLS12_381_INVALID_POINT.
 *
 * @param output_len Length of output buffer (must be >= 256)
 */
int bls12_381_g2_add(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Perform BLS12-381 G2 scalar multiplication (single-pair BLS12_G2MSM)
 *
 * Input format (exactly 288 bytes): G2 point (256) || scalar (32).
 * Output format (256 bytes): the product as a G2 point.
 * The point must be in the order-r subgroup.
 */
int bls12_381_g2_mul(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Perform BLS12-381 G2 multi-scalar multiplication (EIP-2537 BLS12_G2MSM)
 *
 * Input format (288 * k bytes, k >= 1): k slices of G2 point (256) || scalar (32).
 * Output format (256 bytes): the sum of the products as a G2 point.
 * Every point must be on the curve and in the order-r subgroup.
 */
int bls12_381_g2_multiexp(
    const unsigned char* input,
    unsigned int input_len,
    unsigned char* output,
    unsigned int output_len
);

/**
 * Get the expected output size for BLS12-381 G2 operations
 * @return 256 bytes
 */
unsigned int bls12_381_g2_output_size(void);

#ifdef __cplusplus
}
#endif

#endif /* BN254_WRAPPER_H */