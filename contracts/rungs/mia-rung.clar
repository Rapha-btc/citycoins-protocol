(define-constant BOOK 'SP287ZSWRHF9NJEM0RE4SC5E9X6MVQCA8DTTQCC1P.ccd015-redemption-book-mia-stx)
(define-constant MIA 'SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2)
(define-constant DISCOUNT_BPS u200)
(define-constant BPS u10000)
(define-constant PAR_SCALE (pow u10 u8))
(define-constant MAX_MIA (* u10000000 (pow u10 u6)))
(define-constant ACC_SCALE (pow u10 u18))

(define-constant ERR_ZERO (err u29000))
(define-constant ERR_CAP (err u29001))
(define-constant ERR_NO_SHARES (err u29002))
(define-constant ERR_EXHAUSTED (err u29003))
(define-constant ERR_HAS_OFFER (err u29004))
(define-constant ERR_PAR_NOT_SET (err u29005))

(define-data-var total-shares uint u0)
(define-data-var acc-per-share uint u0)
(define-data-var accounted-stx uint u0)

(define-map holders
  principal
  {
    shares: uint,
    debt: uint,
  }
)

(define-read-only (get-offer)
  (contract-call? 'SP287ZSWRHF9NJEM0RE4SC5E9X6MVQCA8DTTQCC1P.ccd015-redemption-book-mia-stx get-offer current-contract)
)

(define-read-only (mia-in-book)
  (match (get-offer)
    o (get amount o)
    u0
  )
)

(define-read-only (mia-held)
  (unwrap-panic (contract-call? 'SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2 get-balance current-contract))
)

(define-read-only (mia-total)
  (+ (mia-held) (mia-in-book))
)

(define-read-only (ask-for (amount uint))
  (/ (* (/ (* amount (contract-call? 'SP287ZSWRHF9NJEM0RE4SC5E9X6MVQCA8DTTQCC1P.ccd015-redemption-book-mia-stx get-par-scaled)) PAR_SCALE)
      (- BPS DISCOUNT_BPS)
    )
    BPS
  )
)

(define-read-only (pending-acc)
  (let (
      (bal (stx-get-balance current-contract))
      (fresh (- bal (var-get accounted-stx)))
      (total (var-get total-shares))
    )
    (if (and (> fresh u0) (> total u0))
      (+ (var-get acc-per-share) (/ (* fresh ACC_SCALE) total))
      (var-get acc-per-share)
    )
  )
)

(define-read-only (get-holder (who principal))
  (let (
      (h (default-to {
        shares: u0,
        debt: u0,
      }
        (map-get? holders who)
      ))
      (total (var-get total-shares))
    )
    {
      shares: (get shares h),
      stx-owed: (/ (* (get shares h) (- (pending-acc) (get debt h))) ACC_SCALE),
      mia: (if (> total u0)
        (/ (* (get shares h) (mia-total)) total)
        u0
      ),
    }
  )
)

(define-read-only (get-info)
  {
    discount-bps: DISCOUNT_BPS,
    total-shares: (var-get total-shares),
    mia-held: (mia-held),
    offer: (get-offer),
    stx: (stx-get-balance current-contract),
    par-scaled: (contract-call? 'SP287ZSWRHF9NJEM0RE4SC5E9X6MVQCA8DTTQCC1P.ccd015-redemption-book-mia-stx get-par-scaled),
  }
)

(define-private (sync)
  (begin
    (var-set acc-per-share (pending-acc))
    (var-set accounted-stx (stx-get-balance current-contract))
  )
)

(define-private (pay-stx (who principal))
  (let (
      (h (unwrap! (map-get? holders who) ERR_NO_SHARES))
      (owed (/ (* (get shares h) (- (var-get acc-per-share) (get debt h))) ACC_SCALE))
    )
    (map-set holders who (merge h { debt: (var-get acc-per-share) }))
    (and
      (> owed u0)
      (begin
        (try! (as-contract? ((with-stx owed))
          (try! (stx-transfer? owed current-contract who))
        ))
        (var-set accounted-stx (- (var-get accounted-stx) owed))
      )
    )
    (ok owed)
  )
)

(define-private (offer-in-book (amount uint))
  (as-contract? ((with-ft MIA "miamicoin" amount))
    (try! (contract-call? BOOK place-offer amount (ask-for amount)))
  )
)

(define-public (place)
  (let ((amount (mia-held)))
    (asserts! (is-none (get-offer)) ERR_HAS_OFFER)
    (asserts! (> (contract-call? 'SP287ZSWRHF9NJEM0RE4SC5E9X6MVQCA8DTTQCC1P.ccd015-redemption-book-mia-stx get-par-scaled) u0) ERR_PAR_NOT_SET)
    (asserts! (> amount u0) ERR_ZERO)
    (try! (offer-in-book amount))
    (ok (print {
      notification: "rung-place",
      payload: {
        amount: amount,
        ask: (ask-for amount),
      },
    }))
  )
)

(define-public (deposit (amount uint))
  (let (
      (who tx-sender)
      (total (var-get total-shares))
      (backing (mia-total))
      (shares (if (is-eq total u0)
        amount
        (/ (* amount total) backing)
      ))
      (in-book (mia-in-book))
    )
    (asserts! (> amount u0) ERR_ZERO)
    (asserts! (or (is-eq total u0) (> backing u0)) ERR_EXHAUSTED)
    (asserts! (> shares u0) ERR_ZERO)
    (asserts! (<= (+ backing amount) MAX_MIA) ERR_CAP)
    (sync)
    (and (is-some (map-get? holders who)) (> (try! (pay-stx who)) u0))
    (try! (contract-call? MIA transfer amount who current-contract none))
    (let ((h (default-to {
        shares: u0,
        debt: u0,
      }
        (map-get? holders who)
      )))
      (map-set holders who {
        shares: (+ (get shares h) shares),
        debt: (var-get acc-per-share),
      })
    )
    (var-set total-shares (+ total shares))
    (and
      (> in-book u0)
      (try! (as-contract? ((with-ft MIA "miamicoin" amount))
        (try! (contract-call? BOOK change-offer (some amount) (ask-for (+ in-book amount))))
      ))
    )
    (ok (print {
      notification: "rung-deposit",
      payload: {
        who: who,
        amount: amount,
        shares: shares,
      },
    }))
  )
)

(define-public (claim)
  (begin
    (sync)
    (pay-stx tx-sender)
  )
)

(define-public (leave)
  (let (
      (who tx-sender)
      (h (unwrap! (map-get? holders who) ERR_NO_SHARES))
      (shares (get shares h))
      (total (var-get total-shares))
      (was-in-book (is-some (get-offer)))
    )
    (sync)
    (let ((stx-out (try! (pay-stx who))))
      (and was-in-book (try! (as-contract? () (try! (contract-call? BOOK cancel-offer)))))
      (let (
          (held (mia-held))
          (is-last (is-eq shares total))
          (mia-out (if is-last
            held
            (/ (* shares held) total)
          ))
          (stx-dust (if is-last
            (stx-get-balance current-contract)
            u0
          ))
        )
        (map-delete holders who)
        (var-set total-shares (- total shares))
        (and
          (> mia-out u0)
          (try! (as-contract? ((with-ft MIA "miamicoin" mia-out))
            (try! (contract-call? MIA transfer mia-out current-contract who none))
          ))
        )
        (and
          (> stx-dust u0)
          (try! (as-contract? ((with-stx stx-dust))
            (try! (stx-transfer? stx-dust current-contract who))
          ))
        )
        (and is-last (var-set accounted-stx u0))
        (and
          was-in-book
          (not is-last)
          (is-ok (offer-in-book (mia-held)))
        )
        (ok (print {
          notification: "rung-leave",
          payload: {
            who: who,
            shares: shares,
            mia: mia-out,
            stx: (+ stx-out stx-dust),
          },
        }))
      )
    )
  )
)
