;; Community Garden Harvest Distribution Contract
;; Transparent distribution of communal harvests to participants

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-HARVEST-NOT-FOUND (err u201))
(define-constant ERR-INVALID-QUANTITY (err u202))
(define-constant ERR-INSUFFICIENT-HARVEST (err u203))
(define-constant ERR-MEMBER-NOT-FOUND (err u204))
(define-constant ERR-DISTRIBUTION-CLOSED (err u205))
(define-constant ERR-ALREADY-CLAIMED (err u206))
(define-constant MAX-HARVESTS u1000)
(define-constant DISTRIBUTION-WINDOW u144) ;; ~24 hours in blocks
(define-constant MIN-CONTRIBUTION-SCORE u5)

;; Data Variables
(define-data-var harvest-counter uint u0)
(define-data-var distribution-counter uint u0)
(define-data-var current-season uint u1)
(define-data-var contract-admin principal CONTRACT-OWNER)

;; Data Maps
(define-map harvests
  { harvest-id: uint }
  {
    contributor: principal,
    crop-type: (string-ascii 50),
    quantity: uint,
    harvest-date: uint,
    quality-grade: (string-ascii 20),
    plot-id: uint,
    season: uint,
    verified: bool
  }
)

(define-map distribution-pools
  { pool-id: uint }
  {
    crop-type: (string-ascii 50),
    total-quantity: uint,
    available-quantity: uint,
    distribution-date: uint,
    participants-count: uint,
    status: (string-ascii 20),
    season: uint
  }
)

(define-map member-contributions
  { member: principal, season: uint }
  {
    total-harvests: uint,
    total-quantity: uint,
    contribution-score: uint,
    verified-harvests: uint,
    last-contribution: uint
  }
)

(define-map distribution-claims
  { member: principal, pool-id: uint }
  {
    allocated-share: uint,
    claimed-quantity: uint,
    claim-date: uint,
    claim-status: (string-ascii 20)
  }
)

(define-map harvest-verification
  { harvest-id: uint }
  {
    verifier: principal,
    verification-date: uint,
    quality-notes: (string-ascii 200),
    verified-quantity: uint
  }
)

(define-map seasonal-stats
  { season: uint }
  {
    total-harvests: uint,
    total-contributors: uint,
    distributions-completed: uint,
    waste-reduced: uint
  }
)

;; Private Functions

(define-private (calculate-member-share (member principal) (pool-id uint))
  (let (
    (pool-info (unwrap! (map-get? distribution-pools { pool-id: pool-id }) u0))
    (season (get season pool-info))
    (contribution (default-to
      { total-harvests: u0, total-quantity: u0, contribution-score: u0, verified-harvests: u0, last-contribution: u0 }
      (map-get? member-contributions { member: member, season: season })
    ))
    (total-pool-quantity (get total-quantity pool-info))
    (base-share (/ total-pool-quantity (get participants-count pool-info)))
    (score-multiplier (/ (get contribution-score contribution) u100))
  )
    (+ base-share (* base-share score-multiplier))
  )
)

(define-private (is-member-eligible (member principal) (season uint))
  (let (
    (contribution (map-get? member-contributions { member: member, season: season }))
  )
    (match contribution
      contrib-data (>= (get contribution-score contrib-data) MIN-CONTRIBUTION-SCORE)
      false
    )
  )
)

(define-private (update-seasonal-stats (season uint) (harvest-increment uint))
  (let (
    (current-stats (default-to
      { total-harvests: u0, total-contributors: u0, distributions-completed: u0, waste-reduced: u0 }
      (map-get? seasonal-stats { season: season })
    ))
  )
    (map-set seasonal-stats
      { season: season }
      (merge current-stats {
        total-harvests: (+ (get total-harvests current-stats) harvest-increment)
      })
    )
  )
)

(define-private (get-next-harvest-id)
  (let (
    (current-id (var-get harvest-counter))
  )
    (var-set harvest-counter (+ current-id u1))
    current-id
  )
)

(define-private (get-next-distribution-id)
  (let (
    (current-id (var-get distribution-counter))
  )
    (var-set distribution-counter (+ current-id u1))
    current-id
  )
)

;; Public Functions

(define-public (register-harvest (crop-type (string-ascii 50)) (quantity uint) (plot-id uint) (quality-grade (string-ascii 20)))
  (let (
    (harvest-id (get-next-harvest-id))
    (contributor tx-sender)
    (season (var-get current-season))
  )
    (asserts! (> quantity u0) ERR-INVALID-QUANTITY)
    (asserts! (< harvest-id MAX-HARVESTS) (err u207))
    
    ;; Register the harvest
    (map-set harvests
      { harvest-id: harvest-id }
      {
        contributor: contributor,
        crop-type: crop-type,
        quantity: quantity,
        harvest-date: block-height,
        quality-grade: quality-grade,
        plot-id: plot-id,
        season: season,
        verified: false
      }
    )
    
    ;; Update member contributions
    (let (
      (current-contrib (default-to
        { total-harvests: u0, total-quantity: u0, contribution-score: u0, verified-harvests: u0, last-contribution: u0 }
        (map-get? member-contributions { member: contributor, season: season })
      ))
    )
      (map-set member-contributions
        { member: contributor, season: season }
        (merge current-contrib {
          total-harvests: (+ (get total-harvests current-contrib) u1),
          total-quantity: (+ (get total-quantity current-contrib) quantity),
          last-contribution: block-height
        })
      )
    )
    
    ;; Update seasonal stats
    (update-seasonal-stats season u1)
    
    (ok harvest-id)
  )
)

