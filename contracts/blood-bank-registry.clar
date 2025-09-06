;; Blood Bank Registry Contract - Bloodnet System
;; Manages hospital and blood bank registration, verification, and credentialing

;; ================================
;; CONSTANTS & ERROR CODES
;; ================================

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-facility-type (err u105))
(define-constant err-verification-required (err u106))
(define-constant err-invalid-certification (err u107))

;; Facility types
(define-constant facility-hospital u1)
(define-constant facility-blood-bank u2)
(define-constant facility-blood-center u3)
(define-constant facility-trauma-center u4)
(define-constant facility-clinic u5)

;; Verification status
(define-constant status-pending u1)
(define-constant status-verified u2)
(define-constant status-suspended u3)
(define-constant status-revoked u4)

;; Certification levels
(define-constant cert-basic u1)
(define-constant cert-advanced u2)
(define-constant cert-trauma u3)
(define-constant cert-specialty u4)

;; Emergency priority levels
(define-constant priority-routine u1)
(define-constant priority-urgent u2)
(define-constant priority-emergency u3)
(define-constant priority-critical u4)

;; ================================
;; DATA STRUCTURES
;; ================================

;; Medical facility registration
(define-map medical-facilities
  principal
  {
    facility-name: (string-ascii 150),
    facility-type: uint,
    license-number: (string-ascii 50),
    location-address: (string-ascii 200),
    location-city: (string-ascii 100),
    location-state: (string-ascii 50),
    location-zip: (string-ascii 20),
    coordinates-lat: int,
    coordinates-lng: int,
    verification-status: uint,
    certification-level: uint,
    emergency-contact: (string-ascii 100),
    phone-number: (string-ascii 20),
    capacity-rating: uint,
    service-area-radius: uint,
    registered-at: uint,
    last-updated: uint,
    active-status: bool
  }
)

;; Facility certifications and accreditations
(define-map facility-certifications
  {facility: principal, cert-type: uint}
  {
    certification-name: (string-ascii 100),
    issuing-authority: (string-ascii 100),
    cert-number: (string-ascii 50),
    issue-date: uint,
    expiry-date: uint,
    verified: bool,
    verification-date: (optional uint)
  }
)

;; Emergency contact network
(define-map emergency-contacts
  {facility: principal, contact-type: uint}
  {
    contact-name: (string-ascii 100),
    contact-role: (string-ascii 50),
    phone-primary: (string-ascii 20),
    phone-backup: (string-ascii 20),
    email: (string-ascii 100),
    available-24-7: bool,
    priority-level: uint
  }
)

;; Facility service areas and capabilities
(define-map service-capabilities
  {facility: principal, service-type: uint}
  {
    service-name: (string-ascii 100),
    capacity-units: uint,
    current-availability: uint,
    specialized-equipment: bool,
    staff-certified: bool,
    emergency-capable: bool
  }
)

;; Blood type compatibility and specializations
(define-map blood-type-specialties
  {facility: principal, blood-type: uint}
  {
    processing-capability: bool,
    storage-capacity: uint,
    testing-capability: bool,
    rare-type-handling: bool,
    emergency-reserve: uint
  }
)

;; Facility network connections and partnerships
(define-map facility-partnerships
  {primary-facility: principal, partner-facility: principal}
  {
    partnership-type: uint,
    established-date: uint,
    service-agreement: (string-ascii 200),
    priority-level: uint,
    active-status: bool
  }
)

;; ================================
;; DATA VARIABLES
;; ================================

(define-data-var total-facilities uint u0)
(define-data-var verified-facilities uint u0)
(define-data-var system-active bool true)
(define-data-var next-cert-id uint u1)
(define-data-var emergency-response-active bool true)

;; ================================
;; PRIVATE FUNCTIONS
;; ================================

;; Validate facility type
(define-private (is-valid-facility-type (facility-type uint))
  (and (>= facility-type facility-hospital) (<= facility-type facility-clinic))
)

;; Calculate distance between two coordinates (simplified)
(define-private (calculate-distance (lat1 int) (lng1 int) (lat2 int) (lng2 int))
  (let (
    (lat-diff (if (> lat1 lat2) (- lat1 lat2) (- lat2 lat1)))
    (lng-diff (if (> lng1 lng2) (- lng1 lng2) (- lng2 lng1)))
  )
    (+ lat-diff lng-diff) ;; Simplified distance calculation
  )
)

