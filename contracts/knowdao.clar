;; KnowDAO - Blockchain Knowledge Marketplace
;; A decentralized platform for trading and curating verified expertise

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-price (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-already-purchased (err u107))
(define-constant err-not-validated (err u108))
(define-constant err-invalid-stake (err u109))
(define-constant err-no-rewards (err u110))
(define-constant err-invalid-status (err u111))

;; Minimum stake required for validation
(define-constant min-stake u100000)

;; Reward percentages
(define-constant curator-reward-percent u10)
(define-constant platform-fee-percent u5)

;; Data Variables
(define-data-var knowledge-counter uint u0)
(define-data-var total-platform-fees uint u0)

;; Data Maps

;; Knowledge submissions
(define-map knowledge-items
  { knowledge-id: uint }
  {
    title: (string-ascii 256),
    content-hash: (string-ascii 256),
    author: principal,
    price: uint,
    created-at: uint,
    total-earned: uint,
    validation-status: (string-ascii 20),
    validation-votes-for: uint,
    validation-votes-against: uint,
    total-purchases: uint
  }
)

;; User reputation scores
(define-map user-reputation
  { user: principal }
  {
    reputation-score: uint,
    total-contributions: uint,
    total-validations: uint,
    successful-validations: uint
  }
)

;; Knowledge access tracking
(define-map knowledge-access
  { user: principal, knowledge-id: uint }
  { has-access: bool, purchased-at: uint }
)

;; Validation stakes
(define-map validation-stakes
  { user: principal, knowledge-id: uint }
  {
    stake-amount: uint,
    vote: bool,
    has-voted: bool,
    rewards-claimed: bool
  }
)

;; User earnings
(define-map user-earnings
  { user: principal }
  { total-earned: uint, withdrawn: uint }
)

;; Validator list per knowledge item
(define-map knowledge-validators
  { knowledge-id: uint, validator: principal }
  { is-validator: bool }
)

;; Read-only functions

;; Get knowledge item details
(define-read-only (get-knowledge (knowledge-id uint))
  (map-get? knowledge-items { knowledge-id: knowledge-id })
)

;; Get user reputation
(define-read-only (get-reputation (user principal))
  (default-to 
    { reputation-score: u0, total-contributions: u0, total-validations: u0, successful-validations: u0 }
    (map-get? user-reputation { user: user })
  )
)

;; Check if user has access to knowledge
(define-read-only (has-knowledge-access (user principal) (knowledge-id uint))
  (match (map-get? knowledge-access { user: user, knowledge-id: knowledge-id })
    access-info (get has-access access-info)
    false
  )
)

;; Get user earnings
(define-read-only (get-user-earnings (user principal))
  (default-to
    { total-earned: u0, withdrawn: u0 }
    (map-get? user-earnings { user: user })
  )
)

;; Get validation stake info
(define-read-only (get-validation-stake (user principal) (knowledge-id uint))
  (map-get? validation-stakes { user: user, knowledge-id: knowledge-id })
)

;; Get total knowledge count
(define-read-only (get-knowledge-count)
  (ok (var-get knowledge-counter))
)

;; Get platform fees collected
(define-read-only (get-platform-fees)
  (ok (var-get total-platform-fees))
)

;; Calculate reputation weight for voting
(define-read-only (calculate-vote-weight (user principal))
  (let
    (
      (reputation (get-reputation user))
      (base-weight u1)
      (reputation-bonus (/ (get reputation-score reputation) u100))
    )
    (+ base-weight reputation-bonus)
  )
)

;; Public functions

;; Submit new knowledge
(define-public (submit-knowledge (title (string-ascii 256)) (content-hash (string-ascii 256)) (price uint))
  (let
    (
      (knowledge-id (+ (var-get knowledge-counter) u1))
      (author tx-sender)
    )
    (asserts! (> price u0) err-invalid-price)
    
    ;; Create knowledge item
    (map-set knowledge-items
      { knowledge-id: knowledge-id }
      {
        title: title,
        content-hash: content-hash,
        author: author,
        price: price,
        created-at: stacks-block-height,
        total-earned: u0,
        validation-status: "pending",
        validation-votes-for: u0,
        validation-votes-against: u0,
        total-purchases: u0
      }
    )
    
    ;; Initialize author earnings if needed
    (if (is-none (map-get? user-earnings { user: author }))
      (map-set user-earnings { user: author } { total-earned: u0, withdrawn: u0 })
      true
    )
    
    ;; Update author's reputation
    (update-user-contribution author)
    
    ;; Increment counter
    (var-set knowledge-counter knowledge-id)
    
    (ok knowledge-id)
  )
)

