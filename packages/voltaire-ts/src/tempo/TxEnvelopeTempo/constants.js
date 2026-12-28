/** EIP-2718 type of a Tempo transaction */
export const TYPE = /** @type {const} */ (0x76);

/** First byte of the fee payer format */
export const FEE_PAYER_TYPE = /** @type {const} */ (0x78);

/** Marks the place where a fee payer adds its signature */
export const FEE_PAYER_MARKER = 0x00;