;; Check if facility is within service area
(define-private (is-within-service-area (facility principal) (target-lat int) (target-lng int))
  (match (map-get? medical-facilities facility)
    facility-data
      (let (
        (distance (calculate-distance
          (get coordinates-lat facility-data)
          (get coordinates-lng facility-data)
          target-lat
          target-lng
        ))
        (service-radius (get service-area-radius facility-data))
      )
        (<= distance (to-int service-radius))
      )
    false
  )
)

;; Update facility verification status
(define-private (update-verification-status (facility principal) (new-status uint))
  (match (map-get? medical-facilities facility)
    facility-data
      (begin
        (map-set medical-facilities facility
          (merge facility-data {
            verification-status: new-status,
            last-updated: stacks-block-height
          })
        )
        ;; Update verified facilities count
        (if (and (not (is-eq (get verification-status facility-data) status-verified))
                 (is-eq new-status status-verified))
          (var-set verified-facilities (+ (var-get verified-facilities) u1))
          (if (and (is-eq (get verification-status facility-data) status-verified)
                   (not (is-eq new-status status-verified)))
            (var-set verified-facilities (- (var-get verified-facilities) u1))
            true
          )
        )
        true
      )
    false
  )
)

;; ================================
;; FACILITY REGISTRATION
;; ================================

;; Register new medical facility
(define-public (register-facility
  (facility-name (string-ascii 150))
  (facility-type uint)
  (license-number (string-ascii 50))
  (location-address (string-ascii 200))
  (location-city (string-ascii 100))
  (location-state (string-ascii 50))
  (location-zip (string-ascii 20))
  (coordinates-lat int)
  (coordinates-lng int)
  (emergency-contact (string-ascii 100))
  (phone-number (string-ascii 20))
  (capacity-rating uint)
  (service-area-radius uint)
)
  (begin
    (asserts! (var-get system-active) err-unauthorized)
    (asserts! (is-none (map-get? medical-facilities tx-sender)) err-already-exists)
    (asserts! (is-valid-facility-type facility-type) err-invalid-facility-type)
    (asserts! (> (len facility-name) u0) err-invalid-input)
    (asserts! (> (len license-number) u0) err-invalid-input)
    (asserts! (> capacity-rating u0) err-invalid-input)
    
    (map-set medical-facilities tx-sender {
      facility-name: facility-name,
      facility-type: facility-type,
      license-number: license-number,
      location-address: location-address,
      location-city: location-city,
      location-state: location-state,
      location-zip: location-zip,
      coordinates-lat: coordinates-lat,
      coordinates-lng: coordinates-lng,
      verification-status: status-pending,
      certification-level: cert-basic,
      emergency-contact: emergency-contact,
      phone-number: phone-number,
      capacity-rating: capacity-rating,
      service-area-radius: service-area-radius,
      registered-at: stacks-block-height,
      last-updated: stacks-block-height,
      active-status: true
    })
    
    (var-set total-facilities (+ (var-get total-facilities) u1))
    (ok true)
  )
)

