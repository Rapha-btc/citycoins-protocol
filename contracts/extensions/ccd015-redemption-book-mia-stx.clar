;; Title: CCD015 - MiamiCoin Redemption Book, STX-denominated (MIA)
;; Version: 1.0.0
;; Summary: STX from the ccd016 vault buys MIA sell offers at or below par,
;; cheapest first; the MIA bought is burned.
;;
;; Forked from SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.mia-fair-faktory-v2
;; (sorted offer book, insertion sort, frontier partial fill), with three
;; changes:
;;   1. The contract is the only buyer: cross-book (anyone, no arguments)
;;      spends only the STX it holds, pushed in by the vault.
;;   2. MIA is burned, not delivered: no settler leg, no surplus accounting.
;;   3. Par is the DAO's formula-locked snapshot (update-par): a proposal
;;      decides when par moves, never what to. Asks are in uSTX, so the par
;;      check is a direct comparison, with no oracle.
;;
;; Offers must be at or below par at placement and at cross time. A fill
;; burns MIA worth par * amount of claim on the treasury T but pays only the
;; ask from converted yield, so T stays and supply S shrinks:
;;   par_before = T / S, par_after = T / (S - burned)

;; TRAITS

;; Every principal is a fully qualified mainnet address: the file deploys as
;; written, from any address.

(impl-trait 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.extension-trait.extension-trait)

;; CONSTANTS

;; error codes
(define-constant ERR_UNAUTHORIZED (err u15000))
(define-constant ERR_INVALID_OFFER (err u15001))
(define-constant ERR_OFFER_NOT_FOUND (err u15002))
(define-constant ERR_BOOK_FULL (err u15003))
(define-constant ERR_HAS_OFFER (err u15004))
(define-constant ERR_BELOW_MIN_DEPOSIT (err u15005))
(define-constant ERR_NO_FILL (err u15006))
(define-constant ERR_PAUSED (err u15007))
(define-constant ERR_ABOVE_PAR (err u15008))
(define-constant ERR_NO_BUDGET (err u15010))
(define-constant ERR_PAR_NOT_SET (err u15011))
(define-constant ERR_PAR_CALCULATION (err u15012))
(define-constant ERR_CROSS_COOLDOWN (err u15013))
(define-constant CROSS_COOLDOWN u2)
(define-constant ERR_EVICTOR_LOCKED (err u15015)) ;; an offer that evicted another cannot cancel or raise its price for MIN_OFFER_AGE + CROSS_COOLDOWN
(define-constant CROSS_DELAY u432) ;; 3 days of burn blocks a vault fuel waits before it can be crossed
(define-constant MIN_OFFER_AGE u2)
(define-constant RUNG_MIN_DEPOSIT u10000000000)
(define-map RUNGS principal bool)
(map-set RUNGS .mia-rung-250-v1 true)
(map-set RUNGS .mia-rung-500-v1 true)
(map-set RUNGS .mia-rung-750-v1 true)
(map-set RUNGS .mia-rung-1000-v1 true)
(map-set RUNGS .mia-rung-1500-v1 true)
(map-set RUNGS .mia-rung-2000-v1 true)
(map-set RUNGS .mia-rung-2500-v1 true)
(map-set RUNGS .mia-rung-3000-v1 true)
(map-set RUNGS .mia-rung-3500-v1 true)
(map-set RUNGS .mia-rung-3750-v1 true)

(define-constant MICRO_CITYCOINS (pow u10 u6)) ;; MIA v2 carries 6 decimals
(define-constant ONE_MILLION_MIA (* u1000000 MICRO_CITYCOINS))
(define-constant MAX_OPEN_OFFERS u40)
(define-constant MAX_ASK u1000000000000000)
;; per-offer ceiling (change-offer too): no seller soaks the budget every round
(define-constant MAX_PER_TRANSACTION (* u10000000 MICRO_CITYCOINS)) ;; 10M MIA

