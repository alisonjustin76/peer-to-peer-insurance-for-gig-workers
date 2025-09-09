;; Claim Validator Smart Contract
;; Handles insurance claim submission, validation, and processing
;; Manages peer-to-peer claim review and automated payout systems

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_VALIDATORS u3) ;; Minimum validators required for claim approval
(define-constant VALIDATION_PERIOD u288) ;; ~48 hours for claim validation
(define-constant APPEAL_PERIOD u144) ;; ~24 hours for appeal submission
(define-constant MAX_CLAIM_AMOUNT u50000000) ;; Maximum claim amount in microSTX
(define-constant VALIDATOR_STAKE u5000000) ;; Required stake for validators
(define-constant FRAUD_PENALTY u10000000) ;; Penalty for fraudulent claims

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u5001))
(define-constant ERR_INVALID_CLAIM (err u5002))
(define-constant ERR_CLAIM_NOT_FOUND (err u5003))
(define-constant ERR_ALREADY_VALIDATED (err u5004))
(define-constant ERR_VALIDATION_ENDED (err u5005))
(define-constant ERR_INSUFFICIENT_STAKE (err u5006))
(define-constant ERR_NOT_VALIDATOR (err u5007))
(define-constant ERR_CLAIM_APPROVED (err u5008))
(define-constant ERR_APPEAL_EXPIRED (err u5009))
(define-constant ERR_INSUFFICIENT_FUNDS (err u5010))
(define-constant ERR_ALREADY_APPEALED (err u5011))

;; Data Variables
(define-data-var next-claim-id uint u1)
(define-data-var total-claims uint u0)
(define-data-var total-validators uint u0)
(define-data-var total-payouts uint u0)
(define-data-var fraud-detection-threshold uint u75) ;; Percentage threshold for fraud detection

;; Claim structure with comprehensive metadata
(define-map claims uint {
    claimant: principal,
    description: (string-ascii 500),
    claim-amount: uint,
    evidence-url: (string-ascii 200),
    claim-type: (string-ascii 30), ;; "accident", "theft", "damage", "liability", "medical"
    work-category: (string-ascii 30), ;; "rideshare", "delivery", "freelance", etc.
    incident-date: uint,
    submission-date: uint,
    validation-deadline: uint,
    status: (string-ascii 20), ;; "pending", "approved", "rejected", "appealed", "paid"
    total-votes: uint,
    approval-votes: uint,
    rejection-votes: uint,
    payout-amount: uint,
    finalized: bool
})

;; Validator information and stake management
(define-map validators principal {
    stake-amount: uint,
    total-validations: uint,
    correct-validations: uint,
    reputation-score: uint,
    registration-date: uint,
    status: (string-ascii 20), ;; "active", "suspended", "penalized"
    specialization: (string-ascii 30),
    last-activity: uint
})

;; Individual validation votes with evidence
(define-map claim-validations {
    claim-id: uint,
    validator: principal
} {
    vote: bool, ;; true = approve, false = reject
    reasoning: (string-ascii 300),
    confidence-level: uint, ;; 1-100 confidence in decision
    timestamp: uint,
    stake-weight: uint
})

;; Evidence submissions for claims
(define-map evidence-submissions uint {
    claim-id: uint,
    submitter: principal,
    evidence-type: (string-ascii 20), ;; "photo", "document", "witness", "report"
    evidence-url: (string-ascii 200),
    description: (string-ascii 300),
    timestamp: uint,
    verified: bool
})

;; Appeal tracking system
(define-map appeals uint {
    claim-id: uint,
    appellant: principal,
    reason: (string-ascii 500),
    additional-evidence: (string-ascii 200),
    appeal-date: uint,
    status: (string-ascii 20), ;; "pending", "approved", "rejected"
    reviewer: (optional principal)
})

