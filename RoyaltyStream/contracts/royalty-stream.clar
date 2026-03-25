;; ============================================================
;; RoyaltyStream - Royalty Payment Directory on Stacks (STX)
;; Payments are held in escrow until usage metrics are verified
;; ============================================================

;; -------------------------
;; Constants
;; -------------------------

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER         (err u100))
(define-constant ERR-NOT-FOUND         (err u101))
(define-constant ERR-ALREADY-EXISTS    (err u102))
(define-constant ERR-ALREADY-VERIFIED  (err u103))
(define-constant ERR-NOT-VERIFIED      (err u104))
(define-constant ERR-ALREADY-CLAIMED   (err u105))
(define-constant ERR-ZERO-AMOUNT       (err u106))
(define-constant ERR-UNAUTHORIZED      (err u107))
(define-constant ERR-INSUFFICIENT-BAL  (err u108))

;; -------------------------
;; Data Maps & Variables
;; -------------------------

;; Tracks next royalty entry ID
(define-data-var next-royalty-id uint u1)

;; Directory of royalty entries
;; Each entry holds payment in escrow until usage is verified
(define-map royalties
  { royalty-id: uint }
  {
    creator:       principal,   ;; who receives the royalty
    depositor:     principal,   ;; who deposited / owes the royalty
    amount:        uint,        ;; STX amount in micro-STX
    usage-metric:  uint,        ;; required usage count to unlock
    actual-usage:  uint,        ;; reported usage count
    verified:      bool,        ;; true once an oracle/verifier confirms
    claimed:       bool,        ;; true once creator has withdrawn
    description:   (string-utf8 256) ;; e.g. "Song stream royalty Q1 2025"
  }
)

;; Approved verifiers (oracles) allowed to confirm usage metrics
(define-map verifiers
  { verifier: principal }
  { active: bool }
)

;; -------------------------
;; Private Helpers
;; -------------------------

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-verifier (addr principal))
  (default-to false
    (get active (map-get? verifiers { verifier: addr }))
  )
)

;; -------------------------
;; Admin Functions
;; -------------------------

;; Add a trusted verifier
(define-public (add-verifier (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set verifiers { verifier: addr } { active: true }))
  )
)

;; Remove a verifier
(define-public (remove-verifier (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set verifiers { verifier: addr } { active: false }))
  )
)

;; -------------------------
;; Core Functions
;; -------------------------

;; Deposit a royalty payment into escrow
;; Depositor sends STX; payment is locked until usage is verified
(define-public (deposit-royalty
    (creator      principal)
    (amount       uint)
    (usage-metric uint)
    (description  (string-utf8 256))
  )
  (let
    (
      (royalty-id (var-get next-royalty-id))
    )
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (asserts! (> usage-metric u0) ERR-ZERO-AMOUNT)

    ;; Transfer STX from depositor to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))

    ;; Record the royalty entry
    (map-set royalties
      { royalty-id: royalty-id }
      {
        creator:      creator,
        depositor:    tx-sender,
        amount:       amount,
        usage-metric: usage-metric,
        actual-usage: u0,
        verified:     false,
        claimed:      false,
        description:  description
      }
    )

    ;; Increment the ID counter
    (var-set next-royalty-id (+ royalty-id u1))
    (ok royalty-id)
  )
)

;; Verifier submits actual usage metrics for a royalty entry
;; Marks as verified if actual-usage meets or exceeds the required metric
(define-public (submit-usage
    (royalty-id   uint)
    (actual-usage uint)
  )
  (let
    (
      (entry (unwrap! (map-get? royalties { royalty-id: royalty-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-verifier tx-sender) ERR-UNAUTHORIZED)
    (asserts! (not (get verified entry)) ERR-ALREADY-VERIFIED)

    (map-set royalties
      { royalty-id: royalty-id }
      (merge entry
        {
          actual-usage: actual-usage,
          verified: (>= actual-usage (get usage-metric entry))
        }
      )
    )
    (ok true)
  )
)

;; Creator claims their royalty once usage is verified
(define-public (claim-royalty (royalty-id uint))
  (let
    (
      (entry (unwrap! (map-get? royalties { royalty-id: royalty-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get creator entry)) ERR-UNAUTHORIZED)
    (asserts! (get verified entry)                  ERR-NOT-VERIFIED)
    (asserts! (not (get claimed entry))             ERR-ALREADY-CLAIMED)

    ;; Pay the creator from contract escrow
    (try! (as-contract (stx-transfer? (get amount entry) tx-sender (get creator entry))))

    ;; Mark as claimed
    (map-set royalties
      { royalty-id: royalty-id }
      (merge entry { claimed: true })
    )
    (ok true)
  )
)

;; Depositor can reclaim funds if usage was NOT met after verification
(define-public (reclaim-royalty (royalty-id uint))
  (let
    (
      (entry (unwrap! (map-get? royalties { royalty-id: royalty-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get depositor entry)) ERR-UNAUTHORIZED)
    ;; Verified but usage NOT met means creator cannot claim - depositor gets refund
    (asserts!
      (and
        (get verified entry)
        (< (get actual-usage entry) (get usage-metric entry))
      )
      ERR-NOT-VERIFIED
    )
    (asserts! (not (get claimed entry)) ERR-ALREADY-CLAIMED)

    ;; Refund STX back to depositor
    (try! (as-contract (stx-transfer? (get amount entry) tx-sender (get depositor entry))))

    (map-set royalties
      { royalty-id: royalty-id }
      (merge entry { claimed: true })
    )
    (ok true)
  )
)

;; -------------------------
;; Read-Only Functions
;; -------------------------

;; Get a royalty entry by ID
(define-read-only (get-royalty (royalty-id uint))
  (map-get? royalties { royalty-id: royalty-id })
)

;; Check if an address is an active verifier
(define-read-only (get-verifier-status (addr principal))
  (is-verifier addr)
)

;; Get the next royalty ID (total entries so far)
(define-read-only (get-next-id)
  (var-get next-royalty-id)
)

;; Check if usage threshold is met for a given royalty
(define-read-only (is-usage-met (royalty-id uint))
  (match (map-get? royalties { royalty-id: royalty-id })
    entry (>= (get actual-usage entry) (get usage-metric entry))
    false
  )
)