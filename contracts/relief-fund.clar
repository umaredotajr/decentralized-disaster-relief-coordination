;; relief-fund.clar
;; Decentralized disaster relief fund management contract
;; Handles fund collection, allocation, and transparent distribution for disaster relief operations

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INSUFFICIENT-FUNDS (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-ALLOCATION-NOT-FOUND (err u103))
(define-constant ERR-ALLOCATION-ALREADY-RELEASED (err u104))
(define-constant ERR-INVALID-RECIPIENT (err u105))
(define-constant ERR-EMERGENCY-NOT-DECLARED (err u106))
(define-constant ERR-INVALID-APPROVAL-COUNT (err u107))
(define-constant ERR-ALLOCATION-EXPIRED (err u108))
(define-constant ERR-MINIMUM-DONATION-NOT-MET (err u109))
(define-constant ERR-INVALID-DISASTER-STATUS (err u110))

(define-constant MIN-DONATION u100000) ;; 0.1 STX minimum donation
(define-constant EMERGENCY-THRESHOLD u5000000000) ;; 5000 STX emergency threshold
(define-constant ALLOCATION-EXPIRY-BLOCKS u144) ;; ~24 hours expiry
(define-constant MAX-ALLOCATION-PERCENTAGE u25) ;; Max 25% of total funds per allocation

;; Data Variables
(define-data-var total-funds uint u0)
(define-data-var total-allocated uint u0)
(define-data-var total-released uint u0)
(define-data-var emergency-status bool false)
(define-data-var current-disaster-id uint u0)
(define-data-var allocation-counter uint u0)
(define-data-var donation-counter uint u0)
(define-data-var admin-count uint u1)

;; Data Maps
(define-map administrators principal bool)
(define-map disaster-events 
  uint 
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    target-amount: uint,
    raised-amount: uint,
    start-block: uint,
    end-block: (optional uint),
    status: (string-ascii 20), ;; active, completed, cancelled
    coordinator: principal
  }
)

(define-map donations
  uint
  {
    donor: principal,
    amount: uint,
    disaster-id: uint,
    block-height: uint,
    donor-name: (optional (string-ascii 100)),
    message: (optional (string-ascii 200)),
    anonymous: bool
  }
)

(define-map donor-totals principal uint)
(define-map donor-count-by-disaster uint uint)

(define-map fund-allocations
  uint
  {
    recipient: principal,
    amount: uint,
    purpose: (string-ascii 200),
    disaster-id: uint,
    requested-block: uint,
    approved-block: (optional uint),
    released-block: (optional uint),
    expiry-block: uint,
    status: (string-ascii 20), ;; pending, approved, released, expired, cancelled
    approval-count: uint,
    required-approvals: uint,
    emergency-release: bool
  }
)

(define-map allocation-approvals 
  { allocation-id: uint, admin: principal } 
  { approved: bool, approval-block: uint }
)


;; Initialize contract owner as first administrator
(map-set administrators CONTRACT-OWNER true)

;; Private Functions
(define-private (is-administrator (user principal))
  (default-to false (map-get? administrators user))
)

(define-private (calculate-percentage (amount uint) (percentage uint))
  (/ (* amount percentage) u100)
)


(define-private (get-required-approvals (amount uint))
  (if (>= amount EMERGENCY-THRESHOLD)
    (var-get admin-count)
    (if (> (/ (var-get admin-count) u2) u1) (/ (var-get admin-count) u2) u1)
  )
)


;; Public Functions

;; Administrative Functions
(define-public (add-administrator (admin principal))
  (begin
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (not (is-administrator admin)) (err u111))
    (map-set administrators admin true)
    (var-set admin-count (+ (var-get admin-count) u1))
    (ok true)
  )
)

(define-public (remove-administrator (admin principal))
  (begin
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (not (is-eq admin CONTRACT-OWNER)) (err u112)) ;; Can't remove contract owner
    (asserts! (is-administrator admin) (err u113))
    (asserts! (> (var-get admin-count) u1) (err u114)) ;; Must have at least one admin
    (map-delete administrators admin)
    (var-set admin-count (- (var-get admin-count) u1))
    (ok true)
  )
)