;; Fraud detection tracking
(define-map fraud-reports uint {
    claim-id: uint,
    reporter: principal,
    fraud-type: (string-ascii 30), ;; "duplicate", "fabricated", "exaggerated"
    evidence: (string-ascii 300),
    report-date: uint,
    status: (string-ascii 20),
    investigation-result: (optional bool)
})

;; Payout history for transparency
(define-map payouts uint {
    claim-id: uint,
    recipient: principal,
    amount: uint,
    payout-date: uint,
    transaction-hash: (optional (buff 32))
})

;; Data counters
(define-data-var evidence-counter uint u0)
(define-data-var appeal-counter uint u0)
(define-data-var fraud-report-counter uint u0)
(define-data-var payout-counter uint u0)

;; Private Functions

;; Calculate validator weight based on stake and reputation
(define-private (calculate-validator-weight (validator principal))
    (match (map-get? validators validator)
        validator-data
        (let (
            (base-weight u1)
            (stake-multiplier (/ (get stake-amount validator-data) VALIDATOR_STAKE))
            (reputation-bonus (/ (get reputation-score validator-data) u1000))
        )
            (+ base-weight (+ stake-multiplier reputation-bonus))
        )
        u1
    )
)

;; Check if claim validation period is active
(define-private (is-validation-active (claim-id uint))
    (match (map-get? claims claim-id)
        claim-data
        (and 
            (not (get finalized claim-data))
            (<= block-height (get validation-deadline claim-data))
            (is-eq (get status claim-data) "pending")
        )
        false
    )
)

;; Calculate fraud risk score based on various factors
(define-private (calculate-fraud-risk (claim-id uint))
    (match (map-get? claims claim-id)
        claim-data
        (let (
            (amount-factor (if (> (get claim-amount claim-data) u10000000) u30 u10))
            (evidence-factor (if (> (len (get evidence-url claim-data)) u10) u0 u20))
            (timing-factor u10) ;; Could check if claim was submitted too quickly after incident
        )
            (+ amount-factor (+ evidence-factor timing-factor))
        )
        u100 ;; Max risk if claim not found
    )
)

;; Determine if consensus is reached for claim decision
(define-private (has-validation-consensus (claim-id uint))
    (match (map-get? claims claim-id)
        claim-data
        (let (
            (total-votes (get total-votes claim-data))
            (approval-votes (get approval-votes claim-data))
            (required-majority (/ (* total-votes u66) u100)) ;; 66% majority
        )
            (and 
                (>= total-votes MIN_VALIDATORS)
                (>= approval-votes required-majority)
            )
        )
        false
    )
)

;; Public Functions

;; Register as claim validator with stake
(define-public (register-validator 
    (stake-amount uint)
    (specialization (string-ascii 30))
)
    (begin
        (asserts! (>= stake-amount VALIDATOR_STAKE) ERR_INSUFFICIENT_STAKE)
        (asserts! (is-none (map-get? validators tx-sender)) ERR_UNAUTHORIZED)
        
        ;; Store validator information
        (map-set validators tx-sender {
            stake-amount: stake-amount,
            total-validations: u0,
            correct-validations: u0,
            reputation-score: u1000, ;; Starting reputation
            registration-date: block-height,
            status: "active",
            specialization: specialization,
            last-activity: block-height
        })
        
        (var-set total-validators (+ (var-get total-validators) u1))
        (ok true)
    )
)

