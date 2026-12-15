;; Title: CCD016 - MiamiCoin One-Way Swap Vault v2 (sBTC -> STX), keeperless
;; Version: 1.0.0
;; Summary: Converts the DAO's sBTC rewards to STX at an oracle-bound price;
;; anyone can drive it. STX can only reach the ccd015 book, sBTC can only
;; return to the rewards treasury. Full description:
;; contracts/extensions/README-ccd016-swap-vault-v2.md
;;
;; Price: never from a caller. The Jing market's refresh-mid verifies a
;; signed Pyth Lazer update; the mid must sit within dia-band-bps of DIA's
;; STX/BTC rate (0 = off). The DAO-only emergency split prices from DIA, or
;; the RFQ native band when DIA errors.
;;
;; Clock: funding opens a batch and a window of window-blocks when the vault
;; is empty, has no clock, holds only dust after an elapsed window, or the
;; new amount is at least MIN_RESTART_SATS and at least what is held.
;;
;; Window open (patience): jing-place rests the whole balance as a pegged
;; ask at mid + maker-spread-bps, switched off below mid * (1 - leeway). It
;; never takes, so nothing sells under the mid while the window is open.
;;
;; Window elapsed (liquidation): jing-reclaim brings the deposit home;
;; router-swap sells one chunk (max-chunk-sats) per cooldown through the
;; router at mid * (1 - slippage), the oracle's floor, not a pool's. A
;; sandwich can push a fill at most to that floor and pays each venue fee
;; twice, so it breaks even when slippage <= 2 x fee (XYK and DLMM 50 bps a
;; side; Velar 30, hence VELAR_SLIPPAGE_BPS on split legs). The DAO also has
;; jing-take, router-swap-split and router-swap-split-dia.
;;
;; Exits: STX only to the ccd015 book (fuel-fair-book, anyone); sBTC only to
;; the rewards treasury (dao-recall-sbtc, sweep). The book binds relatively:
;; vault and book ship from the same deployer, book first.

;; TRAITS

(impl-trait 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.extension-trait.extension-trait)

;; CONSTANTS

