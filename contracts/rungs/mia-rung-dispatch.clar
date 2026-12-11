(define-trait rung-trait (
  (deposit
    (uint)
    (response {
      amount: uint,
      shares: uint,
      epoch: uint,
      stx-paid: uint,
      mia-paid: uint,
    }
      uint
    )
  )
  (claim
    ()
    (response {
      stx: uint,
      mia: uint,
    }
      uint
    )
  )
  (withdraw
    (uint)
    (response {
      mia: uint,
      stx: uint,
    }
      uint
    )
  )
  (push
    ()
    (response bool uint)
  )
))

(define-constant RUNGS (list
  .mia-rung-250-v1
  .mia-rung-500-v1
  .mia-rung-750-v1
  .mia-rung-1000-v1
  .mia-rung-1500-v1
  .mia-rung-2000-v1
  .mia-rung-2500-v1
  .mia-rung-3000-v1
  .mia-rung-3500-v1
  .mia-rung-3750-v1
))

(define-constant ERR_EMPTY (err u29101))
(define-constant ERR_TOTAL (err u29102))
(define-constant ERR_ZERO_AMOUNT (err u29103))
(define-constant ERR_NOT_RUNG (err u29104))
(define-constant ERR_DUPLICATE (err u29105))

(define-read-only (is-rung (who principal))
  (is-some (index-of? RUNGS who))
)

(define-private (check-rung
    (target <rung-trait>)
    (acc (response (list 10 principal) uint))
  )
  (let (
      (seen (try! acc))
      (who (contract-of target))
    )
    (asserts! (is-rung who) ERR_NOT_RUNG)
    (asserts! (is-none (index-of? seen who)) ERR_DUPLICATE)
    (ok (unwrap! (as-max-len? (append seen who) u10) ERR_DUPLICATE))
  )
)

(define-private (check-rungs (rungs (list 10 <rung-trait>)))
  (begin
    (asserts! (> (len rungs) u0) ERR_EMPTY)
    (try! (fold check-rung rungs (ok (list))))
    (ok true)
  )
)

(define-private (rung-of (entry {
  rung: <rung-trait>,
  amount: uint,
}))
  (get rung entry)
)

(define-private (budget-one
    (entry {
      rung: <rung-trait>,
      amount: uint,
    })
    (acc (response uint uint))
  )
  (let ((remaining (try! acc)))
    (asserts! (> (get amount entry) u0) ERR_ZERO_AMOUNT)
    (asserts! (<= (get amount entry) remaining) ERR_TOTAL)
    (ok (- remaining (get amount entry)))
  )
)

(define-private (deposit-one
    (entry {
      rung: <rung-trait>,
      amount: uint,
    })
    (acc (response uint uint))
  )
  (let ((target (get rung entry)))
    (try! acc)
    (contract-call? target deposit (get amount entry))
  )
)

(define-private (claim-one
    (target <rung-trait>)
    (acc (response uint uint))
  )
  (ok (+ (try! acc) (try! (contract-call? target claim))))
)

(define-private (leave-one
    (target <rung-trait>)
    (acc (response {
      mia: uint,
      stx: uint,
    }
      uint
    ))
  )
  (let (
      (sum (try! acc))
      (out (try! (contract-call? target leave)))
    )
    (ok {
      mia: (+ (get mia sum) (get mia out)),
      stx: (+ (get stx sum) (get stx out)),
    })
  )
)

(define-private (place-one
    (target <rung-trait>)
    (acc uint)
  )
  (if (is-ok (contract-call? target place))
    (+ acc u1)
    acc
  )
)

(define-public (deposit
    (total uint)
    (allocations (list 10 {
      rung: <rung-trait>,
      amount: uint,
    }))
  )
  (begin
    (asserts! (> total u0) ERR_TOTAL)
    (try! (check-rungs (map rung-of allocations)))
    (asserts! (is-eq (try! (fold budget-one allocations (ok total))) u0) ERR_TOTAL)
    (try! (fold deposit-one allocations (ok u0)))
    (print {
      notification: "rung-dispatch",
      payload: {
        who: tx-sender,
        total: total,
        rungs: (len allocations),
      },
    })
    (ok total)
  )
)

(define-public (claim (rungs (list 10 <rung-trait>)))
  (begin
    (try! (check-rungs rungs))
    (fold claim-one rungs (ok u0))
  )
)

(define-public (leave (rungs (list 10 <rung-trait>)))
  (begin
    (try! (check-rungs rungs))
    (fold leave-one rungs
      (ok {
        mia: u0,
        stx: u0,
      })
    )
  )
)

(define-public (place (rungs (list 10 <rung-trait>)))
  (begin
    (try! (check-rungs rungs))
    (ok (fold place-one rungs u0))
  )
)
