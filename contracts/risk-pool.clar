;; Risk Pool Smart Contract
;; Manages insurance fund pooling, premium collection, and risk distribution
;; Handles community-driven insurance pool governance and fund management

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_PREMIUM u100000) ;; Minimum monthly premium in microSTX
(define-constant MAX_COVERAGE_MULTIPLIER u50) ;; Max coverage is 50x monthly premium
(define-constant RESERVE_RATIO u20) ;; 20% of premiums go to reserve fund
(define-constant POOL_FEE u5) ;; 5% pool management fee
(define-constant MIN_POOL_SIZE u10) ;; Minimum pool participants
(define-constant GOVERNANCE_THRESHOLD u51) ;; 51% threshold for governance decisions

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u6001))
(define-constant ERR_INVALID_PREMIUM (err u6002))
(define-constant ERR_POOL_NOT_FOUND (err u6003))
(define-constant ERR_ALREADY_MEMBER (err u6004))
(define-constant ERR_NOT_MEMBER (err u6005))
(define-constant ERR_INSUFFICIENT_FUNDS (err u6006))
(define-constant ERR_INVALID_COVERAGE (err u6007))
(define-constant ERR_POOL_INACTIVE (err u6008))
(define-constant ERR_GOVERNANCE_FAILED (err u6009))
(define-constant ERR_WITHDRAWAL_DENIED (err u6010))
(define-constant ERR_INVALID_VOTE (err u6011))

;; Data Variables
(define-data-var next-pool-id uint u1)
(define-data-var total-pools uint u0)
(define-data-var total-pool-value uint u0)
(define-data-var global-reserve-fund uint u0)
(define-data-var risk-multiplier uint u100) ;; Base risk multiplier (1.0x)

;; Risk pool structure
(define-map risk-pools uint {
    pool-name: (string-ascii 50),
    category: (string-ascii 30), ;; "rideshare", "delivery", "freelance", etc.
    creator: principal,
    creation-date: uint,
    total-funds: uint,
    reserve-funds: uint,
    member-count: uint,
    status: (string-ascii 20), ;; "active", "suspended", "closed"
    base-premium: uint,
    coverage-ratio: uint, ;; Coverage amount per premium unit
    claim-frequency: uint, ;; Historical claims per 1000 members
    last-payout: uint
})

;; Pool membership information
(define-map pool-members {
    pool-id: uint,
    member: principal
} {
    join-date: uint,
    monthly-premium: uint,
    coverage-amount: uint,
    total-contributed: uint,
    claims-submitted: uint,
    last-premium-payment: uint,
    status: (string-ascii 20), ;; "active", "suspended", "withdrawn"
    risk-score: uint
})

;; Premium payment history
(define-map premium-payments uint {
    pool-id: uint,
    member: principal,
    amount: uint,
    payment-date: uint,
    period-covered: uint, ;; Block height until which coverage is valid
    late-fee: uint
})

;; Pool governance proposals
(define-map governance-proposals uint {
    pool-id: uint,
    proposer: principal,
    proposal-type: (string-ascii 30), ;; "premium-change", "coverage-change", "pool-closure"
    description: (string-ascii 500),
    new-value: uint,
    creation-date: uint,
    voting-end: uint,
    total-votes: uint,
    approval-votes: uint,
    status: (string-ascii 20), ;; "active", "approved", "rejected", "executed"
    executed: bool
})

;; Governance votes
(define-map governance-votes {
    proposal-id: uint,
    voter: principal
} {
    vote: bool,
    voting-power: uint,
    timestamp: uint
})

;; Risk assessment factors
(define-map risk-factors (string-ascii 30) {
    base-risk-score: uint,
    seasonal-multiplier: uint,
    geographic-multiplier: uint,
    experience-bonus: uint
})

;; Pool performance metrics
(define-map pool-metrics uint {
    total-claims-paid: uint,
    total-premiums-collected: uint,
    loss-ratio: uint, ;; Claims paid / premiums collected * 100
    member-satisfaction: uint,
    avg-claim-processing-time: uint,
    fraud-detection-rate: uint
})

;; Investment strategies for pool funds
(define-map investment-allocations uint {
    pool-id: uint,
    strategy: (string-ascii 30), ;; "conservative", "moderate", "aggressive"
    allocated-amount: uint,
    expected-yield: uint,
    last-rebalance: uint
})

