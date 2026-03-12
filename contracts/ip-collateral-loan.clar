;; IP Collateral Loan Contract
;; Allows creators to borrow against tokenized intellectual property rights

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-insufficient-collateral (err u105))
(define-constant err-loan-active (err u106))
(define-constant err-loan-not-active (err u107))
(define-constant err-ip-encumbered (err u108))
(define-constant err-payment-failed (err u109))
(define-constant err-loan-not-defaulted (err u110))
(define-constant err-already-funded (err u111))
(define-constant err-invalid-params (err u112))
(define-constant err-loan-expired (err u113))

;; Data Variables
(define-data-var platform-fee-percent uint u2)
(define-data-var min-collateral-ratio uint u150)
(define-data-var ip-nonce uint u0)
(define-data-var loan-nonce uint u0)
(define-data-var contract-initialized bool false)

;; IP Types
(define-constant ip-type-patent u1)
(define-constant ip-type-copyright u2)
(define-constant ip-type-trademark u3)
(define-constant ip-type-digital-content u4)

;; Loan Status
(define-constant loan-status-pending u1)
(define-constant loan-status-active u2)
(define-constant loan-status-repaid u3)
(define-constant loan-status-defaulted u4)

;; Data Maps
(define-map intellectual-property
  { ip-id: uint }
  {
    owner: principal,
    ip-type: uint,
    title: (string-ascii 256),
    description: (string-ascii 512),
    valuation: uint,
    registration-block: uint,
    is-encumbered: bool,
    active-loan-id: (optional uint)
  }
)

(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    lender: (optional principal),
    ip-id: uint,
    loan-amount: uint,
    interest-rate: uint,
    duration-blocks: uint,
    start-block: (optional uint),
    end-block: (optional uint),
    amount-repaid: uint,
    status: uint,
    collateral-value: uint
  }
)

(define-map user-ip-list
  { user: principal }
  { ip-ids: (list 100 uint) }
)

(define-map user-loan-list
  { user: principal }
  { loan-ids: (list 50 uint) }
)

(define-map lender-loan-list
  { lender: principal }
  { loan-ids: (list 50 uint) }
)

;; Private Functions

(define-private (add-ip-to-user-list (user principal) (ip-id uint))
  (let
    (
      (current-list (default-to { ip-ids: (list) } (map-get? user-ip-list { user: user })))
      (current-ips (get ip-ids current-list))
    )
    (map-set user-ip-list
      { user: user }
      { ip-ids: (unwrap-panic (as-max-len? (append current-ips ip-id) u100)) }
    )
  )
)

(define-private (add-loan-to-user-list (user principal) (loan-id uint))
  (let
    (
      (current-list (default-to { loan-ids: (list) } (map-get? user-loan-list { user: user })))
      (current-loans (get loan-ids current-list))
    )
    (map-set user-loan-list
      { user: user }
      { loan-ids: (unwrap-panic (as-max-len? (append current-loans loan-id) u50)) }
    )
  )
)

(define-private (add-loan-to-lender-list (lender principal) (loan-id uint))
  (let
    (
      (current-list (default-to { loan-ids: (list) } (map-get? lender-loan-list { lender: lender })))
      (current-loans (get loan-ids current-list))
    )
    (map-set lender-loan-list
      { lender: lender }
      { loan-ids: (unwrap-panic (as-max-len? (append current-loans loan-id) u50)) }
    )
  )
)

(define-private (calculate-interest (principal-amount uint) (interest-rate uint) (blocks-elapsed uint))
  (let
    (
      (annual-blocks u52560)
      (rate-per-block (/ (* interest-rate u1000000) annual-blocks))
      (interest (/ (* principal-amount (* rate-per-block blocks-elapsed)) u100000000))
    )
    interest
  )
)

(define-private (meets-collateral-requirements (collateral-value uint) (loan-amount uint))
  (let
    (
      (required-collateral (/ (* loan-amount (var-get min-collateral-ratio)) u100))
    )
    (>= collateral-value required-collateral)
  )
)

;; Public Functions

(define-public (initialize)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (var-get contract-initialized)) err-already-exists)
    (var-set contract-initialized true)
    (ok true)
  )
)