;; Offers, burns and transfers are MIA v2 only; v1 counts only in par's supply
;; (combined v1 + v2, as ratified for ccd013).
(define-constant MIA_TOKEN_V2 'SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2)

;; STX backing the par formula counts, alongside the pox5 stake
(define-constant MINING_TREASURY 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.ccd002-treasury-mia-mining-v3)
;; the pox5 staking contract CCIP-027 moved the mining treasury into
(define-constant POX5_STAKING 'SPN4Y5QPGQA8882ZXW90ADC2DHYXMSTN8VAR8C3X.ccd014-pox5-staking-mia)
;; where dao-recall-stx returns the unspent STX budget: it is converted yield,
;; so it goes back to the rewards side, not into par's backing
(define-constant REWARDS_TREASURY 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.ccd002-treasury-mia-rewards-v3)

;; --- par -------------------------------------------------------------------
;; update-par (DAO) commits the formula: STX backing over combined v1 + v2
;; supply, scaled by PAR_SCALE. u0 until then: no offers, no crossing.
(define-constant PAR_SCALE (pow u10 u8))

;; DATA VARS

(define-data-var paused bool false)
(define-data-var min-deposit uint (* u100000 MICRO_CITYCOINS))

(define-data-var par-scaled uint u0)

(define-data-var offer-book (list 50 {
  owner: principal,
  amount: uint,
  ustx: uint,
}) (list))
(define-data-var target-owner principal 'SP000000000000000000002Q6VF78)

(define-data-var total-burned-mia uint u0)

;; Developer pay: the first 20M MIA the book buys are not burned but held for the
;; two developers, paid half each from DEV_VESTS_AT (~6 months after 2026-12-15).
;; The STX spent on exits is the same either way.
(define-constant DEV_RAPHA 'SP3PG1594FP1PS252REV00W2SB08VQ0PTZRJ872SG)
(define-constant DEV_FRIEDGER 'SP3ESHH5K4RDSN7Z0CE1X4S674FT85HZW7DAR1HT0)
(define-constant DEV_MIA_TOTAL u20000000000000) ;; 20M MIA
(define-constant DEV_VESTS_AT u1006600) ;; burn block, ~6 months after 980312
(define-constant ERR_DEV_LOCKED (err u15016))
(define-data-var dev-total uint u0) ;; MIA ever kept for the developers, capped at 20M
(define-data-var dev-held uint u0) ;; MIA kept and not paid yet
(define-data-var total-spent-ustx uint u0)
(define-data-var last-cross-burn uint u0)
;; STX the vault just fueled: not crossable until fuel-unlocks-at, so sellers
;; get CROSS_DELAY to see the budget and place offers before it is spent.
;; A fuel landing while a lock is open joins it (it never extends the lock),
;; so repeated small fuels cannot freeze the budget already unlocked.
(define-data-var fuel-locked uint u0)
(define-data-var fuel-unlocks-at uint u0)
(define-map offer-placed-at principal uint)
;; owners whose current offer evicted the worst offer of a full book
(define-map evictor principal bool)

;; PUBLIC FUNCTIONS

(define-read-only (is-rung (who principal))
  (default-to false (map-get? RUNGS who))
)

(define-read-only (min-deposit-for (who principal))
  (if (is-rung who)
    RUNG_MIN_DEPOSIT
    (var-get min-deposit)
  )
)

;; an evictor stays locked MIN_OFFER_AGE + CROSS_COOLDOWN (4 blocks): its offer
;; is fillable for at least one cross slot before it can be cancelled
(define-read-only (evictor-locked? (who principal))
  (and
    (default-to false (map-get? evictor who))
    (< burn-block-height
      (+ (default-to u0 (map-get? offer-placed-at who)) MIN_OFFER_AGE CROSS_COOLDOWN)
    )
  )
)

(define-read-only (fillable? (who principal))
  (or
    (is-rung who)
    (>= burn-block-height
      (+ (default-to u0 (map-get? offer-placed-at who)) MIN_OFFER_AGE)
    )
  )
)

(define-private (not-rung-offer (rec {
  owner: principal,
  amount: uint,
  ustx: uint,
}))
  (not (is-rung (get owner rec)))
)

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

(define-public (set-paused (pause bool))
  (begin
    (try! (is-dao-or-extension))
    (var-set paused pause)
    ;; sellers could not place offers while paused: unpausing restarts the
    ;; 3-day notice on the last fuel (bounty mxo4ye11 H)
    (and (not pause) (> (var-get fuel-locked) u0)
      (var-set fuel-unlocks-at (+ burn-block-height CROSS_DELAY))
    )
    (ok (print {
      notification: "set-paused",
      payload: { paused: pause },
    }))
  )
)

;; DAO exit for the unspent STX budget (bounty mw4761 H5): all of it back to
;; the rewards treasury it was converted from. Sending it to the mining
;; treasury would raise par with yield that was never backing.
(define-public (dao-recall-stx)
  (let ((balance (stx-get-balance current-contract)))
    (try! (is-dao-or-extension))
    (asserts! (> balance u0) ERR_NO_BUDGET)
    (var-set fuel-locked u0)
    (var-set fuel-unlocks-at u0)
    (try! (as-contract? ((with-stx balance))
      (try! (stx-transfer? balance current-contract REWARDS_TREASURY))
    ))
    (ok (print {
      notification: "dao-recall-stx",
      payload: {
        amount: balance,
        to: REWARDS_TREASURY,
      },
    }))
  )
)

(define-read-only (get-fuel-unlocks-at)
  (var-get fuel-unlocks-at)
)

(define-read-only (get-locked-fuel)
  (if (< burn-block-height (var-get fuel-unlocks-at))
    (var-get fuel-locked)
    u0
  )
)

;; the vault calls this right after it sends STX here (fuel-fair-book)
(define-public (note-fuel (amount uint))
  (begin
    (try! (is-dao-or-extension))
    ;; a fuel during an open lock joins it; it restarts the clock only if it is bigger
    ;; than what is already locked, so a dust lock cannot shorten a real fuel's notice
    ;; and dust cannot keep pushing the unlock back
    (if (< burn-block-height (var-get fuel-unlocks-at))
      (begin
        (if (> amount (var-get fuel-locked))
          (var-set fuel-unlocks-at (+ burn-block-height CROSS_DELAY))
          true
        )
        (var-set fuel-locked (+ (var-get fuel-locked) amount))
      )
      (begin
        (var-set fuel-locked amount)
        (var-set fuel-unlocks-at (+ burn-block-height CROSS_DELAY))
      )
    )
    (ok (print {
      notification: "note-fuel",
      payload: {
        amount: amount,
        locked: (var-get fuel-locked),
        unlocks-at: (var-get fuel-unlocks-at),
      },
    }))
  )
)

(define-public (set-min-deposit (amount uint))
  (begin
    (try! (is-dao-or-extension))
    (asserts! (> amount u0) ERR_INVALID_OFFER)
    (var-set min-deposit amount)
    (ok (print {
      notification: "set-min-deposit",
      payload: { min-deposit: amount },
    }))
  )
)

;; Commit the formula's current output as par (initialization and refresh).
(define-public (update-par)
  (let ((snapshot (unwrap! (calculate-par) ERR_PAR_CALCULATION)))
    (try! (is-dao-or-extension))
    (asserts! (> snapshot u0) ERR_PAR_CALCULATION)
    (var-set par-scaled snapshot)
    (ok (print {
      notification: "update-par",
      payload: {
        par-scaled: snapshot,
        treasury-ustx: (get-treasury-balance),
        supply: (get-mia-total-supply),
      },
    }))
  )
)

;; --- offer book (sellers) --------------------------------------------------

(define-public (place-offer
    (amount uint)
    (ask-ustx uint)
  )
  (let (
      (owner tx-sender)
      (nrec {
        owner: owner,
        amount: amount,
        ustx: ask-ustx,
      })
      (book (var-get offer-book))
    )
    (asserts! (not (var-get paused)) ERR_PAUSED)
    (asserts! (>= amount (min-deposit-for owner)) ERR_BELOW_MIN_DEPOSIT)
    (asserts! (<= amount MAX_PER_TRANSACTION) ERR_INVALID_OFFER)
    (asserts! (and (> ask-ustx u0) (<= ask-ustx MAX_ASK)) ERR_INVALID_OFFER)
    (asserts! (> (var-get par-scaled) u0) ERR_PAR_NOT_SET)
    (asserts! (at-or-below-par? amount ask-ustx) ERR_ABOVE_PAR)
    (var-set target-owner owner)
    (asserts! (is-eq (len (filter is-target-owner book)) u0) ERR_HAS_OFFER)
    (map-delete evictor owner)
    (try! (contract-call? MIA_TOKEN_V2 transfer amount owner current-contract none))
    (let (
        (open (filter not-rung-offer book))
        (base (if (and (not (is-rung owner)) (is-eq (len open) MAX_OPEN_OFFERS))
          (let ((worst (unwrap-panic (element-at? open (- (len open) u1)))))
            ;; a full book only accepts a strictly better price, evicting the worst
            (asserts!
              (< (* ask-ustx (get amount worst)) (* (get ustx worst) amount))
              ERR_BOOK_FULL
            )
            (try! (refund-rec worst))
            (map-set evictor owner true)
            (var-set target-owner (get owner worst))
            (filter not-target-owner book)
          )
          book
        ))
        (res (fold insert-step base {
          nrec: nrec,
          out: (list),
          placed: false,
        }))
      )
      (var-set offer-book
        (if (get placed res)
          (get out res)
          (push-rec (get out res) nrec)
        ))
    )
    (map-set offer-placed-at owner burn-block-height)
    (print {
      notification: "place-offer",
      payload: nrec,
    })
    (ok true)
  )
)

(define-public (change-offer
    (add-amount (optional uint))
    (new-ask-ustx uint)
  )
  (let (
      (owner tx-sender)
      (adding (default-to u0 add-amount))
      (book (var-get offer-book))
    )
    (asserts! (not (var-get paused)) ERR_PAUSED)
    (asserts! (and (> new-ask-ustx u0) (<= new-ask-ustx MAX_ASK))
      ERR_INVALID_OFFER
    )
    (var-set target-owner owner)
    (let (
        (mine (filter is-target-owner book))
        (cur (unwrap! (element-at? mine u0) ERR_OFFER_NOT_FOUND))
        (namount (+ (get amount cur) adding))
        (nrec {
          owner: owner,
          amount: namount,
          ustx: new-ask-ustx,
        })
        (rest (filter not-target-owner book))
      )
      ;; a partial fill can leave an offer under min-deposit: it may still
      ;; reprice; the minimum applies only when MIA is added (bounty mw4761 H4)
      (asserts! (or (is-eq adding u0) (>= namount (min-deposit-for owner)))
        ERR_BELOW_MIN_DEPOSIT
      )
      (asserts! (<= namount MAX_PER_TRANSACTION) ERR_INVALID_OFFER)
      (asserts! (at-or-below-par? namount new-ask-ustx) ERR_ABOVE_PAR)
      ;; an evictor cannot raise its price per MIA inside the age window (bounty mxjgk5iw, mxjk3qo3)
      (asserts!
        (or
          (not (evictor-locked? owner))
          (<= (* new-ask-ustx (get amount cur)) (* (get ustx cur) namount))
        )
        ERR_EVICTOR_LOCKED
      )
      (and
        (> adding u0)
        (try! (contract-call? MIA_TOKEN_V2 transfer adding owner current-contract none))
      )
      (let ((res (fold insert-step rest {
          nrec: nrec,
          out: (list),
          placed: false,
        })))
        (var-set offer-book
          (if (get placed res)
            (get out res)
            (push-rec (get out res) nrec)
          ))
      )
      ;; the age restarts only when MIA is added or the price per MIA goes up:
      ;; a lower or same price keeps it, so it never re-arms an evictor lock (bounty mxo4ye11 B)
      (and
        (or
          (> adding u0)
          (> (* new-ask-ustx (get amount cur)) (* (get ustx cur) namount))
        )
        (map-set offer-placed-at owner burn-block-height)
      )
      (print {
        notification: "change-offer",
        payload: nrec,
      })
      (ok true)
    )
  )
)

(define-public (cancel-offer)
  (let ((book (var-get offer-book)))
    (var-set target-owner tx-sender)
    (let ((mine (filter is-target-owner book)))
      (asserts! (> (len mine) u0) ERR_OFFER_NOT_FOUND)
      ;; an evictor cannot undo its eviction inside the age window (bounty mxjgk5iw, mxjk3qo3)
      (asserts! (not (evictor-locked? tx-sender)) ERR_EVICTOR_LOCKED)
      (map-delete evictor tx-sender)
      (try! (refund-rec (unwrap-panic (element-at? mine u0))))
      (var-set offer-book (filter not-target-owner book))
    )
    (print {
      notification: "cancel-offer",
      payload: { owner: tx-sender },
    })
    (ok true)
  )
)

;; A rung takes part of its seated offer back and keeps the rest seated at
;; new-ask-ustx, so a member withdraw never unseats a remainder under the
;; minimum (bounty mxo4ye11 F). Rungs only (fixed, known code that always asks
;; at or below par and leaves a non-zero rest); rungs are never evictors.
(define-public (reduce-offer (amount uint) (new-ask-ustx uint))
  (let ((owner tx-sender) (book (var-get offer-book)))
    (asserts! (is-rung owner) ERR_UNAUTHORIZED)
    (var-set target-owner owner)
    (let (
        (cur (unwrap! (element-at? (filter is-target-owner book) u0) ERR_OFFER_NOT_FOUND))
        (nrec { owner: owner, amount: (- (get amount cur) amount), ustx: new-ask-ustx })
        (res (fold insert-step (filter not-target-owner book) { nrec: nrec, out: (list), placed: false }))
      )
      (try! (refund-rec { owner: owner, amount: amount, ustx: u0 }))
      (var-set offer-book (if (get placed res) (get out res) (push-rec (get out res) nrec)))
      (print { notification: "reduce-offer", payload: nrec })
      (ok true)
    )
  )
)

;; Anyone pays the developers the MIA held so far, half each, once vested.
(define-public (pay-devs)
  (let (
      (held (var-get dev-held))
      (half (/ held u2))
      (rest (- held half))
    )
    (asserts! (>= burn-block-height DEV_VESTS_AT) ERR_DEV_LOCKED)
    (asserts! (> half u0) ERR_DEV_LOCKED)
    (try! (as-contract? ((with-ft MIA_TOKEN_V2 "miamicoin" held))
      (try! (contract-call? MIA_TOKEN_V2 transfer half current-contract DEV_RAPHA none))
      (try! (contract-call? MIA_TOKEN_V2 transfer rest current-contract DEV_FRIEDGER none))
    ))
    (var-set dev-held u0)
    (ok (print { notification: "pay-devs", payload: { rapha: half, friedger: rest } }))
  )
)

;; --- crossing (the DAO side) ----------------------------------------------

;; Spend the contract's own STX on the book, cheapest first, skipping offers
;; above par, and burn the MIA bought. Anyone may call; the payer is this
;; contract and nothing goes to the caller, so a seller may call it too.
(define-public (cross-book)
  (let (
      (balance (stx-get-balance current-contract))
      (locked (get-locked-fuel))
      (budget (if (> balance locked) (- balance locked) u0))
    )
    (asserts! (not (var-get paused)) ERR_PAUSED)
    (asserts! (> budget u0) ERR_NO_BUDGET)
    (asserts! (> (var-get par-scaled) u0) ERR_PAR_NOT_SET)
    (asserts! (>= burn-block-height (+ (var-get last-cross-burn) CROSS_COOLDOWN))
      ERR_CROSS_COOLDOWN
    )
    (var-set last-cross-burn burn-block-height)
    (let (
        ;; the allowance caps STX out at `budget`, even if the fill math is wrong
        (res (try! (as-contract? ((with-stx budget))
          (fold settle-step (var-get offer-book) {
            remaining: budget,
            spent: u0,
            acquired: u0,
            kept: (list),
            dust: none,
          })
        )))
        (acquired (get acquired res))
        (spent (get spent res))
      )
      (asserts! (> acquired u0) ERR_NO_FILL)
      (var-set offer-book (get kept res))
      ;; a partial fill leaving under 10k MIA is refunded, not kept as dust
      (match (get dust res)
        d (try! (as-contract? ((with-ft MIA_TOKEN_V2 "miamicoin" (get amount d)))
          (try! (contract-call? MIA_TOKEN_V2 transfer (get amount d) current-contract
            (get owner d) none
          ))
        ))
        true
      )
      (let (
          (dev-room (- DEV_MIA_TOTAL (var-get dev-total)))
          (to-dev (if (< acquired dev-room) acquired dev-room))
          (burned (- acquired to-dev))
        )
        ;; the first 20M MIA bought are held for the developers, the rest is burned:
        ;; permanently out of supply - this is the whole point
        (var-set dev-total (+ (var-get dev-total) to-dev))
        (var-set dev-held (+ (var-get dev-held) to-dev))
        (and (> burned u0)
          (try! (as-contract? ((with-ft MIA_TOKEN_V2 "miamicoin" burned))
            (try! (contract-call? MIA_TOKEN_V2 burn burned current-contract))
          ))
        )
        (var-set total-burned-mia (+ (var-get total-burned-mia) burned))
      )
      (var-set total-spent-ustx (+ (var-get total-spent-ustx) spent))
      (print {
        notification: "cross-book",
        payload: {
          spent: spent,
          acquired: acquired,
          remaining-ustx: (get remaining res),
          offer-count: (len (var-get offer-book)),
          refunded: (get dust res),
        },
      })
      (ok {
        spent: spent,
        acquired: acquired,
      })
    )
  )
)

;; READ ONLY FUNCTIONS

;; ask <= amount * par-scaled / PAR_SCALE, cross-multiplied (no truncation)
(define-read-only (at-or-below-par?
    (amount uint)
    (ask uint)
  )
  (<= (* ask PAR_SCALE) (* amount (var-get par-scaled)))
)

;; Par value of `amount` micro-MIA, in uSTX.
(define-read-only (get-par-ustx (amount uint))
  (/ (* amount (var-get par-scaled)) PAR_SCALE)
)

;; The committed par expressed the way it was ratified: uSTX per 1,000,000 MIA.
(define-read-only (get-par-ustx-per-1m-mia)
  (/ (* ONE_MILLION_MIA (var-get par-scaled)) PAR_SCALE)
)

(define-read-only (get-par-scaled)
  (var-get par-scaled)
)

(define-read-only (get-offer-book)
  (var-get offer-book)
)

(define-read-only (get-offer-count)
  (len (var-get offer-book))
)

(define-read-only (get-offer (owner principal))
  (get found
    (fold find-owner-step (var-get offer-book) {
      target: owner,
      found: none,
    })
  )
)

(define-read-only (get-book-totals)
  (fold sum-step (var-get offer-book) {
    ustx: u0,
    amount: u0,
  })
)

;; Live STX backing per micro-MIA, scaled by PAR_SCALE - the ratified formula.
;; Advisory until `update-par` commits its output as the fixed par.
(define-read-only (calculate-par)
  (let (
      (treasury-ustx (get-treasury-balance))
      (supply (get-mia-total-supply))
    )
    (if (or (is-eq supply u0) (is-eq treasury-ustx u0))
      none
      (some (/ (* treasury-ustx PAR_SCALE) supply))
    )
  )
)

;; The mining treasury as ccd013's formula scopes it, now split between
;; mining-v3 and ccd014-pox5-staking-mia (CCIP-027). stx-account counts the
;; locked (stacked) STX that stx-get-balance would miss.
(define-read-only (get-treasury-balance)
  (let (
      (mining-v3 (stx-account MINING_TREASURY))
      (staked (stx-account POX5_STAKING))
    )
    (+ (get locked mining-v3) (get unlocked mining-v3) (get locked staked)
      (get unlocked staked)
    )
  )
)

;; Combined supply as ccd013 counts it: v1 (no decimals) scaled to micro, plus
;; v2. Literal principals: a call through a constant is rejected in read-only.
(define-read-only (get-mia-total-supply)
  (+
    (* MICRO_CITYCOINS
      (unwrap-panic (contract-call? 'SP466FNC0P7JWTNM2R9T199QRZN1MYEDTAR0KP27.miamicoin-token
        get-total-supply
      ))
    )
    (unwrap-panic (contract-call? 'SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2
      get-total-supply
    ))
  )
)

(define-read-only (get-info)
  {
    paused: (var-get paused),
    min-deposit: (var-get min-deposit),
    offer-count: (len (var-get offer-book)),
    par-scaled: (var-get par-scaled),
    calculated-par: (calculate-par),
    ;; the crossing budget: STX already pushed in by the ccd016 vault
    budget-ustx: (stx-get-balance current-contract),
    total-burned-mia: (var-get total-burned-mia),
    total-spent-ustx: (var-get total-spent-ustx),
  }
)

;; PRIVATE FUNCTIONS

(define-private (push-rec
    (lst (list 50 {
      owner: principal,
      amount: uint,
      ustx: uint,
    }))
    (r {
      owner: principal,
      amount: uint,
      ustx: uint,
    })
  )
  (unwrap-panic (as-max-len? (append lst r) u50))
)

(define-private (is-target-owner (r {
  owner: principal,
  amount: uint,
  ustx: uint,
}))
  (is-eq (get owner r) (var-get target-owner))
)
(define-private (not-target-owner (r {
  owner: principal,
  amount: uint,
  ustx: uint,
}))
  (not (is-eq (get owner r) (var-get target-owner)))
)

(define-private (find-owner-step
    (r {
      owner: principal,
      amount: uint,
      ustx: uint,
    })
    (acc {
      target: principal,
      found: (optional {
        owner: principal,
        amount: uint,
        ustx: uint,
      }),
    })
  )
  (if (is-eq (get owner r) (get target acc))
    (merge acc { found: (some r) })
    acc
  )
)

(define-private (sum-step
    (r {
      owner: principal,
      amount: uint,
      ustx: uint,
    })
    (acc {
      ustx: uint,
      amount: uint,
    })
  )
  {
    ustx: (+ (get ustx acc) (get ustx r)),
    amount: (+ (get amount acc) (get amount r)),
  }
)

(define-private (refund-rec (r {
  owner: principal,
  amount: uint,
  ustx: uint,
}))
  (as-contract? ((with-ft MIA_TOKEN_V2 "miamicoin" (get amount r)))
    (try! (contract-call? MIA_TOKEN_V2 transfer (get amount r) current-contract
      (get owner r) none
    ))
  )
)

;; Keeps the book sorted ascending by price (ustx/amount), compared by
;; cross-multiplication so no division truncates the ordering.
(define-private (insert-step
    (entry {
      owner: principal,
      amount: uint,
      ustx: uint,
    })
    (acc {
      nrec: {
        owner: principal,
        amount: uint,
        ustx: uint,
      },
      out: (list 50 {
        owner: principal,
        amount: uint,
        ustx: uint,
      }),
      placed: bool,
    })
  )
  (let (
      (nrec (get nrec acc))
      (nask (get ustx nrec))
      (numia (get amount nrec))
      (eask (get ustx entry))
      (eumia (get amount entry))
    )
    (if (and (not (get placed acc)) (< (* nask eumia) (* eask numia)))
      (merge acc {
        out: (push-rec (push-rec (get out acc) nrec) entry),
        placed: true,
      })
      (merge acc { out: (push-rec (get out acc) entry) })
    )
  )
)

;; Inside cross-book's as-contract?. Re-checks par (an offer the current par
;; no longer admits is kept, not filled). A frontier partial fill floors
;; `taken`, so the seller never gets less than their ask and the remainder's
;; price stays <= par and sorted; it ends the round (strict price priority).
(define-private (settle-step
    (entry {
      owner: principal,
      amount: uint,
      ustx: uint,
    })
    (acc {
      remaining: uint,
      spent: uint,
      acquired: uint,
      kept: (list 50 {
        owner: principal,
        amount: uint,
        ustx: uint,
      }),
      dust: (optional {
        owner: principal,
        amount: uint,
      }),
    })
  )
  (let (
      (remaining (get remaining acc))
      (ask (get ustx entry))
      (amount (get amount entry))
    )
    ;; par is the hard ceiling: above it, the DAO does not buy
    (if (or (not (at-or-below-par? amount ask)) (not (fillable? (get owner entry))))
      (merge acc { kept: (push-rec (get kept acc) entry) })
      (if (>= remaining ask)
        (begin
          (unwrap-panic (stx-transfer? ask current-contract (get owner entry)))
          (merge acc {
            remaining: (- remaining ask),
            spent: (+ (get spent acc) ask),
            acquired: (+ (get acquired acc) amount),
          })
        )
        ;; marginal offer fills partially and the remainder stays on the book
        (let ((taken (/ (* amount remaining) ask)))
          (if (> taken u0)
            (begin
              (unwrap-panic (stx-transfer? remaining current-contract (get owner entry)))
              (let ((left (- amount taken)))
                ;; a rung keeps its remainder seated in its reserved seat (bounty mxjgk5iw)
                (if (and (< left RUNG_MIN_DEPOSIT) (not (is-rung (get owner entry))))
                  (merge acc {
                    remaining: u0,
                    spent: (+ (get spent acc) remaining),
                    acquired: (+ (get acquired acc) taken),
                    dust: (some {
                      owner: (get owner entry),
                      amount: left,
                    }),
                  })
                  (merge acc {
                    remaining: u0,
                    spent: (+ (get spent acc) remaining),
                    acquired: (+ (get acquired acc) taken),
                    kept: (push-rec (get kept acc)
                      (merge entry {
                        amount: left,
                        ustx: (- ask remaining),
                      })
                    ),
                  })
                )
              )
            )
            (merge acc { kept: (push-rec (get kept acc) entry) })
          )
        )
      )
    )
  )
)
