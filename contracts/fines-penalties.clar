;; Smart Fines & Penalties Collection System
;; Automated enforcement and fee collection for infractions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-violation-not-found (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-balance (err u104))
(define-constant err-already-paid (err u105))
(define-constant err-invalid-status (err u106))
(define-constant err-user-not-found (err u107))
(define-constant err-authority-not-found (err u108))
(define-constant err-invalid-severity (err u109))
(define-constant err-payment-plan-exists (err u110))
(define-constant err-no-payment-plan (err u111))
(define-constant err-appeal-denied (err u112))

;; Fine parameters
(define-constant min-fine-amount u10)
(define-constant max-fine-amount u100000)
(define-constant grace-period-days u30)
(define-constant late-payment-multiplier u150) ;; 1.5x in basis points
(define-constant repeat-offender-threshold u3)

;; Violation status codes
(define-constant status-pending u1)
(define-constant status-confirmed u2)
(define-constant status-paid u3)
(define-constant status-appealed u4)
(define-constant status-dismissed u5)
(define-constant status-payment-plan u6)

;; Severity levels
(define-constant severity-minor u1)
(define-constant severity-moderate u2)
(define-constant severity-serious u3)
(define-constant severity-severe u4)
(define-constant severity-critical u5)

;; Authority permission levels
(define-constant permission-issuer u1)
(define-constant permission-reviewer u2)
(define-constant permission-collector u3)
(define-constant permission-admin u4)

;; Data Variables
(define-data-var violation-nonce uint u0)
(define-data-var total-fines-collected uint u0)
(define-data-var total-violations-issued uint u0)
(define-data-var total-violations-dismissed uint u0)

;; Data Maps

;; Violation records
(define-map violations
  { violation-id: uint }
  {
    offender: principal,
    category: (string-ascii 50),
    severity: uint,
    amount: uint,
    timestamp: uint,
    status: uint,
    issuing-authority: principal,
    description: (string-ascii 200),
    due-date: uint,
    paid-amount: uint
  }
)

;; User accounts
(define-map user-accounts
  { user: principal }
  {
    balance: uint,
    total-violations: uint,
    total-paid: uint,
    active-violations: uint,
    account-standing: uint, ;; 1=good, 2=warning, 3=suspended
    registered-at: uint
  }
)

;; Authority records
(define-map authorities
  { authority: principal }
  {
    permission-level: uint,
    is-active: bool,
    violations-issued: uint,
    collections-processed: uint,
    authorized-at: uint
  }
)

;; Payment plans
(define-map payment-plans
  { violation-id: uint }
  {
    total-amount: uint,
    installment-amount: uint,
    installments-paid: uint,
    total-installments: uint,
    next-due-date: uint
  }
)

;; Violation history per user
(define-map user-violation-history
  { user: principal, index: uint }
  { violation-id: uint }
)

;; Appeal records
(define-map appeals
  { violation-id: uint }
  {
    appellant: principal,
    reason: (string-ascii 300),
    filed-at: uint,
    reviewed-by: (optional principal),
    decision: (optional bool)
  }
)

;; Category fine base amounts
(define-map fine-schedules
  { category: (string-ascii 50), severity: uint }
  { base-amount: uint }
)

;; Read-only functions

(define-read-only (get-violation (violation-id uint))
  (map-get? violations { violation-id: violation-id })
)

(define-read-only (get-user-account (user principal))
  (map-get? user-accounts { user: user })
)

(define-read-only (get-authority (authority principal))
  (map-get? authorities { authority: authority })
)

(define-read-only (get-payment-plan (violation-id uint))
  (map-get? payment-plans { violation-id: violation-id })
)

(define-read-only (get-appeal (violation-id uint))
  (map-get? appeals { violation-id: violation-id })
)

(define-read-only (get-fine-schedule (category (string-ascii 50)) (severity uint))
  (map-get? fine-schedules { category: category, severity: severity })
)

(define-read-only (get-total-statistics)
  {
    total-fines-collected: (var-get total-fines-collected),
    total-violations-issued: (var-get total-violations-issued),
    total-violations-dismissed: (var-get total-violations-dismissed),
    current-violation-id: (var-get violation-nonce)
  }
)

