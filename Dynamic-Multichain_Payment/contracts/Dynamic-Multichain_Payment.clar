;; Dynamic Multi-Chain Payment Routing Protocol
;; A novel system for optimizing payment routes across multiple blockchains

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-chain (err u103))
(define-constant err-insufficient-liquidity (err u104))
(define-constant err-route-not-found (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-bridge-unavailable (err u107))
(define-constant err-expired-route (err u108))

;; Data Variables
(define-data-var route-counter uint u0)
(define-data-var protocol-fee-rate uint u25) ;; 0.25% in basis points
(define-data-var max-route-hops uint u3)
(define-data-var route-expiry-blocks uint u144) ;; ~24 hours in blocks

;; Chain and Bridge Definitions
(define-map supported-chains
  { network-id: uint }
  {
    name: (string-ascii 20),
    is-active: bool,
    base-fee: uint,
    congestion-multiplier: uint, ;; Current network congestion (100 = 1x)
    total-volume: uint,
    last-updated: uint
  }
)

(define-map bridge-connections
  { from-chain: uint, to-chain: uint }
  {
    bridge-address: (string-ascii 64),
    fee-rate: uint, ;; Fee rate in basis points
    min-amount: uint,
    max-amount: uint,
    liquidity: uint,
    success-rate: uint, ;; Success rate percentage
    avg-time: uint, ;; Average completion time in blocks
    is-active: bool
  }
)

;; Payment Routes and Optimization
(define-map payment-routes
  { route-id: uint }
  {
    sender: principal,
    recipient: principal,
    amount: uint,
    source-chain: uint,
    destination-chain: uint,
    route-path: (list 5 uint), ;; Chain IDs in routing order
    total-fee: uint,
    estimated-time: uint,
    optimization-score: uint, ;; Higher = better route
    status: (string-ascii 20), ;; "pending", "executing", "completed", "failed"
    created-at: uint,
    expires-at: uint
  }
)

(define-map route-execution
  { route-id: uint }
  {
    current-hop: uint,
    hops-completed: uint,
    total-hops: uint,
    fees-paid: uint,
    start-time: uint,
    last-update: uint
  }
)

;; Liquidity Pool Management
(define-map liquidity-pools
  { network-id: uint, token: (string-ascii 12) }
  {
    total-liquidity: uint,
    available-liquidity: uint,
    utilization-rate: uint,
    pool-fee: uint,
    rewards-rate: uint
  }
)

;; Route Optimization Engine
(define-map route-analytics
  { from-chain: uint, to-chain: uint }
  {
    total-routes: uint,
    successful-routes: uint,
    avg-completion-time: uint,
    avg-total-fee: uint,
    reliability-score: uint
  }
)

;; Public Functions

;; Initialize supported blockchain
(define-public (add-supported-chain 
  (network-id uint) 
  (name (string-ascii 20)) 
  (base-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set supported-chains
      { network-id: network-id }
      {
        name: name,
        is-active: true,
        base-fee: base-fee,
        congestion-multiplier: u100,
        total-volume: u0,
        last-updated: (get-timestamp)
      }
    )
    (ok true)
  )
)

;; Add bridge connection between chains
(define-public (add-bridge-connection
  (from-chain uint)
  (to-chain uint)
  (bridge-address (string-ascii 64))
  (fee-rate uint)
  (min-amount uint)
  (max-amount uint)
  (initial-liquidity uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? supported-chains { network-id: from-chain })) err-invalid-chain)
    (asserts! (is-some (map-get? supported-chains { network-id: to-chain })) err-invalid-chain)
    
    (map-set bridge-connections
      { from-chain: from-chain, to-chain: to-chain }
      {
        bridge-address: bridge-address,
        fee-rate: fee-rate,
        min-amount: min-amount,
        max-amount: max-amount,
        liquidity: initial-liquidity,
        success-rate: u95, ;; Start with 95% assumed success rate
        avg-time: u6, ;; ~1 hour default
        is-active: true
      }
    )
    (ok true)
  )
)

;; Calculate optimal route for payment
(define-public (calculate-optimal-route
  (amount uint)
  (source-chain uint)
  (destination-chain uint)
  (optimization-preference (string-ascii 10))) ;; "cost", "speed", "balanced"
  (let
    (
      (route-id (+ (var-get route-counter) u1))
      (optimal-path (calculate-best-path source-chain destination-chain amount optimization-preference))
      (total-fee (calculate-total-route-fee amount (get path optimal-path)))
      (estimated-time (calculate-route-time (get path optimal-path)))
      (score (calculate-optimization-score 
               total-fee 
               estimated-time 
               optimization-preference))
    )
    (begin
      (asserts! (> amount u0) err-invalid-amount)
      (asserts! (is-some (map-get? supported-chains { network-id: source-chain })) err-invalid-chain)
      (asserts! (is-some (map-get? supported-chains { network-id: destination-chain })) err-invalid-chain)
      (asserts! (> (len (get path optimal-path)) u0) err-route-not-found)
      
      ;; Store the calculated route
      (map-set payment-routes
        { route-id: route-id }
        {
          sender: tx-sender,
          recipient: tx-sender, ;; Will be updated when route is executed
          amount: amount,
          source-chain: source-chain,
          destination-chain: destination-chain,
          route-path: (get path optimal-path),
          total-fee: total-fee,
          estimated-time: estimated-time,
          optimization-score: score,
          status: "calculated",
          created-at: (get-timestamp),
          expires-at: (+ (get-timestamp) (var-get route-expiry-blocks))
        }
      )
      
      (var-set route-counter route-id)
      (ok {
        route-id: route-id,
        path: (get path optimal-path),
        total-fee: total-fee,
        estimated-time: estimated-time,
        optimization-score: score
      })
    )
  )
)

