// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import 'forge-std/console2.sol';
import 'forge-std/Script.sol';
import {MockERC20} from 'solmate/src/test/utils/mocks/MockERC20.sol';

// Rehearsal for x-gate-project/x-swap-ui#118 on the JOC sandbox (chain 1337):
// 1. deploy two test ERC-20s, 2. initialize an ERC-20/ERC-20 pool and a native JOC pool,
// 3. add liquidity through PositionManager, 4. swap through UniversalRouter V4_SWAP with Permit2:
// ERC-20 -> ERC-20, native in, native out, and a two-hop native -> token0 -> token1 swap.
// The sandbox has no V3 factory, so the mixed V3 -> V4 route is out of scope here.
// Swap params use the Universal Router 2.1.2 layout (v4-periphery 545a5d2): single-hop params carry
// `uint256 minHopPriceX36` and multi-hop params `uint256[] minHopPriceX36`; zero / empty disables the check.

struct PoolKey {
    address currency0;
    address currency1;
    uint24 fee;
    int24 tickSpacing;
    address hooks;
}

struct ExactInputSingleParams {
    PoolKey poolKey;
    bool zeroForOne;
    uint128 amountIn;
    uint128 amountOutMinimum;
    uint256 minHopPriceX36;
    bytes hookData;
}

struct PathKey {
    address intermediateCurrency;
    uint24 fee;
    int24 tickSpacing;
    address hooks;
    bytes hookData;
}

struct ExactInputParams {
    address currencyIn;
    PathKey[] path;
    uint256[] minHopPriceX36;
    uint128 amountIn;
    uint128 amountOutMinimum;
}

interface IPoolManager {
    function initialize(PoolKey memory key, uint160 sqrtPriceX96) external returns (int24 tick);
}

interface IPositionManager {
    function modifyLiquidities(bytes calldata unlockData, uint256 deadline) external payable;
    function nextTokenId() external view returns (uint256);
}

interface IPermit2 {
    function approve(address token, address spender, uint160 amount, uint48 expiration) external;
}

interface IUniversalRouter {
    function execute(bytes calldata commands, bytes[] calldata inputs, uint256 deadline) external payable;
}