(define-read-only (calculate-late-fee (base-amount uint))
  (/ (* base-amount late-payment-multiplier) u100)
)

(define-read-only (is-repeat-offender (user principal))
  (match (map-get? user-accounts { user: user })
    account (>= (get total-violations account) repeat-offender-threshold)
    false
  )
)

(define-read-only (get-user-violation (user principal) (index uint))
  (map-get? user-violation-history { user: user, index: index })
)

;; Authorization checks

(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (has-authority-permission (min-level uint))
  (match (map-get? authorities { authority: tx-sender })
    auth (and 
      (get is-active auth)
      (>= (get permission-level auth) min-level)
    )
    false
  )
)

;; Administrative functions

(define-public (add-authority (authority principal) (permission-level uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-set authorities
      { authority: authority }
      {
        permission-level: permission-level,
        is-active: true,
        violations-issued: u0,
        collections-processed: u0,
        authorized-at: burn-block-height
      }
    ))
  )
)

(define-public (remove-authority (authority principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (match (map-get? authorities { authority: authority })
      auth (ok (map-set authorities
        { authority: authority }
        (merge auth { is-active: false })
      ))
      err-authority-not-found
    )
  )
)

(define-public (set-fine-schedule (category (string-ascii 50)) (severity uint) (base-amount uint))
  (begin
    (asserts! (or (is-contract-owner) (has-authority-permission permission-admin)) err-not-authorized)
    (asserts! (<= severity severity-critical) err-invalid-severity)
    (asserts! (and (>= base-amount min-fine-amount) (<= base-amount max-fine-amount)) err-invalid-amount)
    (ok (map-set fine-schedules
      { category: category, severity: severity }
      { base-amount: base-amount }
    ))
  )
)

;; User account management

(define-public (register-user-account)
  (let
    (
      (user tx-sender)
    )
    (ok (map-set user-accounts
      { user: user }
      {
        balance: u0,
        total-violations: u0,
        total-paid: u0,
        active-violations: u0,
        account-standing: u1,
        registered-at: burn-block-height
      }
    ))
  )
)

(define-public (deposit-to-account (amount uint))
  (let
    (
      (user tx-sender)
    )
    (match (map-get? user-accounts { user: user })
      account (ok (map-set user-accounts
        { user: user }
        (merge account { balance: (+ (get balance account) amount) })
      ))
      err-user-not-found
    )
  )
)

;; Violation management

(define-public (issue-violation 
  (offender principal) 
  (category (string-ascii 50)) 
  (severity uint) 
  (description (string-ascii 200))
  (due-days uint)
)
  (let
    (
      (violation-id (+ (var-get violation-nonce) u1))
      (base-fine (default-to u100 (get base-amount (map-get? fine-schedules { category: category, severity: severity }))))
      (repeat-multiplier (if (is-repeat-offender offender) u2 u1))
      (final-amount (* base-fine repeat-multiplier))
    )
    (asserts! (has-authority-permission permission-issuer) err-not-authorized)
    (asserts! (<= severity severity-critical) err-invalid-severity)
    (asserts! (and (>= final-amount min-fine-amount) (<= final-amount max-fine-amount)) err-invalid-amount)
    
    ;; Create violation record
    (map-set violations
      { violation-id: violation-id }
      {
        offender: offender,
        category: category,
        severity: severity,
        amount: final-amount,
        timestamp: burn-block-height,
        status: status-pending,
        issuing-authority: tx-sender,
        description: description,
        due-date: (+ burn-block-height due-days),
        paid-amount: u0
      }
    )
    
    ;; Update user account
    (match (map-get? user-accounts { user: offender })
      account (map-set user-accounts
        { user: offender }
        (merge account {
          total-violations: (+ (get total-violations account) u1),
          active-violations: (+ (get active-violations account) u1)
        })
      )
      ;; Create new account if doesn't exist
      (map-set user-accounts
        { user: offender }
        {
          balance: u0,
          total-violations: u1,
          total-paid: u0,
          active-violations: u1,
          account-standing: u1,
          registered-at: burn-block-height
        }
      )
    )
    
    ;; Update authority stats
    (match (map-get? authorities { authority: tx-sender })
      auth (map-set authorities
        { authority: tx-sender }
        (merge auth { violations-issued: (+ (get violations-issued auth) u1) })
      )
      true
    )
    
    ;; Update global stats
    (var-set violation-nonce violation-id)
    (var-set total-violations-issued (+ (var-get total-violations-issued) u1))
    
    (ok violation-id)
  )
)

(define-public (confirm-violation (violation-id uint))
  (begin
    (asserts! (has-authority-permission permission-reviewer) err-not-authorized)
    (match (map-get? violations { violation-id: violation-id })
      violation (begin
        (asserts! (is-eq (get status violation) status-pending) err-invalid-status)
        (ok (map-set violations
          { violation-id: violation-id }
          (merge violation { status: status-confirmed })
        ))
      )
      err-violation-not-found
    )
  )
)

;; Payment processing

(define-public (process-payment (violation-id uint))
  (let
    (
      (violation (unwrap! (map-get? violations { violation-id: violation-id }) err-violation-not-found))
      (offender (get offender violation))
      (amount (get amount violation))
      (is-late (> burn-block-height (get due-date violation)))
      (final-amount (if is-late (calculate-late-fee amount) amount))
      (user-account (unwrap! (map-get? user-accounts { user: offender }) err-user-not-found))
    )
    (asserts! (not (is-eq (get status violation) status-paid)) err-already-paid)
    (asserts! (>= (get balance user-account) final-amount) err-insufficient-balance)
    
    ;; Deduct from user balance
    (map-set user-accounts
      { user: offender }
      (merge user-account {
        balance: (- (get balance user-account) final-amount),
        total-paid: (+ (get total-paid user-account) final-amount),
        active-violations: (- (get active-violations user-account) u1)
      })
    )
    
    ;; Update violation status
    (map-set violations
      { violation-id: violation-id }
      (merge violation {
        status: status-paid,
        paid-amount: final-amount
      })
    )
    
    ;; Update global stats
    (var-set total-fines-collected (+ (var-get total-fines-collected) final-amount))
    
    ;; Update collector stats
    (match (map-get? authorities { authority: tx-sender })
      auth (map-set authorities
        { authority: tx-sender }
        (merge auth { collections-processed: (+ (get collections-processed auth) u1) })
      )
      true
    )
    
    (ok final-amount)
  )
)

(define-public (setup-payment-plan (violation-id uint) (installments uint))
  (let
    (
      (violation (unwrap! (map-get? violations { violation-id: violation-id }) err-violation-not-found))
      (offender (get offender violation))
      (amount (get amount violation))
      (installment-amount (/ amount installments))
    )
    (asserts! (is-eq tx-sender offender) err-not-authorized)
    (asserts! (is-eq (get status violation) status-confirmed) err-invalid-status)
    (asserts! (is-none (map-get? payment-plans { violation-id: violation-id })) err-payment-plan-exists)
    (asserts! (> installments u0) err-invalid-amount)
    
    (map-set payment-plans
      { violation-id: violation-id }
      {
        total-amount: amount,
        installment-amount: installment-amount,
        installments-paid: u0,
        total-installments: installments,
        next-due-date: (+ burn-block-height grace-period-days)
      }
    )
    
    (map-set violations
      { violation-id: violation-id }
      (merge violation { status: status-payment-plan })
    )
    
    (ok true)
  )
)

(define-public (pay-installment (violation-id uint))
  (let
    (
      (violation (unwrap! (map-get? violations { violation-id: violation-id }) err-violation-not-found))
      (offender (get offender violation))
      (plan (unwrap! (map-get? payment-plans { violation-id: violation-id }) err-no-payment-plan))
      (installment-amt (get installment-amount plan))
      (user-account (unwrap! (map-get? user-accounts { user: offender }) err-user-not-found))
    )
    (asserts! (is-eq tx-sender offender) err-not-authorized)
    (asserts! (>= (get balance user-account) installment-amt) err-insufficient-balance)
    (asserts! (< (get installments-paid plan) (get total-installments plan)) err-already-paid)
    
    (let
      (
        (new-installments-paid (+ (get installments-paid plan) u1))
        (is-final-payment (is-eq new-installments-paid (get total-installments plan)))
      )
      ;; Deduct payment
      (map-set user-accounts
        { user: offender }
        (merge user-account {
          balance: (- (get balance user-account) installment-amt),
          total-paid: (+ (get total-paid user-account) installment-amt)
        })
      )
      
      ;; Update payment plan
      (map-set payment-plans
        { violation-id: violation-id }
        (merge plan {
          installments-paid: new-installments-paid,
          next-due-date: (+ burn-block-height grace-period-days)
        })
      )
      
      ;; Update violation if final payment
      (if is-final-payment
        (begin
          (map-set violations
            { violation-id: violation-id }
            (merge violation {
              status: status-paid,
              paid-amount: (get total-amount plan)
            })
          )
          (match (map-get? user-accounts { user: offender })
            acc (map-set user-accounts
              { user: offender }
              (merge acc { active-violations: (- (get active-violations acc) u1) })
            )
            true
          )
          (var-set total-fines-collected (+ (var-get total-fines-collected) (get total-amount plan)))
        )
        true
      )
      
      (ok new-installments-paid)
    )
  )
)

;; Appeal process

(define-public (file-appeal (violation-id uint) (reason (string-ascii 300)))
  (let
    (
      (violation (unwrap! (map-get? violations { violation-id: violation-id }) err-violation-not-found))
      (offender (get offender violation))
    )
    (asserts! (is-eq tx-sender offender) err-not-authorized)
    (asserts! (is-eq (get status violation) status-confirmed) err-invalid-status)
    
    (map-set appeals
      { violation-id: violation-id }
      {
        appellant: offender,
        reason: reason,
        filed-at: burn-block-height,
        reviewed-by: none,
        decision: none
      }
    )
    
    (map-set violations
      { violation-id: violation-id }
      (merge violation { status: status-appealed })
    )
    
    (ok true)
  )
)

(define-public (review-appeal (violation-id uint) (approve bool))
  (begin
    (asserts! (has-authority-permission permission-reviewer) err-not-authorized)
    (let
      (
        (violation (unwrap! (map-get? violations { violation-id: violation-id }) err-violation-not-found))
        (appeal (unwrap! (map-get? appeals { violation-id: violation-id }) err-violation-not-found))
      )
      (asserts! (is-eq (get status violation) status-appealed) err-invalid-status)
      
      ;; Update appeal record
      (map-set appeals
        { violation-id: violation-id }
        (merge appeal {
          reviewed-by: (some tx-sender),
          decision: (some approve)
        })
      )
      
      ;; Update violation status
      (if approve
        (begin
          (map-set violations
            { violation-id: violation-id }
            (merge violation { status: status-dismissed })
          )
          (var-set total-violations-dismissed (+ (var-get total-violations-dismissed) u1))
          ;; Update user stats
          (match (map-get? user-accounts { user: (get offender violation) })
            account (map-set user-accounts
              { user: (get offender violation) }
              (merge account { active-violations: (- (get active-violations account) u1) })
            )
            true
          )
        )
        (map-set violations
          { violation-id: violation-id }
          (merge violation { status: status-confirmed })
        )
      )
      
      (ok approve)
    )
  )
)

(define-public (dismiss-violation (violation-id uint))
  (begin
    (asserts! (has-authority-permission permission-admin) err-not-authorized)
    (match (map-get? violations { violation-id: violation-id })
      violation (begin
        (map-set violations
          { violation-id: violation-id }
          (merge violation { status: status-dismissed })
        )
        (var-set total-violations-dismissed (+ (var-get total-violations-dismissed) u1))
        (match (map-get? user-accounts { user: (get offender violation) })
          account (map-set user-accounts
            { user: (get offender violation) }
            (merge account { active-violations: (- (get active-violations account) u1) })
          )
          true
        )
        (ok true)
      )
      err-violation-not-found
    )
  )
)

;; title: fines-penalties
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

