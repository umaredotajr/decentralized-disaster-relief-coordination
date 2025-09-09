;; resource-allocator.clar
;; Decentralized resource allocation and coordination contract
;; Manages resource requests, allocation priorities, and distribution coordination

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-INVALID-AMOUNT (err u201))
(define-constant ERR-RESOURCE-NOT-FOUND (err u202))
(define-constant ERR-ORGANIZATION-NOT-FOUND (err u203))
(define-constant ERR-INVALID-PRIORITY (err u204))
(define-constant ERR-REQUEST-NOT-FOUND (err u205))
(define-constant ERR-INSUFFICIENT-RESOURCES (err u206))
(define-constant ERR-INVALID-STATUS (err u207))
(define-constant ERR-ALLOCATION-CONFLICT (err u208))
(define-constant ERR-ORGANIZATION-NOT-VERIFIED (err u209))
(define-constant ERR-DUPLICATE-REQUEST (err u210))
(define-constant ERR-REQUEST-EXPIRED (err u211))
(define-constant ERR-INVALID-LOCATION (err u212))
(define-constant ERR-RESOURCE-EXPIRED (err u213))

(define-constant MAX-PRIORITY u5)
(define-constant MIN-PRIORITY u1)
(define-constant REQUEST-EXPIRY-BLOCKS u288) ;; ~48 hours
(define-constant RESOURCE-EXPIRY-BLOCKS u1440) ;; ~10 days
(define-constant MAX-ORGANIZATIONS u100)
(define-constant MAX-RESOURCES-PER-REQUEST u10)

;; Resource types
(define-constant RESOURCE-MEDICAL "medical-supplies")
(define-constant RESOURCE-FOOD "food")
(define-constant RESOURCE-WATER "water")
(define-constant RESOURCE-SHELTER "shelter")
(define-constant RESOURCE-TRANSPORT "transport")
(define-constant RESOURCE-PERSONNEL "personnel")
(define-constant RESOURCE-EQUIPMENT "equipment")
(define-constant RESOURCE-COMMUNICATION "communication")

;; Data Variables
(define-data-var organization-counter uint u0)
(define-data-var resource-counter uint u0)
(define-data-var request-counter uint u0)
(define-data-var allocation-counter uint u0)
(define-data-var active-disaster-id uint u0)
(define-data-var total-organizations uint u0)
(define-data-var verified-organizations uint u0)
(define-data-var admin-count uint u1)

;; Data Maps
(define-map administrators principal bool)
(define-map organizations
  uint
  {
    name: (string-ascii 100),
    contact-info: (string-ascii 200),
    organization-type: (string-ascii 50),
    location: (string-ascii 100),
    verification-status: (string-ascii 20), ;; pending, verified, rejected
    registration-block: uint,
    verified-block: (optional uint),
    reputation-score: uint,
    total-requests: uint,
    successful-allocations: uint,
    operator: principal
  }
)

(define-map organization-by-operator principal uint)
(define-map organization-verifiers uint (list 10 principal))

(define-map available-resources
  uint
  {
    resource-type: (string-ascii 30),
    quantity: uint,
    unit: (string-ascii 20),
    location: (string-ascii 100),
    expiry-block: (optional uint),
    quality-rating: uint, ;; 1-5
    provider-org: uint,
    added-block: uint,
    reserved-quantity: uint,
    status: (string-ascii 20) ;; available, reserved, depleted, expired
  }
)

(define-map resource-requests
  uint
  {
    requesting-org: uint,
    resource-type: (string-ascii 30),
    quantity-needed: uint,
    priority-level: uint, ;; 1-5 (5 = highest priority)
    location: (string-ascii 100),
    justification: (string-ascii 300),
    request-block: uint,
    expiry-block: uint,
    status: (string-ascii 20), ;; pending, approved, fulfilled, cancelled, expired
    assigned-resources: (list 10 uint),
    allocated-quantity: uint,
    disaster-id: uint
  }
)

(define-map resource-allocations
  uint
  {
    request-id: uint,
    resource-id: uint,
    allocated-quantity: uint,
    allocation-block: uint,
    status: (string-ascii 20), ;; allocated, delivered, cancelled
    delivery-deadline: uint,
    coordinator: principal,
    delivery-confirmation: (optional uint) ;; block when delivery confirmed
  }
)

(define-map priority-queue (list 100 uint) uint) ;; Request IDs sorted by priority
(define-map location-resources (string-ascii 100) (list 50 uint))
(define-map organization-requests uint (list 50 uint))
(define-map resource-type-availability (string-ascii 30) uint)

