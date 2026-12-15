(define-constant ERR_ALREADY_INITIALIZED (err u7002))
(define-constant ERR_NOT_INITIALIZED (err u7003))
(define-constant ERR_ZERO_AMOUNT (err u7004))
(define-constant ERR_TOO_SMALL (err u7005))
(define-constant ERR_NO_POSITION (err u7006))
(define-constant ERR_INSUFFICIENT (err u7007))
(define-constant ERR_ZERO_PRICE (err u7008))
(define-constant ERR_BAD_SPREAD (err u7010))
(define-constant ERR_BAD_NAME (err u7009))
(define-constant MINT_FLOOR u1000000000)
(define-constant RESCALE u1000)
(define-constant MAX_SCALE_STEPS u3)
(define-constant ERR_TOO_MANY_SHARES (err u7016))
(define-constant ERR_CAP (err u7017))
(define-constant ERR_CROSS_DUE (err u7018))
;; no MIA leaves the book from this window before a fuel unlocks until a cross can
;; have run after it, so nobody fills the rung to block others and leaves just
;; before the cross (bounty mxo4ye11 J)
(define-constant FREEZE_BEFORE_UNLOCK u144)
(define-constant FREEZE_AFTER_UNLOCK u4)
(define-constant MAX_MIA u10000000000000)

(define-constant SOLD_OUT_DUST u10)

