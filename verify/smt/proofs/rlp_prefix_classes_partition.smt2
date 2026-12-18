;; ==========================================================================
;; Theorem : rlp_prefix_classes_partition
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL prefix bytes p, the if-chain shared by Zig _decode / isCanonicalRecursive /
;;   getItemLength and TS validateItem / isCanonical puts p in EXACTLY ONE class
;;   (single byte <= 0x7f, short string <= 0xb7, long string <= 0xbf, short list <= 0xf7,
;;   long list <= 0xff), so `return RlpError.UnexpectedInput` is unreachable, and every u8
;;   subtraction of the class base is non-negative with short lengths in [0, 55] and
;;   length-of-length in [1, 8].
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:314 (_decode)
;;   | fn _decode(allocator: Allocator, input: []const u8, depth: u32) !Decoded {
;;   |     if (input.len == 0) {
;;   |         return RlpError.InputTooShort;
;;   |     }
;;   | 
;;   |     // Check recursion depth to prevent stack overflow
;;   |     if (depth >= MAX_RLP_DEPTH) {
;;   |         return RlpError.RecursionDepthExceeded;
;;   |     }
;;   | 
;;   |     const prefix = input[0];
;;   | 
;;   |     // Single byte (0x00 - 0x7f)
;;   |     if (prefix <= 0x7f) {
;;   |         const result = try allocator.alloc(u8, 1);
;;   |         result[0] = prefix;
;;   |         return Decoded{
;;   |             .data = Data{ .String = result },
;;   |             .remainder = input[1..],
;;   |         };
;;   |     }
;;   | 
;;   |     // String 0-55 bytes (0x80 - 0xb7)
;;   |     if (prefix <= 0xb7) {
;;   |         const length = prefix - 0x80;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         // Empty string
;;   |         if (prefix == 0x80) {
;;   |             return Decoded{
;;   |                 .data = Data{ .String = try allocator.dupe(u8, &.{}) },
;;   |                 .remainder = input[1..],
;;   |             };
;;   |         }
;;   | 
;;   |         // Enforce canonical representation: single byte < 0x80 should be encoded as itself
;;   |         if (length == 1 and input[1] < 0x80) {
;;   |             return RlpError.NonCanonicalSize;
;;   |         }
;;   | 
;;   |         const data = try allocator.alloc(u8, length);
;;   |         @memcpy(data, input[1 .. 1 + length]);
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .String = data },
;;   |             .remainder = input[1 + length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     // String > 55 bytes (0xb8 - 0xbf)
;;   |     if (prefix <= 0xbf) {
;;   |         const length_of_length = prefix - 0xb7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         // Check for leading zeros in the length
;;   |         if (input[1] == 0) {
;;   |             return RlpError.LeadingZeros;
;;   |         }
;;   | 
;;   |         // A length that does not fit in usize exceeds any input: too short.
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return RlpError.InputTooShort;
;;   | 
;;   |         // Enforce canonical representation: if length < 56, should use the short form
;;   |         if (total_length < 56) {
;;   |             return RlpError.NonCanonicalSize;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         const data = try allocator.alloc(u8, total_length);
;;   |         @memcpy(data, input[1 + length_of_length .. 1 + length_of_length + total_length]);
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .String = data },
;;   |             .remainder = input[1 + length_of_length + total_length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     // List 0-55 bytes (0xc0 - 0xf7)
;;   |     if (prefix <= 0xf7) {
;;   |         const length = prefix - 0xc0;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         if (length == 0) {
;;   |             return Decoded{
;;   |                 .data = Data{ .List = try allocator.alloc(Data, 0) },
;;   |                 .remainder = input[1..],
;;   |             };
;;   |         }
;;   | 
;;   |         var items = std.ArrayList(Data).empty;
;;   |         errdefer {
;;   |             // Clean up already allocated items on error
;;   |             for (items.items) |item| {
;;   |                 item.deinit(allocator);
;;   |             }
;;   |             items.deinit(allocator);
;;   |         }
;;   | 
;;   |         var remaining = input[1 .. 1 + length];
;;   |         while (remaining.len > 0) {
;;   |             const decoded = try _decode(allocator, remaining, depth + 1);
;;   |             items.append(allocator, decoded.data) catch |err| {
;;   |                 // Not yet owned by `items`: free it or it leaks on OOM
;;   |                 decoded.data.deinit(allocator);
;;   |                 return err;
;;   |             };
;;   |             remaining = decoded.remainder;
;;   |         }
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .List = try items.toOwnedSlice(allocator) },
;;   |             .remainder = input[1 + length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     // List > 55 bytes (0xf8 - 0xff)
;;   |     if (prefix <= 0xff) {
;;   |         const length_of_length = prefix - 0xf7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         // Check for leading zeros in the length
;;   |         if (input[1] == 0) {
;;   |             return RlpError.LeadingZeros;
;;   |         }
;;   | 
;;   |         // A length that does not fit in usize exceeds any input: too short.
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return RlpError.InputTooShort;
;;   | 
;;   |         // Enforce canonical representation: if length < 56, should use the short form
;;   |         if (total_length < 56) {
;;   |             return RlpError.NonCanonicalSize;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         var items = std.ArrayList(Data).empty;
;;   |         errdefer {
;;   |             // Clean up already allocated items on error
;;   |             for (items.items) |item| {
;;   |                 item.deinit(allocator);
;;   |             }
;;   |             items.deinit(allocator);
;;   |         }
;;   | 
;;   |         var remaining = input[1 + length_of_length .. 1 + length_of_length + total_length];
;;   |         while (remaining.len > 0) {
;;   |             const decoded = try _decode(allocator, remaining, depth + 1);
;;   |             items.append(allocator, decoded.data) catch |err| {
;;   |                 // Not yet owned by `items`: free it or it leaks on OOM
;;   |                 decoded.data.deinit(allocator);
;;   |                 return err;
;;   |             };
;;   |             remaining = decoded.remainder;
;;   |         }
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .List = try items.toOwnedSlice(allocator) },
;;   |             .remainder = input[1 + length_of_length + total_length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     return RlpError.UnexpectedInput;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:653 (isCanonicalRecursive)
;;   | fn isCanonicalRecursive(input: []const u8, depth: u32) bool {
;;   |     if (input.len == 0) return false;
;;   |     if (depth >= MAX_RLP_DEPTH) return false;
;;   | 
;;   |     const prefix = input[0];
;;   | 
;;   |     // Single byte (0x00 - 0x7f)
;;   |     if (prefix <= 0x7f) {
;;   |         return true;
;;   |     }
;;   | 
;;   |     // String 0-55 bytes (0x80 - 0xb7)
;;   |     if (prefix <= 0xb7) {
;;   |         const length = prefix - 0x80;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Non-canonical: single byte < 0x80 should not be prefixed
;;   |         if (length == 1 and input.len > 1 and input[1] < 0x80) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         return true;
;;   |     }
;;   | 
;;   |     // String > 55 bytes (0xb8 - 0xbf)
;;   |     if (prefix <= 0xbf) {
;;   |         const length_of_length = prefix - 0xb7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Non-canonical: leading zeros in length
;;   |         if (input[1] == 0) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return false;
;;   | 
;;   |         // Non-canonical: < 56 bytes should use short form
;;   |         if (total_length < 56) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         return true;
;;   |     }
;;   | 
;;   |     // List 0-55 bytes (0xc0 - 0xf7)
;;   |     if (prefix <= 0xf7) {
;;   |         const length = prefix - 0xc0;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Recursively validate list items
;;   |         var offset: usize = 1;
;;   |         while (offset < 1 + length) {
;;   |             const item_length = getItemLength(input[offset..]);
;;   |             if (item_length == 0) return false;
;;   |             if (!isCanonicalRecursive(input[offset .. offset + item_length], depth + 1)) {
;;   |                 return false;
;;   |             }
;;   |             offset += item_length;
;;   |         }
;;   | 
;;   |         return offset == 1 + length;
;;   |     }
;;   | 
;;   |     // List > 55 bytes (0xf8 - 0xff)
;;   |     if (prefix <= 0xff) {
;;   |         const length_of_length = prefix - 0xf7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Non-canonical: leading zeros in length
;;   |         if (input[1] == 0) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return false;
;;   | 
;;   |         // Non-canonical: < 56 bytes should use short form
;;   |         if (total_length < 56) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Recursively validate list items
;;   |         var offset: usize = 1 + length_of_length;
;;   |         const end_offset = 1 + length_of_length + total_length;
;;   |         while (offset < end_offset) {
;;   |             const item_length = getItemLength(input[offset..]);
;;   |             if (item_length == 0) return false;
;;   |             if (!isCanonicalRecursive(input[offset .. offset + item_length], depth + 1)) {
;;   |                 return false;
;;   |             }
;;   |             offset += item_length;
;;   |         }
;;   | 
;;   |         return offset == end_offset;
;;   |     }
;;   | 
;;   |     return false;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:787 (getItemLength)
;;   | fn getItemLength(input: []const u8) usize {
;;   |     if (input.len == 0) return 0;
;;   | 
;;   |     const prefix = input[0];
;;   | 
;;   |     // Single byte (0x00 - 0x7f)
;;   |     if (prefix <= 0x7f) {
;;   |         return 1;
;;   |     }
;;   | 
;;   |     // String 0-55 bytes (0x80 - 0xb7)
;;   |     if (prefix <= 0xb7) {
;;   |         const length = prefix - 0x80;
;;   |         if (input.len < 1 + length) return 0;
;;   |         return 1 + length;
;;   |     }
;;   | 
;;   |     // String > 55 bytes (0xb8 - 0xbf)
;;   |     if (prefix <= 0xbf) {
;;   |         const length_of_length = prefix - 0xb7;
;;   |         if (input.len < 1 + length_of_length) return 0;
;;   | 
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return 0;
;;   |         // Compare against the remaining bytes: `1 + length_of_length + total_length`
;;   |         // can overflow usize before the check (verify/smt rlp_get_item_length_no_overflow).
;;   |         if (total_length > input.len - 1 - length_of_length) return 0;
;;   |         return 1 + length_of_length + total_length;
;;   |     }
;;   | 
;;   |     // List 0-55 bytes (0xc0 - 0xf7)
;;   |     if (prefix <= 0xf7) {
;;   |         const length = prefix - 0xc0;
;;   |         if (input.len < 1 + length) return 0;
;;   |         return 1 + length;
;;   |     }
;;   | 
;;   |     // List > 55 bytes (0xf8 - 0xff)
;;   |     const length_of_length = prefix - 0xf7;
;;   |     if (input.len < 1 + length_of_length) return 0;
;;   | 
;;   |     const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return 0;
;;   |     if (total_length > input.len - 1 - length_of_length) return 0;
;;   |     return 1 + length_of_length + total_length;
;;   | }
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/getRlpItemLength.js:59 (validateItem)
;;   | function validateItem(bytes, offset, end, depth) {
;;   | 	if (depth >= MAX_DEPTH) {
;;   | 		throw new RlpDecodingError(
;;   | 			`Maximum recursion depth ${MAX_DEPTH} exceeded`,
;;   | 			{
;;   | 				code: "RLP_RECURSION_DEPTH_EXCEEDED",
;;   | 				context: { depth, maxDepth: MAX_DEPTH },
;;   | 			},
;;   | 		);
;;   | 	}
;;   | 
;;   | 	const available = end - offset;
;;   | 	const prefix = bytes[offset];
;;   | 	if (available <= 0 || prefix === undefined) {
;;   | 		throw new RlpDecodingError("Cannot decode empty input", {
;;   | 			code: "RLP_INPUT_TOO_SHORT",
;;   | 			context: { offset },
;;   | 		});
;;   | 	}
;;   | 
;;   | 	// Single byte [0x00, 0x7f]
;;   | 	if (prefix <= 0x7f) {
;;   | 		return 1;
;;   | 	}
;;   | 
;;   | 	/** @type {number} */
;;   | 	let headerLength;
;;   | 	/** @type {number} */
;;   | 	let payloadLength;
;;   | 
;;   | 	if (prefix <= 0xb7) {
;;   | 		// Short string [0x80, 0xb7]
;;   | 		headerLength = 1;
;;   | 		payloadLength = prefix - 0x80;
;;   | 		if (payloadLength === 1 && available > 1) {
;;   | 			const nextByte = /** @type {number} */ (bytes[offset + 1]);
;;   | 			if (nextByte < 0x80) {
;;   | 				throw new RlpDecodingError(
;;   | 					"Single byte < 0x80 should not be prefixed",
;;   | 					{
;;   | 						code: "RLP_NON_CANONICAL_SIZE",
;;   | 						context: { prefix, nextByte, offset },
;;   | 					},
;;   | 				);
;;   | 			}
;;   | 		}
;;   | 	} else if (prefix <= 0xbf) {
;;   | 		// Long string [0xb8, 0xbf]
;;   | 		headerLength = 1 + (prefix - 0xb7);
;;   | 		payloadLength = readLongLength(bytes, offset, end, prefix - 0xb7, "String");
;;   | 	} else if (prefix <= 0xf7) {
;;   | 		// Short list [0xc0, 0xf7]
;;   | 		headerLength = 1;
;;   | 		payloadLength = prefix - 0xc0;
;;   | 	} else {
;;   | 		// Long list [0xf8, 0xff]
;;   | 		headerLength = 1 + (prefix - 0xf7);
;;   | 		payloadLength = readLongLength(bytes, offset, end, prefix - 0xf7, "List");
;;   | 	}
;;   | 
;;   | 	const total = headerLength + payloadLength;
;;   | 	if (available < total) {
;;   | 		throw new RlpDecodingError(`Expected ${total} bytes, got ${available}`, {
;;   | 			code: "RLP_INPUT_TOO_SHORT",
;;   | 			context: { expected: total, actual: available, offset },
;;   | 		});
;;   | 	}
;;   | 
;;   | 	if (prefix >= 0xc0) {
;;   | 		// Children must tile the list payload exactly. Each child is bounded by
;;   | 		// the payload end, so a child that overruns its parent is rejected.
;;   | 		const payloadEnd = offset + total;
;;   | 		let child = offset + headerLength;
;;   | 		while (child < payloadEnd) {
;;   | 			child += validateItem(bytes, child, payloadEnd, depth + 1);
;;   | 		}
;;   | 	}
;;   | 
;;   | 	return total;
;;   | }
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/isCanonical.js:34 (isCanonical)
;;   | export function isCanonical(bytes, depth = 0) {
;;   | 	if (bytes.length === 0) {
;;   | 		return false;
;;   | 	}
;;   | 
;;   | 	// Prevent infinite recursion (MAX_DEPTH is 32)
;;   | 	// Allow up to depth 31 (0-indexed, so 32 total levels)
;;   | 	if (depth > 31) {
;;   | 		return false;
;;   | 	}
;;   | 
;;   | 	const prefix = bytes[0];
;;   | 	if (prefix === undefined) {
;;   | 		return false;
;;   | 	}
;;   | 
;;   | 	// Single byte [0x00, 0x7f]
;;   | 	if (prefix <= 0x7f) {
;;   | 		return depth === 0 ? bytes.length === 1 : true;
;;   | 	}
;;   | 
;;   | 	// Short string [0x80, 0xb7]
;;   | 	if (prefix <= 0xb7) {
;;   | 		const length = prefix - 0x80;
;;   | 
;;   | 		// Non-canonical: single byte < 0x80 should not be prefixed
;;   | 		if (length === 1 && bytes.length > 1) {
;;   | 			const nextByte = bytes[1];
;;   | 			if (nextByte !== undefined && nextByte < 0x80) {
;;   | 				return false;
;;   | 			}
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		return true;
;;   | 	}
;;   | 
;;   | 	// Long string [0xb8, 0xbf]
;;   | 	if (prefix <= 0xbf) {
;;   | 		const lengthOfLength = prefix - 0xb7;
;;   | 		if (bytes.length < 1 + lengthOfLength) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: leading zeros in length
;;   | 		if (bytes[1] === 0) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		let length = 0;
;;   | 		for (let i = 0; i < lengthOfLength; i++) {
;;   | 			const byte = bytes[1 + i];
;;   | 			if (byte === undefined) {
;;   | 				return false;
;;   | 			}
;;   | 			length = length * 256 + byte;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: < 56 bytes should use short form
;;   | 		if (length < 56) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		return true;
;;   | 	}
;;   | 
;;   | 	// Short list [0xc0, 0xf7]
;;   | 	if (prefix <= 0xf7) {
;;   | 		const length = prefix - 0xc0;
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Recursively validate list items using zero-copy subarray
;;   | 		let offset = 1;
;;   | 		while (offset < 1 + length) {
;;   | 			const tail = bytes.subarray(offset, 1 + length);
;;   | 			if (!isCanonical(tail, depth + 1)) {
;;   | 				return false;
;;   | 			}
;;   | 			// Calculate item length to advance offset
;;   | 			const itemLength = getItemLength(tail);
;;   | 			if (itemLength === 0) {
;;   | 				return false;
;;   | 			}
;;   | 			offset += itemLength;
;;   | 		}
;;   | 
;;   | 		return offset === 1 + length;
;;   | 	}
;;   | 
;;   | 	// Long list [0xf8, 0xff]
;;   | 	if (prefix <= 0xff) {
;;   | 		const lengthOfLength = prefix - 0xf7;
;;   | 		if (bytes.length < 1 + lengthOfLength) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: leading zeros in length
;;   | 		if (bytes[1] === 0) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		let length = 0;
;;   | 		for (let i = 0; i < lengthOfLength; i++) {
;;   | 			const byte = bytes[1 + i];
;;   | 			if (byte === undefined) {
;;   | 				return false;
;;   | 			}
;;   | 			length = length * 256 + byte;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: < 56 bytes should use short form
;;   | 		if (length < 56) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Recursively validate list items using zero-copy subarray
;;   | 		let offset = 1 + lengthOfLength;
;;   | 		const endOffset = 1 + lengthOfLength + length;
;;   | 		while (offset < endOffset) {
;;   | 			const tail = bytes.subarray(offset, endOffset);
;;   | 			if (!isCanonical(tail, depth + 1)) {
;;   | 				return false;
;;   | 			}
;;   | 			// Calculate item length to advance offset
;;   | 			const itemLength = getItemLength(tail);
;;   | 			if (itemLength === 0) {
;;   | 				return false;
;;   | 			}
;;   | 			offset += itemLength;
;;   | 		}
;;   | 
;;   | 		return offset === endOffset;
;;   | 	}
;;   | 
;;   | 	return false;
;;   | }
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/isCanonical.js:203 (getItemLength)
;;   | function getItemLength(bytes) {
;;   | 	if (bytes.length === 0) {
;;   | 		return 0;
;;   | 	}
;;   | 
;;   | 	const prefix = bytes[0];
;;   | 	if (prefix === undefined) {
;;   | 		return 0;
;;   | 	}
;;   | 
;;   | 	// Single byte [0x00, 0x7f]
;;   | 	if (prefix <= 0x7f) {
;;   | 		return 1;
;;   | 	}
;;   | 
;;   | 	// Short string [0x80, 0xb7]
;;   | 	if (prefix <= 0xb7) {
;;   | 		const length = prefix - 0x80;
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return 0;
;;   | 		}
;;   | 		return 1 + length;
;;   | 	}
;;   | 
;;   | 	// Long string [0xb8, 0xbf]
;;   | 	if (prefix <= 0xbf) {
;;   | 		const lengthOfLength = prefix - 0xb7;
;;   | 		if (bytes.length < 1 + lengthOfLength) {
;;   | 			return 0;
;;   | 		}
;;   | 
;;   | 		let length = 0;
;;   | 		for (let i = 0; i < lengthOfLength; i++) {
;;   | 			const byte = bytes[1 + i];
;;   | 			if (byte === undefined) {
;;   | 				return 0;
;;   | 			}
;;   | 			length = length * 256 + byte;
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + lengthOfLength + length) {
;;   | 			return 0;
;;   | 		}
;;   | 		return 1 + lengthOfLength + length;
;;   | 	}
;;   | 
;;   | 	// Short list [0xc0, 0xf7]
;;   | 	if (prefix <= 0xf7) {
;;   | 		const length = prefix - 0xc0;
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return 0;
;;   | 		}
;;   | 		return 1 + length;
;;   | 	}
;;   | 
;;   | 	// Long list [0xf8, 0xff]
;;   | 	const lengthOfLength = prefix - 0xf7;
;;   | 	if (bytes.length < 1 + lengthOfLength) {
;;   | 		return 0;
;;   | 	}
;;   | 
;;   | 	let length = 0;
;;   | 	for (let i = 0; i < lengthOfLength; i++) {
;;   | 		const byte = bytes[1 + i];
;;   | 		if (byte === undefined) {
;;   | 			return 0;
;;   | 		}
;;   | 		length = length * 256 + byte;
;;   | 	}
;;   | 
;;   | 	if (bytes.length < 1 + lengthOfLength + length) {
;;   | 		return 0;
;;   | 	}
;;   | 	return 1 + lengthOfLength + length;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const p (_ BitVec 8))
(define-fun c0 () Bool (bvule p #x7f))
(define-fun c1 () Bool (and (not c0) (bvule p #xb7)))
(define-fun c2 () Bool (and (not (bvule p #xb7)) (bvule p #xbf)))
(define-fun c3 () Bool (and (not (bvule p #xbf)) (bvule p #xf7)))
(define-fun c4 () Bool (and (not (bvule p #xf7)) (bvule p #xff)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= (bvadd (ite c0 #b001 #b000) (ite c1 #b001 #b000) (ite c2 #b001 #b000) (ite c3 #b001 #b000) (ite c4 #b001 #b000)) #b001)
    (=> c1 (and (bvuge p #x80) (bvule (bvsub p #x80) #x37)))
    (=> c2 (and (bvuge p #xb7) (bvuge (bvsub p #xb7) #x01) (bvule (bvsub p #xb7) #x08)))
    (=> c3 (and (bvuge p #xc0) (bvule (bvsub p #xc0) #x37)))
    (=> c4 (and (bvuge p #xf7) (bvuge (bvsub p #xf7) #x01) (bvule (bvsub p #xf7) #x08))))))
(check-sat)
(exit)
