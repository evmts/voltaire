export { Event } from "./Event.js";
export * from "./EventType.js";

// Import crypto dependencies
import {
	keccak256 as keccak256Impl,
	keccak256String as keccak256StringImpl,
} from "../../Hash/index.js";
import { withSelectorCache } from "../withSelectorCache.js";

import { decodeLog } from "./decodeLog.js";
import { EncodeTopics } from "./encodeTopics.js";
import { GetSelector } from "./getSelector.js";
import { getSignature } from "./getSignature.js";

// Factory exports (tree-shakeable)
export { EncodeTopics, GetSelector };

// Wrapper exports (convenient, backward compat)
export const getSelector = withSelectorCache(GetSelector);
export const encodeTopics = EncodeTopics({
	keccak256: keccak256Impl,
	keccak256String: keccak256StringImpl,
});

// Export individual functions
// Constructor-style aliases (data-first pattern)
export {
	decodeLog,
	decodeLog as DecodeLog,
	getSignature,
	getSignature as Signature,
};
