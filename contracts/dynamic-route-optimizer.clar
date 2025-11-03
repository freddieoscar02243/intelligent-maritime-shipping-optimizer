;; Dynamic Route Optimizer Smart Contract
;; Optimizes shipping routes considering weather, congestion, and fuel costs

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-input (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-unauthorized (err u104))

;; Data Variables
(define-data-var next-route-id uint u1)
(define-data-var next-vessel-id uint u1)
(define-data-var fuel-price-per-km uint u50)
(define-data-var base-congestion-multiplier uint u100)

;; Data Maps
(define-map routes
  { route-id: uint }
  {
    origin-port: (string-ascii 50),
    destination-port: (string-ascii 50),
    distance-km: uint,
    base-fuel-cost: uint,
    weather-risk-score: uint,
    piracy-risk-score: uint,
    avg-congestion-hours: uint,
    is-active: bool,
    created-by: principal
  }
)

(define-map vessels
  { vessel-id: uint }
  {
    vessel-name: (string-ascii 50),
    current-route-id: uint,
    cargo-capacity-tons: uint,
    current-cargo-tons: uint,
    fuel-efficiency-rating: uint,
    last-maintenance-block: uint,
    is-operational: bool,
    operator: principal
  }
)

(define-map port-congestion
  { port-name: (string-ascii 50) }
  {
    current-vessels-docked: uint,
    max-capacity: uint,
    avg-wait-time-hours: uint,
    last-updated-block: uint
  }
)

(define-map route-assignments
  { vessel-id: uint }
  {
    assigned-route-id: uint,
    departure-block: uint,
    estimated-arrival-block: uint,
    priority-level: uint,
    status: (string-ascii 20)
  }
)

;; Read-only functions
(define-read-only (get-route (route-id uint))
  (map-get? routes { route-id: route-id })
)

(define-read-only (get-vessel (vessel-id uint))
  (map-get? vessels { vessel-id: vessel-id })
)

(define-read-only (get-port-congestion (port-name (string-ascii 50)))
  (map-get? port-congestion { port-name: port-name })
)

(define-read-only (get-route-assignment (vessel-id uint))
  (map-get? route-assignments { vessel-id: vessel-id })
)

(define-read-only (calculate-optimal-route-cost (route-id uint) (vessel-id uint))
  (let
    (
      (route (unwrap! (get-route route-id) err-not-found))
      (vessel (unwrap! (get-vessel vessel-id) err-not-found))
      (base-cost (get base-fuel-cost route))
      (distance (get distance-km route))
      (efficiency (get fuel-efficiency-rating vessel))
      (weather-penalty (* (get weather-risk-score route) u10))
      (piracy-penalty (* (get piracy-risk-score route) u5))
    )
    (ok (+ base-cost weather-penalty piracy-penalty (/ (* distance efficiency) u100)))
  )
)

(define-read-only (get-next-route-id)
  (var-get next-route-id)
)

(define-read-only (get-next-vessel-id)
  (var-get next-vessel-id)
)

(define-read-only (estimate-arrival-time (route-id uint) (vessel-speed uint))
  (let
    (
      (route (unwrap! (get-route route-id) err-not-found))
      (distance (get distance-km route))
      (congestion (get avg-congestion-hours route))
      (blocks-for-travel (/ (* distance u144) vessel-speed))
      (congestion-blocks (* congestion u144))
    )
    (ok (+ stacks-block-height blocks-for-travel congestion-blocks))
  )
)