;; error codes
(define-constant ERR_UNAUTHORIZED (err u16000))
(define-constant ERR_NO_FUNDS (err u16006))
(define-constant ERR_NO_BUDGET (err u16010))
(define-constant ERR_INVALID_PRICE (err u16013))
(define-constant ERR_WINDOW_CLOSED (err u16030))
(define-constant ERR_WINDOW_OPEN (err u16031))
(define-constant ERR_NO_CLOCK (err u16032))
(define-constant ERR_OUT_OF_RANGE (err u16033))
(define-constant ERR_NOTHING_RESTING (err u16034))
(define-constant ERR_ORACLE_DIA (err u16035))
(define-constant ERR_ORACLE_STALE (err u16036))
(define-constant ERR_ORACLE_DIVERGED (err u16037))
(define-constant ERR_NO_BLOCK_TIME (err u16038))
(define-constant ERR_CHUNK_TOO_BIG (err u16039))
(define-constant ERR_SPLIT_MISMATCH (err u16040))
(define-constant ERR_SOME_FUNDS (err u16043))
(define-constant ERR_COOLDOWN (err u16044))
(define-constant ERR_BELOW_FLOOR (err u16047))
(define-constant ERR_NOTHING_SOLD (err u16050))
;; the router lets each leg land up to ROUND_SLACK (2) sats under the limit;
;; four legs at most (8), plus the Zest walk: up to 32 bins, each rounding up
;; to 2 sats against the seller (64; bounty mwofjt42, Valiant Brio F-01)
;; Also the dust line: sBTC transfers in are permissionless, and a leftover
;; at or under the slack can't be sold (a router sale needs more), so it
;; counts as empty and rides into the next batch instead of holding the
;; batch open until the 432-block recovery (bounty mwofjt42 #38).
(define-constant ROUTER_SLACK_SATS u72)
;; least a fund must bring to restart the window, open or elapsed (bounty mw4761 H2)
(define-constant MIN_RESTART_SATS u500000)
(define-constant ERR_UPDATE_REQUIRED (err u16045))
;; the caller's update is older than the market's rebate grace (30 s): a stale
;; update raises the rebate the vault pays the book (bounty mw4761 H3)
(define-constant ERR_STALE_UPDATE (err u16048))
;; the market's taker rebate for an update at most 30 s old (TAKER_REBATE_BPS)
(define-constant JING_BASE_REBATE_BPS u20)

(define-constant PRICE_PRECISION u100000000)
(define-constant DECIMAL_FACTOR u100)
(define-constant BPS_PRECISION u10000)

(define-constant SBTC_TOKEN 'SM3VDXK3WZZSA84XXFKAFAF15NNZX32CTSG82JFQ4.sbtc-token)
(define-constant ASSET_SBTC "sbtc-token")

;; the only account sBTC can ever be returned to - same constant as ccd014/ccd015
(define-constant REWARDS_TREASURY 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.ccd002-treasury-mia-rewards-v3)

;; The only account STX can ever be sent to: the ccd015 redemption book.
;; Relative on purpose - it binds at deploy time to the book at THIS deployer,
;; so vault and book must ship from the same address, book first.
(define-constant STX_FAIR_BOOK .ccd015-redemption-book-mia-stx) ;; in prod change this to the literal

;; The Jing market (pegged orders, Pyth Lazer): maker venue and price oracle.
;; The router splits a sale across the book, Zest, Bitflow DLMM/XYK and Velar.
(define-constant JING_MARKET 'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5)
(define-constant JING_ROUTER 'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.swap-router-sbtc-stx-jing-v6-1)
(define-constant WSTX_TOKEN 'SM1793C4R5PZ4NS4VQ4WMP7SKKYVH8JZEWSZ9HCCR.token-stx-v-1-2)
(define-constant ASSET_WSTX "wstx")

;; governance caps: a proposal can tune inside these, never outside
(define-constant MAX_WINDOW_BLOCKS u1008) ;; one week: rewards land weekly, a batch must clear before the next
(define-constant MAX_LEEWAY_BPS u1000) ;; 10% under the mid
(define-constant MAX_SLIPPAGE_BPS u1000) ;; -10%
(define-constant MAX_DIA_BAND_BPS u5000) ;; 50%
(define-constant MAX_CHUNK_SATS u100000000) ;; 1 BTC

(define-constant MAX_COOLDOWN_BLOCKS u144) ;; one day
;; Velar's own floor: twice its 30 bps fee, so a sandwich there breaks even too
(define-constant VELAR_SLIPPAGE_BPS u60)
;; DIA pushes every 10-50 min; 2h clears the worst normal gap (see ccd015)
(define-constant MAX_DIA_AGE u7200) ;; in seconds

;; DATA VARS

(define-constant MAX_NO_PYTH_SLIPPAGE_BPS u5000)
;; Emergency DIA tolerance: 10% by default, bounded at 50%.
(define-data-var no-pyth-slippage-bps uint u1000)

;; uSTX the vault may pay per Lazer-verifying scope (the oracle charges
;; tx-sender, the vault inside as-contract?, never the caller); u0 while the
;; fee is u0. jing-take and the router sales verify twice (vault-mid, then
;; the market), jing-place and jing-refloor once: set at least 2 x the fee.
;; Capped at 10 STX.
(define-constant MAX_PYTH_FEE_BUDGET u10000000)
(define-data-var pyth-fee-budget uint u0)

;; upper bound on the maker spread over mid for the resting sBTC ask
(define-constant MAX_MAKER_SPREAD_BPS u50)

;; spread over mid for the pegged ask; 1 bp keeps it above every spread-0 bid
;; (a spread-0 ask would cross one and be refunded)
(define-data-var maker-spread-bps uint u1)

;; burn blocks the patience phase lasts, from the batch's first funding
(define-data-var window-blocks uint u288)
;; resting ask under the oracle mid while the window is open (5%)
(define-data-var leeway-bps uint u500)
;; floor under the oracle mid once the window has elapsed
(define-data-var slippage-bps uint u100)
;; largest single router-swap, in sats (0.01 sBTC): keeps one liquidation
;; tx under the size where a sandwich could clear its own fees
(define-data-var max-chunk-sats uint u1000000)
;; Pyth mid must sit within this of the DIA rate; 0 = DIA check off
(define-data-var dia-band-bps uint u1000)
;; burn blocks between two router sales (shared by router-swap and the
;; splits): no chaining chunks in one block to walk the pools down to the
;; floor; between blocks they re-arb to the mid. 0 = off.
(define-data-var router-cooldown-blocks uint u1)
(define-data-var last-router-swap uint u0)
;; burn height the current batch opened at; none while the vault is empty.
;; Set only by fund-from-treasury (see restarts-window), cleared by the exit
;; that empties the vault or by close-batch. A plain transfer never moves it.
(define-data-var batch-start (optional uint) none)

;; PUBLIC FUNCTIONS

(define-public (is-dao-or-extension)
  (ok (asserts!
    (or
      (is-eq tx-sender 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.base-dao)
      (contract-call? 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.base-dao
        is-extension contract-caller
      )
    )
    ERR_UNAUTHORIZED
  ))
)

(define-public (callback
    (sender principal)
    (memo (buff 34))
  )
  (ok true)
)

;; --- DAO configuration -----------------------------------------------------

(define-public (set-no-pyth-slippage-bps (bps uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= bps MAX_NO_PYTH_SLIPPAGE_BPS) ERR_OUT_OF_RANGE)
    (var-set no-pyth-slippage-bps bps)
    (print {
      notification: "set-no-pyth-slippage-bps",
      payload: { value: bps },
    })
    (ok true)
  )
)

(define-public (set-pyth-fee-budget (ustx uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= ustx MAX_PYTH_FEE_BUDGET) ERR_OUT_OF_RANGE)
    (var-set pyth-fee-budget ustx)
    (print {
      notification: "set-pyth-fee-budget",
      payload: { value: ustx },
    })
    (ok true)
  )
)

(define-public (set-maker-spread-bps (bps uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= bps MAX_MAKER_SPREAD_BPS) ERR_OUT_OF_RANGE)
    (var-set maker-spread-bps bps)
    (print {
      notification: "set-maker-spread-bps",
      payload: { value: bps },
    })
    (ok true)
  )
)

(define-public (set-window-blocks (blocks uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= blocks MAX_WINDOW_BLOCKS) ERR_OUT_OF_RANGE)
    (ok (var-set window-blocks blocks))
  )
)

(define-public (set-leeway-bps (bps uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= bps MAX_LEEWAY_BPS) ERR_OUT_OF_RANGE)
    (ok (var-set leeway-bps bps))
  )
)