contract RehearseV4 is Script {
    address constant POOL_MANAGER = 0x39ef05622E24E5e9201F03043FbEbE9Cae886229;
    address constant POSITION_MANAGER = 0xADcd34Ae3a2e3282524e734e38510084bB14B902;
    // Universal Router 2.1.2 on the sandbox; override with UNIVERSAL_ROUTER to rehearse another deploy.
    address constant DEFAULT_UNIVERSAL_ROUTER = 0x98188D4b26Ba37Da77B87e4B667da0C0C87cbED6;
    address constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    address constant NATIVE = address(0);

    // v4-periphery Actions
    uint8 constant MINT_POSITION = 0x02;
    uint8 constant SWAP_EXACT_IN_SINGLE = 0x06;
    uint8 constant SWAP_EXACT_IN = 0x07;
    uint8 constant SETTLE_ALL = 0x0c;
    uint8 constant SETTLE_PAIR = 0x0d;
    uint8 constant TAKE_ALL = 0x0f;
    uint8 constant SWEEP = 0x14;
    // UniversalRouter Commands
    uint8 constant V4_SWAP = 0x10;

    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336;
    uint24 constant FEE = 3000;
    int24 constant TICK_SPACING = 60;
    int24 constant TICK_LOWER = -600;
    int24 constant TICK_UPPER = 600;
    uint256 constant LIQUIDITY = 100e18; // about 3 tokens of each side in the +-600 tick range
    uint128 constant MAX_IN = 10e18;
    uint128 constant SWAP_IN = 0.1e18;

    address me;
    address router;

    function run() external {
        me = msg.sender;
        router = vm.envOr('UNIVERSAL_ROUTER', DEFAULT_UNIVERSAL_ROUTER);
        console2.log('UniversalRouter:', router);
        vm.startBroadcast();

        MockERC20 a = new MockERC20('x-swap Test A', 'XTA', 18);
        MockERC20 b = new MockERC20('x-swap Test B', 'XTB', 18);
        a.mint(me, 1_000e18);
        b.mint(me, 1_000e18);
        (address t0, address t1) = address(a) < address(b) ? (address(a), address(b)) : (address(b), address(a));
        console2.log('token0:', t0);
        console2.log('token1:', t1);

        for (uint256 i; i < 2; i++) {
            address t = i == 0 ? t0 : t1;
            MockERC20(t).approve(PERMIT2, type(uint256).max);
            IPermit2(PERMIT2).approve(t, POSITION_MANAGER, type(uint160).max, type(uint48).max);
            IPermit2(PERMIT2).approve(t, router, type(uint160).max, type(uint48).max);
        }

        PoolKey memory erc = PoolKey(t0, t1, FEE, TICK_SPACING, address(0));
        PoolKey memory nat = PoolKey(NATIVE, t0, FEE, TICK_SPACING, address(0));
        IPoolManager(POOL_MANAGER).initialize(erc, SQRT_PRICE_1_1);
        IPoolManager(POOL_MANAGER).initialize(nat, SQRT_PRICE_1_1);
        console2.log('ERC-20 pool and native pool initialized');

        uint256 id = IPositionManager(POSITION_MANAGER).nextTokenId();
        _mint(erc);
        _mint(nat);
        console2.log('positions minted, token ids:', id, id + 1);

        _log('before swaps', t0, t1);
        _swap(erc, true, 0); // ERC-20 -> ERC-20 (token0 -> token1)
        _log('after ERC-20 -> ERC-20', t0, t1);
        _swap(nat, true, SWAP_IN); // native JOC in -> token0
        _log('after native in', t0, t1);
        _swap(nat, false, 0); // token0 -> native JOC out
        _log('after native out', t0, t1);
        _swapTwoHops(t0, t1); // native JOC -> token0 -> token1
        _log('after two hops (native -> token0 -> token1)', t0, t1);

        vm.stopBroadcast();
    }

    function _mint(PoolKey memory key) internal {
        bool native = key.currency0 == NATIVE;
        bytes memory actions =
            native ? abi.encodePacked(MINT_POSITION, SETTLE_PAIR, SWEEP) : abi.encodePacked(MINT_POSITION, SETTLE_PAIR);
        bytes[] memory params = new bytes[](native ? 3 : 2);
        params[0] = abi.encode(key, TICK_LOWER, TICK_UPPER, LIQUIDITY, MAX_IN, MAX_IN, me, bytes(''));
        params[1] = abi.encode(key.currency0, key.currency1);
        if (native) params[2] = abi.encode(NATIVE, me); // refund unused JOC
        IPositionManager(POSITION_MANAGER).modifyLiquidities{value: native ? MAX_IN : 0}(
            abi.encode(actions, params), block.timestamp + 600
        );
    }

    function _swap(PoolKey memory key, bool zeroForOne, uint256 value) internal {
        (address cin, address cout) = zeroForOne ? (key.currency0, key.currency1) : (key.currency1, key.currency0);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(ExactInputSingleParams(key, zeroForOne, SWAP_IN, 1, 0, bytes('')));
        params[1] = abi.encode(cin, uint256(SWAP_IN));
        params[2] = abi.encode(cout, uint256(1));
        _execute(abi.encodePacked(SWAP_EXACT_IN_SINGLE, SETTLE_ALL, TAKE_ALL), params, value);
    }

    /// @dev Native JOC -> token0 (native pool) -> token1 (ERC-20 pool) in one SWAP_EXACT_IN.
    function _swapTwoHops(address t0, address t1) internal {
        PathKey[] memory path = new PathKey[](2);
        path[0] = PathKey(t0, FEE, TICK_SPACING, address(0), bytes(''));
        path[1] = PathKey(t1, FEE, TICK_SPACING, address(0), bytes(''));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(ExactInputParams(NATIVE, path, new uint256[](0), SWAP_IN, 1));
        params[1] = abi.encode(NATIVE, uint256(SWAP_IN));
        params[2] = abi.encode(t1, uint256(1));
        _execute(abi.encodePacked(SWAP_EXACT_IN, SETTLE_ALL, TAKE_ALL), params, SWAP_IN);
    }

    function _execute(bytes memory actions, bytes[] memory params, uint256 value) internal {
        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(actions, params);
        IUniversalRouter(router).execute{value: value}(abi.encodePacked(V4_SWAP), inputs, block.timestamp + 600);
    }

    function _log(string memory step, address t0, address t1) internal view {
        console2.log(step);
        console2.log('  JOC   :', me.balance);
        console2.log('  token0:', MockERC20(t0).balanceOf(me));
        console2.log('  token1:', MockERC20(t1).balanceOf(me));
    }
}
