/**
 * Create a BlockStream for streaming blocks with reorg support.
 *
 * @param {BlockStreamConstructorOptions} options
 * @returns {BlockStreamInstance}
 */
export function BlockStream(options: BlockStreamConstructorOptions): BlockStreamInstance;
export type BlockStreamConstructorOptions = import("./BlockStreamType.js").BlockStreamConstructorOptions;
export type BlockStreamInstance = import("./BlockStreamType.js").BlockStream;
export type LightBlock = import("./BlockStreamType.js").LightBlock;
export type BlockInclude = import("./BlockStreamType.js").BlockInclude;
//# sourceMappingURL=BlockStream.d.ts.map