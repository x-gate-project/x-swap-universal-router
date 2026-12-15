// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {DeployUniversalRouter} from '../DeployUniversalRouter.s.sol';
import {RouterParameters} from 'contracts/types/RouterParameters.sol';

/// @notice Deploys Universal Router v2 to Japan Open Chain (mainnet 81, testnet 10081 or the sandbox 1337).
/// The addresses come from env vars so that one script serves every JOC network, and the deploy workflow
/// can pass the v4 addresses from the x-swap-v4-core / x-swap-v4-periphery deploys.
/// @dev Env vars. An unset or zero address means the protocol is not supported on this chain: the router
/// gets the UnsupportedProtocol contract in its place, as upstream does with UNSUPPORTED_PROTOCOL.
///   WETH9                   required, the chain's wrapped native token (WJOC)
///   PERMIT2                 optional, defaults to the canonical Permit2
///   V2_FACTORY              optional, x-swap V2 factory (x-swap-core)
///   V3_FACTORY              optional, x-swap V3 factory (x-swap-deploy-v3)
///   PAIR_INIT_CODE_HASH     optional, defaults to the x-swap V2 pair init code hash
///   POOL_INIT_CODE_HASH     optional, defaults to the x-swap V3 pool init code hash
///   V4_POOL_MANAGER         optional, v4 PoolManager (x-swap-v4-core)
///   V3_NFT_POSITION_MANAGER optional, V3 NonfungiblePositionManager, for V3 -> V4 migration
///   V4_POSITION_MANAGER     optional, v4 PositionManager (x-swap-v4-periphery)
///   SPOKE_POOL              optional, Across SpokePool
///   UNSUPPORTED_CONTRACT    optional, an UnsupportedProtocol already deployed on this chain
///
/// forge script script/deployParameters/DeployJOC.s.sol:DeployJOC --rpc-url <RPC_URL> --private-key <KEY> --broadcast
contract DeployJOC is DeployUniversalRouter {
    address internal constant CANONICAL_PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    // Same hashes as the v1 JOC deploy parameters (x-main): x-swap V2 pairs and V3 pools.
    bytes32 internal constant X_SWAP_PAIR_INIT_CODE_HASH =
        0x96e8ac4277198ff8b6f785478aa9a39f403cb768dd02cbee326c3e7da348845f;
    bytes32 internal constant X_SWAP_POOL_INIT_CODE_HASH =
        0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;

    function setUp() public override {
        params = RouterParameters({
            permit2: vm.envOr('PERMIT2', CANONICAL_PERMIT2),
            weth9: vm.envAddress('WETH9'),
            v2Factory: vm.envOr('V2_FACTORY', UNSUPPORTED_PROTOCOL),
            v3Factory: vm.envOr('V3_FACTORY', UNSUPPORTED_PROTOCOL),
            pairInitCodeHash: vm.envOr('PAIR_INIT_CODE_HASH', X_SWAP_PAIR_INIT_CODE_HASH),
            poolInitCodeHash: vm.envOr('POOL_INIT_CODE_HASH', X_SWAP_POOL_INIT_CODE_HASH),
            v4PoolManager: vm.envOr('V4_POOL_MANAGER', UNSUPPORTED_PROTOCOL),
            v3NFTPositionManager: vm.envOr('V3_NFT_POSITION_MANAGER', UNSUPPORTED_PROTOCOL),
            v4PositionManager: vm.envOr('V4_POSITION_MANAGER', UNSUPPORTED_PROTOCOL),
            spokePool: vm.envOr('SPOKE_POOL', UNSUPPORTED_PROTOCOL)
        });

        unsupported = vm.envOr('UNSUPPORTED_CONTRACT', address(0));

        requireCode('PERMIT2', params.permit2);
        requireCode('WETH9', params.weth9);
        requireCode('V2_FACTORY', params.v2Factory);
        requireCode('V3_FACTORY', params.v3Factory);
        requireCode('V4_POOL_MANAGER', params.v4PoolManager);
        requireCode('V3_NFT_POSITION_MANAGER', params.v3NFTPositionManager);
        requireCode('V4_POSITION_MANAGER', params.v4PositionManager);
        requireCode('SPOKE_POOL', params.spokePool);
        requireCode('UNSUPPORTED_CONTRACT', unsupported);
    }

    /// @dev A typo in an address input would deploy a router that reverts on that protocol forever.
    /// Zero means unsupported and is allowed.
    function requireCode(string memory name, address target) internal view {
        if (target != address(0) && target.code.length == 0) {
            revert(string.concat(name, ' has no code on this chain'));
        }
    }
}
