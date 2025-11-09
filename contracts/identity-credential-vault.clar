;; title: identity-credential-vault
;; version: 1.0.0
;; summary: Self-sovereign identity credential management
;; description: Manages verifiable credentials with privacy-preserving authentication and reputation scoring

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_CREDENTIAL (err u103))
(define-constant ERR_EXPIRED (err u104))

;; Credential types
(define-constant CRED_TYPE_IDENTITY u1)
(define-constant CRED_TYPE_EDUCATION u2)
(define-constant CRED_TYPE_PROFESSIONAL u3)
(define-constant CRED_TYPE_FINANCIAL u4)
(define-constant CRED_TYPE_GOVERNMENT u5)

;; Data Variables
(define-data-var total-identities uint u0)
(define-data-var total-credentials uint u0)
(define-data-var total-issuers uint u0)
(define-data-var total-verifications uint u0)

;; Data Maps

;; Identity profiles
(define-map identities
  principal
  {
    identity-hash: (buff 32),
    created-at: uint,
    last-updated: uint,
    reputation-score: uint,
    verified: bool,
    active: bool
  }
)

;; Credentials
(define-map credentials
  uint
  {
    credential-id: uint,
    holder: principal,
    issuer: principal,
    credential-type: uint,
    credential-hash: (buff 32),
    issued-at: uint,
    expires-at: uint,
    revoked: bool,
    public-data: (string-ascii 200)
  }
)

;; Credential issuers
(define-map issuers
  principal
  {
    issuer-name: (string-ascii 100),
    registered-at: uint,
    credentials-issued: uint,
    verified: bool,
    active: bool
  }
)

;; Credential verifications
(define-map verifications
  uint
  {
    verification-id: uint,
    credential-id: uint,
    verifier: principal,
    verified-at: uint,
    result: bool
  }
)

;; Reputation history
(define-map reputation-events
  { identity: principal, event-id: uint }
  {
    timestamp: uint,
    event-type: (string-ascii 50),
    score-change: int
  }
)

;; Shared credentials (selective disclosure)
(define-map shared-credentials
  { holder: principal, viewer: principal, credential-id: uint }
  {
    shared-at: uint,
    expires-at: uint,
    access-count: uint,
    active: bool
  }
)

;; Counters
(define-data-var verification-counter uint u0)
(define-data-var reputation-event-counter uint u0)

;; Public Functions

;; Create identity
(define-public (create-identity (identity-hash (buff 32)))
  (let
    (
      (identity tx-sender)
    )
    (asserts! (is-none (map-get? identities identity)) ERR_ALREADY_EXISTS)
    (map-set identities identity {
      identity-hash: identity-hash,
      created-at: burn-block-height,
      last-updated: burn-block-height,
      reputation-score: u50,
      verified: false,
      active: true
    })
    (var-set total-identities (+ (var-get total-identities) u1))
    (ok true)
  )
)

;; Register as issuer
(define-public (register-issuer (issuer-name (string-ascii 100)))
  (let
    (
      (issuer tx-sender)
    )
    (asserts! (is-none (map-get? issuers issuer)) ERR_ALREADY_EXISTS)
    (map-set issuers issuer {
      issuer-name: issuer-name,
      registered-at: burn-block-height,
      credentials-issued: u0,
      verified: false,
      active: true
    })
    (var-set total-issuers (+ (var-get total-issuers) u1))
    (ok true)
  )
)

;; Issue credential
(define-public (issue-credential
    (holder principal)
    (credential-type uint)
    (credential-hash (buff 32))
    (duration uint)
    (public-data (string-ascii 200))
  )
  (let
    (
      (issuer tx-sender)
      (issuer-data (unwrap! (map-get? issuers issuer) ERR_UNAUTHORIZED))
      (credential-id (+ (var-get total-credentials) u1))
      (expires-at (+ burn-block-height duration))
    )
    (asserts! (get active issuer-data) ERR_UNAUTHORIZED)
    (asserts! (is-some (map-get? identities holder)) ERR_NOT_FOUND)
    
    (map-set credentials credential-id {
      credential-id: credential-id,
      holder: holder,
      issuer: issuer,
      credential-type: credential-type,
      credential-hash: credential-hash,
      issued-at: burn-block-height,
      expires-at: expires-at,
      revoked: false,
      public-data: public-data
    })
    (map-set issuers issuer
      (merge issuer-data {
        credentials-issued: (+ (get credentials-issued issuer-data) u1)
      })
    )
    (var-set total-credentials credential-id)
    (ok credential-id)
  )
)