(define-constant MARKET .ccd015-redemption-book-mia-stx)
(define-constant MIA 'SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2)
(define-constant MIA_NAME "miamicoin")
(define-constant NAME_PREFIX "mia-rung-")
(define-constant NAME_SUFFIX "-v1")
(define-constant BPS_PRECISION u10000)
(define-constant PAR_SCALE u100000000)

(define-constant SCALE u1000000000000)
(define-constant PROCEEDS_SCALE u1000000000000000000)
(define-read-only (ask-for (amount uint))
  (/
    (*
      (/ (* amount (contract-call? .ccd015-redemption-book-mia-stx get-par-scaled))
        PAR_SCALE
      )
      (- BPS_PRECISION (var-get spread-bps))
    )
    BPS_PRECISION
  )
)

(define-constant MIN_MARKET u10000000000)
(define-constant MIN_DEPOSIT u1000000000)

(define-data-var initialized bool false)
(define-data-var spread-bps uint u0)
(define-data-var total-shares uint u0)
(define-data-var members uint u0)
(define-data-var scale uint u0)
(define-map scale-start
  uint
  uint
)
(define-map epoch-final-scale
  uint
  uint
)
(define-map epoch-reserve
  uint
  {
    left: uint,
    reserve: uint,
    proceeds: uint,
  }
)
(define-data-var epoch uint u0)
(define-map epoch-final-proceeds
  uint
  uint
)
(define-data-var unfilled-index uint SCALE)
(define-data-var proceeds-index uint u0)
(define-data-var held-mia uint u0)
(define-data-var reserved-mia uint u0)
(define-map epoch-final-unfilled
  uint
  uint
)
(define-data-var stx-accounted uint u0)
(define-data-var current-proceeds uint u0)
(define-data-var proceeds-carry uint u0)

(define-map positions
  principal
  {
    epoch: uint,
    scale: uint,
    shares: uint,
    paid-index: uint,
  }
)

(define-read-only (get-spread-bps)
  (var-get spread-bps)
)

(define-read-only (get-state)
  {
    spread-bps: (var-get spread-bps),
    ask: (ask-for (market-size)),
    epoch: (var-get epoch),
    total-shares: (var-get total-shares),
    members: (var-get members),
    scale: (var-get scale),
    unfilled-index: (var-get unfilled-index),
    proceeds-index: (var-get proceeds-index),
    held-mia: (var-get held-mia),
    resting: (market-size),
    pooled: (pooled-mia),
  }
)

(define-read-only (get-position (who principal))
  (match (map-get? positions who)
    p (let (
        (e (get epoch p))
        (stored (get shares p))
        (from (get scale p))
        (current (is-eq e (var-get epoch)))
        (to (if current
          (var-get scale)
          (final-scale e)
        ))
        (sh (carried stored from to))
        (input (if (and current (is-eq (var-get members) u1))
          (+ (market-size) (var-get held-mia))
          (/
            (* sh
              (if current
                (var-get unfilled-index)
                (final-unfilled e)
              ))
            SCALE
          )
        ))
        (payout (epoch-payout e input
          (earned stored from to (get paid-index p)
            (if current
              (var-get proceeds-index)
              (final-index e)
            ))
        ))
      )
      {
        shares: sh,
        mia: (get input payout),
        stx: (get proceeds payout),
      }
    )
    {
      shares: u0,
      mia: u0,
      stx: u0,
    }
  )
)

(define-read-only (epoch-payout
    (e uint)
    (input uint)
    (proceeds uint)
  )
  (if (is-eq e (var-get epoch))
    {
      input: input,
      proceeds: (if (is-eq (var-get members) u1)
        (var-get current-proceeds)
        proceeds
      ),
    }
    (match (map-get? epoch-reserve e)
      r (if (is-eq (get left r) u1)
        {
          input: (get reserve r),
          proceeds: (get proceeds r),
        }
        {
          input: input,
          proceeds: proceeds,
        }
      )
      {
        input: input,
        proceeds: proceeds,
      }
    )
  )
)

(define-read-only (final-unfilled (e uint))
  (default-to u0 (map-get? epoch-final-unfilled e))
)

(define-read-only (final-index (e uint))
  (default-to (var-get proceeds-index) (map-get? epoch-final-proceeds e))
)

(define-read-only (final-scale (e uint))
  (default-to (var-get scale) (map-get? epoch-final-scale e))
)

(define-read-only (carried
    (shares uint)
    (from uint)
    (to uint)
  )
  (if (> (- to from) MAX_SCALE_STEPS)
    u0
    (/ shares (pow RESCALE (- to from)))
  )
)

(define-read-only (earned
    (shares uint)
    (from uint)
    (to uint)
    (paid uint)
    (upto uint)
  )
  (get owed
    (fold earned-step (list u0 u1 u2 u3) {
      shares: shares,
      from: from,
      to: to,
      paid: paid,
      upto: upto,
      owed: u0,
    })
  )
)

(define-read-only (earned-step
    (step uint)
    (acc {
      shares: uint,
      from: uint,
      to: uint,
      paid: uint,
      upto: uint,
      owed: uint,
    })
  )
  (let ((j (+ (get from acc) step)))
    (if (> j (get to acc))
      acc
      (let (
          (seg-start (if (is-eq step u0)
            (get paid acc)
            (default-to u0 (map-get? scale-start j))
          ))
          (seg-end (if (is-eq j (get to acc))
            (get upto acc)
            (default-to u0 (map-get? scale-start (+ j u1)))
          ))
          (effective-shares (carried (get shares acc) u0 step))
          (delta (- seg-end seg-start))
          (units (* effective-shares delta))
        )
        (merge acc { owed: (+ (get owed acc) (/ units PROCEEDS_SCALE)) })
      )
    )
  )
)

(define-read-only (market-size)
  (default-to u0
    (get amount
      (contract-call? .ccd015-redemption-book-mia-stx get-offer current-contract)
    ))
)

(define-read-only (pooled-mia)
  (/ (* (var-get total-shares) (var-get unfilled-index)) SCALE)
)

(define-public (initialize (bps uint))
  (begin
    (asserts! (not (var-get initialized)) ERR_ALREADY_INITIALIZED)
    (asserts! (< bps BPS_PRECISION) ERR_BAD_SPREAD)
    (asserts! (is-eq (own-name) (expected-name bps)) ERR_BAD_NAME)
    (var-set spread-bps bps)
    (var-set initialized true)
    (print {
      notification: "rung-initialize",
      payload: { spread-bps: bps },
    })
    (ok true)
  )
)

(define-private (sub0
    (a uint)
    (b uint)
  )
  (if (> a b)
    (- a b)
    u0
  )
)

(define-public (sync)
  (let (
      (shares (var-get total-shares))
      (local (sub0 (unwrap-panic (contract-call? MIA get-balance current-contract))
        (var-get reserved-mia)
      ))
      (actual (+ (market-size) local))
      (recorded (pooled-mia))
      (stx-now (stx-get-balance current-contract))
      (gained (sub0 stx-now (var-get stx-accounted)))
    )
    (asserts! (var-get initialized) ERR_NOT_INITIALIZED)
    (var-set held-mia local)
    (if (is-eq shares u0)
      (ok true)
      (let (
          (new-index (if (and (< actual recorded) (> recorded u0))
            (/ (* (var-get unfilled-index) actual) recorded)
            (var-get unfilled-index)
          ))
          (scaled (+ (* gained PROCEEDS_SCALE) (var-get proceeds-carry)))
          (new-proceeds (+ (var-get proceeds-index) (/ scaled shares)))
        )
        (var-set proceeds-index new-proceeds)
        (var-set stx-accounted stx-now)
        (var-set current-proceeds (+ (var-get current-proceeds) gained))
        (var-set proceeds-carry (mod scaled shares))
        (if (or (< actual SOLD_OUT_DUST) (< new-index (/ MINT_FLOOR RESCALE)))
          (begin
            (var-set unfilled-index new-index)
            (try! (roll-tail))
          )
          (if (< new-index MINT_FLOOR)
            (let ((next (+ (var-get scale) u1)))
              (var-set unfilled-index (* new-index RESCALE))
              (var-set proceeds-carry u0)
              (var-set total-shares (/ shares RESCALE))
              (var-set scale next)
              (map-set scale-start next new-proceeds)
              (print {
                notification: "rung-rescale",
                payload: {
                  epoch: (var-get epoch),
                  scale: next,
                  proceeds-index: new-proceeds,
                  unfilled-index: (var-get unfilled-index),
                  total-shares: (var-get total-shares),
                },
              })
              true
            )
            (begin
              (var-set unfilled-index new-index)
              true
            )
          )
        )
        (ok true)
      )
    )
  )
)

(define-public (deposit (amount uint))
  (let ((member tx-sender))
    (asserts! (var-get initialized) ERR_NOT_INITIALIZED)
    (asserts! (>= amount MIN_DEPOSIT) ERR_TOO_SMALL)
    (try! (sync))
    (asserts! (<= (+ amount (var-get held-mia) (market-size)) MAX_MIA) ERR_CAP)
    (let ((paid (try! (settle-proceeds member))))
      (try! (contract-call? MIA transfer amount member current-contract none))
      (let (
          (to-push (+ amount (var-get held-mia)))
          (orphan (if (is-eq (var-get total-shares) u0)
            (+ (market-size) (var-get held-mia))
            u0
          ))
          (shares (/ (* (+ amount orphan) SCALE) (var-get unfilled-index)))
          (pos (position-of member))
          (joining (is-none (map-get? positions member)))
          (epo (var-get epoch))
        )
        (asserts! (<= (+ (var-get total-shares) shares) PROCEEDS_SCALE)
          ERR_TOO_MANY_SHARES
        )
        (var-set held-mia
          (- to-push
            (if (>= (+ to-push (market-size)) MIN_MARKET)
              (match (push-to-market to-push)
                pushed pushed
                e u0
              )
              u0
            )))
        (map-set positions member {
          epoch: epo,
          scale: (var-get scale),
          shares: (+ (get shares pos) shares),
          paid-index: (var-get proceeds-index),
        })
        (var-set proceeds-carry u0)
        (var-set total-shares (+ (var-get total-shares) shares))
        (and joining (var-set members (+ (var-get members) u1)))
        (print {
          notification: "rung-deposit",
          payload: {
            member: member,
            amount: amount,
            shares: shares,
            epoch: epo,
            held: (var-get held-mia),
          },
        })
        (ok {
          amount: amount,
          shares: shares,
          epoch: epo,
          stx-paid: (get stx paid),
          mia-paid: (get mia paid),
        })
      )
    )
  )
)

(define-public (push)
  (begin
    (asserts! (var-get initialized) ERR_NOT_INITIALIZED)
    (try! (sync))
    (let (
        (to-push (var-get held-mia))
        ;; held MIA goes to the book only if the total reaches MIN_MARKET; a seated
        ;; offer, even a remainder under MIN_MARKET, is always repriced at the current
        ;; par (push-to-market u0 = change-offer none) (bounty mxo4ye11 E)
        (add (if (>= (+ to-push (market-size)) MIN_MARKET)
          to-push
          u0
        ))
        (pushed (if (> (+ add (market-size)) u0)
          (match (push-to-market add)
            n n
            e u0
          )
          u0
        ))
      )
      (var-set held-mia (- to-push pushed))
      (ok (> pushed u0))
    )
  )
)

(define-public (withdraw (amount uint))
  (let ((member tx-sender))
    (asserts! (is-some (map-get? positions member)) ERR_NO_POSITION)
    (asserts! (> amount u0) ERR_ZERO_AMOUNT)
    (try! (sync))
    (let ((paid (try! (settle-proceeds member))))
      (if (is-none (map-get? positions member))
        (ok paid)
        (let (
            (fi (var-get unfilled-index))
            (member-shares (get shares (unwrap-panic (map-get? positions member))))
            (mine (/ (* member-shares fi) SCALE))
            (partial (if (>= amount mine)
              member-shares
              (/ (+ (* amount SCALE) (- fi u1)) fi)
            ))
            (full (or
              (>= amount mine)
              (is-eq (/ (* (- member-shares partial) fi) SCALE) u0)
            ))
            (shares-out (if full
              member-shares
              partial
            ))
            (take (if (and full (is-eq (var-get members) u1))
              (+ (market-size) (var-get held-mia))
              (if full
                mine
                amount
              )
            ))
            (epo (var-get epoch))
          )
          (and
            (> take u0)
            (begin
              (try! (pull-to-held-mia take))
              (try! (as-contract? ((with-ft MIA MIA_NAME take))
                (try! (contract-call? MIA transfer take current-contract member none))
              ))
              (var-set held-mia (- (var-get held-mia) take))
              true
            )
          )
          (if full
            (map-delete positions member)
            (map-set positions member {
              epoch: epo,
              scale: (var-get scale),
              shares: (- member-shares shares-out),
              paid-index: (var-get proceeds-index),
            })
          )
          (var-set proceeds-carry u0)
          (var-set total-shares (- (var-get total-shares) shares-out))
          (and full (var-set members (- (var-get members) u1)))
          (and
            (is-eq (var-get members) u0)
            (let ((final-proceeds (var-get proceeds-index)))
              (map-set epoch-final-proceeds epo final-proceeds)
              (map-set epoch-final-scale epo (var-get scale))
              (var-set epoch (+ epo u1))
              (var-set total-shares u0)
              (var-set unfilled-index SCALE)
              (print {
                notification: "rung-epoch-closed",
                payload: {
                  epoch: epo,
                  reserve: u0,
                  proceeds: u0,
                  members: u0,
                  final-proceeds-index: final-proceeds,
                },
              })
              true
            )
          )
          (is-ok (push))
          (print {
            notification: "rung-withdraw",
            payload: {
              member: member,
              mia: take,
              shares: shares-out,
              epoch: epo,
              held: (var-get held-mia),
            },
          })
          (ok {
            mia: take,
            stx: (get stx paid),
          })
        )
      )
    )
  )
)

(define-public (claim)
  (begin
    (asserts! (is-some (map-get? positions tx-sender)) ERR_NO_POSITION)
    (try! (sync))
    (settle-proceeds tx-sender)
  )
)

(define-private (own-name)
  (default-to "" (get name (unwrap-panic (principal-destruct? current-contract))))
)

(define-private (expected-name (bps uint))
  (concat (concat NAME_PREFIX (int-to-ascii bps)) NAME_SUFFIX)
)

(define-private (position-of (who principal))
  (default-to {
    epoch: (var-get epoch),
    scale: (var-get scale),
    shares: u0,
    paid-index: (var-get proceeds-index),
  }
    (map-get? positions who)
  )
)

(define-private (roll-tail)
  (let ((epo (var-get epoch)))
    (if (> (market-size) u0)
      (begin
        (try! (as-contract? ()
          (try! (contract-call? MARKET cancel-offer))
        ))
        true
      )
      true
    )
    (let (
        (free (sub0 (unwrap-panic (contract-call? MIA get-balance current-contract))
          (var-get reserved-mia)
        ))
        (final-proceeds (var-get proceeds-index))
      )
      (map-set epoch-final-proceeds epo final-proceeds)
      (map-set epoch-final-unfilled epo (var-get unfilled-index))
      (map-set epoch-final-scale epo (var-get scale))
      (var-set reserved-mia (+ (var-get reserved-mia) free))
      (var-set held-mia u0)
      (map-set epoch-reserve epo {
        left: (var-get members),
        reserve: free,
        proceeds: (var-get current-proceeds),
      })
      (print {
        notification: "rung-epoch-closed",
        payload: {
          epoch: epo,
          reserve: free,
          proceeds: (var-get current-proceeds),
          members: (var-get members),
          final-proceeds-index: final-proceeds,
        },
      })
      (var-set current-proceeds u0)
      (var-set proceeds-carry u0)
      (var-set epoch (+ epo u1))
      (var-set total-shares u0)
      (var-set members u0)
      (var-set unfilled-index SCALE)
      (ok true)
    )
  )
)

(define-private (count-reserve-claim
    (e uint)
    (back uint)
    (paid uint)
  )
  (match (map-get? epoch-reserve e)
    r (if (is-eq (get left r) u1)
      (map-delete epoch-reserve e)
      (map-set epoch-reserve e {
        left: (- (get left r) u1),
        reserve: (if (> back (get reserve r))
          u0
          (- (get reserve r) back)
        ),
        proceeds: (if (> paid (get proceeds r))
          u0
          (- (get proceeds r) paid)
        ),
      })
    )
    true
  )
)

(define-private (settle-proceeds (who principal))
  (match (map-get? positions who)
    pos (let (
        (pos-epoch (get epoch pos))
        (stored (get shares pos))
        (from (get scale pos))
        (current (is-eq pos-epoch (var-get epoch)))
        (to (if current
          (var-get scale)
          (final-scale pos-epoch)
        ))
        (upto (if current
          (var-get proceeds-index)
          (final-index pos-epoch)
        ))
        (carried-shares (carried stored from to))
        (payout (epoch-payout pos-epoch
          (if current
            u0
            (/ (* carried-shares (final-unfilled pos-epoch)) SCALE)
          )
          (earned stored from to (get paid-index pos) upto)
        ))
        (owed (get proceeds payout))
        (back (get input payout))
      )
      (and
        (> owed u0)
        (try! (as-contract? ((with-stx owed))
          (try! (stx-transfer? owed current-contract who))
        ))
      )
      (var-set stx-accounted (- (var-get stx-accounted) owed))
      (and current (var-set current-proceeds (- (var-get current-proceeds) owed)))
      (and
        current
        (is-eq (var-get members) u1)
        (var-set proceeds-carry u0)
      )
      (and
        (> back u0)
        (try! (as-contract? ((with-ft MIA MIA_NAME back))
          (try! (contract-call? MIA transfer back current-contract who none))
        ))
      )
      (var-set reserved-mia (- (var-get reserved-mia) back))
      (and (not current) (count-reserve-claim pos-epoch back owed))
      (if (or (> owed u0) (> back u0))
        (begin
          (print {
            notification: "rung-payout",
            payload: {
              member: who,
              stx: owed,
              mia: back,
              epoch: pos-epoch,
            },
          })
          true
        )
        true
      )
      (if current
        (map-set positions who
          (merge pos {
            scale: to,
            shares: carried-shares,
            paid-index: upto,
          })
        )
        (map-delete positions who)
      )
      (ok {
        stx: owed,
        mia: back,
      })
    )
    (ok {
      stx: u0,
      mia: u0,
    })
  )
)

(define-private (push-to-market (to-push uint))
  (let (
      (resting (market-size))
      ;; never ask the book for more than its per-offer max (= MAX_MIA): MIA
      ;; sent straight to the rung can push held-mia past the cap, and the
      ;; excess waits in held-mia instead of failing the whole push
      (room (sub0 MAX_MIA resting))
      (amount (if (> to-push room)
        room
        to-push
      ))
      (ask (ask-for (+ resting amount)))
    )
    (asserts! (> (+ resting amount) u0) ERR_ZERO_AMOUNT)
    (asserts! (> ask u0) ERR_ZERO_PRICE)
    (try! (as-contract? ((with-ft MIA MIA_NAME amount))
      (try! (if (> resting u0)
        (contract-call? MARKET change-offer
          (if (> amount u0)
            (some amount)
            none
          )
          ask
        )
        (contract-call? MARKET place-offer amount ask)
      ))
    ))
    (print {
      notification: "rung-push",
      payload: {
        added: amount,
        offer: (+ resting amount),
        ask: ask,
      },
    })
    (ok amount)
  )
)

(define-read-only (cross-due?)
  (let ((unlock (contract-call? .ccd015-redemption-book-mia-stx get-fuel-unlocks-at)))
    (and
      (>= (+ burn-block-height FREEZE_BEFORE_UNLOCK) unlock)
      (< burn-block-height (+ unlock FREEZE_AFTER_UNLOCK))
    )
  )
)

(define-private (pull-to-held-mia (amount uint))
  (let ((have (var-get held-mia)))
    (if (>= have amount)
      (ok true)
      (let (
          (on-market (market-size))
          (gap-needed (- amount have))
        )
        (asserts! (>= on-market gap-needed) ERR_INSUFFICIENT)
        (asserts! (not (cross-due?)) ERR_CROSS_DUE)
        ;; take only what is missing; the rest stays seated, repriced at par, unless
        ;; it is too small to price (bounty mxo4ye11 F)
        (let (
            (rest (- on-market gap-needed))
            (rest-ask (ask-for rest))
          )
          (if (> rest-ask u0)
            (begin
              (try! (as-contract? ()
                (try! (contract-call? MARKET reduce-offer gap-needed rest-ask))
              ))
              (var-set held-mia amount)
            )
            (begin
              (try! (as-contract? ()
                (try! (contract-call? MARKET cancel-offer))
              ))
              (var-set held-mia (+ have on-market))
            )
          )
        )
        (ok true)
      )
    )
  )
)