;; Submit insurance claim with comprehensive details
(define-public (submit-claim 
    (description (string-ascii 500))
    (claim-amount uint)
    (evidence-url (string-ascii 200))
    (claim-type (string-ascii 30))
    (work-category (string-ascii 30))
    (incident-date uint)
)
    (let (
        (claim-id (var-get next-claim-id))
        (validation-deadline (+ block-height VALIDATION_PERIOD))
    )
        ;; Validation checks
        (asserts! (> (len description) u0) ERR_INVALID_CLAIM)
        (asserts! (and (> claim-amount u0) (<= claim-amount MAX_CLAIM_AMOUNT)) ERR_INVALID_CLAIM)
        (asserts! (<= incident-date block-height) ERR_INVALID_CLAIM)
        
        ;; Create claim record
        (map-set claims claim-id {
            claimant: tx-sender,
            description: description,
            claim-amount: claim-amount,
            evidence-url: evidence-url,
            claim-type: claim-type,
            work-category: work-category,
            incident-date: incident-date,
            submission-date: block-height,
            validation-deadline: validation-deadline,
            status: "pending",
            total-votes: u0,
            approval-votes: u0,
            rejection-votes: u0,
            payout-amount: u0,
            finalized: false
        })
        
        ;; Update counters
        (var-set next-claim-id (+ claim-id u1))
        (var-set total-claims (+ (var-get total-claims) u1))
        
        (ok claim-id)
    )
)

;; Validate claim by registered validators
(define-public (validate-claim 
    (claim-id uint)
    (approve bool)
    (reasoning (string-ascii 300))
    (confidence-level uint)
)
    (let (
        (validation-key { claim-id: claim-id, validator: tx-sender })
        (validator-weight (calculate-validator-weight tx-sender))
    )
        ;; Validation checks
        (asserts! (is-some (map-get? validators tx-sender)) ERR_NOT_VALIDATOR)
        (asserts! (is-validation-active claim-id) ERR_VALIDATION_ENDED)
        (asserts! (is-none (map-get? claim-validations validation-key)) ERR_ALREADY_VALIDATED)
        (asserts! (and (>= confidence-level u1) (<= confidence-level u100)) ERR_INVALID_CLAIM)
        
        ;; Record validation vote
        (map-set claim-validations validation-key {
            vote: approve,
            reasoning: reasoning,
            confidence-level: confidence-level,
            timestamp: block-height,
            stake-weight: validator-weight
        })
        
        ;; Update claim vote counts
        (match (map-get? claims claim-id)
            claim-data
            (begin
                (map-set claims claim-id
                    (merge claim-data {
                        total-votes: (+ (get total-votes claim-data) u1),
                        approval-votes: (if approve 
                            (+ (get approval-votes claim-data) validator-weight)
                            (get approval-votes claim-data)
                        ),
                        rejection-votes: (if (not approve)
                            (+ (get rejection-votes claim-data) validator-weight)
                            (get rejection-votes claim-data)
                        )
                    })
                )
                
                ;; Update validator activity
                (match (map-get? validators tx-sender)
                    validator-data
                    (map-set validators tx-sender
                        (merge validator-data {
                            total-validations: (+ (get total-validations validator-data) u1),
                            last-activity: block-height
                        })
                    )
                    false
                )
                
                (ok true)
            )
            ERR_CLAIM_NOT_FOUND
        )
    )
)

;; Finalize claim after validation period
(define-public (finalize-claim (claim-id uint))
    (let (
        (claim-data (unwrap! (map-get? claims claim-id) ERR_CLAIM_NOT_FOUND))
    )
        (asserts! (not (get finalized claim-data)) ERR_CLAIM_APPROVED)
        (asserts! (> block-height (get validation-deadline claim-data)) ERR_VALIDATION_ENDED)
        
        (let (
            (has-consensus (has-validation-consensus claim-id))
            (fraud-risk (calculate-fraud-risk claim-id))
            (final-status (if (and has-consensus (< fraud-risk (var-get fraud-detection-threshold))) "approved" "rejected"))
            (payout-amount (if (is-eq final-status "approved") (get claim-amount claim-data) u0))
        )
            ;; Update claim status
            (map-set claims claim-id
                (merge claim-data {
                    status: final-status,
                    payout-amount: payout-amount,
                    finalized: true
                })
            )
            
            ;; Process payout if approved
            (if (is-eq final-status "approved")
                (begin
                    (var-set total-payouts (+ (var-get total-payouts) payout-amount))
                    (ok payout-amount)
                )
                (ok u0)
            )
        )
    )
)

