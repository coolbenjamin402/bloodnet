;; Inventory Oracle Contract - Bloodnet System
;; Real-time blood inventory tracking and emergency supply coordination

;; ================================
;; CONSTANTS & ERROR CODES
;; ================================

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-insufficient-supply (err u204))
(define-constant err-facility-not-verified (err u205))
(define-constant err-expired-product (err u206))
(define-constant err-invalid-blood-type (err u207))
(define-constant err-emergency-priority-required (err u208))

;; Blood type constants
(define-constant blood-type-o-negative u1)
(define-constant blood-type-o-positive u2)
(define-constant blood-type-a-negative u3)
(define-constant blood-type-a-positive u4)
(define-constant blood-type-b-negative u5)
(define-constant blood-type-b-positive u6)
(define-constant blood-type-ab-negative u7)
(define-constant blood-type-ab-positive u8)

;; Product types
(define-constant product-whole-blood u1)
(define-constant product-red-cells u2)
(define-constant product-platelets u3)
(define-constant product-plasma u4)
(define-constant product-cryoprecipitate u5)

;; Alert levels
(define-constant alert-normal u1)
(define-constant alert-low u2)
(define-constant alert-critical u3)
(define-constant alert-emergency u4)

;; Request priority
(define-constant priority-routine u1)
(define-constant priority-urgent u2)
(define-constant priority-emergency u3)
(define-constant priority-critical u4)

;; Transfer status
(define-constant status-pending u1)
(define-constant status-approved u2)
(define-constant status-in-transit u3)
(define-constant status-completed u4)
(define-constant status-cancelled u5)

;; ================================
;; DATA STRUCTURES
;; ================================

;; Blood inventory by facility and type
(define-map blood-inventory
  {facility: principal, blood-type: uint, product-type: uint}
  {
    current-units: uint,
    reserved-units: uint,
    minimum-threshold: uint,
    critical-threshold: uint,
    expiry-date: uint,
    last-updated: uint,
    testing-complete: bool,
    quality-certified: bool
  }
)

;; Emergency blood requests
(define-map emergency-requests
  uint
  {
    requesting-facility: principal,
    blood-type: uint,
    product-type: uint,
    units-needed: uint,
    priority-level: uint,
    patient-condition: (string-ascii 200),
    requested-at: uint,
    deadline: uint,
    status: uint,
    assigned-supplier: (optional principal),
    fulfilled-units: uint
  }
)

;; Blood transfer transactions
(define-map blood-transfers
  uint
  {
    transfer-id: uint,
    from-facility: principal,
    to-facility: principal,
    blood-type: uint,
    product-type: uint,
    units-transferred: uint,
    transfer-date: uint,
    expiry-date: uint,
    priority-level: uint,
    transport-method: (string-ascii 100),
    status: uint,
    verified-received: bool,
    quality-check-passed: bool
  }
)

;; Supply alerts and notifications
(define-map supply-alerts
  {facility: principal, blood-type: uint, product-type: uint}
  {
    alert-level: uint,
    triggered-at: uint,
    current-supply: uint,
    threshold-breached: uint,
    estimated-depletion: uint,
    alert-sent: bool,
    resolved: bool
  }
)

;; Donor matching and compatibility
(define-map donor-compatibility
  {donor-blood-type: uint, recipient-blood-type: uint}
  {
    compatible: bool,
    emergency-compatible: bool,
    plasma-compatible: bool,
    platelet-compatible: bool,
    universal-donor: bool
  }
)

;; Historical supply patterns
(define-map supply-history
  {facility: principal, blood-type: uint, date-bucket: uint}
  {
    units-received: uint,
    units-used: uint,
    units-expired: uint,
    emergency-requests: uint,
    average-daily-usage: uint
  }
)

;; ================================
;; DATA VARIABLES
;; ================================

(define-data-var next-request-id uint u1)
(define-data-var next-transfer-id uint u1)
(define-data-var total-emergency-requests uint u0)
(define-data-var total-transfers uint u0)
(define-data-var system-active bool true)
(define-data-var oracle-verified bool true)
(define-data-var last-system-update uint u0)

;; ================================
;; PRIVATE FUNCTIONS
;; ================================

