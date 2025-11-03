;; Cargo and Operations Manager Smart Contract
;; Manages cargo loading, maintenance scheduling, and tracking operations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-insufficient-capacity (err u204))
(define-constant err-already-scheduled (err u205))

;; Data Variables
(define-data-var next-shipment-id uint u1)
(define-data-var next-container-id uint u1)
(define-data-var next-maintenance-id uint u1)
(define-data-var fuel-threshold-warning uint u20)

;; Data Maps
(define-map shipments
  { shipment-id: uint }
  {
    container-ids: (list 50 uint),
    origin-port: (string-ascii 50),
    destination-port: (string-ascii 50),
    total-weight-tons: uint,
    priority-level: uint,
    current-status: (string-ascii 30),
    vessel-id: uint,
    shipper: principal,
    created-at-block: uint
  }
)

(define-map containers
  { container-id: uint }
  {
    container-type: (string-ascii 20),
    weight-tons: uint,
    length-meters: uint,
    width-meters: uint,
    height-meters: uint,
    cargo-description: (string-ascii 100),
    requires-refrigeration: bool,
    is-hazardous: bool,
    owner: principal
  }
)

(define-map vessel-cargo
  { vessel-id: uint }
  {
    loaded-containers: (list 100 uint),
    total-weight-loaded: uint,
    max-capacity-tons: uint,
    current-utilization-percent: uint,
    stability-score: uint,
    last-updated-block: uint
  }
)

(define-map maintenance-schedule
  { maintenance-id: uint }
  {
    vessel-id: uint,
    maintenance-type: (string-ascii 50),
    scheduled-port: (string-ascii 50),
    scheduled-block: uint,
    estimated-duration-hours: uint,
    is-completed: bool,
    cost-estimate: uint,
    scheduled-by: principal
  }
)

(define-map vessel-fuel-inventory
  { vessel-id: uint }
  {
    current-fuel-tons: uint,
    max-fuel-capacity-tons: uint,
    consumption-rate-per-km: uint,
    last-refuel-block: uint,
    last-refuel-port: (string-ascii 50),
    next-refuel-port: (string-ascii 50)
  }
)

(define-map tracking-updates
  { shipment-id: uint, update-sequence: uint }
  {
    location-description: (string-ascii 100),
    update-timestamp-block: uint,
    status-code: (string-ascii 20),
    updated-by: principal
  }
)

;; Read-only functions
(define-read-only (get-shipment (shipment-id uint))
  (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-container (container-id uint))
  (map-get? containers { container-id: container-id })
)

(define-read-only (get-vessel-cargo (vessel-id uint))
  (map-get? vessel-cargo { vessel-id: vessel-id })
)

(define-read-only (get-maintenance (maintenance-id uint))
  (map-get? maintenance-schedule { maintenance-id: maintenance-id })
)

(define-read-only (get-fuel-inventory (vessel-id uint))
  (map-get? vessel-fuel-inventory { vessel-id: vessel-id })
)

(define-read-only (calculate-remaining-capacity (vessel-id uint))
  (let
    (
      (cargo-info (unwrap! (get-vessel-cargo vessel-id) err-not-found))
      (max-capacity (get max-capacity-tons cargo-info))
      (loaded (get total-weight-loaded cargo-info))
    )
    (ok (- max-capacity loaded))
  )
)

(define-read-only (get-next-shipment-id)
  (var-get next-shipment-id)
)

(define-read-only (get-next-container-id)
  (var-get next-container-id)
)

(define-read-only (calculate-fuel-range (vessel-id uint))
  (let
    (
      (fuel-data (unwrap! (get-fuel-inventory vessel-id) err-not-found))
      (current-fuel (get current-fuel-tons fuel-data))
      (consumption (get consumption-rate-per-km fuel-data))
    )
    (ok (/ (* current-fuel u100) consumption))
  )
)

;; Public functions
(define-public (register-container
    (container-type (string-ascii 20))
    (weight uint)
    (length uint)
    (width uint)
    (height uint)
    (description (string-ascii 100))
    (refrigerated bool)
    (hazardous bool)
  )
  (let
    (
      (container-id (var-get next-container-id))
    )
    (asserts! (> weight u0) err-invalid-input)
    (asserts! (and (> length u0) (> width u0) (> height u0)) err-invalid-input)
    (map-set containers
      { container-id: container-id }
      {
        container-type: container-type,
        weight-tons: weight,
        length-meters: length,
        width-meters: width,
        height-meters: height,
        cargo-description: description,
        requires-refrigeration: refrigerated,
        is-hazardous: hazardous,
        owner: tx-sender
      }
    )
    (var-set next-container-id (+ container-id u1))
    (ok container-id)
  )
)