;; Public functions
(define-public (register-route 
    (origin (string-ascii 50))
    (destination (string-ascii 50))
    (distance uint)
    (weather-risk uint)
    (piracy-risk uint)
    (congestion-hrs uint)
  )
  (let
    (
      (route-id (var-get next-route-id))
      (base-cost (* distance (var-get fuel-price-per-km)))
    )
    (asserts! (> distance u0) err-invalid-input)
    (asserts! (<= weather-risk u10) err-invalid-input)
    (asserts! (<= piracy-risk u10) err-invalid-input)
    (map-set routes
      { route-id: route-id }
      {
        origin-port: origin,
        destination-port: destination,
        distance-km: distance,
        base-fuel-cost: base-cost,
        weather-risk-score: weather-risk,
        piracy-risk-score: piracy-risk,
        avg-congestion-hours: congestion-hrs,
        is-active: true,
        created-by: tx-sender
      }
    )
    (var-set next-route-id (+ route-id u1))
    (ok route-id)
  )
)

(define-public (register-vessel
    (vessel-name (string-ascii 50))
    (capacity uint)
    (efficiency uint)
  )
  (let
    (
      (vessel-id (var-get next-vessel-id))
    )
    (asserts! (> capacity u0) err-invalid-input)
    (asserts! (> efficiency u0) err-invalid-input)
    (map-set vessels
      { vessel-id: vessel-id }
      {
        vessel-name: vessel-name,
        current-route-id: u0,
        cargo-capacity-tons: capacity,
        current-cargo-tons: u0,
        fuel-efficiency-rating: efficiency,
        last-maintenance-block: stacks-block-height,
        is-operational: true,
        operator: tx-sender
      }
    )
    (var-set next-vessel-id (+ vessel-id u1))
    (ok vessel-id)
  )
)

(define-public (assign-route-to-vessel
    (vessel-id uint)
    (route-id uint)
    (priority uint)
  )
  (let
    (
      (vessel (unwrap! (get-vessel vessel-id) err-not-found))
      (route (unwrap! (get-route route-id) err-not-found))
      (estimated-arrival (unwrap! (estimate-arrival-time route-id u50) err-invalid-input))
    )
    (asserts! (is-eq tx-sender (get operator vessel)) err-unauthorized)
    (asserts! (get is-operational vessel) err-invalid-input)
    (asserts! (get is-active route) err-invalid-input)
    (map-set route-assignments
      { vessel-id: vessel-id }
      {
        assigned-route-id: route-id,
        departure-block: stacks-block-height,
        estimated-arrival-block: estimated-arrival,
        priority-level: priority,
        status: "in-transit"
      }
    )
    (map-set vessels
      { vessel-id: vessel-id }
      (merge vessel { current-route-id: route-id })
    )
    (ok true)
  )
)

(define-public (update-port-congestion
    (port-name (string-ascii 50))
    (docked-vessels uint)
    (max-capacity uint)
    (wait-time uint)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set port-congestion
      { port-name: port-name }
      {
        current-vessels-docked: docked-vessels,
        max-capacity: max-capacity,
        avg-wait-time-hours: wait-time,
        last-updated-block: stacks-block-height
      }
    )
    (ok true)
  )
)

(define-public (update-vessel-status
    (vessel-id uint)
    (is-operational bool)
  )
  (let
    (
      (vessel (unwrap! (get-vessel vessel-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get operator vessel)) err-unauthorized)
    (map-set vessels
      { vessel-id: vessel-id }
      (merge vessel { is-operational: is-operational })
    )
    (ok true)
  )
)

(define-public (complete-route-assignment (vessel-id uint))
  (let
    (
      (assignment (unwrap! (get-route-assignment vessel-id) err-not-found))
      (vessel (unwrap! (get-vessel vessel-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get operator vessel)) err-unauthorized)
    (map-set route-assignments
      { vessel-id: vessel-id }
      (merge assignment { status: "completed" })
    )
    (ok true)
  )
)

(define-public (update-fuel-price (new-price uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-price u0) err-invalid-input)
    (var-set fuel-price-per-km new-price)
    (ok true)
  )
)

(define-public (deactivate-route (route-id uint))
  (let
    (
      (route (unwrap! (get-route route-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get created-by route)) err-unauthorized)
    (map-set routes
      { route-id: route-id }
      (merge route { is-active: false })
    )
    (ok true)
  )
)


;; title: dynamic-route-optimizer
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

