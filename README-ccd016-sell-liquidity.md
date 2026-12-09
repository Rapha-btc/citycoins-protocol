# ccd016 swap vault: how much of the 0.9 sBTC can on-chain liquidity absorb?

**Date:** Dec 9, 2026.
**Vault:** `SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.ccd016-swap-vault-mia-v2` (simulated deploy, not on mainnet yet)
**Router:** `SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.swap-router-sbtc-stx-jing-v6-1`

The vault's `router-swap` calls the router's `smart-swap-sbtc-for-stx`. That function tries every venue in this order: **Jing → Zest → Bitflow DLMM → Bitflow XYK + Velar** (split between the last two). Each venue sells only what fits within the limit price; whatever is left goes to the next venue.

## TL;DR

- **Depth within the limit moves a lot from block to block.** In one shot, within 1% of Pyth, the router sold 0.0012 sBTC in Friedger's run, 0.017 sBTC at block 9,683,170, and 0.078 sBTC a little later (vault addendum). At block 9,683,170 it sold 0.10 sBTC within 1.5% and 0.28 sBTC within 2% (see "Depth by slippage limit").
- **The vault never sells in one shot.** It sells at most **0.01 sBTC per swap and one swap per Bitcoin block**. At 1%, each swap fits in today's depth.
- **One-shot numbers are pessimistic.** Between Bitcoin blocks, on mainnet, arbitrage bots restock DLMM, XYK and Velar, makers rest orders on the Jing book, and Zest's liquidity moves back to the price. A fork with no other traders can't show any of that.
- **Depth swings with market conditions.** Friedger's earlier run (block 979,446) sold only 0.0012 sBTC at 1%. Two hours later, the same 1% limit sold 0.017 sBTC. When the pools lag Pyth, the band is thin. When they catch up, it's deeper.
- **Jing at about Pyth + 11 bps (a 1 bp peg plus a net 10 bp maker rebate) is still the main exit for 0.9 sBTC.** The router is the steady fallback: up to 0.01 sBTC per block, only within the limit.

## Depth by slippage limit (simulated)

These runs used a fork of mainnet at Stacks block 9,683,170. The price and signed update came from Pyth Lazer: 240,356 STX per BTC. Each run is a separate simulation, so no run sees another's price impact. The router call is `smart-swap-sbtc-for-stx` from a real sBTC holder, with every venue on, Jing included.

| Limit | Sold in one shot | DLMM | XYK | Velar | Jing | Zest | Average price vs Pyth |
|---|---|---|---|---|---|---|---|
| **1%** | **0.017 sBTC** | 0.0165 | 0.0005 | 0 | 0 | 0 | −0.88% |
| **1.5%** | **0.099 sBTC** | 0.0933 | 0.0031 | 0.0028 | 0 | 0 | −1.23% |
| **2%** | **0.282 sBTC** | 0.2691 | 0.0057 | 0.0068 | 0 | 0 | −1.62% |

- The same depth showed up whether we offered 0.1, 0.3 or 0.9 sBTC. Each limit fills the same amount, and the rest comes back unsold.
- **0.01 sBTC (one vault swap) sells in full at 1%.**
- DLMM carries almost all of it. XYK and Velar add a little. Jing filled nothing (no order was resting on the book), and neither did Zest.
- The "average price vs Pyth" column is the actual price received against the oracle price. It stays well inside each limit, because the limit applies to the last unit sold, not the average.

Reproduce: `FAKDAO_KEY=… AMOUNT=90000000 LIMITS_BPS=100,150,200 node simulations/stxer-router-depth-by-slippage.mjs`

## Friedger's earlier simulation (block 979,446)

https://stxer.xyz/simulations/mainnet/7f876d742223c9bcd224ff420bfac91c