;; Data counters
(define-data-var premium-payment-counter uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var next-metric-id uint u1)

;; Private Functions

;; Calculate risk-adjusted premium for member
(define-private (calculate-premium 
    (base-premium uint) 
    (risk-score uint) 
    (category (string-ascii 30))
)
    (let (
        (risk-mult (/ (+ risk-score u50) u100)) ;; 0.5x to 1.5x multiplier
        (category-factor (match (map-get? risk-factors category)
            factors (get base-risk-score factors)
            u100 ;; Default 1.0x if category not found
        ))
    )
        (/ (* base-premium (* risk-mult category-factor)) u10000)
    )
)

;; Check if member has valid coverage
(define-private (has-valid-coverage (pool-id uint) (member principal))
    (match (map-get? pool-members { pool-id: pool-id, member: member })
        member-data
        (let (
            (last-payment (get last-premium-payment member-data))
            (coverage-period u4320) ;; ~30 days coverage period
        )
            (and 
                (is-eq (get status member-data) "active")
                (>= (+ last-payment coverage-period) block-height)
            )
        )
        false
    )
)

;; Calculate pool health score
(define-private (calculate-pool-health (pool-id uint))
    (match (map-get? risk-pools pool-id)
        pool-data
        (match (map-get? pool-metrics pool-id)
            metrics
            (let (
                (loss-ratio (get loss-ratio metrics))
                (member-satisfaction (get member-satisfaction metrics))
                (fraud-rate (get fraud-detection-rate metrics))
            )
                ;; Simple health calculation
                (if (< loss-ratio u80)
                    (+ member-satisfaction (- u100 fraud-rate))
                    u50
                )
            )
            u50 ;; Default if no metrics
        )
        u0 ;; Pool not found
    )
)

;; Determine voting power based on stake and membership duration
(define-private (calculate-voting-power (pool-id uint) (member principal))
    (match (map-get? pool-members { pool-id: pool-id, member: member })
        member-data
        (let (
            (contribution-weight (/ (get total-contributed member-data) u1000000))
            (duration-weight (/ (- block-height (get join-date member-data)) u1000))
            (coverage-weight (/ (get coverage-amount member-data) u1000000))
        )
            (+ u1 (+ contribution-weight (+ duration-weight coverage-weight)))
        )
        u0
    )
)

;; Public Functions

;; Create new risk pool
(define-public (create-risk-pool 
    (pool-name (string-ascii 50))
    (category (string-ascii 30))
    (base-premium uint)
    (coverage-ratio uint)
)
    (let (
        (pool-id (var-get next-pool-id))
    )
        (asserts! (> (len pool-name) u0) ERR_INVALID_PREMIUM)
        (asserts! (>= base-premium MIN_PREMIUM) ERR_INVALID_PREMIUM)
        (asserts! (> coverage-ratio u0) ERR_INVALID_COVERAGE)
        
        ;; Create pool
        (map-set risk-pools pool-id {
            pool-name: pool-name,
            category: category,
            creator: tx-sender,
            creation-date: block-height,
            total-funds: u0,
            reserve-funds: u0,
            member-count: u0,
            status: "active",
            base-premium: base-premium,
            coverage-ratio: coverage-ratio,
            claim-frequency: u0,
            last-payout: u0
        })
        
        ;; Initialize pool metrics
        (map-set pool-metrics pool-id {
            total-claims-paid: u0,
            total-premiums-collected: u0,
            loss-ratio: u0,
            member-satisfaction: u75, ;; Starting satisfaction
            avg-claim-processing-time: u0,
            fraud-detection-rate: u0
        })
        
        ;; Update counters
        (var-set next-pool-id (+ pool-id u1))
        (var-set total-pools (+ (var-get total-pools) u1))
        
        (ok pool-id)
    )
)