;; Performance tracking
(define-map organization-performance
  uint
  {
    response-time-avg: uint, ;; Average response time in blocks
    success-rate: uint, ;; Percentage of successful deliveries
    resource-efficiency: uint, ;; Resource utilization efficiency
    coordination-score: uint, ;; Coordination effectiveness
    last-updated: uint
  }
)

;; Initialize contract owner as first administrator
(map-set administrators CONTRACT-OWNER true)

;; Private Functions
(define-private (is-administrator (user principal))
  (default-to false (map-get? administrators user))
)

(define-private (is-valid-resource-type (resource-type (string-ascii 30)))
  (or
    (is-eq resource-type RESOURCE-MEDICAL)
    (or
      (is-eq resource-type RESOURCE-FOOD)
      (or
        (is-eq resource-type RESOURCE-WATER)
        (or
          (is-eq resource-type RESOURCE-SHELTER)
          (or
            (is-eq resource-type RESOURCE-TRANSPORT)
            (or
              (is-eq resource-type RESOURCE-PERSONNEL)
              (or
                (is-eq resource-type RESOURCE-EQUIPMENT)
                (is-eq resource-type RESOURCE-COMMUNICATION)
              )
            )
          )
        )
      )
    )
  )
)

(define-private (is-organization-verified (org-id uint))
  (match (map-get? organizations org-id)
    org (is-eq (get verification-status org) "verified")
    false
  )
)

(define-private (calculate-priority-score (priority uint) (request-block uint))
  ;; Higher priority and older requests get higher scores
  (+ (* priority u1000) (- block-height request-block))
)

(define-private (is-request-expired (request-id uint))
  (match (map-get? resource-requests request-id)
    request (> block-height (get expiry-block request))
    true
  )
)

(define-private (update-resource-availability (resource-type (string-ascii 30)))
  (let (
    (current-total (default-to u0 (map-get? resource-type-availability resource-type)))
  )
    ;; This would normally calculate total available resources of this type
    ;; For simplicity, we'll just increment the counter when resources are added
    (map-set resource-type-availability resource-type current-total)
    current-total
  )
)

(define-private (add-request-to-organization (org-id uint) (request-id uint))
  (let (
    (current-requests (default-to (list) (map-get? organization-requests org-id)))
  )
    (map-set organization-requests org-id
      (unwrap! (as-max-len? (append current-requests request-id) u50) false)
    )
  )
)

(define-private (calculate-allocation-efficiency (allocated uint) (requested uint))
  (if (> requested u0)
    (/ (* allocated u100) requested)
    u0
  )
)

;; Public Functions

;; Administrative Functions
(define-public (add-administrator (admin principal))
  (begin
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (not (is-administrator admin)) (err u250))
    (map-set administrators admin true)
    (var-set admin-count (+ (var-get admin-count) u1))
    (ok true)
  )
)

(define-public (set-active-disaster (disaster-id uint))
  (begin
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (var-set active-disaster-id disaster-id)
    (ok true)
  )
)

;; Organization Management
(define-public (register-organization
  (name (string-ascii 100))
  (contact-info (string-ascii 200))
  (org-type (string-ascii 50))
  (location (string-ascii 100))
)
  (let (
    (org-id (+ (var-get organization-counter) u1))
  )
    (asserts! (> (len name) u0) (err u251))
    (asserts! (> (len location) u0) ERR-INVALID-LOCATION)
    (asserts! (is-none (map-get? organization-by-operator tx-sender)) (err u252))
    
    (map-set organizations org-id {
      name: name,
      contact-info: contact-info,
      organization-type: org-type,
      location: location,
      verification-status: "pending",
      registration-block: block-height,
      verified-block: none,
      reputation-score: u50, ;; Start with neutral score
      total-requests: u0,
      successful-allocations: u0,
      operator: tx-sender
    })
    
    (map-set organization-by-operator tx-sender org-id)
    (var-set organization-counter org-id)
    (var-set total-organizations (+ (var-get total-organizations) u1))
    
    (ok org-id)
  )
)

(define-public (verify-organization (org-id uint) (approved bool))
  (let (
    (org (unwrap! (map-get? organizations org-id) ERR-ORGANIZATION-NOT-FOUND))
    (verifiers (default-to (list) (map-get? organization-verifiers org-id)))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get verification-status org) "pending") (err u253))
    
    ;; Add verifier to list if not already present
    (if (is-none (index-of verifiers tx-sender))
      (map-set organization-verifiers org-id
        (unwrap! (as-max-len? (append verifiers tx-sender) u10) (err u254))
      )
      false
    )
    
    (let (
      (updated-verifiers (default-to (list) (map-get? organization-verifiers org-id)))
      (verification-count (len updated-verifiers))
      (required-verifications (if (> (/ (var-get admin-count) u2) u1) (/ (var-get admin-count) u2) u1))
    )
      (if (and approved (>= verification-count required-verifications))
        (begin
          (map-set organizations org-id
            (merge org {
              verification-status: "verified",
              verified-block: (some block-height)
            })
          )
          (var-set verified-organizations (+ (var-get verified-organizations) u1))
        )
        (if (not approved)
          (map-set organizations org-id
            (merge org { verification-status: "rejected" })
          )
          false
        )
      )
    )
    
    (ok true)
  )
)

