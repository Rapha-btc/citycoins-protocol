(use-trait proposal-trait 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.proposal-trait.proposal-trait)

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
  0xae5a80f3e579974b30e887888a5d86cffd89758290b71856ab9ced2f423a83dd
  0x3830ba01742a39f159b35b7673cbea193c1ceece0ef044d1bbd6ffb6a5a43d7d
  0x977462a4209412bd830567bf96e67480724aeadbfd7d20293f9e787a60e77a4a
  0x9c288a22091c2d88a36f0b9e9c9ba3250ff01e21c79aeeb7c3faed04ac5eb9fc
  0x42d90be6ec2ed5897ad3d1990178875ca4a20680aff76d99eeb21bfb147aa1cf
  0x0785b0aa44878d0bc27a95356fa3fe61bcf2f173f4f5bb63eb85e3af4200e727
  0x3f35594d876c6a9925bed5f6dbaffcc0d077a50351222e1f1493362a4f7c80e8
  0x7dfe03b34392294d202f8297002cc6a020a3764f56456626dc42689e186d1150
  0xeb718dbf54adb6eed0e5e18747bc3124d64c1ed915458c71e1429683e3656f1c
  0x778e4153cd76a94b9d82e08e62db1cb21cc84e9843ee07147c6f53b6b74d70aa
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
    (acc (response (list 12 principal) uint))
  )
  (let (
      (seen (try! acc))
      (who (contract-of target))
    )
    (asserts! (is-rung who) ERR_NOT_RUNG)
    (asserts! (is-none (index-of? seen who)) ERR_DUPLICATE)
    (ok (unwrap! (as-max-len? (append seen who) u12) ERR_DUPLICATE))
  )
)

(define-private (check-rungs (rungs (list 12 <rung-trait>)))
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
    (allocations (list 12 {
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

(define-public (claim (rungs (list 12 <rung-trait>)))
  (begin
    (try! (check-rungs rungs))
    (fold claim-one rungs (ok u0))
  )
)

(define-public (leave (rungs (list 12 <rung-trait>)))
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

(define-public (place (rungs (list 12 <rung-trait>)))
  (begin
    (try! (check-rungs rungs))
    (ok (fold place-one rungs u0))
  )
)

(define-public (vote-and-place
    (proposal <proposal-trait>)
    (rungs (list 12 <rung-trait>))
  )
  (begin
    (try! (check-rungs rungs))
    (ok {
      signals: (try! (contract-call? 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.ccd001-direct-execute
        direct-execute proposal
      )),
      placed: (fold place-one rungs u0),
    })
  )
)
