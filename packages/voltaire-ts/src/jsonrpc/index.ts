/**
 * JSON-RPC - Ethereum JSON-RPC Type System
 *
 * Type-safe Ethereum JSON-RPC method definitions generated from the official OpenRPC specification.
 * Provides complete type coverage for eth, debug, and engine namespaces.
 *
 * @module jsonrpc
 */

export * as anvil from "./anvil/methods.js";
export * as BatchRequest from "./BatchRequest/index.js";
export * as BatchResponse from "./BatchResponse/index.js";
export * as debug from "./debug/methods.js";
export * as engine from "./engine/methods.js";
// Export namespace-specific methods for tree-shakable imports
export * as eth from "./eth/methods.js";
export type { HandlerDependencies } from "./handlers.js";
export { createRpcHandler } from "./handlers.js";
export * as hardhat from "./hardhat/methods.js";
// Re-export all JSON-RPC types and methods
export * from "./JsonRpc.js";
export * as JsonRpcError from "./JsonRpcError/index.js";
export * as JsonRpcId from "./JsonRpcId/index.js";
export * as JsonRpcRequest from "./JsonRpcRequest/index.js";
export { createRequest } from "./JsonRpcRequest.js";
export * as JsonRpcResponse from "./JsonRpcResponse/index.js";
export * as JsonRpcVersion from "./JsonRpcVersion/index.js";
export * as net from "./net/methods.js";
export type { JsonRpcServerConfig } from "./server.js";
export { createJsonRpcServer } from "./server.js";
export * as txpool from "./txpool/methods.js";
// Re-export base JSON-RPC primitive types for JSDoc consumers
export type {
	Block,
	BlockSpec,
	BlockTag,
	Data,
	Hash,
	Quantity,
} from "./types/index.js";
// Export shared types
export * as types from "./types/index.js";
export type {
	JsonRpcError as JsonRpcErrorObject,
	JsonRpcRequest as JsonRpcRequestObject,
	JsonRpcResponse as JsonRpcResponseObject,
	RpcHandler,
	RpcMethod,
	RpcParams,
} from "./types.js";
export { JsonRpcErrorCode } from "./types.js";
export * as wallet from "./wallet/methods.js";
export * as web3 from "./web3/methods.js";

// ============================================================================
// Rpc Namespace - Request Constructor API
// ============================================================================

import * as _anvilMethods from "./anvil/methods.js";
import * as _ethMethods from "./eth/methods.js";
import * as _hardhatMethods from "./hardhat/methods.js";
import * as _netMethods from "./net/methods.js";
import * as _txpoolMethods from "./txpool/methods.js";
import * as _walletMethods from "./wallet/methods.js";
import * as _web3Methods from "./web3/methods.js";

/**
 * Rpc namespace - Modern API for creating JSON-RPC requests
 *
 * @example
 * ```typescript
 * import { Rpc } from './jsonrpc'
 *
 * // Create requests with branded types
 * const balanceReq = Rpc.Eth.GetBalanceRequest('0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0', 'latest')
 * const callReq = Rpc.Eth.CallRequest({ to: '0x...', data: '0x...' }, 'latest')
 * const blockReq = Rpc.Eth.GetBlockByNumberRequest('0x1', false)
 * const switchChain = Rpc.Wallet.SwitchEthereumChainRequest('0x1')
 * ```
 */