(define-public (set-slippage-bps (bps uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= bps MAX_SLIPPAGE_BPS) ERR_OUT_OF_RANGE)
    (ok (var-set slippage-bps bps))
  )
)

(define-public (set-max-chunk-sats (sats uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (and (> sats u0) (<= sats MAX_CHUNK_SATS)) ERR_OUT_OF_RANGE)
    (ok (var-set max-chunk-sats sats))
  )
)

(define-public (set-dia-band-bps (bps uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= bps MAX_DIA_BAND_BPS) ERR_OUT_OF_RANGE)
    (ok (var-set dia-band-bps bps))
  )
)

(define-public (set-router-cooldown (blocks uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (<= blocks MAX_COOLDOWN_BLOCKS) ERR_OUT_OF_RANGE)
    (ok (var-set router-cooldown-blocks blocks))
  )
)

;; Governance escape hatch: a proposal returns the vault's entire unswapped
;; sBTC balance to the rewards treasury. A resting Jing deposit is reclaimed
;; first with dao-reclaim below (any phase for the DAO, deposit phase for the
;; market), then recalled here.
(define-public (dao-recall-sbtc)
  (let ((balance (unwrap-panic (contract-call? SBTC_TOKEN get-balance current-contract))))
    (try! (is-dao-or-extension))
    (asserts! (> balance u0) ERR_NO_FUNDS)
    (try! (as-contract? ((with-ft SBTC_TOKEN ASSET_SBTC balance))
      (try! (contract-call? SBTC_TOKEN transfer balance current-contract
        REWARDS_TREASURY none
      ))
    ))
    (close-if-empty)
    (ok (print {
      notification: "dao-recall-sbtc",
      payload: { amount: balance },
    }))
  )
)

(define-public (dao-reclaim (update (optional (buff 8192))))
  (begin
    (try! (is-dao-or-extension))
    (reclaim-core)
  )
)

;; --- funding (the pipe from the rewards treasury) ---------------------------

;; Pull the rewards treasury's whole sBTC balance in; anyone, no arguments.
;; Needs the vault enabled as an extension and sBTC allowed by the treasury
;; (both set by the activation proposal).
(define-public (fund-from-treasury)
  (let (
      (amount (unwrap! (contract-call? SBTC_TOKEN get-balance REWARDS_TREASURY)
        ERR_NO_BUDGET
      ))
      ;; read before the pull: a 1-sat fund cannot re-arm an elapsed window
      ;; holding real leftovers, and a real batch never joins a window a dust
      ;; seed opened (bounty mw4761 H2)
      (can-open-window (or
        (is-empty)
        (is-none (var-get batch-start))
        (restarts-window amount)
      ))
    )
    (asserts! (> amount u0) ERR_NO_BUDGET)
    (try! (contract-call? REWARDS_TREASURY withdraw-ft
      'SM3VDXK3WZZSA84XXFKAFAF15NNZX32CTSG82JFQ4.sbtc-token amount
      current-contract
    ))
    (and can-open-window (open-window))
    (ok (print {
      notification: "fund-from-treasury",
      payload: {
        amount: amount,
        opened: can-open-window,
        batch-start: (var-get batch-start),
      },
    }))
  )
)

;; The batch is over (the vault is empty) but its clock still shows, which
;; happens when the book sold it out with no exit call here: anyone clears
;; it so the next sats open a fresh window.
;; what this vault has on the market: live + parked + pending escrow
(define-private (market-total)
  (let ((cycle (contract-call? JING_MARKET get-current-cycle)))
    (+ (contract-call? JING_MARKET get-token-x-deposit cycle current-contract)
      (contract-call? JING_MARKET get-token-x-parked current-contract)
      (default-to u0
        (get amount
          (contract-call? JING_MARKET get-token-x-pending-deposit
            current-contract
          ))
      ))
  )
)

;; fund-from-treasury's last two cases, reading wallet + market once and only
;; when one of them can apply: an elapsed window holding only dust, or a new
;; amount of at least MIN_RESTART_SATS and at least what is held
(define-private (restarts-window (amount uint))
  (let (
      (elapsed (window-elapsed))
      (big (>= amount MIN_RESTART_SATS))
    )
    (and
      (or elapsed big)
      (let ((held (+ (sbtc-balance) (market-total))))
        (or
          (and elapsed (<= held ROUTER_SLACK_SATS))
          (and big (>= amount held))
        )
      )
    )
  )
)