;; Update facility information
(define-public (update-facility-info
  (facility-name (string-ascii 150))
  (location-address (string-ascii 200))
  (emergency-contact (string-ascii 100))
  (phone-number (string-ascii 20))
  (capacity-rating uint)
  (service-area-radius uint)
)
  (let ((facility-data (unwrap! (map-get? medical-facilities tx-sender) err-not-found)))
    (asserts! (var-get system-active) err-unauthorized)
    (asserts! (get active-status facility-data) err-unauthorized)
    (asserts! (> (len facility-name) u0) err-invalid-input)
    
    (map-set medical-facilities tx-sender
      (merge facility-data {
        facility-name: facility-name,
        location-address: location-address,
        emergency-contact: emergency-contact,
        phone-number: phone-number,
        capacity-rating: capacity-rating,
        service-area-radius: service-area-radius,
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

;; ================================
;; VERIFICATION & CERTIFICATION
;; ================================

;; Verify facility (admin only)
(define-public (verify-facility (facility principal) (certification-level uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? medical-facilities facility)) err-not-found)
    (asserts! (and (>= certification-level cert-basic) (<= certification-level cert-specialty)) err-invalid-certification)
    
    (let ((facility-data (unwrap! (map-get? medical-facilities facility) err-not-found)))
      (map-set medical-facilities facility
        (merge facility-data {
          verification-status: status-verified,
          certification-level: certification-level,
          last-updated: stacks-block-height
        })
      )
      
      (var-set verified-facilities (+ (var-get verified-facilities) u1))
      (ok true)
    )
  )
)

;; Add facility certification
(define-public (add-certification
  (cert-type uint)
  (certification-name (string-ascii 100))
  (issuing-authority (string-ascii 100))
  (cert-number (string-ascii 50))
  (issue-date uint)
  (expiry-date uint)
)
  (begin
    (asserts! (is-some (map-get? medical-facilities tx-sender)) err-not-found)
    (asserts! (> (len certification-name) u0) err-invalid-input)
    (asserts! (> (len cert-number) u0) err-invalid-input)
    (asserts! (< issue-date expiry-date) err-invalid-input)
    
    (map-set facility-certifications {facility: tx-sender, cert-type: cert-type} {
      certification-name: certification-name,
      issuing-authority: issuing-authority,
      cert-number: cert-number,
      issue-date: issue-date,
      expiry-date: expiry-date,
      verified: false,
      verification-date: none
    })
    
    (ok true)
  )
)

;; Verify certification (admin only)
(define-public (verify-certification (facility principal) (cert-type uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? facility-certifications {facility: facility, cert-type: cert-type})) err-not-found)
    
    (let ((cert-data (unwrap! (map-get? facility-certifications {facility: facility, cert-type: cert-type}) err-not-found)))
      (map-set facility-certifications {facility: facility, cert-type: cert-type}
        (merge cert-data {
          verified: true,
          verification-date: (some stacks-block-height)
        })
      )
      (ok true)
    )
  )
)

;; ================================
;; EMERGENCY & PARTNERSHIP MANAGEMENT
;; ================================

;; Add emergency contact
(define-public (add-emergency-contact
  (contact-type uint)
  (contact-name (string-ascii 100))
  (contact-role (string-ascii 50))
  (phone-primary (string-ascii 20))
  (phone-backup (string-ascii 20))
  (email (string-ascii 100))
  (available-24-7 bool)
  (priority-level uint)
)
  (begin
    (asserts! (is-some (map-get? medical-facilities tx-sender)) err-not-found)
    (asserts! (> (len contact-name) u0) err-invalid-input)
    (asserts! (and (>= priority-level priority-routine) (<= priority-level priority-critical)) err-invalid-input)
    
    (map-set emergency-contacts {facility: tx-sender, contact-type: contact-type} {
      contact-name: contact-name,
      contact-role: contact-role,
      phone-primary: phone-primary,
      phone-backup: phone-backup,
      email: email,
      available-24-7: available-24-7,
      priority-level: priority-level
    })
    (ok true)
  )
)

;; Establish facility partnership
(define-public (create-partnership
  (partner-facility principal)
  (partnership-type uint)
  (service-agreement (string-ascii 200))
  (priority-level uint)
)
  (begin
    (asserts! (is-some (map-get? medical-facilities tx-sender)) err-not-found)
    (asserts! (is-some (map-get? medical-facilities partner-facility)) err-not-found)
    (asserts! (not (is-eq tx-sender partner-facility)) err-invalid-input)
    (asserts! (and (>= priority-level priority-routine) (<= priority-level priority-critical)) err-invalid-input)
    
    (map-set facility-partnerships {primary-facility: tx-sender, partner-facility: partner-facility} {
      partnership-type: partnership-type,
      established-date: stacks-block-height,
      service-agreement: service-agreement,
      priority-level: priority-level,
      active-status: true
    })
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

;; Suspend facility (admin only)
(define-public (suspend-facility (facility principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? medical-facilities facility)) err-not-found)
    
    (update-verification-status facility status-suspended)
    (ok true)
  )
)

;; ================================
;; READ-ONLY FUNCTIONS
;; ================================

;; Get facility information
(define-read-only (get-facility (facility principal))
  (map-get? medical-facilities facility)
)

;; Get facility certification
(define-read-only (get-certification (facility principal) (cert-type uint))
  (map-get? facility-certifications {facility: facility, cert-type: cert-type})
)

;; Get emergency contact
(define-read-only (get-emergency-contact (facility principal) (contact-type uint))
  (map-get? emergency-contacts {facility: facility, contact-type: contact-type})
)

;; Get partnership details
(define-read-only (get-partnership (primary-facility principal) (partner-facility principal))
  (map-get? facility-partnerships {primary-facility: primary-facility, partner-facility: partner-facility})
)

;; Check if facility is verified
(define-read-only (is-facility-verified (facility principal))
  (match (map-get? medical-facilities facility)
    facility-data (is-eq (get verification-status facility-data) status-verified)
    false
  )
)

;; Check if facility is in service area
(define-read-only (is-in-service-area (facility principal) (target-lat int) (target-lng int))
  (is-within-service-area facility target-lat target-lng)
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-facilities: (var-get total-facilities),
    verified-facilities: (var-get verified-facilities),
    system-active: (var-get system-active),
    emergency-response-active: (var-get emergency-response-active)
  }
)

