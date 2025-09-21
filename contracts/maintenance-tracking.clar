;; Community Garden Maintenance Tracking Contract
;; Track community service hours for garden upkeep

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u300))
(define-constant ERR-TASK-NOT-FOUND (err u301))
(define-constant ERR-INVALID-HOURS (err u302))
(define-constant ERR-TASK-COMPLETED (err u303))
(define-constant ERR-TASK-NOT-ASSIGNED (err u304))
(define-constant ERR-MEMBER-NOT-FOUND (err u305))
(define-constant ERR-INSUFFICIENT-HOURS (err u306))
(define-constant MAX-TASKS u500)
(define-constant MAX-HOURS-PER-SESSION u12)
(define-constant MIN-VERIFICATION-HOURS u2)
(define-constant REWARD-POINTS-PER-HOUR u10)

;; Data Variables
(define-data-var task-counter uint u0)
(define-data-var session-counter uint u0)
(define-data-var current-season uint u1)
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var total-community-hours uint u0)

;; Data Maps
(define-map maintenance-tasks
  { task-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 300),
    category: (string-ascii 50),
    estimated-hours: uint,
    priority: (string-ascii 20),
    assigned-to: (optional principal),
    created-by: principal,
    creation-date: uint,
    completion-date: (optional uint),
    status: (string-ascii 20),
    verification-required: bool,
    season: uint
  }
)

(define-map work-sessions
  { session-id: uint }
  {
    worker: principal,
    task-id: uint,
    hours-logged: uint,
    work-date: uint,
    description: (string-ascii 200),
    verified: bool,
    verified-by: (optional principal),
    verification-date: (optional uint),
    quality-rating: (optional uint)
  }
)

(define-map member-stats
  { member: principal, season: uint }
  {
    total-hours: uint,
    verified-hours: uint,
    tasks-completed: uint,
    sessions-logged: uint,
    reward-points: uint,
    last-activity: uint,
    specializations: (list 5 (string-ascii 50))
  }
)

(define-map task-assignments
  { task-id: uint, member: principal }
  {
    assigned-date: uint,
    expected-completion: uint,
    progress-percentage: uint,
    notes: (string-ascii 200)
  }
)

(define-map community-recognition
  { member: principal, season: uint }
  {
    volunteer-of-month: bool,
    exceptional-contributions: uint,
    peer-nominations: uint,
    leadership-hours: uint
  }
)

(define-map seasonal-maintenance
  { season: uint }
  {
    total-tasks-created: uint,
    total-tasks-completed: uint,
    total-hours-logged: uint,
    active-volunteers: uint,
    maintenance-budget: uint
  }
)

;; Private Functions

(define-private (calculate-reward-points (hours uint) (quality-rating uint))
  (let (
    (base-points (* hours REWARD-POINTS-PER-HOUR))
    (quality-bonus (if (> quality-rating u3) (/ base-points u5) u0))
  )
    (+ base-points quality-bonus)
  )
)

(define-private (is-task-available (task-id uint))
  (match (map-get? maintenance-tasks { task-id: task-id })
    task-info (and
      (is-eq (get status task-info) "open")
      (is-none (get assigned-to task-info))
    )
    false
  )
)

(define-private (update-member-stats (member principal) (hours uint) (task-completed bool))
  (let (
    (season (var-get current-season))
    (current-stats (default-to
      { total-hours: u0, verified-hours: u0, tasks-completed: u0, sessions-logged: u0, reward-points: u0, last-activity: u0, specializations: (list) }
      (map-get? member-stats { member: member, season: season })
    ))
    (task-bonus (if task-completed u1 u0))
  )
    (map-set member-stats
      { member: member, season: season }
      (merge current-stats {
        total-hours: (+ (get total-hours current-stats) hours),
        sessions-logged: (+ (get sessions-logged current-stats) u1),
        tasks-completed: (+ (get tasks-completed current-stats) task-bonus),
        last-activity: block-height
      })
    )
  )
)

(define-private (get-next-task-id)
  (let (
    (current-id (var-get task-counter))
  )
    (var-set task-counter (+ current-id u1))
    current-id
  )
)

