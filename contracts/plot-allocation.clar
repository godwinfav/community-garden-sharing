;; Community Garden Plot Allocation Contract
;; Fair allocation of garden plots based on participation and need

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-PLOT-NOT-FOUND (err u101))
(define-constant ERR-PLOT-OCCUPIED (err u102))
(define-constant ERR-INVALID-PLOT (err u103))
(define-constant ERR-ALREADY-HAS-PLOT (err u104))
(define-constant ERR-INSUFFICIENT-PARTICIPATION (err u105))
(define-constant ERR-WAITING-LIST-FULL (err u106))
(define-constant MAX-PLOTS u100)
(define-constant MAX-WAITING-LIST u50)
(define-constant MIN-PARTICIPATION-SCORE u10)

;; Data Variables
(define-data-var plot-counter uint u0)
(define-data-var waiting-list-counter uint u0)
(define-data-var allocation-season uint u1)
(define-data-var contract-admin principal CONTRACT-OWNER)

;; Data Maps
(define-map plots
  { plot-id: uint }
  {
    owner: (optional principal),
    size-sqft: uint,
    location: (string-ascii 100),
    allocated-season: uint,
    status: (string-ascii 20),
    allocation-date: uint
  }
)

(define-map member-profiles
  { member: principal }
  {
    participation-score: uint,
    plots-held: uint,
    seasons-active: uint,
    maintenance-hours: uint,
    current-plot: (optional uint),
    registration-date: uint
  }
)

(define-map waiting-list
  { position: uint }
  {
    member: principal,
    requested-size: uint,
    priority-score: uint,
    request-date: uint,
    special-needs: (string-ascii 200)
  }
)

(define-map allocation-history
  { allocation-id: uint }
  {
    plot-id: uint,
    previous-owner: (optional principal),
    new-owner: principal,
    allocation-date: uint,
    allocation-reason: (string-ascii 100)
  }
)

(define-map season-config
  { season: uint }
  {
    start-date: uint,
    end-date: uint,
    allocation-open: bool,
    plots-available: uint
  }
)

;; Private Functions

(define-private (calculate-priority-score (member principal))
  (let (
    (profile (default-to
      { participation-score: u0, plots-held: u0, seasons-active: u0, maintenance-hours: u0, current-plot: none, registration-date: u0 }
      (map-get? member-profiles { member: member })
    ))
  )
    (+ (get participation-score profile)
       (* (get seasons-active profile) u5)
       (/ (get maintenance-hours profile) u10)
    )
  )
)

(define-private (is-member-eligible (member principal))
  (let (
    (profile (map-get? member-profiles { member: member }))
  )
    (match profile
      profile-data (and 
        (>= (get participation-score profile-data) MIN-PARTICIPATION-SCORE)
        (is-none (get current-plot profile-data))
      )
      false
    )
  )
)

(define-private (get-next-plot-id)
  (let (
    (current-id (var-get plot-counter))
  )
    (var-set plot-counter (+ current-id u1))
    current-id
  )
)

(define-private (get-next-waiting-position)
  (let (
    (current-pos (var-get waiting-list-counter))
  )
    (var-set waiting-list-counter (+ current-pos u1))
    current-pos
  )
)

;; Public Functions

(define-public (register-member (member principal) (initial-score uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? member-profiles { member: member })) (err u107))
    (ok (map-set member-profiles
      { member: member }
      {
        participation-score: initial-score,
        plots-held: u0,
        seasons-active: u0,
        maintenance-hours: u0,
        current-plot: none,
        registration-date: block-height
      }
    ))
  )
)

(define-public (create-plot (size-sqft uint) (location (string-ascii 100)))
  (let (
    (plot-id (get-next-plot-id))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (< plot-id MAX-PLOTS) (err u108))
    (ok (map-set plots
      { plot-id: plot-id }
      {
        owner: none,
        size-sqft: size-sqft,
        location: location,
        allocated-season: u0,
        status: "available",
        allocation-date: u0
      }
    ))
  )
)

