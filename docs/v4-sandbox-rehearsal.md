# Uniswap v4 rehearsal on the JOC sandbox

Rehearsal for x-gate-project/x-swap-ui#118: initialize v4 pools, add liquidity and swap through the
Universal Router (`V4_SWAP`) with Permit2, on the JOC sandbox (chain 1337, Geth 1.16.8, Cancun).
JOC testnet (10081) has no Cancun opcodes yet, so v4 cannot run there.

Script: [`script/RehearseV4.s.sol`](../script/RehearseV4.s.sol).

The router is Universal Router **2.1.2** (upstream tag `2.1.2`, v4-periphery `545a5d2`), chosen in
x-gate-project/x-swap-ui#125. Its v4 swap params match `URVersion.V2_1_2` in `@uniswap/v4-sdk` /
`@uniswap/universal-router-sdk`: single-hop params carry `uint256 minHopPriceX36`, multi-hop params
`uint256[] minHopPriceX36` (zero / empty disables the per-hop check). The first sandbox router
(`0x98188D4b26Ba37Da77B87e4B667da0C0C87cbED6`, v4-periphery `3779387`) used a pre-release layout that no
SDK version encodes; it is superseded.

## Contracts used

| Contract | Address | Deployed by |
|---|---|---|
| PoolManager | `0x39ef05622E24E5e9201F03043FbEbE9Cae886229` | x-swap-v4-core deploy workflow |
| PositionManager | `0xADcd34Ae3a2e3282524e734e38510084bB14B902` | x-swap-v4-periphery deploy workflow |
| PositionDescriptor | `0x3a9495f5c0b52df30f224257b8b965fd94a97bbb` | x-swap-v4-periphery deploy workflow |
| V4Quoter | `0x4f765e452e44761a0e19264707e1ed32564f49bb` | x-swap-v4-periphery deploy workflow |
| StateView | `0x4b6b493aac291384a9b4886e212e717c1c8c6899` | x-swap-v4-periphery deploy workflow |
| UniversalRouter 2.1.2 | `0xa3B15Ad6a07587F1460Bbcf4c37E8Ce6E1AE4660` | this repo's deploy workflow ([run](https://github.com/x-gate-project/x-swap-universal-router/actions/runs/49708943408)), block 33326219 |
| UnsupportedProtocol | `0x7c8166BED8ccc4c97cF09403436f8bea92eC3C10` | same run (V2, V3 and the Across SpokePool map to it) |
| Permit2 | `0x000000000022D473030F116dDEE9F6B43aC78BA3` | already on the sandbox |

## What the script does

1. Deploys two test tokens (solmate `MockERC20`, 18 decimals) and mints 1,000 of each to the sender.
2. Approves Permit2 on both tokens, then grants Permit2 allowances to PositionManager and UniversalRouter.
3. Initializes two pools at price 1:1, fee 3000, tick spacing 60, no hooks:
   - ERC-20 / ERC-20: `token0 / token1`
   - native JOC: `address(0) / token0`
4. Mints one full-range-ish position (ticks -600..600, liquidity 100e18) in each pool through
   `PositionManager.modifyLiquidities` (`MINT_POSITION`, `SETTLE_PAIR`, plus `SWEEP` to refund unused JOC).
5. Swaps 0.1 in through `UniversalRouter.execute` with one `V4_SWAP` command
   (`SWAP_EXACT_IN_SINGLE`, `SETTLE_ALL`, `TAKE_ALL`):
   - ERC-20 -> ERC-20 (token0 -> token1), paid through Permit2
   - native in (JOC -> token0), paid with `msg.value`
   - native out (token0 -> JOC)
6. Swaps 0.1 JOC through two pools in one `SWAP_EXACT_IN` (JOC -> token0 -> token1), which exercises the
   multi-hop param layout.

The mixed V3 -> V4 route from #118 is not covered: the sandbox has no V3 factory, so the router was
deployed with V3 mapped to `UnsupportedProtocol`.

## Run it

Dry run on a local fork first (no key or funds needed):

```sh
anvil --fork-url https://rpc-1.sandbox1.japanopenchain.org:8545/ --hardfork cancun --port 8599
cast rpc anvil_impersonateAccount <sender> -r http://127.0.0.1:8599
forge script script/RehearseV4.s.sol:RehearseV4 --rpc-url http://127.0.0.1:8599 \
  --sender <sender> --unlocked --broadcast --slow
```

Set `UNIVERSAL_ROUTER=<address>` to rehearse another router deploy (for example one deployed on the anvil
fork with `script/deployParameters/DeployJOC.s.sol`).

On the sandbox, from GitHub Actions with the `sandbox` environment's key (no local key needed):

```sh
gh workflow run deploy-contracts.yml --ref x-main -f environment=sandbox -f task=rehearse-v4 \
  [-f universalRouter=<address>]
```

The job summary lists the logs and every transaction. Or locally:

