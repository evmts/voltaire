import { buildControlFlowGraph } from "./buildControlFlowGraph.js";

/**
 * Enqueue unvisited reachable successors of a basic block.
 * @param {Array<import('./BytecodeType.js').BasicBlock>} blocks
 * @param {import('./BytecodeType.js').BasicBlock} block
 * @param {Set<number>} visited
 * @param {number[]} queue
 */
function enqueueSuccessors(blocks, block, visited, queue) {
	for (const successorIndex of block.successors) {
		if (visited.has(successorIndex)) continue;
		visited.add(successorIndex);
		const successor = blocks[successorIndex];
		if (!successor) continue;
		successor.isReachable = true;
		queue.push(successorIndex);
	}
}

/**
 * Compute block reachability using BFS
 * @param {Array<import('./BytecodeType.js').BasicBlock>} blocks
 * @param {boolean} hasCFG
 */
export function computeBlockReachability(blocks, hasCFG) {
	const entryBlock = blocks[0];
	if (!entryBlock) return;

	if (!hasCFG) {
		// If CFG wasn't built, we need to build it temporarily
		buildControlFlowGraph(blocks);
	}

	// BFS from entry block
	const queue = [0];
	const visited = new Set([0]);
	entryBlock.isReachable = true;

	for (let head = 0; head < queue.length; head++) {
		const blockIndex = queue[head];
		if (blockIndex === undefined) continue;
		const block = blocks[blockIndex];
		if (block) {
			enqueueSuccessors(blocks, block, visited, queue);
		}
	}
}