;; Validate blood type
(define-private (is-valid-blood-type (blood-type uint))
  (and (>= blood-type blood-type-o-negative) (<= blood-type blood-type-ab-positive))
)

;; Validate product type
(define-private (is-valid-product-type (product-type uint))
  (and (>= product-type product-whole-blood) (<= product-type product-cryoprecipitate))
)

;; Check if blood product is expired
(define-private (is-product-expired (expiry-date uint))
  (> stacks-block-height expiry-date)
)

;; Calculate alert level based on inventory
(define-private (calculate-alert-level (current-units uint) (minimum-threshold uint) (critical-threshold uint))
  (if (<= current-units critical-threshold)
    alert-emergency
    (if (<= current-units minimum-threshold)
      alert-critical
      (if (<= current-units (+ minimum-threshold (/ minimum-threshold u2)))
        alert-low
        alert-normal
      )
    )
  )
)

;; Update supply alert status
(define-private (update-supply-alert (facility principal) (blood-type uint) (product-type uint) (current-supply uint) (minimum-threshold uint) (critical-threshold uint))
  (let (
    (alert-level (calculate-alert-level current-supply minimum-threshold critical-threshold))
  )
    (if (or (is-eq alert-level alert-critical) (is-eq alert-level alert-emergency))
      (map-set supply-alerts {facility: facility, blood-type: blood-type, product-type: product-type} {
        alert-level: alert-level,
        triggered-at: stacks-block-height,
        current-supply: current-supply,
        threshold-breached: (if (is-eq alert-level alert-emergency) critical-threshold minimum-threshold),
        estimated-depletion: (+ stacks-block-height u144), ;; Estimate 24 hours
        alert-sent: true,
        resolved: false
      })
      true
    )
  )
)

;; Check blood compatibility for transfusion
(define-private (check-compatibility (donor-type uint) (recipient-type uint))
  (or
    (is-eq donor-type blood-type-o-negative) ;; Universal donor
    (is-eq donor-type recipient-type) ;; Same type
    (and (is-eq recipient-type blood-type-ab-positive) ;; Universal recipient
         (or (is-eq donor-type blood-type-a-positive)
             (is-eq donor-type blood-type-b-positive)
             (is-eq donor-type blood-type-ab-positive)))
  )
)

;; ================================
;; INVENTORY MANAGEMENT
;; ================================

;; Update blood inventory levels
(define-public (update-inventory
  (blood-type uint)
  (product-type uint)
  (current-units uint)
  (minimum-threshold uint)
  (critical-threshold uint)
  (expiry-date uint)
  (testing-complete bool)
  (quality-certified bool)
)
  (begin
    (asserts! (var-get system-active) err-unauthorized)
    (asserts! (is-valid-blood-type blood-type) err-invalid-blood-type)
    (asserts! (is-valid-product-type product-type) err-invalid-input)
    (asserts! (> expiry-date stacks-block-height) err-expired-product)
    (asserts! (< critical-threshold minimum-threshold) err-invalid-input)
    
    ;; Get existing inventory or create new
    (let (
      (existing-inventory (map-get? blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}))
      (reserved-units (match existing-inventory
        inventory (get reserved-units inventory)
        u0
      ))
    )
      ;; Update inventory record
      (map-set blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type} {
        current-units: current-units,
        reserved-units: reserved-units,
        minimum-threshold: minimum-threshold,
        critical-threshold: critical-threshold,
        expiry-date: expiry-date,
        last-updated: stacks-block-height,
        testing-complete: testing-complete,
        quality-certified: quality-certified
      })
      
      ;; Update supply alerts if needed
      (update-supply-alert tx-sender blood-type product-type current-units minimum-threshold critical-threshold)
      
      (var-set last-system-update stacks-block-height)
      (ok true)
    )
  )
)