;; Execute payment route
(define-public (execute-payment-route
  (route-id uint)
  (recipient principal))
  (let
    (
      (route (unwrap! (map-get? payment-routes { route-id: route-id }) err-not-found))
    )
    (begin
      (asserts! (is-eq tx-sender (get sender route)) err-unauthorized)
      (asserts! (is-eq (get status route) "calculated") err-invalid-chain)
      (asserts! (< (get-timestamp) (get expires-at route)) err-expired-route)
      
      ;; Transfer payment amount to contract escrow
      (try! (stx-transfer? (get amount route) tx-sender (as-contract tx-sender)))
      
      ;; Initialize route execution tracking
      (map-set route-execution
        { route-id: route-id }
        {
          current-hop: u0,
          hops-completed: u0,
          total-hops: (len (get route-path route)),
          fees-paid: u0,
          start-time: (get-timestamp),
          last-update: (get-timestamp)
        }
      )
      
      ;; Update route status
      (map-set payment-routes
        { route-id: route-id }
        (merge route {
          recipient: recipient,
          status: "executing"
        })
      )
      
      (ok route-id)
    )
  )
)

;; Update network congestion for dynamic fee calculation
(define-public (update-network-congestion
  (network-id uint)
  (congestion-multiplier uint))
  (let
    (
      (chain-info (unwrap! (map-get? supported-chains { network-id: network-id }) err-not-found))
    )
    (begin
      (asserts! (is-eq tx-sender contract-owner) err-owner-only)
      (map-set supported-chains
        { network-id: network-id }
        (merge chain-info {
          congestion-multiplier: congestion-multiplier,
          last-updated: (get-timestamp)
        })
      )
      (ok true)
    )
  )
)

;; Update bridge liquidity and metrics
(define-public (update-bridge-metrics
  (from-chain uint)
  (to-chain uint)
  (new-liquidity uint)
  (success-rate uint)
  (avg-time uint))
  (let
    (
      (bridge-info (unwrap! (map-get? bridge-connections 
                              { from-chain: from-chain, to-chain: to-chain }) err-not-found))
    )
    (begin
      (asserts! (is-eq tx-sender contract-owner) err-owner-only)
      (map-set bridge-connections
        { from-chain: from-chain, to-chain: to-chain }
        (merge bridge-info {
          liquidity: new-liquidity,
          success-rate: success-rate,
          avg-time: avg-time
        })
      )
      (ok true)
    )
  )
)

;; Complete route execution
(define-public (complete-route-execution (route-id uint))
  (let
    (
      (route (unwrap! (map-get? payment-routes { route-id: route-id }) err-not-found))
      (execution (unwrap! (map-get? route-execution { route-id: route-id }) err-not-found))
    )
    (begin
      (asserts! (is-eq tx-sender contract-owner) err-owner-only)
      (asserts! (is-eq (get status route) "executing") err-unauthorized)
      
      ;; Calculate protocol fee
      (let
        (
          (protocol-fee (/ (* (get amount route) (var-get protocol-fee-rate)) u10000))
          (net-amount (- (get amount route) (get total-fee route) protocol-fee))
        )
        ;; Transfer net amount to recipient (in practice, this would be cross-chain)
        (try! (as-contract (stx-transfer? net-amount tx-sender (get recipient route))))
        
        ;; Update route status
        (map-set payment-routes
          { route-id: route-id }
          (merge route { status: "completed" })
        )
        
        ;; Update analytics
        (update-route-analytics (get source-chain route) (get destination-chain route) true)
        
        (ok net-amount)
      )
    )
  )
)

;; Private Functions

;; Calculate best path using proprietary routing algorithm
(define-private (calculate-best-path 
  (from-chain uint) 
  (to-chain uint) 
  (amount uint) 
  (preference (string-ascii 10)))
  (if (is-eq from-chain to-chain)
    { path: (list from-chain), valid: true }
    ;; Simplified pathfinding - in production, this would use advanced algorithms
    (if (is-some (map-get? bridge-connections { from-chain: from-chain, to-chain: to-chain }))
      { path: (list from-chain to-chain), valid: true }
      { path: (list), valid: false }
    )
  )
)