;; Stake for validation
(define-public (stake-for-validation (knowledge-id uint) (stake-amount uint))
  (let
    (
      (staker tx-sender)
      (knowledge (unwrap! (get-knowledge knowledge-id) err-not-found))
    )
    ;; Validate stake amount
    (asserts! (>= stake-amount min-stake) err-invalid-stake)
    
    ;; Check if already staked
    (asserts! (is-none (map-get? validation-stakes { user: staker, knowledge-id: knowledge-id })) err-already-exists)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount staker (as-contract tx-sender)))
    
    ;; Record stake
    (map-set validation-stakes
      { user: staker, knowledge-id: knowledge-id }
      {
        stake-amount: stake-amount,
        vote: false,
        has-voted: false,
        rewards-claimed: false
      }
    )
    
    ;; Mark as validator
    (map-set knowledge-validators
      { knowledge-id: knowledge-id, validator: staker }
      { is-validator: true }
    )
    
    (ok true)
  )
)

;; Vote on knowledge validation
(define-public (vote-on-knowledge (knowledge-id uint) (approve bool))
  (let
    (
      (voter tx-sender)
      (knowledge (unwrap! (get-knowledge knowledge-id) err-not-found))
      (stake-info (unwrap! (map-get? validation-stakes { user: voter, knowledge-id: knowledge-id }) err-unauthorized))
      (vote-weight (calculate-vote-weight voter))
    )
    ;; Check if already voted
    (asserts! (not (get has-voted stake-info)) err-already-voted)
    
    ;; Update stake with vote
    (map-set validation-stakes
      { user: voter, knowledge-id: knowledge-id }
      (merge stake-info { vote: approve, has-voted: true })
    )
    
    ;; Update knowledge vote counts
    (if approve
      (map-set knowledge-items
        { knowledge-id: knowledge-id }
        (merge knowledge { validation-votes-for: (+ (get validation-votes-for knowledge) vote-weight) })
      )
      (map-set knowledge-items
        { knowledge-id: knowledge-id }
        (merge knowledge { validation-votes-against: (+ (get validation-votes-against knowledge) vote-weight) })
      )
    )
    
    ;; Update validator reputation
    (update-validator-stats voter)
    
    ;; Check if validation threshold reached (simple majority)
    (let
      (
        (updated-knowledge (unwrap! (get-knowledge knowledge-id) err-not-found))
        (total-votes (+ (get validation-votes-for updated-knowledge) (get validation-votes-against updated-knowledge)))
      )
      (if (>= total-votes u3) ;; Require at least 3 weighted votes
        (if (> (get validation-votes-for updated-knowledge) (get validation-votes-against updated-knowledge))
          (begin
            (map-set knowledge-items
              { knowledge-id: knowledge-id }
              (merge updated-knowledge { validation-status: "validated" })
            )
            (ok "validated")
          )
          (begin
            (map-set knowledge-items
              { knowledge-id: knowledge-id }
              (merge updated-knowledge { validation-status: "rejected" })
            )
            (ok "rejected")
          )
        )
        (ok "pending")
      )
    )
  )
)