;; Resource Management
(define-public (add-resource
  (resource-type (string-ascii 30))
  (quantity uint)
  (unit (string-ascii 20))
  (location (string-ascii 100))
  (expiry-blocks (optional uint))
  (quality-rating uint)
)
  (let (
    (resource-id (+ (var-get resource-counter) u1))
    (org-id (unwrap! (map-get? organization-by-operator tx-sender) ERR-ORGANIZATION-NOT-FOUND))
  )
    (asserts! (is-valid-resource-type resource-type) (err u255))
    (asserts! (> quantity u0) ERR-INVALID-AMOUNT)
    (asserts! (and (>= quality-rating u1) (<= quality-rating u5)) (err u256))
    (asserts! (is-organization-verified org-id) ERR-ORGANIZATION-NOT-VERIFIED)
    
    (map-set available-resources resource-id {
      resource-type: resource-type,
      quantity: quantity,
      unit: unit,
      location: location,
      expiry-block: (match expiry-blocks
        blocks (some (+ block-height blocks))
        none
      ),
      quality-rating: quality-rating,
      provider-org: org-id,
      added-block: block-height,
      reserved-quantity: u0,
      status: "available"
    })
    
    (var-set resource-counter resource-id)
    
    ;; Update location-based tracking
    (let (
      (location-list (default-to (list) (map-get? location-resources location)))
    )
      (map-set location-resources location
        (unwrap! (as-max-len? (append location-list resource-id) u50) (err u257))
      )
    )
    
    ;; Update resource type availability
    (update-resource-availability resource-type)
    
    (ok resource-id)
  )
)

(define-public (update-resource-status (resource-id uint) (new-status (string-ascii 20)))
  (let (
    (resource (unwrap! (map-get? available-resources resource-id) ERR-RESOURCE-NOT-FOUND))
    (org-id (unwrap! (map-get? organization-by-operator tx-sender) ERR-ORGANIZATION-NOT-FOUND))
  )
    (asserts! (is-eq (get provider-org resource) org-id) ERR-UNAUTHORIZED)
    
    (map-set available-resources resource-id
      (merge resource { status: new-status })
    )
    
    (ok true)
  )
)

;; Resource Request Management
(define-public (request-resources
  (resource-type (string-ascii 30))
  (quantity-needed uint)
  (priority-level uint)
  (location (string-ascii 100))
  (justification (string-ascii 300))
)
  (let (
    (request-id (+ (var-get request-counter) u1))
    (org-id (unwrap! (map-get? organization-by-operator tx-sender) ERR-ORGANIZATION-NOT-FOUND))
    (org (unwrap! (map-get? organizations org-id) ERR-ORGANIZATION-NOT-FOUND))
  )
    (asserts! (is-organization-verified org-id) ERR-ORGANIZATION-NOT-VERIFIED)
    (asserts! (is-valid-resource-type resource-type) (err u258))
    (asserts! (> quantity-needed u0) ERR-INVALID-AMOUNT)
    (asserts! (and (>= priority-level MIN-PRIORITY) (<= priority-level MAX-PRIORITY)) ERR-INVALID-PRIORITY)
    (asserts! (> (len location) u0) ERR-INVALID-LOCATION)
    
    (map-set resource-requests request-id {
      requesting-org: org-id,
      resource-type: resource-type,
      quantity-needed: quantity-needed,
      priority-level: priority-level,
      location: location,
      justification: justification,
      request-block: block-height,
      expiry-block: (+ block-height REQUEST-EXPIRY-BLOCKS),
      status: "pending",
      assigned-resources: (list),
      allocated-quantity: u0,
      disaster-id: (var-get active-disaster-id)
    })
    
    (var-set request-counter request-id)
    
    ;; Update organization stats
    (map-set organizations org-id
      (merge org {
        total-requests: (+ (get total-requests org) u1)
      })
    )
    
    ;; Add to organization's request list
    (add-request-to-organization org-id request-id)
    
    (ok request-id)
  )
)

(define-public (approve-request (request-id uint))
  (let (
    (request (unwrap! (map-get? resource-requests request-id) ERR-REQUEST-NOT-FOUND))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status request) "pending") ERR-INVALID-STATUS)
    (asserts! (not (is-request-expired request-id)) ERR-REQUEST-EXPIRED)
    
    (map-set resource-requests request-id
      (merge request { status: "approved" })
    )
    
    (ok true)
  )
)

