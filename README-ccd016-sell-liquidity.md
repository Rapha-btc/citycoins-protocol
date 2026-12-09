# ccd016 swap vault: how much of the 0.9 sBTC can on-chain liquidity absorb?

**Date:** Dec 9, 2026. Bitcoin block 979,446.
**Simulation:** https://stxer.xyz/simulations/mainnet/7f876d742223c9bcd224ff420bfac91c (Friedger)
**Vault:** `SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.ccd016-swap-vault-mia-v2` (simulated deploy, not on mainnet yet)
**Router:** `SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.swap-router-sbtc-stx-jing-v6-1`

## TL;DR

- Within the vault's 1% slippage limit, the on-chain pools can absorb only **about 0.01 sBTC** of the 0.9 sBTC. Of that, **0.0012 sBTC is measured** (step 21, DLMM only). The other ~0.009 sBTC is **calculated** from Velar and XYK live reserves; those venues were not called in this simulation.
- Widening the limit helps little. Even at 5%, every pool combined absorbs **under 0.1 sBTC**, and the vault gives up as much as 5% on that slice.
- The pools are about **100x too shallow**. Time fixes this (arbitrage bots refill the pools between blocks); a wider limit does not.
- The realistic way to sell 0.9 sBTC is **Jing, at Pyth + 11 bps**, filled by people who actively take the order. Keep the 1% router limit as a safety net, not as the main way out.
- **The router is paced: at most one swap per Bitcoin block** (`router-cooldown-blocks u1`), **each capped at 0.01 sBTC** (`max-chunk-sats u1000000`). That's at most ~1.4 sBTC a day on paper. In practice each swap sells only what has refilled within 1% since the last block, so the pace depends on arbitrage bots restocking DLMM, XYK and Velar between blocks. In this simulation nobody restocked between blocks, so the second and third swaps sold nothing.

## What the simulation did

| Step | What | Result |
|---|---|---|
| 6 | Execute `ccip028-activate-mia-fair-redemption` | `(ok u3)`: vault enabled, sBTC allowed, `max-chunk` 1,000,000 sats, 1% slippage |
| 11 | `ccd014` forwards rewards to the treasury | 92,401,137 sats (0.924 sBTC) |
| 13 | `fund-from-treasury` | Vault receives 92,401,137 sats; batch opens |
| 21 | `router-swap` (first chunk) | **Sold 122,969 of 1,000,000 sats** for 289.87 STX. **877,031 unsold.** |
| 24 | `router-swap`, one Bitcoin block later | `(err u16047)` `ERR_BELOW_FLOOR`, nothing moves |
| 27 | `router-swap`, one more block later | `(err u16047)` `ERR_BELOW_FLOOR`, nothing moves |
| 29 | `get-status` | 92,278,168 sats sBTC and 289.87 STX left in the vault |

### Step 21 in detail

The router's own print event:

```
dlmm-cap u122969  dlmm-in u122969  dlmm-out u289874827
jing-cap u0       jing-in u0       jing-ok false
amount u1000000   unsold u877031
limit-price u23539801183312  mid u23777576952841   (limit = mid - 1%)
```

- **Bitflow DLMM** (`dlmm-pool-stx-sbtc-v-1-bps-15`) filled two price bins (511 and 512, about 54K and 69K sats). Those were all the DLMM bins inside the 1% band.
- **Jing** filled nothing: no order was resting on Jing at that price.
- **Velar, Bitflow XYK and Zest** do not appear in this call. My best guess is that `router-swap` only routes to Jing and DLMM, and that `router-swap-split` reaches the other venues. This simulation did not run `router-swap-split`.

### Steps 24 and 27

Step 21 used up the DLMM liquidity inside the 1% band, so the next swaps found nothing above the floor. The vault refused them (`ERR_BELOW_FLOOR`, by design) and no funds moved. The guarantee holds: the vault never sells below its floor.

## How much each pool can absorb, by slippage limit

These figures use live reserves at block 979,446, read on-chain:

| Pool | sBTC | STX | Pool price (STX per BTC) |
|---|---|---|---|
| Bitflow XYK `xyk-pool-sbtc-stx-v-1-1` | 0.504 | 120,047 | 238,062 |
| Velar `univ2-pool-v1_0_0-0070` | 0.791 | 187,797 | 237,503 |

For reference, Coinbase was at about 240,100 STX per BTC.

For a constant-product pool with a 0.3% fee, starting at the oracle price, the most you can sell while the **average** price stays within `s` of the oracle is:

```
dx_max = X * ((1 - fee) / (1 - s) - 1)        X = pool's sBTC reserve
```

| Limit | XYK | Velar | DLMM* | **Total** | Share of 0.9 sBTC |
|---|---|---|---|---|---|
| 1% (current) | 0.0036 | 0.0056 | 0.0012 | **~0.010 sBTC** | ~1% |
| 2% | 0.0087 | 0.0137 | ~0.005? | **~0.028** | ~3% |
| 3% | 0.0140 | 0.0220 | ~0.010? | **~0.046** | ~5% |
| 5% | 0.0250 | 0.0391 | ~0.020? | **~0.084** | ~9% |

\*DLMM: the 1% figure is measured (step 21). The wider figures are rough guesses at about 60K sats per 0.15% bin. DLMM liquidity further from the price is not known; check it before relying on these.

## Recommendations

1. **Don't widen the slippage limit to force the sale.** At 5% you sell under a tenth of the batch and lose up to 5% on it.
2. **Sell the batch through Jing at Pyth + 11 bps.** Announce it so people come to take the order; that's the only venue with the depth for 0.9 sBTC.
3. **Let the router sell small amounts over time.** At 1% it can sell about 0.01 sBTC per refill as arbitrage bots restock DLMM, XYK and Velar.
4. **Simulate `router-swap-split`** to confirm that Velar, XYK and Zest add their roughly 0.009 sBTC at 1%. That's about 8x more than DLMM alone.

## How this was measured

- **Simulation:** decoded steps from `https://api.stxer.xyz/devtools/v2/simulations/7f876d742223c9bcd224ff420bfac91c`.
- **`u16047`:** this is `ERR_BELOW_FLOOR` in `ccd016-swap-vault-mia-v2.clar`.
- **Reserves:** `sbtc-token get-balance` and the STX balance of each pool contract, via the Hiro API.