(define-public (request-plot (requested-size uint) (special-needs (string-ascii 200)))
  (let (
    (member tx-sender)
    (position (get-next-waiting-position))
    (priority (calculate-priority-score member))
  )
    (asserts! (is-member-eligible member) ERR-INSUFFICIENT-PARTICIPATION)
    (asserts! (< position MAX-WAITING-LIST) ERR-WAITING-LIST-FULL)
    (ok (map-set waiting-list
      { position: position }
      {
        member: member,
        requested-size: requested-size,
        priority-score: priority,
        request-date: block-height,
        special-needs: special-needs
      }
    ))
  )
)

(define-public (allocate-plot (plot-id uint) (member principal))
  (let (
    (plot-info (unwrap! (map-get? plots { plot-id: plot-id }) ERR-PLOT-NOT-FOUND))
    (member-info (unwrap! (map-get? member-profiles { member: member }) (err u109)))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (is-none (get owner plot-info)) ERR-PLOT-OCCUPIED)
    (asserts! (is-none (get current-plot member-info)) ERR-ALREADY-HAS-PLOT)
    
    ;; Update plot information
    (map-set plots
      { plot-id: plot-id }
      (merge plot-info {
        owner: (some member),
        allocated-season: (var-get allocation-season),
        status: "allocated",
        allocation-date: block-height
      })
    )
    
    ;; Update member profile
    (map-set member-profiles
      { member: member }
      (merge member-info {
        plots-held: (+ (get plots-held member-info) u1),
        current-plot: (some plot-id)
      })
    )
    
    (ok plot-id)
  )
)

(define-public (release-plot (plot-id uint))
  (let (
    (plot-info (unwrap! (map-get? plots { plot-id: plot-id }) ERR-PLOT-NOT-FOUND))
    (current-owner (unwrap! (get owner plot-info) ERR-PLOT-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender current-owner) (is-eq tx-sender (var-get contract-admin))) ERR-UNAUTHORIZED)
    
    ;; Update plot status
    (map-set plots
      { plot-id: plot-id }
      (merge plot-info {
        owner: none,
        status: "available",
        allocation-date: u0
      })
    )
    
    ;; Update member profile
    (match (map-get? member-profiles { member: current-owner })
      member-info (map-set member-profiles
        { member: current-owner }
        (merge member-info {
          current-plot: none
        })
      )
      true
    )
    
    (ok plot-id)
  )
)

(define-public (update-participation-score (member principal) (score-change int))
  (let (
    (current-profile (unwrap! (map-get? member-profiles { member: member }) (err u109)))
    (current-score (get participation-score current-profile))
    (new-score (if (< score-change 0)
                  (if (> (to-uint (- 0 score-change)) current-score)
                      u0
                      (- current-score (to-uint (- 0 score-change))))
                  (+ current-score (to-uint score-change))))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (ok (map-set member-profiles
      { member: member }
      (merge current-profile {
        participation-score: new-score
      })
    ))
  )
)

(define-public (start-new-season)
  (let (
    (new-season (+ (var-get allocation-season) u1))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (var-set allocation-season new-season)
    (var-set waiting-list-counter u0) ;; Reset waiting list for new season
    (ok new-season)
  )
)

;; Read-only functions

(define-read-only (get-plot-info (plot-id uint))
  (map-get? plots { plot-id: plot-id })
)

(define-read-only (get-member-profile (member principal))
  (map-get? member-profiles { member: member })
)

(define-read-only (get-waiting-list-entry (position uint))
  (map-get? waiting-list { position: position })
)

(define-read-only (get-current-season)
  (var-get allocation-season)
)

(define-read-only (get-available-plots)
  (var-get plot-counter)
)

(define-read-only (is-plot-available (plot-id uint))
  (match (map-get? plots { plot-id: plot-id })
    plot-info (is-none (get owner plot-info))
    false
  )
)