;; dust on the market (a 1-sat jing-place after the sell-out) would keep
;; is-empty false until the window ends: when wallet + market is at most
;; ROUTER_SLACK_SATS, cancel it home first (no oracle), so the batch closes now
(define-public (close-batch)
  (let ((on-market (market-total)))
    (and
      (> on-market u0)
      (<= (+ on-market (sbtc-balance)) ROUTER_SLACK_SATS)
      (is-ok (reclaim-core))
    )
    (asserts! (is-empty) ERR_SOME_FUNDS)
    (asserts! (is-some (var-get batch-start)) ERR_NO_CLOCK)
    (var-set batch-start none)
    (ok (print {
      notification: "close-batch",
      payload: { burn-height: burn-block-height },
    }))
  )
)

;; --- exits (destinations hard-wired) ---------------------------------------

;; Flush the vault's STX balance to the ccd015 book, less pyth-fee-budget
;; uSTX kept back so a caller cannot sweep the Lazer fee float before a sale.
;; Permissionless: no pricing, no amount, no destination.
(define-public (fuel-fair-book)
  (let (
      (balance (stx-get-balance current-contract))
      (reserve (var-get pyth-fee-budget))
      (amount (if (> balance reserve)
        (- balance reserve)
        u0
      ))
    )
    (asserts! (> amount u0) ERR_NO_FUNDS)
    (try! (as-contract? ((with-stx amount))
      (try! (stx-transfer? amount current-contract STX_FAIR_BOOK))
    ))
    ;; the book keeps this STX uncrossable for CROSS_DELAY (3 days)
    (try! (contract-call? .ccd015-redemption-book-mia-stx note-fuel amount))
    ;; a batch the book sold out has no exit call here: its proceeds do
    (close-if-empty)
    (ok (print {
      notification: "fuel-fair-book",
      payload: {
        amount: amount,
        book: STX_FAIR_BOOK,
      },
    }))
  )
)

;; --- patience phase: Jing maker-first (window open) -------------------------

;; Rest the whole sBTC balance on the Jing book as a peg (mid + spread), off
;; while the mid is under mid * (1 - leeway) taken now. With bids resting the
;; market escrows it until anyone settles it with a later update (a crossing
;; peg is refunded); jing-reclaim returns escrow too. Merges into a resting or
;; parked position and refreshes the floor.
(define-public (jing-place (update (buff 8192)))
  (let (
      (floor (ask-of (try! (vault-mid update (var-get pyth-fee-budget)))))
      ;; the whole balance, always: a caller chooses nothing but WHEN
      (amount (sbtc-balance))
    )
    (asserts! (window-open) ERR_WINDOW_CLOSED)
    (try! (check-amount amount amount))
    (try! (as-contract? ((with-ft SBTC_TOKEN ASSET_SBTC amount))
      (try! (contract-call? JING_MARKET deposit-token-x amount floor
        (some (var-get maker-spread-bps)) SBTC_TOKEN ASSET_SBTC
      ))
    ))
    (ok (print {
      notification: "jing-place",
      payload: {
        amount: amount,
        floor: floor,
      },
    }))
  )
)

;; DAO only. Move the peg's floor to a fresh mid: mid * (1 - leeway) while
;; the window is open, mid * (1 - slippage) after. For a mid that fell under
;; the floor; the peg itself follows the mid. Live or parked positions only.
(define-public (jing-refloor (update (buff 8192)))
  (let (
      (floor (phase-limit (try! (vault-mid update (var-get pyth-fee-budget)))))
      (cycle (contract-call? JING_MARKET get-current-cycle))
      (resting (+ (contract-call? JING_MARKET get-token-x-deposit cycle current-contract)
        (contract-call? JING_MARKET get-token-x-parked current-contract)
      ))
    )
    (try! (is-dao-or-extension))
    (asserts! (> resting u0) ERR_NOTHING_RESTING)
    (try! (as-contract? ()
      (try! (contract-call? JING_MARKET set-token-x-limit floor
        (some (var-get maker-spread-bps))
      ))
    ))
    (ok (print {
      notification: "jing-refloor",
      payload: {
        resting: resting,
        floor: floor,
      },
    }))
  )
)

;; DAO only, window elapsed. Take against the Jing book, fill-or-kill, at
;; mid * (1 - slippage); no chunk cap (the book settles at the oracle mid).
;; The market refuses a taker with a resting position (u1018): reclaim first.
(define-public (jing-take
    (requested uint)
    (update (buff 8192))
  )
  (let (
      (balance (sbtc-balance))
      (amount (sweep-amount requested balance))
      (budget (var-get pyth-fee-budget))
      (limit (floor-of (try! (vault-mid update budget))))
    )
    (try! (is-dao-or-extension))
    (asserts! (window-elapsed) ERR_WINDOW_OPEN)
    (try! (check-amount amount balance))
    (let ((result (try! (as-contract? ((with-ft SBTC_TOKEN ASSET_SBTC amount) (with-stx budget))
        (try! (contract-call? JING_MARKET swap amount limit update SBTC_TOKEN
          ASSET_SBTC WSTX_TOKEN ASSET_WSTX true
        ))
      ))))
      (close-if-empty)
      (ok (print {
        notification: "jing-take",
        payload: {
          amount: amount,
          limit-price: limit,
          out: (get token-y-received result),
        },
      }))
    )
  )
)