;; Disaster Management
(define-public (declare-disaster 
  (name (string-ascii 100)) 
  (description (string-ascii 500)) 
  (target-amount uint)
)
  (let (
    (disaster-id (+ (var-get current-disaster-id) u1))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (> target-amount u0) ERR-INVALID-AMOUNT)
    
    (map-set disaster-events disaster-id {
      name: name,
      description: description,
      target-amount: target-amount,
      raised-amount: u0,
      start-block: block-height,
      end-block: none,
      status: "active",
      coordinator: tx-sender
    })
    
    (var-set current-disaster-id disaster-id)
    (ok disaster-id)
  )
)

(define-public (set-emergency-status (emergency bool))
  (begin
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (var-set emergency-status emergency)
    (ok true)
  )
)

(define-public (end-disaster (disaster-id uint))
  (let (
    (disaster (unwrap! (map-get? disaster-events disaster-id) ERR-ALLOCATION-NOT-FOUND))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status disaster) "active") ERR-INVALID-DISASTER-STATUS)
    
    (map-set disaster-events disaster-id 
      (merge disaster {
        end-block: (some block-height),
        status: "completed"
      })
    )
    (ok true)
  )
)

;; Donation Functions
(define-public (donate-funds 
  (amount uint) 
  (disaster-id uint)
  (donor-name (optional (string-ascii 100)))
  (message (optional (string-ascii 200)))
  (anonymous bool)
)
  (let (
    (donation-id (+ (var-get donation-counter) u1))
    (disaster (unwrap! (map-get? disaster-events disaster-id) ERR-ALLOCATION-NOT-FOUND))
    (current-donor-total (default-to u0 (map-get? donor-totals tx-sender)))
  )
    (asserts! (>= amount MIN-DONATION) ERR-MINIMUM-DONATION-NOT-MET)
    (asserts! (is-eq (get status disaster) "active") ERR-INVALID-DISASTER-STATUS)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Record donation
    (map-set donations donation-id {
      donor: tx-sender,
      amount: amount,
      disaster-id: disaster-id,
      block-height: block-height,
      donor-name: donor-name,
      message: message,
      anonymous: anonymous
    })
    
    ;; Update totals
    (var-set total-funds (+ (var-get total-funds) amount))
    (var-set donation-counter donation-id)
    (map-set donor-totals tx-sender (+ current-donor-total amount))
    
    ;; Update disaster raised amount
    (map-set disaster-events disaster-id 
      (merge disaster {
        raised-amount: (+ (get raised-amount disaster) amount)
      })
    )
    
    ;; Update donor count for disaster
    (map-set donor-count-by-disaster disaster-id 
      (+ (default-to u0 (map-get? donor-count-by-disaster disaster-id)) u1)
    )
    
    (ok donation-id)
  )
)

;; Fund Allocation Functions
(define-public (request-allocation
  (recipient principal)
  (amount uint)
  (purpose (string-ascii 200))
  (disaster-id uint)
  (emergency bool)
)
  (let (
    (allocation-id (+ (var-get allocation-counter) u1))
    (available-funds (- (var-get total-funds) (var-get total-allocated)))
    (max-allocation (calculate-percentage (var-get total-funds) MAX-ALLOCATION-PERCENTAGE))
    (required-approvals (if emergency u1 (get-required-approvals amount)))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= amount available-funds) ERR-INSUFFICIENT-FUNDS)
    (asserts! (<= amount max-allocation) (err u115))
    (asserts! (not (is-eq recipient (as-contract tx-sender))) ERR-INVALID-RECIPIENT)
    
    (if emergency
      (asserts! (var-get emergency-status) ERR-EMERGENCY-NOT-DECLARED)
      true
    )
    
    (map-set fund-allocations allocation-id {
      recipient: recipient,
      amount: amount,
      purpose: purpose,
      disaster-id: disaster-id,
      requested-block: block-height,
      approved-block: none,
      released-block: none,
      expiry-block: (+ block-height ALLOCATION-EXPIRY-BLOCKS),
      status: "pending",
      approval-count: u0,
      required-approvals: required-approvals,
      emergency-release: emergency
    })
    
    (var-set allocation-counter allocation-id)
    (var-set total-allocated (+ (var-get total-allocated) amount))
    
    
    (ok allocation-id)
  )
)