(define-public (verify-harvest (harvest-id uint) (verified-quantity uint) (quality-notes (string-ascii 200)))
  (let (
    (harvest-info (unwrap! (map-get? harvests { harvest-id: harvest-id }) ERR-HARVEST-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (<= verified-quantity (get quantity harvest-info)) ERR-INVALID-QUANTITY)
    
    ;; Update harvest verification
    (map-set harvests
      { harvest-id: harvest-id }
      (merge harvest-info {
        verified: true,
        quantity: verified-quantity
      })
    )
    
    ;; Record verification details
    (map-set harvest-verification
      { harvest-id: harvest-id }
      {
        verifier: tx-sender,
        verification-date: block-height,
        quality-notes: quality-notes,
        verified-quantity: verified-quantity
      }
    )
    
    ;; Update member contribution score
    (let (
      (contributor (get contributor harvest-info))
      (season (get season harvest-info))
      (current-contrib (unwrap! (map-get? member-contributions { member: contributor, season: season }) ERR-MEMBER-NOT-FOUND))
    )
      (map-set member-contributions
        { member: contributor, season: season }
        (merge current-contrib {
          verified-harvests: (+ (get verified-harvests current-contrib) u1),
          contribution-score: (+ (get contribution-score current-contrib) u10)
        })
      )
    )
    
    (ok verified-quantity)
  )
)

(define-public (create-distribution-pool (crop-type (string-ascii 50)))
  (let (
    (pool-id (get-next-distribution-id))
    (season (var-get current-season))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    
    (ok (map-set distribution-pools
      { pool-id: pool-id }
      {
        crop-type: crop-type,
        total-quantity: u0,
        available-quantity: u0,
        distribution-date: block-height,
        participants-count: u0,
        status: "collecting",
        season: season
      }
    ))
  )
)

(define-public (add-to-distribution-pool (pool-id uint) (harvest-id uint))
  (let (
    (pool-info (unwrap! (map-get? distribution-pools { pool-id: pool-id }) ERR-HARVEST-NOT-FOUND))
    (harvest-info (unwrap! (map-get? harvests { harvest-id: harvest-id }) ERR-HARVEST-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (get verified harvest-info) (err u208))
    (asserts! (is-eq (get crop-type pool-info) (get crop-type harvest-info)) (err u209))
    
    ;; Update pool quantities
    (map-set distribution-pools
      { pool-id: pool-id }
      (merge pool-info {
        total-quantity: (+ (get total-quantity pool-info) (get quantity harvest-info)),
        available-quantity: (+ (get available-quantity pool-info) (get quantity harvest-info))
      })
    )
    
    (ok (get quantity harvest-info))
  )
)

(define-public (open-distribution (pool-id uint) (participants-count uint))
  (let (
    (pool-info (unwrap! (map-get? distribution-pools { pool-id: pool-id }) ERR-HARVEST-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status pool-info) "collecting") ERR-DISTRIBUTION-CLOSED)
    
    (ok (map-set distribution-pools
      { pool-id: pool-id }
      (merge pool-info {
        status: "open",
        participants-count: participants-count,
        distribution-date: block-height
      })
    ))
  )
)

(define-public (claim-distribution (pool-id uint))
  (let (
    (pool-info (unwrap! (map-get? distribution-pools { pool-id: pool-id }) ERR-HARVEST-NOT-FOUND))
    (member tx-sender)
    (season (get season pool-info))
    (allocated-share (calculate-member-share member pool-id))
  )
    (asserts! (is-eq (get status pool-info) "open") ERR-DISTRIBUTION-CLOSED)
    (asserts! (is-member-eligible member season) (err u210))
    (asserts! (<= (+ block-height DISTRIBUTION-WINDOW) (get distribution-date pool-info)) (err u211))
    (asserts! (is-none (map-get? distribution-claims { member: member, pool-id: pool-id })) ERR-ALREADY-CLAIMED)
    
    ;; Record the claim
    (map-set distribution-claims
      { member: member, pool-id: pool-id }
      {
        allocated-share: allocated-share,
        claimed-quantity: allocated-share,
        claim-date: block-height,
        claim-status: "claimed"
      }
    )
    
    ;; Update pool available quantity
    (map-set distribution-pools
      { pool-id: pool-id }
      (merge pool-info {
        available-quantity: (- (get available-quantity pool-info) allocated-share)
      })
    )
    
    (ok allocated-share)
  )
)

(define-public (start-new-season)
  (let (
    (new-season (+ (var-get current-season) u1))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (var-set current-season new-season)
    (ok new-season)
  )
)

;; Read-only functions

(define-read-only (get-harvest-info (harvest-id uint))
  (map-get? harvests { harvest-id: harvest-id })
)

(define-read-only (get-distribution-pool (pool-id uint))
  (map-get? distribution-pools { pool-id: pool-id })
)

(define-read-only (get-member-contributions (member principal) (season uint))
  (map-get? member-contributions { member: member, season: season })
)

(define-read-only (get-distribution-claim (member principal) (pool-id uint))
  (map-get? distribution-claims { member: member, pool-id: pool-id })
)

(define-read-only (get-seasonal-stats (season uint))
  (map-get? seasonal-stats { season: season })
)

(define-read-only (get-current-season)
  (var-get current-season)
)

(define-read-only (calculate-share (member principal) (pool-id uint))
  (calculate-member-share member pool-id)
)