;; Join insurance pool
(define-public (join-pool 
    (pool-id uint)
    (monthly-premium uint)
    (desired-coverage uint)
)
    (let (
        (pool-data (unwrap! (map-get? risk-pools pool-id) ERR_POOL_NOT_FOUND))
        (member-key { pool-id: pool-id, member: tx-sender })
        (payment-id (+ (var-get premium-payment-counter) u1))
    )
        ;; Validation checks
        (asserts! (is-eq (get status pool-data) "active") ERR_POOL_INACTIVE)
        (asserts! (is-none (map-get? pool-members member-key)) ERR_ALREADY_MEMBER)
        (asserts! (>= monthly-premium (get base-premium pool-data)) ERR_INVALID_PREMIUM)
        (asserts! (<= desired-coverage (* monthly-premium MAX_COVERAGE_MULTIPLIER)) ERR_INVALID_COVERAGE)
        
        ;; Calculate actual premium based on risk
        (let (
            (risk-score u100) ;; Would be calculated based on user history
            (actual-premium (calculate-premium monthly-premium risk-score (get category pool-data)))
            (reserve-amount (/ (* actual-premium RESERVE_RATIO) u100))
            (pool-amount (- actual-premium reserve-amount))
            (coverage-period (+ block-height u4320)) ;; 30 days coverage
        )
            ;; Add member to pool
            (map-set pool-members member-key {
                join-date: block-height,
                monthly-premium: actual-premium,
                coverage-amount: desired-coverage,
                total-contributed: actual-premium,
                claims-submitted: u0,
                last-premium-payment: block-height,
                status: "active",
                risk-score: risk-score
            })
            
            ;; Record premium payment
            (map-set premium-payments payment-id {
                pool-id: pool-id,
                member: tx-sender,
                amount: actual-premium,
                payment-date: block-height,
                period-covered: coverage-period,
                late-fee: u0
            })
            
            ;; Update pool totals
            (map-set risk-pools pool-id
                (merge pool-data {
                    total-funds: (+ (get total-funds pool-data) pool-amount),
                    reserve-funds: (+ (get reserve-funds pool-data) reserve-amount),
                    member-count: (+ (get member-count pool-data) u1)
                })
            )
            
            ;; Update global totals
            (var-set total-pool-value (+ (var-get total-pool-value) actual-premium))
            (var-set global-reserve-fund (+ (var-get global-reserve-fund) reserve-amount))
            (var-set premium-payment-counter payment-id)
            
            (ok member-key)
        )
    )
)

;; Pay monthly premium to maintain coverage
(define-public (pay-premium (pool-id uint))
    (let (
        (member-key { pool-id: pool-id, member: tx-sender })
        (member-data (unwrap! (map-get? pool-members member-key) ERR_NOT_MEMBER))
        (pool-data (unwrap! (map-get? risk-pools pool-id) ERR_POOL_NOT_FOUND))
        (payment-id (+ (var-get premium-payment-counter) u1))
    )
        (asserts! (is-eq (get status member-data) "active") ERR_NOT_MEMBER)
        
        (let (
            (premium-amount (get monthly-premium member-data))
            (reserve-amount (/ (* premium-amount RESERVE_RATIO) u100))
            (pool-amount (- premium-amount reserve-amount))
            (new-coverage-end (+ block-height u4320)) ;; 30 days from now
        )
            ;; Record payment
            (map-set premium-payments payment-id {
                pool-id: pool-id,
                member: tx-sender,
                amount: premium-amount,
                payment-date: block-height,
                period-covered: new-coverage-end,
                late-fee: u0
            })
            
            ;; Update member record
            (map-set pool-members member-key
                (merge member-data {
                    total-contributed: (+ (get total-contributed member-data) premium-amount),
                    last-premium-payment: block-height
                })
            )
            
            ;; Update pool funds
            (map-set risk-pools pool-id
                (merge pool-data {
                    total-funds: (+ (get total-funds pool-data) pool-amount),
                    reserve-funds: (+ (get reserve-funds pool-data) reserve-amount)
                })
            )
            
            (var-set premium-payment-counter payment-id)
            (ok payment-id)
        )
    )
)