(define-public (register-ip (ip-type uint) (title (string-ascii 256)) (description (string-ascii 512)) (valuation uint))
  (let
    (
      (new-ip-id (+ (var-get ip-nonce) u1))
    )
    (asserts! (> valuation u0) err-invalid-amount)
    (asserts! (or (is-eq ip-type ip-type-patent)
                  (or (is-eq ip-type ip-type-copyright)
                      (or (is-eq ip-type ip-type-trademark)
                          (is-eq ip-type ip-type-digital-content)))) err-invalid-params)
    
    (map-set intellectual-property
      { ip-id: new-ip-id }
      {
        owner: tx-sender,
        ip-type: ip-type,
        title: title,
        description: description,
        valuation: valuation,
        registration-block: stacks-block-height,
        is-encumbered: false,
        active-loan-id: none
      }
    )
    
    (add-ip-to-user-list tx-sender new-ip-id)
    (var-set ip-nonce new-ip-id)
    (ok new-ip-id)
  )
)

(define-public (update-ip-valuation (ip-id uint) (new-valuation uint))
  (let
    (
      (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner ip-data)) err-unauthorized)
    (asserts! (not (get is-encumbered ip-data)) err-ip-encumbered)
    (asserts! (> new-valuation u0) err-invalid-amount)
    
    (map-set intellectual-property
      { ip-id: ip-id }
      (merge ip-data { valuation: new-valuation })
    )
    (ok true)
  )
)

(define-public (request-loan (ip-id uint) (loan-amount uint) (interest-rate uint) (duration-blocks uint))
  (let
    (
      (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) err-not-found))
      (new-loan-id (+ (var-get loan-nonce) u1))
      (collateral-value (get valuation ip-data))
    )
    (asserts! (is-eq tx-sender (get owner ip-data)) err-unauthorized)
    (asserts! (not (get is-encumbered ip-data)) err-ip-encumbered)
    (asserts! (> loan-amount u0) err-invalid-amount)
    (asserts! (> duration-blocks u0) err-invalid-params)
    (asserts! (meets-collateral-requirements collateral-value loan-amount) err-insufficient-collateral)
    
    (map-set loans
      { loan-id: new-loan-id }
      {
        borrower: tx-sender,
        lender: none,
        ip-id: ip-id,
        loan-amount: loan-amount,
        interest-rate: interest-rate,
        duration-blocks: duration-blocks,
        start-block: none,
        end-block: none,
        amount-repaid: u0,
        status: loan-status-pending,
        collateral-value: collateral-value
      }
    )
    
    (map-set intellectual-property
      { ip-id: ip-id }
      (merge ip-data { is-encumbered: true, active-loan-id: (some new-loan-id) })
    )
    
    (add-loan-to-user-list tx-sender new-loan-id)
    (var-set loan-nonce new-loan-id)
    (ok new-loan-id)
  )
)

(define-public (fund-loan (loan-id uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (loan-amount (get loan-amount loan-data))
      (platform-fee (/ (* loan-amount (var-get platform-fee-percent)) u100))
      (borrower-receives (- loan-amount platform-fee))
      (end-block (+ stacks-block-height (get duration-blocks loan-data)))
    )
    (asserts! (is-eq (get status loan-data) loan-status-pending) err-already-funded)
    (asserts! (not (is-eq tx-sender (get borrower loan-data))) err-invalid-params)
    
    (try! (stx-transfer? loan-amount tx-sender (as-contract tx-sender)))
    (try! (as-contract (stx-transfer? borrower-receives tx-sender (get borrower loan-data))))
    (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan-data {
        lender: (some tx-sender),
        status: loan-status-active,
        start-block: (some stacks-block-height),
        end-block: (some end-block)
      })
    )
    
    (add-loan-to-lender-list tx-sender loan-id)
    (ok true)
  )
)