;; Submit appeal for rejected claims
(define-public (submit-appeal 
    (claim-id uint)
    (reason (string-ascii 500))
    (additional-evidence (string-ascii 200))
)
    (let (
        (claim-data (unwrap! (map-get? claims claim-id) ERR_CLAIM_NOT_FOUND))
        (appeal-id (+ (var-get appeal-counter) u1))
    )
        (asserts! (is-eq tx-sender (get claimant claim-data)) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status claim-data) "rejected") ERR_CLAIM_APPROVED)
        (asserts! (<= (- block-height (get validation-deadline claim-data)) APPEAL_PERIOD) ERR_APPEAL_EXPIRED)
        
        ;; Create appeal record
        (map-set appeals appeal-id {
            claim-id: claim-id,
            appellant: tx-sender,
            reason: reason,
            additional-evidence: additional-evidence,
            appeal-date: block-height,
            status: "pending",
            reviewer: none
        })
        
        ;; Update claim status
        (map-set claims claim-id
            (merge claim-data { status: "appealed" })
        )
        
        (var-set appeal-counter appeal-id)
        (ok appeal-id)
    )
)

;; Submit additional evidence for existing claim
(define-public (submit-evidence 
    (claim-id uint)
    (evidence-type (string-ascii 20))
    (evidence-url (string-ascii 200))
    (description (string-ascii 300))
)
    (let (
        (evidence-id (+ (var-get evidence-counter) u1))
    )
        (asserts! (is-some (map-get? claims claim-id)) ERR_CLAIM_NOT_FOUND)
        
        (map-set evidence-submissions evidence-id {
            claim-id: claim-id,
            submitter: tx-sender,
            evidence-type: evidence-type,
            evidence-url: evidence-url,
            description: description,
            timestamp: block-height,
            verified: false
        })
        
        (var-set evidence-counter evidence-id)
        (ok evidence-id)
    )
)

;; Report suspected fraudulent claim
(define-public (report-fraud 
    (claim-id uint)
    (fraud-type (string-ascii 30))
    (evidence (string-ascii 300))
)
    (let (
        (report-id (+ (var-get fraud-report-counter) u1))
    )
        (asserts! (is-some (map-get? claims claim-id)) ERR_CLAIM_NOT_FOUND)
        (asserts! (is-some (map-get? validators tx-sender)) ERR_NOT_VALIDATOR)
        
        (map-set fraud-reports report-id {
            claim-id: claim-id,
            reporter: tx-sender,
            fraud-type: fraud-type,
            evidence: evidence,
            report-date: block-height,
            status: "pending",
            investigation-result: none
        })
        
        (var-set fraud-report-counter report-id)
        (ok report-id)
    )
)

;; Read-only Functions

;; Get claim information
(define-read-only (get-claim-info (claim-id uint))
    (map-get? claims claim-id)
)

;; Get validator information
(define-read-only (get-validator-info (validator principal))
    (map-get? validators validator)
)

;; Get validation vote
(define-read-only (get-validation-vote (claim-id uint) (validator principal))
    (map-get? claim-validations { claim-id: claim-id, validator: validator })
)

;; Get appeal information
(define-read-only (get-appeal-info (appeal-id uint))
    (map-get? appeals appeal-id)
)

;; Get fraud report
(define-read-only (get-fraud-report (report-id uint))
    (map-get? fraud-reports report-id)
)

;; Get system statistics
(define-read-only (get-system-stats)
    {
        total-claims: (var-get total-claims),
        total-validators: (var-get total-validators),
        total-payouts: (var-get total-payouts),
        next-claim-id: (var-get next-claim-id)
    }
)

;; Check if user can validate specific claim
(define-read-only (can-validate-claim (claim-id uint) (validator principal))
    (let (
        (is-validator (is-some (map-get? validators validator)))
        (already-voted (is-some (map-get? claim-validations { claim-id: claim-id, validator: validator })))
        (validation-active (is-validation-active claim-id))
    )
        (and is-validator (not already-voted) validation-active)
    )
)