;; Reserve blood units for specific request
(define-public (reserve-blood-units
  (blood-type uint)
  (product-type uint)
  (units-to-reserve uint)
)
  (let (
    (inventory (unwrap! (map-get? blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}) err-not-found))
    (available-units (- (get current-units inventory) (get reserved-units inventory)))
  )
    (asserts! (>= available-units units-to-reserve) err-insufficient-supply)
    (asserts! (not (is-product-expired (get expiry-date inventory))) err-expired-product)
    
    (map-set blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}
      (merge inventory {
        reserved-units: (+ (get reserved-units inventory) units-to-reserve),
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Release reserved blood units
(define-public (release-reserved-units
  (blood-type uint)
  (product-type uint)
  (units-to-release uint)
)
  (let (
    (inventory (unwrap! (map-get? blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}) err-not-found))
  )
    (asserts! (>= (get reserved-units inventory) units-to-release) err-insufficient-supply)
    
    (map-set blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}
      (merge inventory {
        reserved-units: (- (get reserved-units inventory) units-to-release),
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

;; ================================
;; EMERGENCY REQUEST SYSTEM
;; ================================

;; Submit emergency blood request
(define-public (submit-emergency-request
  (blood-type uint)
  (product-type uint)
  (units-needed uint)
  (priority-level uint)
  (patient-condition (string-ascii 200))
  (deadline uint)
)
  (let (
    (request-id (var-get next-request-id))
  )
    (asserts! (var-get system-active) err-unauthorized)
    (asserts! (is-valid-blood-type blood-type) err-invalid-blood-type)
    (asserts! (is-valid-product-type product-type) err-invalid-input)
    (asserts! (> units-needed u0) err-invalid-input)
    (asserts! (and (>= priority-level priority-routine) (<= priority-level priority-critical)) err-invalid-input)
    (asserts! (> deadline stacks-block-height) err-invalid-input)
    
    (map-set emergency-requests request-id {
      requesting-facility: tx-sender,
      blood-type: blood-type,
      product-type: product-type,
      units-needed: units-needed,
      priority-level: priority-level,
      patient-condition: patient-condition,
      requested-at: stacks-block-height,
      deadline: deadline,
      status: status-pending,
      assigned-supplier: none,
      fulfilled-units: u0
    })
    
    (var-set next-request-id (+ request-id u1))
    (var-set total-emergency-requests (+ (var-get total-emergency-requests) u1))
    
    (ok request-id)
  )
)

;; Fulfill emergency request
(define-public (fulfill-emergency-request
  (request-id uint)
  (units-to-fulfill uint)
)
  (let (
    (request (unwrap! (map-get? emergency-requests request-id) err-not-found))
    (blood-type (get blood-type request))
    (product-type (get product-type request))
    (inventory (unwrap! (map-get? blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}) err-not-found))
    (available-units (- (get current-units inventory) (get reserved-units inventory)))
  )
    (asserts! (is-eq (get status request) status-pending) err-unauthorized)
    (asserts! (>= available-units units-to-fulfill) err-insufficient-supply)
    (asserts! (not (is-product-expired (get expiry-date inventory))) err-expired-product)
    (asserts! (<= units-to-fulfill (- (get units-needed request) (get fulfilled-units request))) err-invalid-input)
    
    ;; Update inventory
    (map-set blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}
      (merge inventory {
        current-units: (- (get current-units inventory) units-to-fulfill),
        last-updated: stacks-block-height
      })
    )
    
    ;; Update request
    (let (
      (new-fulfilled (+ (get fulfilled-units request) units-to-fulfill))
      (new-status (if (>= new-fulfilled (get units-needed request)) status-completed status-approved))
    )
      (map-set emergency-requests request-id
        (merge request {
          fulfilled-units: new-fulfilled,
          status: new-status,
          assigned-supplier: (some tx-sender)
        })
      )
    )
    
    (ok true)
  )
)

;; ================================
;; BLOOD TRANSFER COORDINATION
;; ================================

;; Initiate blood transfer between facilities
(define-public (initiate-transfer
  (to-facility principal)
  (blood-type uint)
  (product-type uint)
  (units-to-transfer uint)
  (priority-level uint)
  (transport-method (string-ascii 100))
)
  (let (
    (transfer-id (var-get next-transfer-id))
    (inventory (unwrap! (map-get? blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}) err-not-found))
    (available-units (- (get current-units inventory) (get reserved-units inventory)))
  )
    (asserts! (>= available-units units-to-transfer) err-insufficient-supply)
    (asserts! (not (is-product-expired (get expiry-date inventory))) err-expired-product)
    (asserts! (and (>= priority-level priority-routine) (<= priority-level priority-critical)) err-invalid-input)
    
    ;; Create transfer record
    (map-set blood-transfers transfer-id {
      transfer-id: transfer-id,
      from-facility: tx-sender,
      to-facility: to-facility,
      blood-type: blood-type,
      product-type: product-type,
      units-transferred: units-to-transfer,
      transfer-date: stacks-block-height,
      expiry-date: (get expiry-date inventory),
      priority-level: priority-level,
      transport-method: transport-method,
      status: status-pending,
      verified-received: false,
      quality-check-passed: false
    })
    
    ;; Reserve units for transfer
    (map-set blood-inventory {facility: tx-sender, blood-type: blood-type, product-type: product-type}
      (merge inventory {
        reserved-units: (+ (get reserved-units inventory) units-to-transfer),
        last-updated: stacks-block-height
      })
    )
    
    (var-set next-transfer-id (+ transfer-id u1))
    (var-set total-transfers (+ (var-get total-transfers) u1))
    
    (ok transfer-id)
  )
)

;; Confirm transfer receipt
(define-public (confirm-transfer-receipt (transfer-id uint) (quality-check-passed bool))
  (let (
    (transfer (unwrap! (map-get? blood-transfers transfer-id) err-not-found))
  )
    (asserts! (is-eq tx-sender (get to-facility transfer)) err-unauthorized)
    (asserts! (is-eq (get status transfer) status-pending) err-unauthorized)
    
    (map-set blood-transfers transfer-id
      (merge transfer {
        status: status-completed,
        verified-received: true,
        quality-check-passed: quality-check-passed
      })
    )
    
    ;; Add to receiving facility inventory if quality passed
    (if quality-check-passed
      (let (
        (receiving-inventory (default-to
          {current-units: u0, reserved-units: u0, minimum-threshold: u10, critical-threshold: u5, expiry-date: (get expiry-date transfer), last-updated: u0, testing-complete: true, quality-certified: true}
          (map-get? blood-inventory {facility: tx-sender, blood-type: (get blood-type transfer), product-type: (get product-type transfer)})
        ))
      )
        (map-set blood-inventory {facility: tx-sender, blood-type: (get blood-type transfer), product-type: (get product-type transfer)}
          (merge receiving-inventory {
            current-units: (+ (get current-units receiving-inventory) (get units-transferred transfer)),
            last-updated: stacks-block-height
          })
        )
      )
      true
    )
    
    (ok true)
  )
)

;; ================================
;; SYSTEM ADMINISTRATION
;; ================================

;; Toggle system status (owner only)
(define-public (toggle-system-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-active (not (var-get system-active)))
    (ok (var-get system-active))
  )
)

;; ================================
;; READ-ONLY FUNCTIONS
;; ================================

;; Get blood inventory
(define-read-only (get-inventory (facility principal) (blood-type uint) (product-type uint))
  (map-get? blood-inventory {facility: facility, blood-type: blood-type, product-type: product-type})
)

;; Get emergency request details
(define-read-only (get-emergency-request (request-id uint))
  (map-get? emergency-requests request-id)
)

;; Get transfer details
(define-read-only (get-transfer (transfer-id uint))
  (map-get? blood-transfers transfer-id)
)

;; Get supply alert
(define-read-only (get-supply-alert (facility principal) (blood-type uint) (product-type uint))
  (map-get? supply-alerts {facility: facility, blood-type: blood-type, product-type: product-type})
)

;; Check blood compatibility
(define-read-only (is-blood-compatible (donor-type uint) (recipient-type uint))
  (check-compatibility donor-type recipient-type)
)

;; Get available units
(define-read-only (get-available-units (facility principal) (blood-type uint) (product-type uint))
  (match (map-get? blood-inventory {facility: facility, blood-type: blood-type, product-type: product-type})
    inventory (- (get current-units inventory) (get reserved-units inventory))
    u0
  )
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-emergency-requests: (var-get total-emergency-requests),
    total-transfers: (var-get total-transfers),
    system-active: (var-get system-active),
    oracle-verified: (var-get oracle-verified),
    last-system-update: (var-get last-system-update)
  }
)