(define-public (repay-loan (loan-id uint) (payment-amount uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (lender (unwrap! (get lender loan-data) err-unauthorized))
      (start-block-val (unwrap! (get start-block loan-data) err-loan-not-active))
      (end-block-val (unwrap! (get end-block loan-data) err-loan-not-active))
      (blocks-elapsed (- stacks-block-height start-block-val))
      (interest-owed (calculate-interest (get loan-amount loan-data) (get interest-rate loan-data) blocks-elapsed))
      (total-owed (+ (get loan-amount loan-data) interest-owed))
      (remaining-debt (- total-owed (get amount-repaid loan-data)))
      (new-amount-repaid (+ (get amount-repaid loan-data) payment-amount))
      (ip-id (get ip-id loan-data))
      (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get borrower loan-data)) err-unauthorized)
    (asserts! (is-eq (get status loan-data) loan-status-active) err-loan-not-active)
    (asserts! (> payment-amount u0) err-invalid-amount)
    (asserts! (<= payment-amount remaining-debt) err-invalid-amount)
    
    (try! (stx-transfer? payment-amount tx-sender lender))
    
    (if (>= new-amount-repaid total-owed)
      (begin
        (map-set loans
          { loan-id: loan-id }
          (merge loan-data {
            amount-repaid: new-amount-repaid,
            status: loan-status-repaid
          })
        )
        (map-set intellectual-property
          { ip-id: ip-id }
          (merge ip-data { is-encumbered: false, active-loan-id: none })
        )
        (ok true)
      )
      (begin
        (map-set loans
          { loan-id: loan-id }
          (merge loan-data { amount-repaid: new-amount-repaid })
        )
        (ok true)
      )
    )
  )
)

(define-public (claim-defaulted-collateral (loan-id uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (lender (unwrap! (get lender loan-data) err-unauthorized))
      (end-block-val (unwrap! (get end-block loan-data) err-loan-not-active))
      (ip-id (get ip-id loan-data))
      (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender lender) err-unauthorized)
    (asserts! (is-eq (get status loan-data) loan-status-active) err-loan-not-active)
    (asserts! (> stacks-block-height end-block-val) err-loan-not-defaulted)
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan-data { status: loan-status-defaulted })
    )
    
    (map-set intellectual-property
      { ip-id: ip-id }
      (merge ip-data {
        owner: lender,
        is-encumbered: false,
        active-loan-id: none
      })
    )
    
    (ok true)
  )
)

(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u10) err-invalid-params)
    (var-set platform-fee-percent new-fee)
    (ok true)
  )
)

(define-public (update-min-collateral-ratio (new-ratio uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= new-ratio u100) err-invalid-params)
    (var-set min-collateral-ratio new-ratio)
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-ip-details (ip-id uint))
  (ok (unwrap! (map-get? intellectual-property { ip-id: ip-id }) err-not-found))
)

(define-read-only (get-loan-details (loan-id uint))
  (ok (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
)

(define-read-only (get-user-ips (user principal))
  (ok (default-to { ip-ids: (list) } (map-get? user-ip-list { user: user })))
)

(define-read-only (get-user-loans (user principal))
  (ok (default-to { loan-ids: (list) } (map-get? user-loan-list { user: user })))
)

(define-read-only (get-lender-loans (lender principal))
  (ok (default-to { loan-ids: (list) } (map-get? lender-loan-list { lender: lender })))
)

(define-read-only (calculate-repayment-amount (loan-id uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (start-block-val (unwrap! (get start-block loan-data) err-loan-not-active))
      (blocks-elapsed (- stacks-block-height start-block-val))
      (interest-owed (calculate-interest (get loan-amount loan-data) (get interest-rate loan-data) blocks-elapsed))
      (total-owed (+ (get loan-amount loan-data) interest-owed))
      (remaining (- total-owed (get amount-repaid loan-data)))
    )
    (ok {
      total-owed: total-owed,
      amount-repaid: (get amount-repaid loan-data),
      remaining: remaining,
      interest: interest-owed
    })
  )
)

(define-read-only (get-platform-fee)
  (ok (var-get platform-fee-percent))
)

(define-read-only (get-min-collateral-ratio)
  (ok (var-get min-collateral-ratio))
)

(define-read-only (get-ip-count)
  (ok (var-get ip-nonce))
)

(define-read-only (get-loan-count)
  (ok (var-get loan-nonce))
)

(define-read-only (is-loan-defaulted (loan-id uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (end-block-val (unwrap! (get end-block loan-data) err-loan-not-active))
    )
    (ok (and
      (is-eq (get status loan-data) loan-status-active)
      (> stacks-block-height end-block-val)
    ))
  )
)

;; title: ip-collateral-loan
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