(define-public (create-shipment
    (container-list (list 50 uint))
    (origin (string-ascii 50))
    (destination (string-ascii 50))
    (weight uint)
    (priority uint)
    (vessel-id uint)
  )
  (let
    (
      (shipment-id (var-get next-shipment-id))
    )
    (asserts! (> weight u0) err-invalid-input)
    (asserts! (<= priority u10) err-invalid-input)
    (map-set shipments
      { shipment-id: shipment-id }
      {
        container-ids: container-list,
        origin-port: origin,
        destination-port: destination,
        total-weight-tons: weight,
        priority-level: priority,
        current-status: "pending",
        vessel-id: vessel-id,
        shipper: tx-sender,
        created-at-block: stacks-block-height
      }
    )
    (var-set next-shipment-id (+ shipment-id u1))
    (ok shipment-id)
  )
)

(define-public (load-cargo-to-vessel
    (vessel-id uint)
    (container-list (list 100 uint))
    (total-weight uint)
  )
  (let
    (
      (current-cargo (default-to 
        {
          loaded-containers: (list),
          total-weight-loaded: u0,
          max-capacity-tons: u10000,
          current-utilization-percent: u0,
          stability-score: u100,
          last-updated-block: stacks-block-height
        }
        (get-vessel-cargo vessel-id)
      ))
      (new-weight (+ (get total-weight-loaded current-cargo) total-weight))
      (max-capacity (get max-capacity-tons current-cargo))
    )
    (asserts! (<= new-weight max-capacity) err-insufficient-capacity)
    (map-set vessel-cargo
      { vessel-id: vessel-id }
      {
        loaded-containers: container-list,
        total-weight-loaded: new-weight,
        max-capacity-tons: max-capacity,
        current-utilization-percent: (/ (* new-weight u100) max-capacity),
        stability-score: u95,
        last-updated-block: stacks-block-height
      }
    )
    (ok true)
  )
)

(define-public (schedule-maintenance
    (vessel-id uint)
    (maintenance-type (string-ascii 50))
    (port (string-ascii 50))
    (scheduled-block uint)
    (duration-hours uint)
    (cost uint)
  )
  (let
    (
      (maintenance-id (var-get next-maintenance-id))
    )
    (asserts! (> scheduled-block stacks-block-height) err-invalid-input)
    (asserts! (> duration-hours u0) err-invalid-input)
    (map-set maintenance-schedule
      { maintenance-id: maintenance-id }
      {
        vessel-id: vessel-id,
        maintenance-type: maintenance-type,
        scheduled-port: port,
        scheduled-block: scheduled-block,
        estimated-duration-hours: duration-hours,
        is-completed: false,
        cost-estimate: cost,
        scheduled-by: tx-sender
      }
    )
    (var-set next-maintenance-id (+ maintenance-id u1))
    (ok maintenance-id)
  )
)

(define-public (complete-maintenance (maintenance-id uint))
  (let
    (
      (maintenance (unwrap! (get-maintenance maintenance-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get scheduled-by maintenance)) err-unauthorized)
    (map-set maintenance-schedule
      { maintenance-id: maintenance-id }
      (merge maintenance { is-completed: true })
    )
    (ok true)
  )
)

(define-public (update-fuel-inventory
    (vessel-id uint)
    (current-fuel uint)
    (max-capacity uint)
    (consumption-rate uint)
    (refuel-port (string-ascii 50))
  )
  (begin
    (asserts! (<= current-fuel max-capacity) err-invalid-input)
    (asserts! (> consumption-rate u0) err-invalid-input)
    (map-set vessel-fuel-inventory
      { vessel-id: vessel-id }
      {
        current-fuel-tons: current-fuel,
        max-fuel-capacity-tons: max-capacity,
        consumption-rate-per-km: consumption-rate,
        last-refuel-block: stacks-block-height,
        last-refuel-port: refuel-port,
        next-refuel-port: ""
      }
    )
    (ok true)
  )
)

(define-public (add-tracking-update
    (shipment-id uint)
    (update-seq uint)
    (location (string-ascii 100))
    (status (string-ascii 20))
  )
  (let
    (
      (shipment (unwrap! (get-shipment shipment-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get shipper shipment)) err-unauthorized)
    (map-set tracking-updates
      { shipment-id: shipment-id, update-sequence: update-seq }
      {
        location-description: location,
        update-timestamp-block: stacks-block-height,
        status-code: status,
        updated-by: tx-sender
      }
    )
    (ok true)
  )
)

(define-public (update-shipment-status
    (shipment-id uint)
    (new-status (string-ascii 30))
  )
  (let
    (
      (shipment (unwrap! (get-shipment shipment-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get shipper shipment)) err-unauthorized)
    (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment { current-status: new-status })
    )
    (ok true)
  )
)

(define-public (unload-cargo-from-vessel (vessel-id uint))
  (let
    (
      (cargo (unwrap! (get-vessel-cargo vessel-id) err-not-found))
    )
    (map-set vessel-cargo
      { vessel-id: vessel-id }
      (merge cargo 
        { 
          loaded-containers: (list),
          total-weight-loaded: u0,
          current-utilization-percent: u0,
          last-updated-block: stacks-block-height
        }
      )
    )
    (ok true)
  )
)

(define-public (set-fuel-warning-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-threshold u100) err-invalid-input)
    (var-set fuel-threshold-warning new-threshold)
    (ok true)
  )
)


;; title: cargo-and-operations-manager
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