;; Purchase knowledge access
(define-public (purchase-knowledge-access (knowledge-id uint))
  (let
    (
      (buyer tx-sender)
      (knowledge (unwrap! (get-knowledge knowledge-id) err-not-found))
      (author (get author knowledge))
      (price (get price knowledge))
      (platform-fee (/ (* price platform-fee-percent) u100))
      (author-payment (- price platform-fee))
    )
    ;; Check if knowledge is validated
    (asserts! (is-eq (get validation-status knowledge) "validated") err-not-validated)
    
    ;; Check if already purchased
    (asserts! (not (has-knowledge-access buyer knowledge-id)) err-already-purchased)
    
    ;; Transfer payment
    (try! (stx-transfer? price buyer (as-contract tx-sender)))
    
    ;; Record access
    (map-set knowledge-access
      { user: buyer, knowledge-id: knowledge-id }
      { has-access: true, purchased-at: stacks-block-height }
    )
    
    ;; Update knowledge stats
    (map-set knowledge-items
      { knowledge-id: knowledge-id }
      (merge knowledge 
        { 
          total-earned: (+ (get total-earned knowledge) author-payment),
          total-purchases: (+ (get total-purchases knowledge) u1)
        }
      )
    )
    
    ;; Update author earnings
    (let
      (
        (author-earnings (get-user-earnings author))
      )
      (map-set user-earnings
        { user: author }
        { total-earned: (+ (get total-earned author-earnings) author-payment), withdrawn: (get withdrawn author-earnings) }
      )
    )
    
    ;; Update platform fees
    (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
    
    (ok true)
  )
)

;; Claim curation rewards
(define-public (claim-curation-rewards (knowledge-id uint))
  (let
    (
      (claimer tx-sender)
      (knowledge (unwrap! (get-knowledge knowledge-id) err-not-found))
      (stake-info (unwrap! (map-get? validation-stakes { user: claimer, knowledge-id: knowledge-id }) err-unauthorized))
      (stake-amount (get stake-amount stake-info))
    )
    ;; Check if already claimed
    (asserts! (not (get rewards-claimed stake-info)) err-already-exists)
    
    ;; Check if voted
    (asserts! (get has-voted stake-info) err-unauthorized)
    
    ;; Calculate rewards based on correct vote
    (let
      (
        (was-correct-vote 
          (if (is-eq (get validation-status knowledge) "validated")
            (get vote stake-info)
            (not (get vote stake-info))
          )
        )
        (reward-amount (if was-correct-vote (/ (* stake-amount curator-reward-percent) u100) u0))
      )
      ;; Return stake plus reward
      (try! (as-contract (stx-transfer? (+ stake-amount reward-amount) tx-sender claimer)))
      
      ;; Mark as claimed
      (map-set validation-stakes
        { user: claimer, knowledge-id: knowledge-id }
        (merge stake-info { rewards-claimed: true })
      )
      
      ;; Update reputation for successful validation
      (if was-correct-vote
        (update-successful-validation claimer)
        true
      )
      
      (ok reward-amount)
    )
  )
)

;; Withdraw earnings
(define-public (withdraw-earnings (amount uint))
  (let
    (
      (user tx-sender)
      (earnings (get-user-earnings user))
      (available (- (get total-earned earnings) (get withdrawn earnings)))
    )
    ;; Check sufficient balance
    (asserts! (>= available amount) err-insufficient-funds)
    
    ;; Transfer funds
    (try! (as-contract (stx-transfer? amount tx-sender user)))
    
    ;; Update withdrawn amount
    (map-set user-earnings
      { user: user }
      { total-earned: (get total-earned earnings), withdrawn: (+ (get withdrawn earnings) amount) }
    )
    
    (ok true)
  )
)

;; Update knowledge price (author only)
(define-public (update-knowledge-price (knowledge-id uint) (new-price uint))
  (let
    (
      (knowledge (unwrap! (get-knowledge knowledge-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get author knowledge)) err-unauthorized)
    (asserts! (> new-price u0) err-invalid-price)
    
    (map-set knowledge-items
      { knowledge-id: knowledge-id }
      (merge knowledge { price: new-price })
    )
    
    (ok true)
  )
)

;; Private functions

;; Update user contribution count
(define-private (update-user-contribution (user principal))
  (let
    (
      (current-reputation (get-reputation user))
    )
    (map-set user-reputation
      { user: user }
      {
        reputation-score: (+ (get reputation-score current-reputation) u10),
        total-contributions: (+ (get total-contributions current-reputation) u1),
        total-validations: (get total-validations current-reputation),
        successful-validations: (get successful-validations current-reputation)
      }
    )
  )
)

;; Update validator statistics
(define-private (update-validator-stats (validator principal))
  (let
    (
      (current-reputation (get-reputation validator))
    )
    (map-set user-reputation
      { user: validator }
      {
        reputation-score: (get reputation-score current-reputation),
        total-contributions: (get total-contributions current-reputation),
        total-validations: (+ (get total-validations current-reputation) u1),
        successful-validations: (get successful-validations current-reputation)
      }
    )
  )
)

;; Update successful validation count
(define-private (update-successful-validation (validator principal))
  (let
    (
      (current-reputation (get-reputation validator))
    )
    (map-set user-reputation
      { user: validator }
      {
        reputation-score: (+ (get reputation-score current-reputation) u5),
        total-contributions: (get total-contributions current-reputation),
        total-validations: (get total-validations current-reputation),
        successful-validations: (+ (get successful-validations current-reputation) u1)
      }
    )
  )
)

;; title: knowdao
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