(define-private (get-next-session-id)
  (let (
    (current-id (var-get session-counter))
  )
    (var-set session-counter (+ current-id u1))
    current-id
  )
)

(define-private (update-seasonal-stats (task-created bool) (task-completed bool) (hours uint))
  (let (
    (season (var-get current-season))
    (current-stats (default-to
      { total-tasks-created: u0, total-tasks-completed: u0, total-hours-logged: u0, active-volunteers: u0, maintenance-budget: u0 }
      (map-get? seasonal-maintenance { season: season })
    ))
  )
    (map-set seasonal-maintenance
      { season: season }
      (merge current-stats {
        total-tasks-created: (+ (get total-tasks-created current-stats) (if task-created u1 u0)),
        total-tasks-completed: (+ (get total-tasks-completed current-stats) (if task-completed u1 u0)),
        total-hours-logged: (+ (get total-hours-logged current-stats) hours)
      })
    )
  )
)

;; Public Functions

(define-public (create-maintenance-task 
    (title (string-ascii 100)) 
    (description (string-ascii 300)) 
    (category (string-ascii 50))
    (estimated-hours uint) 
    (priority (string-ascii 20))
    (verification-required bool)
  )
  (let (
    (task-id (get-next-task-id))
    (creator tx-sender)
    (season (var-get current-season))
  )
    (asserts! (< task-id MAX-TASKS) (err u307))
    (asserts! (> estimated-hours u0) ERR-INVALID-HOURS)
    
    ;; Create the task
    (map-set maintenance-tasks
      { task-id: task-id }
      {
        title: title,
        description: description,
        category: category,
        estimated-hours: estimated-hours,
        priority: priority,
        assigned-to: none,
        created-by: creator,
        creation-date: block-height,
        completion-date: none,
        status: "open",
        verification-required: verification-required,
        season: season
      }
    )
    
    ;; Update seasonal stats
    (update-seasonal-stats true false u0)
    
    (ok task-id)
  )
)

(define-public (assign-task (task-id uint) (member principal))
  (let (
    (task-info (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR-TASK-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender (var-get contract-admin)) (is-eq tx-sender (get created-by task-info))) ERR-UNAUTHORIZED)
    (asserts! (is-task-available task-id) ERR-TASK-NOT-ASSIGNED)
    
    ;; Assign the task
    (map-set maintenance-tasks
      { task-id: task-id }
      (merge task-info {
        assigned-to: (some member),
        status: "assigned"
      })
    )
    
    ;; Record assignment details
    (map-set task-assignments
      { task-id: task-id, member: member }
      {
        assigned-date: block-height,
        expected-completion: (+ block-height (* (get estimated-hours task-info) u24)), ;; Rough estimation
        progress-percentage: u0,
        notes: ""
      }
    )
    
    (ok task-id)
  )
)

(define-public (log-work-session 
    (task-id uint) 
    (hours-worked uint) 
    (work-description (string-ascii 200))
  )
  (let (
    (session-id (get-next-session-id))
    (worker tx-sender)
    (task-info (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR-TASK-NOT-FOUND))
  )
    (asserts! (> hours-worked u0) ERR-INVALID-HOURS)
    (asserts! (<= hours-worked MAX-HOURS-PER-SESSION) ERR-INVALID-HOURS)
    (asserts! (or (is-none (get assigned-to task-info)) (is-eq (some worker) (get assigned-to task-info))) ERR-UNAUTHORIZED)
    
    ;; Log the work session
    (map-set work-sessions
      { session-id: session-id }
      {
        worker: worker,
        task-id: task-id,
        hours-logged: hours-worked,
        work-date: block-height,
        description: work-description,
        verified: false,
        verified-by: none,
        verification-date: none,
        quality-rating: none
      }
    )
    
    ;; Update member stats
    (update-member-stats worker hours-worked false)
    
    ;; Update total community hours
    (var-set total-community-hours (+ (var-get total-community-hours) hours-worked))
    
    ;; Update seasonal stats
    (update-seasonal-stats false false hours-worked)
    
    (ok session-id)
  )
)

