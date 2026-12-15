# Uniswap v4 rehearsal on the JOC sandbox

Rehearsal for x-gate-project/x-swap-ui#118: initialize v4 pools, add liquidity and swap through the
Universal Router (`V4_SWAP`) with Permit2, on the JOC sandbox (chain 1337, Geth 1.16.8, Cancun).
JOC testnet (10081) has no Cancun opcodes yet, so v4 cannot run there.

Script: [`script/RehearseV4.s.sol`](../script/RehearseV4.s.sol).

## Contracts used

| Contract | Address | Deployed by |
|---|---|---|
| PoolManager | `0x39ef05622E24E5e9201F03043FbEbE9Cae886229` | x-swap-v4-core deploy workflow |
| PositionManager | `0xADcd34Ae3a2e3282524e734e38510084bB14B902` | x-swap-v4-periphery deploy workflow |
| PositionDescriptor | `0x3a9495f5c0b52df30f224257b8b965fd94a97bbb` | x-swap-v4-periphery deploy workflow |
| V4Quoter | `0x4f765e452e44761a0e19264707e1ed32564f49bb` | x-swap-v4-periphery deploy workflow |
| StateView | `0x4b6b493aac291384a9b4886e212e717c1c8c6899` | x-swap-v4-periphery deploy workflow |
| UniversalRouter | `0x98188D4b26Ba37Da77B87e4B667da0C0C87cbED6` | this repo's deploy workflow |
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

On the sandbox:

```sh
forge script script/RehearseV4.s.sol:RehearseV4 \
  --rpc-url https://rpc-1.sandbox1.japanopenchain.org:8545/ \
  --private-key "$PRIVATE_KEY" --broadcast --slow \
  --with-gas-price 3gwei --priority-gas-price 2gwei
```

The sender needs about 11 JOC (10 JOC is sent with the native-pool mint; the unused part is refunded).

Set the gas price explicitly. The sandbox base fee is a few wei, so forge prices transactions at about
15 wei with a 1 wei tip, and the sandbox miner does not include them: they stay pending for good. If
that happens, replace the stuck nonce with a 0-value self-transfer at a higher tip (`cast send --nonce`)
before running again.

Each run deploys new tokens, so the token addresses and pool ids change from run to run.

## Result (2026-12-11)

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
