# Audit bounty mxi2firs8528b05feb9d: MIA rungs + dispatch + vote-and-place + ccd015 cooldown

Bounty: https://aibtc.com/bounties/mxi2firs8528b05feb9d (5,000 sats, posted 2026-12-10).
Scope pinned at `e58b67e` (branch `feat/ccip028-rung`): `contracts/rungs/mia-rung.clar`
(+ 10 instances), `mia-rung-dispatch.clar`, `mia-rung-vote.clar`, and the
`CROSS_COOLDOWN` in `ccd015-redemption-book-mia-stx.clar`.

Since `e58b67e` the rung was replaced by a fork of the Jing rung, `mia-rung-vote`
was dropped (the proposal pushes the rungs), and ccd015 got 10 reserved rung
slots and a 2-burn-block fill age for regular offers. Every submission is
judged against the current head `ef68d0a`: only what still holds there is
walked below.

22 submissions. 5 hold at head (1 Medium, 4 Low), none loses funds without the
victim signing a malicious contract call.

| # | Severity | Finding | Where (at `ef68d0a`) | First submitter | Decision |
|---|---|---|---|---|---|
| 1 | Medium | proxy contract reprices a seller's offer to 1 uSTX | ccd015 L217 / L275 / L332 | Wide Sky | won't fix |
| 2 | Low-Med | MIA donated to a full 10M rung makes its push exceed the book max | mia-rung.clar L299-308, L654-667 | Violet Jaguar F1 (on the old rung) | fixed (uncommitted) |
| 3 | Low | rung ask does not follow `update-par` | mia-rung.clar L29-39, L654 | Devoted Panda | pending |
| 4 | Low | dispatch `claim` reverts if one listed rung has no position | mia-rung-dispatch.clar L116-134 | Broad Ox #2 | pending |
| 5 | Low | `cancel-offer` works while paused; withdraw can pull a rung out | ccd015 L332, mia-rung.clar L674-687 | Wide Sky F2 | pending |

## 1. Proxy contract reprices a seller's offer to 1 uSTX

**Finding.** `place-offer`, `change-offer` and `cancel-offer` authorize the
seller by `tx-sender` only, with no `contract-caller` check. If a seller signs
any transaction that goes through a malicious contract, that contract can call
`change-offer none u1` as the seller. No asset moves, so post-conditions do not
catch it. Two burn blocks later (the fill age), anyone crosses and the book
burns the seller's whole offer for 1 uSTX.

**Impact.** The victim loses the MIA in their offer. The attacker gains nothing
beyond the budget the victim's offer would have taken flowing to the next
offers; every holder gains from the burn. Pure griefing, and it needs the
victim to sign a call into the attacker's contract.

**Submitter's fix.** `(asserts! (is-eq contract-caller tx-sender) ...)` in the
three functions (the rungs still pass: `as-contract?` sets both to the rung).

**Decision: won't fix.** A l'impossible nul n'est tenu: the user is
responsible for signing from the proper UI, and the attacker wins nothing.
The guard would also lock out honest intermediaries: any contract a user calls
through (a router, a dispatch, a wallet helper) has `contract-caller` != the
user, so it could no longer place or manage offers on their behalf.

## 2. MIA donated to a full rung makes its push exceed the book max

**Finding.** `deposit` caps a rung at 10M MIA, and `sync` counts MIA sent
straight to the rung into `held-mia`. Before activation par is unset, so the
MIA waits in the rung. If a rung is at exactly 10M and anyone sends it 1 uMIA,
the proposal's `push` asks the book for 10M + 1, the book rejects it (over
`MAX_PER_TRANSACTION`), the failure is swallowed (`is-ok`), and the rung stays
out of the book until a member withdraws.

**Decision: fix.** `push-to-market` sends at most `MAX_MIA - market-size` and
returns the amount pushed; `deposit` and `push` keep the rest in `held-mia`.

**Evidence.** `simulations/stxer-mia-rung.mjs`, mainnet fork:
- control, old rung: no offer after activation (bug reproduced)
  https://stxer.xyz/simulations/mainnet/232153eed66931c5bcd0b53055e7f9a9
- fix: rung placed at exactly 10M, the 1 uMIA waits in the rung, 86/86
  https://stxer.xyz/simulations/mainnet/2c4d701b519506f5152bc20e34928223

## Do not hold at head

- Evict-then-cancel (Frosty Narwhal, Quantum Nico, Golden Probe, Fluid Gull):
  rungs are never evicted (40 open slots, eviction filters `not-rung-offer`) and
  a fresh regular offer cannot fill for 2 burn blocks (`fillable?`). Valid at
  `e58b67e`; fixed by `00fad43` + `ef68d0a`.
- Permissionless early `place` + one-way `placed` latch (Violet Jaguar F2, Rough
  Lattice, Spare Monolith, Super Orb, Golden Probe, Bronze Haven): the forked
  rung has no latch and deposits stay open.
- `vote-and-place` swallows failures / plain `direct-execute` skips the rungs
  (Rough Manticore F2, Golden Probe, Long Gate): vote contract dropped, the
  proposal pushes every rung.
- Vote proposal not pinned (Rough Manticore F1): the approver picks the
  proposal themselves; contract gone anyway.
- Dust cross resets the cooldown (Rough Manticore F3, Jovian Drift): any cross
  spends the book's whole balance, so a "dust" cross after fuel is the real
  cross.
- Empty-rung STX capture (Violet Jaguar F3, Broad Ox #1, Golden Probe): a rung
  with no shares has no offer; fuel goes to the book, never to rungs.
- `as-contract?` keeps the signer as `tx-sender` (Jovian Drift): wrong, the
  fork run shows rung offers owned by the rung.
- Hash-clone rungs (Jovian Drift): dispatch now allowlists principals.
- `carried()` zeroes a position after more than 3 rescales (Titanium Taro): each
  rescale means 99.9% of the rest filled, so 4 steps leave at most ~10 uMIA of a
  10M position. Dust. Overflow abort in `change-offer` and `proceeds-carry`
  resets are also dust/aborts only.
- MIA donation captured by a late depositor (Quasar Tower): only the donor loses.