```sh
forge script script/RehearseV4.s.sol:RehearseV4 \
  --rpc-url https://rpc-1.sandbox1.japanopenchain.org:8545/ \
  --private-key "$PRIVATE_KEY" --broadcast --slow \
  --with-gas-price 3gwei --priority-gas-price 2gwei
```

The sender needs about 11.1 JOC (10 JOC is sent with the native-pool mint; the unused part is refunded).

Set the gas price explicitly. The sandbox base fee is a few wei, so forge prices transactions at about
15 wei with a 1 wei tip, and the sandbox miner does not include them: they stay pending for good. If
that happens, replace the stuck nonce with a 0-value self-transfer at a higher tip (`cast send --nonce`)
before running again.

Each run deploys new tokens, so the token addresses and pool ids change from run to run.

## Result with Universal Router 2.1.2 (2026-12-16)

- Anvil fork of the sandbox: router 2.1.2 deployed with `DeployJOC.s.sol` (it landed at the same address as
  the later sandbox deploy, same deployer nonce), then this script ran all four swaps successfully. The
  two-hop swap moved token1 only: no token0 transfer, so flash accounting holds.
- `@uniswap/v4-sdk@2.4.7` calldata with `URVersion.V2_1_2` (`V4Planner.addAction`): ERC-20 single hop and
  native two hops succeed on the fork. The same swap encoded with `URVersion.V2_0` (5-field params) reverts.
- Sandbox broadcast ([run](https://github.com/x-gate-project/x-swap-universal-router/actions/runs/49715975278),
  `task=rehearse-v4`): all 18 transactions succeeded, blocks 33327313-33327330, sender
  `0xa66Be233CF5a5193b54fFfbF8C20754dF73c70Df`.

  | Item | Value |
  |---|---|
  | token0 (XTA) | `0xA0cC018aE1b8177C55D1a0898C63A6B7fA687a5C` |
  | token1 (XTB) | `0xdDC28B3f6E59F212C2847D050b27C5562B37A9bF` |
  | Position NFTs | token ids 6 (ERC-20 pool) and 7 (native pool) |

  | Swap | In | Out | Transaction |
  |---|---|---|---|
  | ERC-20 -> ERC-20 | 0.1 token0 | 0.099600698104 token1 | `0x2787a7d119a50527abbc01d14c9f784dda90820b3383349092547a445167bf1c` |
  | native in | 0.1 JOC | 0.099600698104 token0 | `0x8880742bf71057f95ea185a3cc051e6b25b07b1a802f6fd5f4792432e9a06bae` |
  | native out | 0.1 token0 | about 0.0998 JOC | `0xa36fd496c224ed3de76410a5e3566b8482757b10d529a42bd8f089c153afaeac` |
  | two hops JOC -> token0 -> token1 | 0.1 JOC | 0.099006163214 token1, token0 unchanged | `0x587db8d12cabc5239baa38a16d83670c6e0389b6c71f1acb972c6525fcfeed5d` |
- Sandbox, router `0xa3B15Ad6a07587F1460Bbcf4c37E8Ce6E1AE4660`: `poolManager()` and `V4_POSITION_MANAGER()`
  return the PoolManager and PositionManager above; the runtime is 24,380 bytes (upstream 2.1.2 artifact).
  SDK-encoded native single-hop (JOC -> XTA) and two-hop (JOC -> XTA -> XTB) swaps succeed as `eth_call`
  against the pools from the 2026-12-11 run.

## Result with the first sandbox router (2026-12-11, superseded)

Sender `0xa66Be233CF5a5193b54fFfbF8C20754dF73c70Df`, blocks 33240836-33240852, all 17 transactions
succeeded.

| Item | Value |
|---|---|
| token0 (XTA) | `0x45DE45AEdb3363D0089E0444331Cf9928030575A` |
| token1 (XTB) | `0xF9f52F2587ad35703743f1FA9079b640EbE0b909` |
| ERC-20 pool id (`token0/token1`, 3000, 60) | `0x566c58bd4cc129a3fa7d2895b9f9388c541166b2ee0e6bf288ddb95725e2d0b8` |
| native pool id (`JOC/token0`, 3000, 60) | `0x9db0349fbbd4aefe062cc108561c2c2595afb20137ef6d7c19f398a73c1af203` |
| Position NFTs | token ids 1 (ERC-20 pool) and 2 (native pool) |

| Swap | In | Out | Transaction |
|---|---|---|---|
| ERC-20 -> ERC-20 | 0.1 token0 | 0.099600698104 token1 | `0x882b65eb8f229853bd1fbcfc391006cf05e98c6eeeb3ba9dc68605f6899a9d8f` |
| native in | 0.1 JOC | 0.099600698104 token0 | `0xe0509ad508875beb65f4fb8abd0514a0489823ed057ac6072ea7e343958fcc99` |
| native out | 0.1 token0 | about 0.0998 JOC | `0x7026d334175b928aa918bd0b2ea2eb446bc6592aa476204a32828d1b7b1362e4` |