export const Rpc = {
	/**
	 * Eth namespace - Request constructors for eth_ methods
	 */
	Eth: {
		AccountsRequest: _ethMethods.AccountsRequest,
		BlobBaseFeeRequest: _ethMethods.BlobBaseFeeRequest,
		BlockNumberRequest: _ethMethods.BlockNumberRequest,
		CallRequest: _ethMethods.CallRequest,
		ChainIdRequest: _ethMethods.ChainIdRequest,
		CoinbaseRequest: _ethMethods.CoinbaseRequest,
		CreateAccessListRequest: _ethMethods.CreateAccessListRequest,
		EstimateGasRequest: _ethMethods.EstimateGasRequest,
		FeeHistoryRequest: _ethMethods.FeeHistoryRequest,
		GasPriceRequest: _ethMethods.GasPriceRequest,
		GetBalanceRequest: _ethMethods.GetBalanceRequest,
		GetBlockByHashRequest: _ethMethods.GetBlockByHashRequest,
		GetBlockByNumberRequest: _ethMethods.GetBlockByNumberRequest,
		GetBlockReceiptsRequest: _ethMethods.GetBlockReceiptsRequest,
		GetBlockTransactionCountByHashRequest:
			_ethMethods.GetBlockTransactionCountByHashRequest,
		GetBlockTransactionCountByNumberRequest:
			_ethMethods.GetBlockTransactionCountByNumberRequest,
		GetCodeRequest: _ethMethods.GetCodeRequest,
		GetFilterChangesRequest: _ethMethods.GetFilterChangesRequest,
		GetFilterLogsRequest: _ethMethods.GetFilterLogsRequest,
		GetLogsRequest: _ethMethods.GetLogsRequest,
		GetProofRequest: _ethMethods.GetProofRequest,
		GetStorageAtRequest: _ethMethods.GetStorageAtRequest,
		GetTransactionByBlockHashAndIndexRequest:
			_ethMethods.GetTransactionByBlockHashAndIndexRequest,
		GetTransactionByBlockNumberAndIndexRequest:
			_ethMethods.GetTransactionByBlockNumberAndIndexRequest,
		GetTransactionByHashRequest: _ethMethods.GetTransactionByHashRequest,
		GetTransactionCountRequest: _ethMethods.GetTransactionCountRequest,
		GetTransactionReceiptRequest: _ethMethods.GetTransactionReceiptRequest,
		GetUncleCountByBlockHashRequest:
			_ethMethods.GetUncleCountByBlockHashRequest,
		GetUncleCountByBlockNumberRequest:
			_ethMethods.GetUncleCountByBlockNumberRequest,
		GetUncleByBlockHashAndIndexRequest:
			_ethMethods.GetUncleByBlockHashAndIndexRequest,
		GetUncleByBlockNumberAndIndexRequest:
			_ethMethods.GetUncleByBlockNumberAndIndexRequest,
		MaxPriorityFeePerGasRequest: _ethMethods.MaxPriorityFeePerGasRequest,
		NewBlockFilterRequest: _ethMethods.NewBlockFilterRequest,
		NewFilterRequest: _ethMethods.NewFilterRequest,
		NewPendingTransactionFilterRequest:
			_ethMethods.NewPendingTransactionFilterRequest,
		SendRawTransactionRequest: _ethMethods.SendRawTransactionRequest,
		SendTransactionRequest: _ethMethods.SendTransactionRequest,
		SignRequest: _ethMethods.SignRequest,
		SignTransactionRequest: _ethMethods.SignTransactionRequest,
		SimulateV1Request: _ethMethods.SimulateV1Request,
		SyncingRequest: _ethMethods.SyncingRequest,
		UninstallFilterRequest: _ethMethods.UninstallFilterRequest,
		SubscribeRequest: _ethMethods.SubscribeRequest,
		UnsubscribeRequest: _ethMethods.UnsubscribeRequest,
		GetWorkRequest: _ethMethods.GetWorkRequest,
		SubmitWorkRequest: _ethMethods.SubmitWorkRequest,
		SubmitHashrateRequest: _ethMethods.SubmitHashrateRequest,
		HashrateRequest: _ethMethods.HashrateRequest,
		MiningRequest: _ethMethods.MiningRequest,
		ProtocolVersionRequest: _ethMethods.ProtocolVersionRequest,
	},

	/**
	 * Wallet namespace - Request constructors for wallet_ methods (EIP-3326, EIP-747)
	 */
	Wallet: {
		SwitchEthereumChainRequest: _walletMethods.WalletSwitchEthereumChainRequest,
		AddEthereumChainRequest: _walletMethods.WalletAddEthereumChainRequest,
		WatchAssetRequest: _walletMethods.WalletWatchAssetRequest,
		RequestPermissionsRequest: _walletMethods.WalletRequestPermissionsRequest,
		GetPermissionsRequest: _walletMethods.WalletGetPermissionsRequest,
		RevokePermissionsRequest: _walletMethods.WalletRevokePermissionsRequest,
	},

	/**
	 * Anvil namespace - Request constructors for Anvil/Foundry testing methods
	 */
	Anvil: _anvilMethods,

	/**
	 * Hardhat namespace - Request constructors for Hardhat Network methods
	 */
	Hardhat: _hardhatMethods,

	/**
	 * Web3 namespace - Request constructors for web3_ methods
	 */
	Web3: {
		ClientVersionRequest: _web3Methods.ClientVersionRequest,
		Sha3Request: _web3Methods.Sha3Request,
	},

	/**
	 * Net namespace - Request constructors for net_ methods
	 */
	Net: {
		VersionRequest: _netMethods.VersionRequest,
		ListeningRequest: _netMethods.ListeningRequest,
		PeerCountRequest: _netMethods.PeerCountRequest,
	},

	/**
	 * Txpool namespace - Request constructors for txpool_ methods
	 */
	Txpool: {
		StatusRequest: _txpoolMethods.StatusRequest,
		ContentRequest: _txpoolMethods.ContentRequest,
		InspectRequest: _txpoolMethods.InspectRequest,
	},
} as const;
