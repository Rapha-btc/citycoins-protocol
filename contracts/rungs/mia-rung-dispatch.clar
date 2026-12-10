(define-trait rung-trait (
  (deposit
    (uint)
    (response uint uint)
  )
  (claim
    ()
    (response uint uint)
  )
  (leave
    ()
    (response {
      mia: uint,
      stx: uint,
    }
      uint
    )
  )
  (place
    ()
    (response uint uint)
  )
))

(define-constant RUNG_HASHES (list
  0x66a8da1c61b7be88b57802ef5645f9a7d447c2762d0fc755d0a6f07c1ce0c72a
  0xeae025e7e3dc96a8e3e050ac43b5a24dfc2d6b769f0b6b03a799b076a51c5f12
  0xab19b840a67653bad5a6a29fb6369cff5d3cce0b73acbb9c15ab1973bdd19c6a
  0xcb4bed27c5bedc9d96dd9601367bfe25476543ddb8d05a6af9424520d05110ca
  0x27f7fdecd245dfafc96bee497c1e474aec005702e6fe394da0a4708e8804b8d3
  0x7b1dc91953385e0c9444e00225eb28dc9f83dd9f569753059facd687f4e10252
  0x92580771220752d2cf82d77a8bf53d37f5bc69d28b3fe96386afc529e6efc685
  0xc380145b5983b53506a78410d1d9646db43e4cdae96ccc80e09e47f05473f5f3
  0x11c848c847d09611ee8eb519a9397070a05c1732ff5f422a6665302a60316ba3
  0x27c8b25c83194f66481118abfe6663223fcd6fb7286305201ed51a5b092b63d4
))

(define-constant ERR_EMPTY (err u29101))
(define-constant ERR_TOTAL (err u29102))
(define-constant ERR_ZERO_AMOUNT (err u29103))
(define-constant ERR_NOT_RUNG (err u29104))
(define-constant ERR_DUPLICATE (err u29105))

(define-read-only (is-rung (who principal))
  (match (contract-hash? who)
    h (is-some (index-of? RUNG_HASHES h))
    e false
  )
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