;; Calculate total fees for a route path
(define-private (calculate-total-route-fee (amount uint) (path (list 5 uint)))
  ;; Simplified fee calculation - production would consider all fee components
  (fold calculate-hop-fee path u0)
)

;; Calculate individual hop fee
(define-private (calculate-hop-fee (network-id uint) (total-fee uint))
  (match (map-get? supported-chains { network-id: network-id })
    chain-info (+ total-fee 
                 (/ (* (get base-fee chain-info) (get congestion-multiplier chain-info)) u100))
    total-fee
  )
)

;; Calculate estimated route completion time
(define-private (calculate-route-time (path (list 5 uint)))
  ;; Simplified time calculation
  (* (- (len path) u1) u6) ;; 6 blocks per hop average
)

;; Calculate optimization score based on preference
(define-private (calculate-optimization-score 
  (total-fee uint) 
  (estimated-time uint) 
  (preference (string-ascii 10)))
  (if (is-eq preference "cost")
    ;; Lower fee = higher score
    (if (> total-fee u0) (/ u1000000 total-fee) u1000000)
    (if (is-eq preference "speed")
      ;; Lower time = higher score
      (if (> estimated-time u0) (/ u1000000 estimated-time) u1000000)
      ;; Balanced approach
      (+ (/ u500000 (+ total-fee u1)) (/ u500000 (+ estimated-time u1)))
    )
  )
)

;; Update route analytics
(define-private (update-route-analytics 
  (from-chain uint) 
  (to-chain uint) 
  (success bool))
  (let
    (
      (current-analytics (default-to 
        { total-routes: u0, successful-routes: u0, avg-completion-time: u0, 
          avg-total-fee: u0, reliability-score: u0 }
        (map-get? route-analytics { from-chain: from-chain, to-chain: to-chain })))
    )
    (map-set route-analytics
      { from-chain: from-chain, to-chain: to-chain }
      {
        total-routes: (+ (get total-routes current-analytics) u1),
        successful-routes: (+ (get successful-routes current-analytics) (if success u1 u0)),
        avg-completion-time: (get avg-completion-time current-analytics), ;; Simplified
        avg-total-fee: (get avg-total-fee current-analytics), ;; Simplified
        reliability-score: (if (> (get total-routes current-analytics) u0)
          (/ (* (get successful-routes current-analytics) u100) (get total-routes current-analytics))
          u0)
      }
    )
  )
)

;; Get current timestamp (using counter since block-height unavailable)
(define-private (get-timestamp)
  (var-get route-counter)
)

;; Read-only Functions

;; Get optimal route details
(define-read-only (get-route (route-id uint))
  (map-get? payment-routes { route-id: route-id })
)

;; Get supported chain info
(define-read-only (get-chain-info (network-id uint))
  (map-get? supported-chains { network-id: network-id })
)

;; Get bridge connection details
(define-read-only (get-bridge-info (from-chain uint) (to-chain uint))
  (map-get? bridge-connections { from-chain: from-chain, to-chain: to-chain })
)

;; Get route execution status
(define-read-only (get-execution-status (route-id uint))
  (map-get? route-execution { route-id: route-id })
)

;; Get route analytics
(define-read-only (get-route-analytics (from-chain uint) (to-chain uint))
  (map-get? route-analytics { from-chain: from-chain, to-chain: to-chain })
)

;; Get protocol settings
(define-read-only (get-protocol-settings)
  {
    fee-rate: (var-get protocol-fee-rate),
    max-hops: (var-get max-route-hops),
    route-expiry: (var-get route-expiry-blocks),
    total-routes: (var-get route-counter)
  }
)

;; Check if route is available
(define-read-only (is-route-available 
  (from-chain uint) 
  (to-chain uint) 
  (amount uint))
  (match (map-get? bridge-connections { from-chain: from-chain, to-chain: to-chain })
    bridge-info (and 
      (get is-active bridge-info)
      (>= (get liquidity bridge-info) amount)
      (>= amount (get min-amount bridge-info))
      (<= amount (get max-amount bridge-info)))
    false
  )
)

;; Calculate route fee estimate
(define-read-only (estimate-route-fee 
  (amount uint) 
  (from-chain uint) 
  (to-chain uint))
  (let
    (
      (source-info (map-get? supported-chains { network-id: from-chain }))
      (dest-info (map-get? supported-chains { network-id: to-chain }))
      (bridge-info (map-get? bridge-connections { from-chain: from-chain, to-chain: to-chain }))
    )
    (match bridge-info
      bridge-data 
        (let
          (
            (bridge-fee (/ (* amount (get fee-rate bridge-data)) u10000))
            (source-fee (match source-info 
              src-data (/ (* (get base-fee src-data) (get congestion-multiplier src-data)) u100)
              u0))
            (dest-fee (match dest-info 
              dst-data (/ (* (get base-fee dst-data) (get congestion-multiplier dst-data)) u100)
              u0))
            (protocol-fee (/ (* amount (var-get protocol-fee-rate)) u10000))
          )
          (some (+ bridge-fee source-fee dest-fee protocol-fee))
        )
      none
    )
  )
)