;; Resource Allocation
(define-public (allocate-resources (request-id uint) (resource-id uint) (quantity uint))
  (let (
    (request (unwrap! (map-get? resource-requests request-id) ERR-REQUEST-NOT-FOUND))
    (resource (unwrap! (map-get? available-resources resource-id) ERR-RESOURCE-NOT-FOUND))
    (allocation-id (+ (var-get allocation-counter) u1))
    (available-quantity (- (get quantity resource) (get reserved-quantity resource)))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status request) "approved") ERR-INVALID-STATUS)
    (asserts! (is-eq (get resource-type request) (get resource-type resource)) (err u259))
    (asserts! (> quantity u0) ERR-INVALID-AMOUNT)
    (asserts! (<= quantity available-quantity) ERR-INSUFFICIENT-RESOURCES)
    (asserts! (is-eq (get status resource) "available") ERR-INVALID-STATUS)
    
    ;; Create allocation record
    (map-set resource-allocations allocation-id {
      request-id: request-id,
      resource-id: resource-id,
      allocated-quantity: quantity,
      allocation-block: block-height,
      status: "allocated",
      delivery-deadline: (+ block-height u144), ;; 24 hour deadline
      coordinator: tx-sender,
      delivery-confirmation: none
    })
    
    ;; Update resource reservation
    (map-set available-resources resource-id
      (merge resource {
        reserved-quantity: (+ (get reserved-quantity resource) quantity),
        status: (if (is-eq (+ (get reserved-quantity resource) quantity) (get quantity resource))
                  "reserved"
                  "available")
      })
    )
    
    ;; Update request with allocation
    (let (
      (current-allocated (get allocated-quantity request))
      (new-allocated (+ current-allocated quantity))
      (assigned-list (get assigned-resources request))
    )
      (map-set resource-requests request-id
        (merge request {
          assigned-resources: (unwrap! (as-max-len? (append assigned-list resource-id) u10) (err u260)),
          allocated-quantity: new-allocated,
          status: (if (>= new-allocated (get quantity-needed request))
                    "fulfilled"
                    "approved")
        })
      )
    )
    
    (var-set allocation-counter allocation-id)
    
    (ok allocation-id)
  )
)

(define-public (confirm-delivery (allocation-id uint))
  (let (
    (allocation (unwrap! (map-get? resource-allocations allocation-id) ERR-RESOURCE-NOT-FOUND))
    (request (unwrap! (map-get? resource-requests (get request-id allocation)) ERR-REQUEST-NOT-FOUND))
    (requesting-org (get requesting-org request))
    (org (unwrap! (map-get? organizations requesting-org) ERR-ORGANIZATION-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get operator org)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status allocation) "allocated") ERR-INVALID-STATUS)
    
    ;; Update allocation status
    (map-set resource-allocations allocation-id
      (merge allocation {
        status: "delivered",
        delivery-confirmation: (some block-height)
      })
    )
    
    ;; Update organization performance
    (map-set organizations requesting-org
      (merge org {
        successful-allocations: (+ (get successful-allocations org) u1),
        reputation-score: (if (< (+ (get reputation-score org) u5) u100) (+ (get reputation-score org) u5) u100)
      })
    )
    
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-organization-info (org-id uint))
  (map-get? organizations org-id)
)

(define-read-only (get-organization-by-operator (operator principal))
  (map-get? organization-by-operator operator)
)

(define-read-only (get-resource-info (resource-id uint))
  (map-get? available-resources resource-id)
)

(define-read-only (get-request-info (request-id uint))
  (map-get? resource-requests request-id)
)

(define-read-only (get-allocation-info (allocation-id uint))
  (map-get? resource-allocations allocation-id)
)

(define-read-only (get-resources-by-location (location (string-ascii 100)))
  (default-to (list) (map-get? location-resources location))
)

(define-read-only (get-organization-requests (org-id uint))
  (default-to (list) (map-get? organization-requests org-id))
)

(define-read-only (get-resource-availability (resource-type (string-ascii 30)))
  (default-to u0 (map-get? resource-type-availability resource-type))
)

(define-read-only (get-system-stats)
  {
    total-organizations: (var-get total-organizations),
    verified-organizations: (var-get verified-organizations),
    total-resources: (var-get resource-counter),
    total-requests: (var-get request-counter),
    total-allocations: (var-get allocation-counter),
    active-disaster-id: (var-get active-disaster-id)
  }
)

(define-read-only (is-admin (user principal))
  (is-administrator user)
)

(define-read-only (get-organization-performance (org-id uint))
  (map-get? organization-performance org-id)
)

