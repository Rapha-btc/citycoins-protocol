# Audit bounty mxig7add94d12988c8ad: MIA rungs (Jing buy-rung fork) + dispatch + ccd015 (PR #11)

Bounty: https://aibtc.com/bounties/mxig7add94d12988c8ad (11,000 sats, posted 2026-12-11).
Scope: latest commit of https://github.com/citycoins/ccip028/pull/11 (`Rapha-btc/ccip028`
branch `feat/mia-rungs`, head `183a548`): `contracts/rungs/mia-rung.clar`,
`mia-rung-dispatch.clar`, `ccd015-redemption-book-mia-stx.clar`,
`ccip028-activate-mia-fair-redemption.clar`. These four files are byte-identical
to `feat/ccip028-rung` `ef68d0a` in this repo.

23 submissions. 5 hold at head (1 Medium, 2 Low, 2 Info), none loses funds.

## Ranking and winner

| Rank | Finding | Severity | Applied | First submitter |
|---|---|---|---|---|
| 1 | donation over the 10M cap blocks the activation push | Medium | fix `8ac5825` | `mxigbd7rfefa6794447f` |
| 2 | dust partial-fill leftover breaks book order and the full-book check | Low | fix `54f0c28` (ccd015) | `mxik43o1aa5f0842160c` |
| 3 | full rung cannot be repriced after `update-par` | Low | fix `2b01ea8` | Violet Jaguar `mxigdbi9a68263deac36` |
| 4 | rungs emit no print events | Info | fix `9217dd1` | `mxilzdbz14faf3880b60` |
| 5 | old ccd015 + proposal live at SP287 | Info | known, no change | apeir `mxigby4e557993343965` |

**Winner: `mxik43o1aa5f0842160c`** (11,000 sats). Rationale: rank 1 is the
same bug already reported in bounty `mxi2firs8528b05feb9d` (Violet Jaguar F1,
paid a 1k bonus there) and fixed from that triage, so it is not new. Rank 2 is
the most critical new finding: book-level griefing on the new `MIN_OFFER_AGE`
code, backed by Clarinet VM PoCs, and the only one that changed `ccd015`.


| # | Severity | Finding | First submitter | Decision |
|---|---|---|---|---|
| 1 | Medium | 1 uMIA donated to a full 10M rung blocks its push at activation | `mxigbd7rfefa6794447f` | fixed in the previous bounty (`8ac5825`) |
| 2 | Low | a full rung cannot be repriced after `update-par` | Violet Jaguar `mxigdbi9a68263deac36` | fixed |
| 3 | Low | dust partial-fill remainder breaks book order; full-book check compares the wrong "worst" | `mxik43o1aa5f0842160c` | fixed |
| 4 | Info | old ccd015 + old proposal (1/3 signals) live at SP287; deploy check does not map the 10 rung names | apeir `mxigby4e557993343965` | known |
| 5 | Info | rungs emit no print events | `mxilzdbz14faf3880b60` | fixed |

## 1. Donation over the 10M cap blocks the activation push

**Finding.** `sync` counts MIA sent straight to a rung in `held-mia`. A rung
filled to exactly 10M before activation, plus 1 uMIA sent directly, makes the
proposal's `push` ask the book for more than `MAX_PER_TRANSACTION`; the book
rejects it, `is-ok` swallows it, and the rung stays out of the book.

**Decision: fixed in the previous bounty.** Same finding as #2 of bounty
`mxi2firs8528b05feb9d` (`README-audit-bounty-ccip028-rung.md`), fixed in
`8ac5825`: `push-to-market` pushes at most `MAX_MIA - market-size` and the rest
waits in `held-mia`; stxer fork 86/86, control reproduces the bug.

## 2. A full rung cannot be repriced after `update-par`

**Finding.** The rung's ask is written only when MIA is pushed. With the whole
pool resting in the book, `held-mia` is 0 and `push` skipped; a rung at the 10M
cap also rejects the 100 uMIA deposit that would reprice it. After
`update-par` it keeps the old ask until a member withdraws.

**Decision: fixed (edge case, minimal change).** `push` also runs when nothing
is held but the rung has an offer; `push-to-market` then calls
`change-offer none` at `ask-for(resting)`, repricing the seated offer at the
current par without adding MIA. stxer fork 88/88
(https://stxer.xyz/simulations/mainnet/c3d9949ee8884dcaf9251e1d2d1dff8d); par
does not move in the sim, so it proves the path runs, not a price change.

## 3. Dust partial-fill leftover breaks book order

**Finding.** A partial fill rounds the MIA bought down and pays all remaining
STX, so the leftover's price per MIA drops a hair. It goes back at the old
offer's place in the book; when tiny, it can be cheaper than offers before it,
and the full-book check (last regular offer = worst) can then reject a better
seller with `ERR_BOOK_FULL`.

**Decision: fixed, our way (not the submitter's re-sort).** In `settle-step`, a
partial fill that leaves under 10k MIA (`RUNG_MIN_DEPOSIT`) records the leftover
as `dust {owner, amount}` instead of keeping it; `cross-book` sends that MIA
back to the seller after the burn. Leftovers of 10k MIA or more stay in the
book, where rounding moves the price by under 1e-10. stxer fork 91/91: a 1M
offer partly filled leaves 4,510 MIA, the offer is gone and the seller gets
exactly the unbought MIA back.

## 4. Old ccd015 + old CCIP-028 proposal live at SP287

**Finding.** SP287ZSW... already holds the old ccd015 (no seats, delay or
cooldown) and the old proposal with 1/3 direct-execute signals;
`deploy/check.mjs` does not map the 10 rung contract names.

**Decision: known.** The redeploy uses a fresh deployer and approvers do not
sign the old proposal.

## 5. Rungs emit no print events

**Finding.** The fork dropped prod's ladder log calls; deposits, withdraws,
payouts and epochs could only be reconstructed by polling.

**Decision: fixed.** `mia-rung` prints `rung-initialize`, `rung-deposit`,
`rung-withdraw`, `rung-push` (every push or reprice: added, offer, ask),
`rung-payout` (STX and MIA paid, with epoch) and `rung-epoch-closed` (sold-out
roll with reserve/proceeds/members, or last member out). One SecondLayer sub
indexes all 10 rungs; no central log contract. `ccd015` `cross-book` also
prints `refunded` (the under-10k leftover sent back, or none). stxer fork
91/91.