;; --- liquidation phase: reclaim + any venue at the floor (window elapsed) ----

;; Bring the sBTC on the market (pending, resting, parked) home. Anyone once
;; the window elapsed; the DAO any time via dao-reclaim. `update` is unused
;; (cancel needs no oracle) and kept for callers.
(define-public (jing-reclaim (update (optional (buff 8192))))
  (begin
    (asserts! (window-elapsed) ERR_WINDOW_OPEN)
    (reclaim-core)
  )
)

;; Sell one chunk through the smart router at the floor; every venue leg
;; clears inside `limit` and what none takes comes back as `unsold`.
(define-public (router-swap (update (buff 8192)))
  (let (
      ;; permissionless: always the whole balance or one full chunk, never a
      ;; caller-chosen sliver that burns the shared cooldown
      (balance (sbtc-balance))
      (amount (chunk-amount balance))
      (budget (var-get pyth-fee-budget))
      (mid (try! (vault-mid update budget)))
      (limit (floor-of mid))
      (mins (contract-call? JING_MARKET get-min-deposits))
    )
    (asserts! (window-elapsed) ERR_WINDOW_OPEN)
    (asserts!
      (<= (contract-call? JING_MARKET get-taker-rebate-bps-for update)
        JING_BASE_REBATE_BPS
      )
      ERR_STALE_UPDATE
    )
    (try! (check-amount amount balance))
    (try! (cooldown-tick))
    (let ((result (try! (as-contract?
        ;; the market refunds the unfilled rest (under min-x), the rebate on it (at
        ;; most 0.7% of min-x) and rebate rounding dust (at most 51 sats), and the
        ;; router re-sells them: 2 x min-x covers it while min-x >= 52 (it is 1000)
        (
          (with-ft SBTC_TOKEN ASSET_SBTC (+ amount (* u2 (get min-token-x mins))))
          (with-stx budget)
        )
        (try! (contract-call? JING_ROUTER smart-swap-sbtc-for-stx amount limit
          (some update) mid u0
        ))
      ))))
      ;; sell what fits inside the floor, keep the rest: every router leg
      ;; already enforces the limit, so the floor is checked on what sold
      (let ((sold (- amount (get unsold result))))
        (asserts! (> sold ROUTER_SLACK_SATS) ERR_BELOW_FLOOR)
        (asserts!
          (>= (get out result) (floor-out (- sold ROUTER_SLACK_SATS) limit))
          ERR_BELOW_FLOOR
        )
      )
      (close-if-empty)
      (ok (print {
        notification: "router-swap",
        payload: {
          amount: amount,
          limit-price: limit,
          mid: mid,
          out: (get out result),
          unsold: (get unsold result),
        },
      }))
    )
  )
)

;; Zest leg of a split (pool u3, x = sBTC): the caller passes the ticks; the
;; route price is Zest's no-cap saturation, the floor is amm-mins.zest
;; (scaled by the router to the fill). zest u0 with no ticks skips the leg.
(define-private (zest-route (ticks (list 32 int)))
  {
    ticks: ticks,
    price: u295147905179352825856000000000000000000,
  }
)