| Step | What | Result |
|---|---|---|
| 6 | Execute `ccip028-activate-mia-fair-redemption` | `(ok u3)`: vault on; chunk 1,000,000 sats; slippage 1% |
| 13 | `fund-from-treasury` | Vault receives 92,401,137 sats (0.924 sBTC) |
| 21 | `router-swap` (first chunk) | Sold **122,969 of 1,000,000 sats**, all through DLMM, for 289.87 STX. The router also tried Jing, Zest, XYK and Velar: all 0 (`xyk-cap u0`, `velar-cap u0`, Zest 5 ticks with 0 filled, no Jing order). |
| 24 | `router-swap`, one Bitcoin block later | `(err u16047)` `ERR_BELOW_FLOOR`, nothing moves |
| 27 | `router-swap`, one more block later | `(err u16047)` `ERR_BELOW_FLOOR`, nothing moves |

**Steps 24 and 27 are pessimistic.** The fork advances blocks but nobody else trades, so nothing restocks the venues after step 21. On mainnet, arbitrage bots, Jing makers and Zest liquidity would refill the band between blocks, and those swaps would sell again. The vault refusing to sell below its floor is working as designed: nothing moves when there's no liquidity within the limit.

Why the two runs differ: at block 979,446 the pools' prices sat further below Pyth, so almost nothing was within 1%. XYK and Velar's capacity is zero whenever their price after fees is already at or below the limit (`cp-capacity` in the router). Two hours later they had moved closer to Pyth, and the same 1% band held about 14x more.

## Pacing

- **One router swap per Bitcoin block at most** (`router-cooldown-blocks u1`). Each swap is **capped at 0.01 sBTC** (`max-chunk-sats u1000000`).
- On paper that's up to ~1.4 sBTC a day. The real pace depends on how fast the band refills between blocks: arbitrage on DLMM, XYK and Velar; makers resting orders on the Jing book; Zest liquidity.

## Recommendations