(define-public (verify-work-session 
    (session-id uint) 
    (quality-rating uint) 
    (verification-notes (string-ascii 200))
  )
  (let (
    (session-info (unwrap! (map-get? work-sessions { session-id: session-id }) (err u308)))
    (worker (get worker session-info))
    (hours (get hours-logged session-info))
    (season (var-get current-season))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
    (asserts! (>= hours MIN-VERIFICATION-HOURS) ERR-INSUFFICIENT-HOURS)
    (asserts! (<= quality-rating u5) (err u309))
    (asserts! (not (get verified session-info)) (err u310))
    
    ;; Update session verification
    (map-set work-sessions
      { session-id: session-id }
      (merge session-info {
        verified: true,
        verified-by: (some tx-sender),
        verification-date: (some block-height),
        quality-rating: (some quality-rating)
      })
    )
    
    ;; Update member verified hours and reward points
    (let (
      (current-stats (unwrap! (map-get? member-stats { member: worker, season: season }) ERR-MEMBER-NOT-FOUND))
      (reward-points (calculate-reward-points hours quality-rating))
    )
      (map-set member-stats
        { member: worker, season: season }
        (merge current-stats {
          verified-hours: (+ (get verified-hours current-stats) hours),
          reward-points: (+ (get reward-points current-stats) reward-points)
        })
      )
    )
    
    (ok quality-rating)
  )
)

(define-public (complete-task (task-id uint))
  (let (
    (task-info (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR-TASK-NOT-FOUND))
    (assigned-member (unwrap! (get assigned-to task-info) ERR-TASK-NOT-ASSIGNED))
  )
    (asserts! (or (is-eq tx-sender assigned-member) (is-eq tx-sender (var-get contract-admin))) ERR-UNAUTHORIZED)
    (asserts! (not (is-eq (get status task-info) "completed")) ERR-TASK-COMPLETED)
    
    ;; Mark task as completed
    (map-set maintenance-tasks
      { task-id: task-id }
      (merge task-info {
        status: "completed",
        completion-date: (some block-height)
      })
    )
    
    ;; Update member stats for task completion
    (update-member-stats assigned-member u0 true)
    
    ;; Update seasonal stats
    (update-seasonal-stats false true u0)
    
    (ok task-id)
  )
)

(define-public (volunteer-for-task (task-id uint))
  (let (
    (task-info (unwrap! (map-get? maintenance-tasks { task-id: task-id }) ERR-TASK-NOT-FOUND))
    (volunteer tx-sender)
  )
    (asserts! (is-task-available task-id) ERR-TASK-NOT-ASSIGNED)
    
    ;; Auto-assign to volunteer
    (map-set maintenance-tasks
      { task-id: task-id }
      (merge task-info {
        assigned-to: (some volunteer),
        status: "assigned"
      })
    )
    
    ;; Record assignment
    (map-set task-assignments
      { task-id: task-id, member: volunteer }
      {
        assigned-date: block-height,
        expected-completion: (+ block-height (* (get estimated-hours task-info) u24)),
        progress-percentage: u0,
        notes: "Self-assigned volunteer"
      }
    )
    
    (ok task-id)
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

(define-read-only (get-task-info (task-id uint))
  (map-get? maintenance-tasks { task-id: task-id })
)

(define-read-only (get-work-session (session-id uint))
  (map-get? work-sessions { session-id: session-id })
)

(define-read-only (get-member-stats (member principal) (season uint))
  (map-get? member-stats { member: member, season: season })
)

(define-read-only (get-task-assignment (task-id uint) (member principal))
  (map-get? task-assignments { task-id: task-id, member: member })
)

(define-read-only (get-seasonal-maintenance (season uint))
  (map-get? seasonal-maintenance { season: season })
)

(define-read-only (get-current-season)
  (var-get current-season)
)

(define-read-only (get-total-community-hours)
  (var-get total-community-hours)
)

(define-read-only (is-task-available-check (task-id uint))
  (is-task-available task-id)
)