;; DAO only. The same sale with a caller-chosen split (jing u0 while a
;; position rests). Each leg's min comes from the oracle (VELAR_SLIPPAGE_BPS
;; for velar), so a bad split reverts instead of filling under its floor.
;; Same chunk cap and cooldown as router-swap.
(define-public (router-swap-split
    (amount uint)
    (jing uint)
    (zest uint)
    (zest-ticks (list 32 int))
    (dlmm uint)
    (xyk uint)
    (velar uint)
    (update (buff 8192))
    (fallback (optional uint))
  )
  ;; the guards come first, so no leg exceeds the chunk cap when the minimums
  ;; multiply it by the price (Rendezvous). Legs summing past the largest uint
  ;; abort the call.
  (begin
    (try! (is-dao-or-extension))
    (asserts! (is-eq amount (+ jing zest dlmm xyk velar)) ERR_SPLIT_MISMATCH)
    (asserts! (window-elapsed) ERR_WINDOW_OPEN)
    (asserts! (<= amount (var-get max-chunk-sats)) ERR_CHUNK_TOO_BIG)
    (try! (check-amount amount (sbtc-balance)))
    (try! (cooldown-tick))
    (let (
        (budget (var-get pyth-fee-budget))
        (mid (try! (vault-mid update budget)))
        (limit (floor-of mid))
        (velar-limit (/ (* mid (- BPS_PRECISION VELAR_SLIPPAGE_BPS)) BPS_PRECISION))
        (mins {
          zest: (floor-out zest limit),
          dlmm: (floor-out dlmm limit),
          xyk: (floor-out xyk limit),
          velar: (floor-out velar velar-limit),
        })
        (market-mins (contract-call? JING_MARKET get-min-deposits))
      )
      (let ((result (try! (as-contract?
          ;; with a fallback the router re-sells the market's refund (unfilled
          ;; rest < min-x, plus at most 0.7% of min-x and 51 sats of rebate),
          ;; pulled from the vault again: 2 x min-x covers it (bounty mwofjt42 #27)
          ((with-ft SBTC_TOKEN ASSET_SBTC
            (+ amount (* u2 (get min-token-x market-mins)))
          ) (with-stx budget))
          (try! (contract-call? JING_ROUTER swap-sbtc-for-stx amount jing limit
            (some update) fallback {
            zest: zest,
            dlmm: dlmm,
            xyk: xyk,
            velar: velar,
          }
            mins
            (+ (floor-out (+ dlmm xyk) limit) (floor-out velar velar-limit))
            (zest-route zest-ticks)
          ))
        ))))
        ;; the Jing and Zest legs may fill in part: the rest re-sells on `fallback`
        ;; or, with none, stays unsold; the floor is checked on what sold
        ;; (bounty mwofjt42). A split that sold nothing fails, so it doesn't use
        ;; up the router cooldown (bounty mwofjt42 #32, Rare Jett F-2).
        (asserts! (> (- amount (get unsold result)) u0) ERR_NOTHING_SOLD)
        (asserts!
          (>= (get out result)
            (+ (floor-out (- (+ jing zest dlmm xyk) (get unsold result)) limit)
              (floor-out velar velar-limit)
            ))
          ERR_BELOW_FLOOR
        )
        (close-if-empty)
        (ok (print {
          notification: "router-swap-split",
          payload: {
            amount: amount,
            jing: jing,
            zest: zest,
            dlmm: dlmm,
            xyk: xyk,
            velar: velar,
            limit-price: limit,
            velar-limit: velar-limit,
            mid: mid,
            out: (get out result),
            unsold: (get unsold result),
          },
        }))
      )
    )
  )
)

;; Emergency AMM-only liquidation. No Jing allocation or Pyth argument.
(define-public (router-swap-split-dia
    (amount uint)
    (zest uint)
    (zest-ticks (list 32 int))
    (dlmm uint)
    (xyk uint)
    (velar uint)
    (fallback (optional uint))
  )
  (begin
    (try! (is-dao-or-extension))
    (asserts! (is-eq amount (+ zest dlmm xyk velar)) ERR_SPLIT_MISMATCH)
    (asserts! (window-elapsed) ERR_WINDOW_OPEN)
    (asserts! (<= amount (var-get max-chunk-sats)) ERR_CHUNK_TOO_BIG)
    (try! (check-amount amount (sbtc-balance)))
    (try! (cooldown-tick))
    (let ((price (try! (get-no-pyth-price))))
      (let (
          (limit (get limit price))
          (mins {
            zest: (floor-out zest limit),
            dlmm: (floor-out dlmm limit),
            xyk: (floor-out xyk limit),
            velar: (floor-out velar limit),
          })
        )
        (let ((result (try! (as-contract? ((with-ft SBTC_TOKEN ASSET_SBTC amount))
            (try! (contract-call? JING_ROUTER swap-sbtc-for-stx amount u0 limit none
              fallback {
              zest: zest,
              dlmm: dlmm,
              xyk: xyk,
              velar: velar,
            }
              mins (floor-out (- amount zest) limit) (zest-route zest-ticks)
            ))
          ))))
          ;; a partial Zest fill re-sells on `fallback` or stays unsold: floor on what sold
          (asserts! (> (- amount (get unsold result)) u0) ERR_NOTHING_SOLD)
          (asserts!
            (>= (get out result) (floor-out (- amount (get unsold result)) limit))
            ERR_BELOW_FLOOR
          )
          (close-if-empty)
          (ok (print {
            notification: "router-swap-split-dia",
            payload: {
              amount: amount,
              zest: zest,
              dlmm: dlmm,
              xyk: xyk,
              velar: velar,
              mid: (get mid price),
              limit-price: limit,
              price-source: (get source price),
              dia-error: (get dia-error price),
              out: (get out result),
              unsold: (get unsold result),
            },
          }))
        )
      )
    )
  )
)

;; READ ONLY FUNCTIONS

(define-read-only (get-config)
  {
    window-blocks: (var-get window-blocks),
    leeway-bps: (var-get leeway-bps),
    slippage-bps: (var-get slippage-bps),
    no-pyth-slippage-bps: (var-get no-pyth-slippage-bps),
    pyth-fee-budget: (var-get pyth-fee-budget),
    maker-spread-bps: (var-get maker-spread-bps),
    dia-band-bps: (var-get dia-band-bps),
    max-chunk-sats: (var-get max-chunk-sats),
    router-cooldown-blocks: (var-get router-cooldown-blocks),
    last-router-swap: (var-get last-router-swap),
    jing-market: JING_MARKET,
    jing-router: JING_ROUTER,
    stx-destination: STX_FAIR_BOOK,
  }
)

(define-read-only (get-clock)
  (let ((start (var-get batch-start)))
    {
      batch-start: start,
      window-ends: (match start
        s (some (+ s (var-get window-blocks)))
        none
      ),
      window-open: (window-open),
      window-elapsed: (window-elapsed),
      burn-height: burn-block-height,
    }
  )
)

;; Read-only paths name the market and the token LITERALLY: to the read-only
;; checker a contract-call? through a define-constant alias is a dynamic
;; dispatch and the function is rejected as writing.
(define-read-only (get-status)
  (let ((cycle (contract-call?
      'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
      get-current-cycle
    )))
    {
      sbtc-balance: (sbtc-balance),
      stx-balance: (stx-get-balance current-contract),
      jing-resting: (contract-call?
        'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
        get-token-x-deposit cycle current-contract
      ),
      jing-parked: (contract-call?
        'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
        get-token-x-parked current-contract
      ),
      jing-escrowed: (default-to u0
        (get amount
          (contract-call?
            'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
            get-token-x-pending-deposit current-contract
          ))
      ),
      empty: (is-empty),
      ;; sBTC still sitting in the rewards treasury, claimable via fund-from-treasury
      pending-treasury-sats: (unwrap-panic (contract-call? 'SM3VDXK3WZZSA84XXFKAFAF15NNZX32CTSG82JFQ4.sbtc-token
        get-balance REWARDS_TREASURY
      )),
    }
  )
)

;; Nothing to sell and nothing resting: the next funding opens a new batch.
(define-read-only (is-empty)
  ;; the wallet first: with sBTC left, no market call is needed
  (and
    (<= (sbtc-balance) ROUTER_SLACK_SATS)
    (let ((cycle (contract-call?
        'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
        get-current-cycle
      )))
      (and
        (is-eq
          (contract-call?
            'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
            get-token-x-deposit cycle current-contract
          )
          u0
        )
        (is-eq
          (contract-call?
            'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
            get-token-x-parked current-contract
          )
          u0
        )
        (is-none (contract-call?
          'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.markets-sbtc-stx-jing-v6-5
          get-token-x-pending-deposit current-contract
        ))
      )
    )
  )
)

;; One DIA key, staleness-checked (lifted from ccd015). Literal principal:
;; a contract-call? through a constant is not resolvable in a read-only.
;; DIA supplies the emergency mid. On any DIA response error, use the
;; deployed RFQ's native lower band edge; never substitute a zero price.
(define-read-only (get-no-pyth-price)
  (match (get-dia-price)
    mid (let ((limit (/ (* mid (- BPS_PRECISION (var-get no-pyth-slippage-bps))) BPS_PRECISION)))
      (asserts! (> limit u0) ERR_INVALID_PRICE)
      (ok {
        mid: mid,
        limit: limit,
        source: "dia",
        dia-error: none,
      })
    )
    dia-error (let (
        (mid (try! (contract-call?
          'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.rfq-sbtc-stx-jing-v2-3
          get-native-price
        )))
        (limit (/ mid u2))
      )
      (asserts! (> limit u0) ERR_INVALID_PRICE)
      (ok {
        mid: mid,
        limit: limit,
        source: "native",
        dia-error: (some dia-error),
      })
    )
  )
)

(define-read-only (get-dia-value (key (string-ascii 32)))
  (let (
      (res (unwrap!
        (contract-call? 'SP1G48FZ4Y7JY8G2Z0N51QTCYGBQ6F4J43J77BQC0.dia-oracle
          get-value key
        )
        ERR_ORACLE_DIA
      ))
      ;; "now" = the previous block's timestamp (the current block has none yet)
      (last-time (unwrap! (get-stacks-block-info? time (- stacks-block-height u1))
        ERR_NO_BLOCK_TIME
      ))
      (ts (/ (get timestamp res) u1000))
      (v (get value res))
    )
    (asserts! (> v u0) ERR_INVALID_PRICE)
    (asserts! (>= (+ ts MAX_DIA_AGE) last-time) ERR_ORACLE_STALE)
    (ok v)
  )
)

;; DIA's STX/BTC rate in the market's unit (uSTX per sat * 1e10):
;; BTC_USD * 1e8 / STX_USD, the 8-decimal scales cancel (see ccd015).
(define-read-only (get-dia-price)
  (let (
      (stx-usd (try! (get-dia-value "STX/USD")))
      (btc-usd (try! (get-dia-value "BTC/USD")))
      (price (/ (* btc-usd PRICE_PRECISION) stx-usd))
    )
    (asserts! (> price u0) ERR_INVALID_PRICE)
    (ok price)
  )
)

(define-read-only (window-open)
  (match (var-get batch-start)
    s (< burn-block-height (+ s (var-get window-blocks)))
    false
  )
)

(define-read-only (window-elapsed)
  (match (var-get batch-start)
    s (>= burn-block-height (+ s (var-get window-blocks)))
    false
  )
)

;; PRIVATE FUNCTIONS

;; What jing-take sells: the whole balance once it fits in one chunk (a
;; donated sat cannot leave a remainder that holds the batch open), else
;; the requested amount.
(define-private (sweep-amount
    (amount uint)
    (balance uint)
  )
  (if (<= balance (var-get max-chunk-sats))
    balance
    amount
  )
)

;; what a permissionless router-swap sells: the whole balance, or one full
;; chunk when the balance is bigger
(define-private (chunk-amount (balance uint))
  (let ((chunk (var-get max-chunk-sats)))
    (if (<= balance chunk)
      balance
      chunk
    )
  )
)

;; Sweep a retired vault. Once the DAO has moved to a new vault, this one keeps
;; its dust (<= ROUTER_SLACK_SATS sBTC) and the Pyth fee reserve (STX), and
;; nothing else can move them. The DAO sends both back to REWARDS_TREASURY.
(define-public (sweep)
  (let (
      (sbtc (sbtc-balance))
      (stx (stx-get-balance current-contract))
    )
    ;; the DAO only; it retires a vault by replacing the extension, so the
    ;; DAO decides when this one is no longer used
    (try! (is-dao-or-extension))
    (and
      (> sbtc u0)
      (try! (as-contract? ((with-ft SBTC_TOKEN ASSET_SBTC sbtc))
        (try! (contract-call? SBTC_TOKEN transfer sbtc current-contract
          REWARDS_TREASURY none
        ))
      ))
    )
    (and
      (> stx u0)
      (try! (as-contract? ((with-stx stx))
        (try! (stx-transfer? stx current-contract REWARDS_TREASURY))
      ))
    )
    (ok (print {
      notification: "sweep",
      payload: {
        recipient: REWARDS_TREASURY,
        sbtc: sbtc,
        stx: stx,
      },
    }))
  )
)

(define-private (sbtc-balance)
  (unwrap-panic (contract-call? 'SM3VDXK3WZZSA84XXFKAFAF15NNZX32CTSG82JFQ4.sbtc-token
    get-balance current-contract
  ))
)

;; A batch opens now. Callers check the vault was empty first.
(define-private (open-window)
  (var-set batch-start (some burn-block-height))
)

;; After an exit: an empty vault has no batch on the clock.
(define-private (close-if-empty)
  (and (is-empty) (var-set batch-start none))
)

;; The market's verified Lazer mid, within the DIA band. Called only through
;; vault-mid, so the vault pays the verify fee (bounty mv7dfb, Super Orb).
(define-private (current-mid (update (buff 8192)))
  (let (
      (mid (try! (contract-call? JING_MARKET refresh-mid update)))
      (band (var-get dia-band-bps))
    )
    (asserts! (> mid u0) ERR_INVALID_PRICE)
    (if (> band u0)
      (let ((dia (try! (get-dia-price))))
        (asserts! (>= (* mid BPS_PRECISION) (* dia (- BPS_PRECISION band)))
          ERR_ORACLE_DIVERGED
        )
        (asserts! (<= (* mid BPS_PRECISION) (* dia (+ BPS_PRECISION band)))
          ERR_ORACLE_DIVERGED
        )
        (ok mid)
      )
      (ok mid)
    )
  )
)

;; current-mid as the vault, allowed `budget` uSTX of verify fee (more fails
;; with err u0, the with-stx index).
(define-private (vault-mid
    (update (buff 8192))
    (budget uint)
  )
  (as-contract? ((with-stx budget)) (try! (current-mid update)))
)

(define-private (ask-of (mid uint))
  (/ (* mid (- BPS_PRECISION (var-get leeway-bps))) BPS_PRECISION)
)

(define-private (floor-of (mid uint))
  (/ (* mid (- BPS_PRECISION (var-get slippage-bps))) BPS_PRECISION)
)

(define-private (phase-limit (mid uint))
  (if (window-open)
    (ask-of mid)
    (floor-of mid)
  )
)

;; STX floor for `amount` sats at `limit`: uSTX = sats * price / (1e8 * 100)
(define-private (floor-out
    (amount uint)
    (limit uint)
  )
  (/ (* amount limit) (* PRICE_PRECISION DECIMAL_FACTOR))
)

;; one router sale per cooldown; stamps the height on the way through
(define-private (cooldown-tick)
  (begin
    (asserts!
      (>= burn-block-height
        (+ (var-get last-router-swap) (var-get router-cooldown-blocks))
      )
      ERR_COOLDOWN
    )
    (ok (var-set last-router-swap burn-block-height))
  )
)

(define-private (check-amount
    (amount uint)
    (balance uint)
  )
  (begin
    (asserts! (> amount u0) ERR_NO_FUNDS)
    (asserts! (<= amount balance) ERR_NO_FUNDS)
    (ok true)
  )
)

(define-private (reclaim-core)
  (let (
      (cycle (contract-call? JING_MARKET get-current-cycle))
      (resting (contract-call? JING_MARKET get-token-x-deposit cycle current-contract))
      (parked (contract-call? JING_MARKET get-token-x-parked current-contract))
      (escrowed (default-to u0
        (get amount
          (contract-call? JING_MARKET get-token-x-pending-deposit
            current-contract
          ))
      ))
    )
    ;; Cancel returns pending escrow + resting + parked in one call, with no
    ;; oracle and no pause check, so a reclaim never waits on a settle.
    (if (or
        (> escrowed u0)
        (> resting u0)
        (> parked u0)
      )
      (let ((refunded (try! (as-contract? ()
          (try! (contract-call? JING_MARKET cancel-token-x-deposit SBTC_TOKEN
            ASSET_SBTC
          ))
        ))))
        (ok (print {
          notification: "jing-reclaim",
          payload: { amount: refunded },
        }))
      )
      (ok (print {
        notification: "jing-reclaim",
        payload: { amount: u0 },
      }))
    )
  )
)