1. **Keep the 1% limit.** Each 0.01 sBTC swap fits within it today. Widening to 1.5% or 2% would only matter for bigger one-shot sales, which the vault never makes.
2. **Sell the bulk through Jing at about Pyth + 11 bps.** Announce it so takers come. The vault pegs its order at Pyth + 1 bp (`set-maker-spread-bps u1` in the activation proposal). The other ~10 bps are built into the live market (`markets-sbtc-stx-jing-v6-5`): every taker pays the maker a 20 bp rebate (`TAKER_REBATE_BPS u20`, more if the taker's price update is stale), and the market keeps a 10 bp fee (`FEE_BPS u10`). Net for the vault: about +11 bps over Pyth. No change to the proposal is needed.
3. **A longer Jing window gives the patient leg more time.** Set it in the activation proposal (`set-window-blocks`; the vault allows up to 1,008 blocks, one week). **576 to 720 blocks (4 to 5 days)** still leaves 2 to 3 days (288 to 432 Bitcoin blocks) for the router before the next weekly rewards arrive. At up to 0.01 sBTC per block, that's room for 2.9 to 4.3 sBTC on paper, well above the 0.9 to sell.

## Addendum: the same test inside the real vault (Dec 9, 2026)

The tables above call the router directly. Here the **vault itself** sells, end to end, on a fork of the current mainnet.

**What each simulation does:**
1. Deploys the book, the vault (latest committed bytes, router v6-1) and the CCIP-028 activation proposal. **The only change per run is the proposal's `set-slippage-bps` line** (u100, u150 or u200).
2. The 3 real approvers execute CCIP-028.
3. **Step 11:** `fund-from-treasury` moves 0.9 sBTC into the vault.
4. The 288-block Jing window passes.
5. **Steps 16, 20, 24:** three vault `router-swap` calls, one Bitcoin block apart, each with a fresh Pyth Lazer update.

To verify, open a link, go to step 16, 20 or 24, and read `unsold` in the result (sold = chunk − unsold), or the vault's sBTC transfers in that step.

### Real chunk from the proposal: 0.01 sBTC per swap

| Limit | Simulation | Sold at steps 16 / 20 / 24 |
|---|---|---|
| 1% | https://stxer.xyz/simulations/mainnet/7ecd2b8fd3b971d28286cf1ffca3a9b0 | 0.01 / 0.01 / 0.01 (all filled) |
| 1.5% | https://stxer.xyz/simulations/mainnet/5fa25290be2f0e5c8f841c4e9670463d | 0.01 / 0.01 / 0.01 (all filled) |
| 2% | https://stxer.xyz/simulations/mainnet/d79137828d0592f0a79254b74e3a2841 | 0.01 / 0.01 / 0.01 (all filled) |

**Widening the limit changes nothing at 0.01 sBTC per swap:** every swap fills in full at 1%. STX received is the same in all three runs, because the limit is only a floor, not the price you get.

### For comparison: a 0.1 sBTC chunk per swap

| Limit | Simulation | Sold at steps 16 / 20 / 24 |
|---|---|---|
| 1% | https://stxer.xyz/simulations/mainnet/334392b07f0fb5a0f820a09d6f977a3c | 0.078 / 0 / 0 |
| 1.5% | https://stxer.xyz/simulations/mainnet/3e7f681af362fd611ea0e09439036315 | 0.1 / 0.1 / 0.045 |
| 2% | https://stxer.xyz/simulations/mainnet/c2ff236ad6069f8c29c2e7d4a94c4510 | 0.1 / 0.1 / 0.1 |

The limit only matters with much bigger chunks. **The zeros at 1% are pessimistic:** on the fork nobody else trades, so nothing refills DLMM, XYK, Velar, the Jing book or Zest between blocks. On mainnet, arbitrage refills them.

Reproduce: `SLIP_BPS=150 CHUNK_SATS=1000000 SWAPS=3 node simulations/stxer-ccd016-vault-depth.mjs`

## Addendum: every simulation, in one list (Dec 9, 2026)

All runs are on stxer mainnet forks: unsigned simulated senders, nothing broadcast. The vault, book and CCIP-028 are deployed from repo bytes, and CCIP-028 is executed by the 3 real approvers, which sets par.

**1. Friedger's run (block 979,446).** https://stxer.xyz/simulations/mainnet/7f876d742223c9bcd224ff420bfac91c
Step 21 sold 0.0012 of 0.01 sBTC (DLMM only); steps 24 and 27 hit `ERR_BELOW_FLOOR`. Pessimistic: nothing refills the pools on a fork.

**2. Same block, router alone, to explain the thin band.**
- 0.01 sBTC at his price: https://stxer.xyz/simulations/mainnet/b8884bcadca7f8a99aa3357cf117bdd8
- 0.9 sBTC at his price: https://stxer.xyz/simulations/mainnet/48cccb4790f04c14ba32035322b84c9f
- 0.9 sBTC at the later, higher price: https://stxer.xyz/simulations/mainnet/a16b84afa39dd1e78c05368c914454d0

At his block, only 122,969 sats fit within 1%, whatever the size offered. With the later Pyth price but the old pools, nothing fits: the pools hadn't caught up yet.

**3. Router one-shot depth, ~30 min later (block 9,683,170), offering 0.9 sBTC.**
- 1%: https://stxer.xyz/simulations/mainnet/b5ef9b5741fe53c7fc9baff962b74ac4
- 1.5%: https://stxer.xyz/simulations/mainnet/0e643a6d9d8d244c2a309587ae1f1d68
- 2%: https://stxer.xyz/simulations/mainnet/939b29739716d82ecfcb23716c36dbc5

Sold 0.017, 0.099 and 0.282 sBTC, mostly through DLMM. Single step (step 0); read `unsold` in the router's print.

**4. Vault depth by slippage limit** (the proposal's `set-slippage-bps` line changed per run; swaps at steps 16, 20, 24). Links are in the addendum above.
At the real 0.01 sBTC per swap, 1%, 1.5% and 2% all fill in full, so widening changes nothing. With 0.1 sBTC per swap, 1% sells 0.078 and then stops, while 2% sells all three.

**5. End to end: router to the fair book.** https://stxer.xyz/simulations/mainnet/8653b9ec75c2cdea56a308ae135d6e81
Fund (step 12), 3 router swaps (15, 17, 19), `fuel-fair-book` (21), 3 MIA offers (24, 26, 28), `cross-book` (30). 7,129.6 STX buys and burns 3.57M MIA; the at-par offer fills only partly.

**6. Zest liquidity added before the swaps (a whale adds 60,000 STX at and just below the Pyth price).**
- 0.01 sBTC per swap: https://stxer.xyz/simulations/mainnet/564e2a24ba98d574664899b7cde9799d
- 0.1 sBTC per swap: https://stxer.xyz/simulations/mainnet/428145d2c50a7d5220e12483ab737c83

Zest pool 3 is nearly empty today (4 uSTX per bin), which is why it sold 0 earlier. With the added liquidity, Zest takes 99.9% of each 0.01 swap, and the book gets 7,222 STX instead of 7,130 (+1.3%).

**7. Passive phase only: Jing sells everything.** https://stxer.xyz/simulations/mainnet/a3beca2eadaf16238830300443078638
`jing-place` rests all 0.9 sBTC at mid + 1 bp, and a taker buys it all: 215,117 STX (~239,000 STX/BTC). Eleven real MIA holders offer at 95–100% of par for exactly that amount, and `cross-book` spends 100% and burns 107.7M MIA.

**8. Split: Jing first, then the router.** https://stxer.xyz/simulations/mainnet/cb6c1af3c8175ac30bb283eb18d3f882
A taker buys 0.885 sBTC on Jing; after the window, `jing-reclaim` brings 0.017 home and the router sells 0.01 of it before hitting the floor (no refill on a fork). All 213,864 STX go to the book, and 11 offers are crossed 100%.

**9. Split, then the DAO recalls the unsold sBTC.** https://stxer.xyz/simulations/mainnet/c494c18ad11f2a3bc1c7f49afb55f05b
Jing takes 0.5 sBTC, and the router sells 0.011 before the floor. A DAO proposal calling `dao-recall-sbtc` (3 real approvers) returns the unsold 0.39 sBTC to the rewards treasury, leaving the vault at 0. The 122,047 STX of proceeds still cross 100% on the book (61.3M MIA burned).

Scripts: `simulations/stxer-router-depth-by-slippage.mjs`, `stxer-ccd016-vault-depth.mjs`, `stxer-ccd016-e2e-to-book.mjs` (`ZEST_LP_STX`), `stxer-ccd016-e2e-jing.mjs` (`MODE=jing|split|active`, `RECALL=1`, `BOOK_FILL_PCT`, `BOOK_RECALL=1`).

**10. Active phase through Jing + Zest + Bitflow in one swap.** https://stxer.xyz/simulations/mainnet/b6b69ba4c05039949e153a4bf252afcf
After the window (nothing placed on Jing), a real STX holder rests a 700 STX bid on Jing pegged at the mid (steps 16 and 18), and a whale adds 700 STX to the Zest bin at the mid (step 19). Vault `router-swap` 1 (step 20) then splits its 0.01 sBTC across **Jing 293,483 + Zest 272,119 + Bitflow DLMM 434,398 sats**. Swaps 2 and 3 (steps 22, 24) go all to DLMM, because the bid and the Zest bin are used up.
Then `dao-recall-sbtc` returns the unsold 0.87 sBTC to the treasury (steps 27–29), `fuel-fair-book` (step 35) sends the 7,124 STX to the book, and `cross-book` (step 41) spends 100% and burns 3.49M MIA. The venue split is in the router's `smart-swap-sbtc-for-stx` print event in each swap step.

**11. Thin fair book: the DAO recalls the unspent STX.** https://stxer.xyz/simulations/mainnet/0f7baac1b6e6ab2dae1b05e243cf303a
Jing sells all 0.9 sBTC (212,879 STX), but sellers only offer 60% of it: `cross-book` spends 127,727 STX and burns 64.0M MIA across 7 offers. A DAO proposal calling `dao-recall-stx` (3 real approvers) sends the other 85,152 STX to the mining treasury, leaving the book at 0.