(define-public (approve-allocation (allocation-id uint))
  (let (
    (allocation (unwrap! (map-get? fund-allocations allocation-id) ERR-ALLOCATION-NOT-FOUND))
    (current-approvals (get approval-count allocation))
    (required-approvals (get required-approvals allocation))
    (approval-key { allocation-id: allocation-id, admin: tx-sender })
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status allocation) "pending") (err u116))
    (asserts! (not (> block-height (get expiry-block allocation))) ERR-ALLOCATION-EXPIRED)
    (asserts! (is-none (map-get? allocation-approvals approval-key)) (err u117))
    
    ;; Record approval
    (map-set allocation-approvals approval-key {
      approved: true,
      approval-block: block-height
    })
    
    ;; Update approval count
    (let (
      (new-approval-count (+ current-approvals u1))
    )
      (map-set fund-allocations allocation-id 
        (merge allocation {
          approval-count: new-approval-count,
          status: (if (>= new-approval-count required-approvals) "approved" "pending"),
          approved-block: (if (>= new-approval-count required-approvals) 
                           (some block-height) 
                           (get approved-block allocation))
        })
      )
    )
    
    (ok true)
  )
)

(define-public (release-funds (allocation-id uint))
  (let (
    (allocation (unwrap! (map-get? fund-allocations allocation-id) ERR-ALLOCATION-NOT-FOUND))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status allocation) "approved") (err u118))
    (asserts! (not (> block-height (get expiry-block allocation))) ERR-ALLOCATION-EXPIRED)
    
    ;; Transfer funds to recipient
    (try! (as-contract (stx-transfer? (get amount allocation) tx-sender (get recipient allocation))))
    
    ;; Update allocation status
    (map-set fund-allocations allocation-id 
      (merge allocation {
        status: "released",
        released-block: (some block-height)
      })
    )
    
    ;; Update totals
    (var-set total-released (+ (var-get total-released) (get amount allocation)))
    
    (ok true)
  )
)


;; Read-only Functions
(define-read-only (get-fund-summary)
  {
    total-funds: (var-get total-funds),
    total-allocated: (var-get total-allocated),
    total-released: (var-get total-released),
    available-funds: (- (var-get total-funds) (var-get total-allocated)),
    emergency-status: (var-get emergency-status),
    current-disaster-id: (var-get current-disaster-id),
    total-donations: (var-get donation-counter),
    total-allocations: (var-get allocation-counter)
  }
)

(define-read-only (get-disaster-info (disaster-id uint))
  (map-get? disaster-events disaster-id)
)

(define-read-only (get-donation-info (donation-id uint))
  (map-get? donations donation-id)
)

(define-read-only (get-allocation-info (allocation-id uint))
  (map-get? fund-allocations allocation-id)
)

(define-read-only (get-donor-total (donor principal))
  (default-to u0 (map-get? donor-totals donor))
)


(define-read-only (is-admin (user principal))
  (is-administrator user)
)

(define-read-only (get-allocation-approval 
  (allocation-id uint) 
  (admin principal)
)
  (map-get? allocation-approvals { allocation-id: allocation-id, admin: admin })
)

(define-read-only (get-disaster-stats (disaster-id uint))
  (match (map-get? disaster-events disaster-id)
    disaster
    (some {
      disaster-info: disaster,
      donor-count: (default-to u0 (map-get? donor-count-by-disaster disaster-id)),
      funding-percentage: (if (> (get target-amount disaster) u0)
                           (/ (* (get raised-amount disaster) u100) (get target-amount disaster))
                           u0)
    })
    none
  )
)

