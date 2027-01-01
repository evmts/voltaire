/**
 * Backfill historical events within a block range using dynamic chunking.
 *
 * @template {import('../primitives/Abi/event/EventType.js').EventType} TEvent
 * @param {BackfillContext} context
 * @param {BackfillOptions} backfillOptions
 * @param {bigint} [knownHead] Head already observed by a watcher
 * @returns {AsyncGenerator<import('./EventStreamType.js').EventStreamResult<TEvent>>}
 */
export function backfillEvents<TEvent extends import("../primitives/Abi/event/EventType.js").EventType>(context: BackfillContext, backfillOptions: BackfillOptions, knownHead?: bigint): AsyncGenerator<import("./EventStreamType.js").EventStreamResult<TEvent>>;
export type BackfillOptions = import("./EventStreamType.js").BackfillOptions;
export type TypedProvider = import("../provider/TypedProvider.js").TypedProvider;
export type BackfillContext = {
    provider: TypedProvider;
    addressHex: string;
    topicsHex: (string | null)[];
    decodeLog: (log: any) => import("./EventStreamType.js").DecodedEventLog<any>;
    getLogKey: (log: any) => string;
};
//# sourceMappingURL=backfillEvents.d.ts.map