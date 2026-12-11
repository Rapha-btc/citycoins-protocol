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

(define-constant ERR_EMPTY (err u29101))
(define-constant ERR_TOTAL (err u29102))
(define-constant ERR_ZERO_AMOUNT (err u29103))
(define-constant ERR_NOT_RUNG (err u29104))
(define-constant ERR_DUPLICATE (err u29105))

(define-read-only (is-rung (who principal))
  (default-to false (map-get? RUNGS who))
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
    (ok (get amount (try! (contract-call? target deposit (get amount entry)))))
  )
)

(define-private (claim-one
    (target <rung-trait>)
    (acc (response {
      stx: uint,
      mia: uint,
    }
      uint
    ))
  )
  (let (
      (sum (try! acc))
      (out (try! (contract-call? target claim)))
    )
    (ok {
      stx: (+ (get stx sum) (get stx out)),
      mia: (+ (get mia sum) (get mia out)),
    })
  )
)

(define-private (withdraw-one
    (entry {
      rung: <rung-trait>,
      amount: uint,
    })
    (acc (response {
      mia: uint,
      stx: uint,
    }
      uint
    ))
  )
  (let (
      (target (get rung entry))
      (sum (try! acc))
      (out (try! (contract-call? target withdraw (get amount entry))))
    )
    (ok {
      mia: (+ (get mia sum) (get mia out)),
      stx: (+ (get stx sum) (get stx out)),
    })
  )
)

(define-private (push-one
    (target <rung-trait>)
    (acc uint)
  )
  (match (contract-call? target push)
    placed (if placed
      (+ acc u1)
      acc
    )
    e acc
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
    (fold claim-one rungs
      (ok {
        stx: u0,
        mia: u0,
      })
    )
  )
)

(define-public (withdraw (allocations (list 10 {
  rung: <rung-trait>,
  amount: uint,
})))
  (begin
    (try! (check-rungs (map rung-of allocations)))
    (fold withdraw-one allocations
      (ok {
        mia: u0,
        stx: u0,
      })
    )
  )
)

(define-public (push (rungs (list 10 <rung-trait>)))
  (begin
    (try! (check-rungs rungs))
    (ok (fold push-one rungs u0))
  )
)