;; Verify credential
(define-public (verify-credential (credential-id uint))
  (let
    (
      (credential (unwrap! (map-get? credentials credential-id) ERR_NOT_FOUND))
      (verifier tx-sender)
      (verification-id (+ (var-get verification-counter) u1))
      (valid (and 
        (not (get revoked credential))
        (< burn-block-height (get expires-at credential))
      ))
    )
    (map-set verifications verification-id {
      verification-id: verification-id,
      credential-id: credential-id,
      verifier: verifier,
      verified-at: burn-block-height,
      result: valid
    })
    (var-set verification-counter verification-id)
    (var-set total-verifications (+ (var-get total-verifications) u1))
    (ok valid)
  )
)

;; Revoke credential
(define-public (revoke-credential (credential-id uint))
  (let
    (
      (credential (unwrap! (map-get? credentials credential-id) ERR_NOT_FOUND))
      (issuer tx-sender)
    )
    (asserts! (is-eq (get issuer credential) issuer) ERR_UNAUTHORIZED)
    (map-set credentials credential-id
      (merge credential { revoked: true })
    )
    (ok true)
  )
)

;; Share credential (selective disclosure)
(define-public (share-credential (credential-id uint) (viewer principal) (duration uint))
  (let
    (
      (holder tx-sender)
      (credential (unwrap! (map-get? credentials credential-id) ERR_NOT_FOUND))
      (expires-at (+ burn-block-height duration))
    )
    (asserts! (is-eq (get holder credential) holder) ERR_UNAUTHORIZED)
    (map-set shared-credentials { holder: holder, viewer: viewer, credential-id: credential-id } {
      shared-at: burn-block-height,
      expires-at: expires-at,
      access-count: u0,
      active: true
    })
    (ok true)
  )
)

;; Update reputation
(define-public (update-reputation (identity principal) (score-change int) (event-type (string-ascii 50)))
  (let
    (
      (identity-data (unwrap! (map-get? identities identity) ERR_NOT_FOUND))
      (event-id (+ (var-get reputation-event-counter) u1))
      (current-score (get reputation-score identity-data))
      (new-score (if (> score-change 0)
        (+ current-score (to-uint score-change))
        (if (> current-score (to-uint (* score-change -1)))
          (- current-score (to-uint (* score-change -1)))
          u0
        )
      ))
    )
    (map-set identities identity
      (merge identity-data { reputation-score: new-score })
    )
    (map-set reputation-events { identity: identity, event-id: event-id } {
      timestamp: burn-block-height,
      event-type: event-type,
      score-change: score-change
    })
    (var-set reputation-event-counter event-id)
    (ok new-score)
  )
)

;; Read-only Functions

(define-read-only (get-identity (identity principal))
  (ok (map-get? identities identity))
)

(define-read-only (get-credential (credential-id uint))
  (ok (map-get? credentials credential-id))
)

(define-read-only (get-issuer (issuer principal))
  (ok (map-get? issuers issuer))
)

(define-read-only (get-verification (verification-id uint))
  (ok (map-get? verifications verification-id))
)

(define-read-only (get-shared-credential (holder principal) (viewer principal) (credential-id uint))
  (ok (map-get? shared-credentials { holder: holder, viewer: viewer, credential-id: credential-id }))
)

(define-read-only (get-statistics)
  (ok {
    total-identities: (var-get total-identities),
    total-credentials: (var-get total-credentials),
    total-issuers: (var-get total-issuers),
    total-verifications: (var-get total-verifications)
  })
)
