(use-trait proposal-trait 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.proposal-trait.proposal-trait)

(define-trait rung-trait (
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

(define-constant ERR_EMPTY (err u29201))
(define-constant ERR_NOT_RUNG (err u29204))
(define-constant ERR_DUPLICATE (err u29205))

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

(define-private (place-one
    (target <rung-trait>)
    (acc uint)
  )
  (if (is-ok (contract-call? target place))
    (+ acc u1)
    acc
  )
)

(define-public (vote-and-place
    (proposal <proposal-trait>)
    (rungs (list 12 <rung-trait>))
  )
  (begin
    (asserts! (> (len rungs) u0) ERR_EMPTY)
    (try! (fold check-rung rungs (ok (list))))
    (ok {
      signals: (try! (contract-call? 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.ccd001-direct-execute
        direct-execute proposal
      )),
      placed: (fold place-one rungs u0),
    })
  )
)