;; Process claim payout from pool funds
(define-public (process-payout 
    (pool-id uint)
    (claimant principal)
    (payout-amount uint)
)
    (let (
        (pool-data (unwrap! (map-get? risk-pools pool-id) ERR_POOL_NOT_FOUND))
        (member-key { pool-id: pool-id, member: claimant })
        (member-data (unwrap! (map-get? pool-members member-key) ERR_NOT_MEMBER))
    )
        ;; Validation checks
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (has-valid-coverage pool-id claimant) ERR_NOT_MEMBER)
        (asserts! (<= payout-amount (get coverage-amount member-data)) ERR_INVALID_COVERAGE)
        (asserts! (>= (get total-funds pool-data) payout-amount) ERR_INSUFFICIENT_FUNDS)
        
        ;; Update pool funds
        (map-set risk-pools pool-id
            (merge pool-data {
                total-funds: (- (get total-funds pool-data) payout-amount),
                last-payout: block-height
            })
        )
        
        ;; Update pool metrics
        (match (map-get? pool-metrics pool-id)
            metrics
            (let (
                (new-claims-paid (+ (get total-claims-paid metrics) payout-amount))
                (total-premiums (get total-premiums-collected metrics))
                (new-loss-ratio (if (> total-premiums u0)
                    (/ (* new-claims-paid u100) total-premiums)
                    u0
                ))
            )
                (map-set pool-metrics pool-id
                    (merge metrics {
                        total-claims-paid: new-claims-paid,
                        loss-ratio: new-loss-ratio
                    })
                )
            )
            false
        )
        
        (ok payout-amount)
    )
)

;; Create governance proposal for pool changes
(define-public (create-proposal 
    (pool-id uint)
    (proposal-type (string-ascii 30))
    (description (string-ascii 500))
    (new-value uint)
)
    (let (
        (proposal-id (+ (var-get proposal-counter) u1))
        (member-key { pool-id: pool-id, member: tx-sender })
        (voting-end (+ block-height u1440)) ;; ~10 days voting period
    )
        (asserts! (is-some (map-get? pool-members member-key)) ERR_NOT_MEMBER)
        (asserts! (is-some (map-get? risk-pools pool-id)) ERR_POOL_NOT_FOUND)
        
        (map-set governance-proposals proposal-id {
            pool-id: pool-id,
            proposer: tx-sender,
            proposal-type: proposal-type,
            description: description,
            new-value: new-value,
            creation-date: block-height,
            voting-end: voting-end,
            total-votes: u0,
            approval-votes: u0,
            status: "active",
            executed: false
        })
        
        (var-set proposal-counter proposal-id)
        (ok proposal-id)
    )
)

;; Vote on governance proposal
(define-public (vote-on-proposal 
    (proposal-id uint)
    (vote bool)
)
    (let (
        (proposal-data (unwrap! (map-get? governance-proposals proposal-id) ERR_INVALID_VOTE))
        (pool-id (get pool-id proposal-data))
        (voting-power (calculate-voting-power pool-id tx-sender))
        (vote-key { proposal-id: proposal-id, voter: tx-sender })
    )
        (asserts! (is-eq (get status proposal-data) "active") ERR_INVALID_VOTE)
        (asserts! (<= block-height (get voting-end proposal-data)) ERR_INVALID_VOTE)
        (asserts! (is-none (map-get? governance-votes vote-key)) ERR_INVALID_VOTE)
        
        ;; Record vote
        (map-set governance-votes vote-key {
            vote: vote,
            voting-power: voting-power,
            timestamp: block-height
        })
        
        ;; Update proposal vote counts
        (map-set governance-proposals proposal-id
            (merge proposal-data {
                total-votes: (+ (get total-votes proposal-data) voting-power),
                approval-votes: (if vote 
                    (+ (get approval-votes proposal-data) voting-power)
                    (get approval-votes proposal-data)
                )
            })
        )
        
        (ok true)
    )
)

;; Read-only Functions

;; Get pool information
(define-read-only (get-pool-info (pool-id uint))
    (map-get? risk-pools pool-id)
)

;; Get member information
(define-read-only (get-member-info (pool-id uint) (member principal))
    (map-get? pool-members { pool-id: pool-id, member: member })
)

;; Get pool metrics
(define-read-only (get-pool-metrics (pool-id uint))
    (map-get? pool-metrics pool-id)
)

;; Get proposal information
(define-read-only (get-proposal-info (proposal-id uint))
    (map-get? governance-proposals proposal-id)
)

;; Check member coverage status
(define-read-only (check-coverage (pool-id uint) (member principal))
    (has-valid-coverage pool-id member)
)

;; Get system statistics
(define-read-only (get-system-stats)
    {
        total-pools: (var-get total-pools),
        total-pool-value: (var-get total-pool-value),
        global-reserve-fund: (var-get global-reserve-fund),
        next-pool-id: (var-get next-pool-id)
    }
)

