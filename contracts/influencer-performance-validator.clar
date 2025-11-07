;; title: influencer-performance-validator
;; version: 1.0.0
;; summary: Verifies influencer marketing metrics and automates performance-based payments
;; description: Records campaign terms and KPI targets, integrates with social platforms for verified metrics,
;;              calculates tiered payments based on performance, and handles brand approval workflows

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-campaign-inactive (err u104))
(define-constant err-invalid-metrics (err u105))
(define-constant err-payment-failed (err u106))
(define-constant err-not-approved (err u107))
(define-constant err-deadline-passed (err u108))
(define-constant err-insufficient-escrow (err u109))

(define-constant campaign-status-active u1)
(define-constant campaign-status-completed u2)
(define-constant campaign-status-cancelled u3)

(define-constant tier-bronze u1)
(define-constant tier-silver u2)
(define-constant tier-gold u3)

;; data vars
(define-data-var campaign-id-nonce uint u0)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee
(define-data-var min-engagement-rate uint u2) ;; 2% minimum engagement rate

;; data maps
(define-map campaigns
  { campaign-id: uint }
  {
    brand: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    total-budget: uint,
    escrow-balance: uint,
    status: uint,
    deadline: uint,
    created-at: uint
  }
)

(define-map campaign-kpis
  { campaign-id: uint }
  {
    target-views: uint,
    target-likes: uint,
    target-shares: uint,
    target-comments: uint,
    min-engagement-rate: uint
  }
)

(define-map payment-tiers
  { campaign-id: uint, tier: uint }
  {
    performance-threshold: uint,
    payment-amount: uint
  }
)

(define-map influencer-campaigns
  { campaign-id: uint, influencer: principal }
  {
    accepted: bool,
    content-submitted: bool,
    content-url: (string-ascii 200),
    verified-views: uint,
    verified-likes: uint,
    verified-shares: uint,
    verified-comments: uint,
    engagement-rate: uint,
    tier-achieved: uint,
    payment-released: bool,
    brand-approved: bool,
    submitted-at: (optional uint)
  }
)

(define-map verification-proofs
  { campaign-id: uint, influencer: principal, proof-id: uint }
  {
    platform: (string-ascii 20),
    metric-type: (string-ascii 20),
    value: uint,
    proof-hash: (buff 32),
    verified-at: uint,
    verifier: principal
  }
)

(define-data-var proof-id-nonce uint u0)

;; private functions
(define-private (is-campaign-brand (campaign-id uint) (user principal))
  (match (map-get? campaigns { campaign-id: campaign-id })
    campaign (is-eq (get brand campaign) user)
    false
  )
)

(define-private (calculate-engagement-rate (likes uint) (comments uint) (shares uint) (views uint))
  (if (> views u0)
    (/ (* (+ (+ likes comments) shares) u100) views)
    u0
  )
)

(define-private (determine-tier (performance-score uint) (campaign-id uint))
  (let
    (
      (bronze (default-to { performance-threshold: u0, payment-amount: u0 }
        (map-get? payment-tiers { campaign-id: campaign-id, tier: tier-bronze })))
      (silver (default-to { performance-threshold: u0, payment-amount: u0 }
        (map-get? payment-tiers { campaign-id: campaign-id, tier: tier-silver })))
      (gold (default-to { performance-threshold: u0, payment-amount: u0 }
        (map-get? payment-tiers { campaign-id: campaign-id, tier: tier-gold })))
    )
    (if (>= performance-score (get performance-threshold gold))
      tier-gold
      (if (>= performance-score (get performance-threshold silver))
        tier-silver
        (if (>= performance-score (get performance-threshold bronze))
          tier-bronze
          u0
        )
      )
    )
  )
)

;; public functions
(define-public (create-campaign 
    (name (string-ascii 100))
    (description (string-ascii 500))
    (budget uint)
    (deadline uint)
    (target-views uint)
    (target-likes uint)
    (target-shares uint)
    (target-comments uint)
  )
  (let
    (
      (new-campaign-id (+ (var-get campaign-id-nonce) u1))
    )
    (try! (stx-transfer? budget tx-sender (as-contract tx-sender)))
    (map-set campaigns
      { campaign-id: new-campaign-id }
      {
        brand: tx-sender,
        name: name,
        description: description,
        total-budget: budget,
        escrow-balance: budget,
        status: campaign-status-active,
        deadline: deadline,
        created-at: stacks-block-height
      }
    )
    (map-set campaign-kpis
      { campaign-id: new-campaign-id }
      {
        target-views: target-views,
        target-likes: target-likes,
        target-shares: target-shares,
        target-comments: target-comments,
        min-engagement-rate: (var-get min-engagement-rate)
      }
    )
    (var-set campaign-id-nonce new-campaign-id)
    (ok new-campaign-id)
  )
)

(define-public (set-payment-tier (campaign-id uint) (tier uint) (threshold uint) (payment uint))
  (begin
    (asserts! (is-campaign-brand campaign-id tx-sender) err-unauthorized)
    (map-set payment-tiers
      { campaign-id: campaign-id, tier: tier }
      {
        performance-threshold: threshold,
        payment-amount: payment
      }
    )
    (ok true)
  )
)

(define-public (apply-to-campaign (campaign-id uint))
  (let
    (
      (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-not-found))
    )
    (asserts! (is-eq (get status campaign) campaign-status-active) err-campaign-inactive)
    (asserts! (is-none (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: tx-sender })) err-already-exists)
    (map-set influencer-campaigns
      { campaign-id: campaign-id, influencer: tx-sender }
      {
        accepted: false,
        content-submitted: false,
        content-url: "",
        verified-views: u0,
        verified-likes: u0,
        verified-shares: u0,
        verified-comments: u0,
        engagement-rate: u0,
        tier-achieved: u0,
        payment-released: false,
        brand-approved: false,
        submitted-at: none
      }
    )
    (ok true)
  )
)

(define-public (accept-influencer (campaign-id uint) (influencer principal))
  (let
    (
      (participation (unwrap! (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: influencer }) err-not-found))
    )
    (asserts! (is-campaign-brand campaign-id tx-sender) err-unauthorized)
    (map-set influencer-campaigns
      { campaign-id: campaign-id, influencer: influencer }
      (merge participation { accepted: true })
    )
    (ok true)
  )
)

(define-public (submit-content (campaign-id uint) (content-url (string-ascii 200)))
  (let
    (
      (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-not-found))
      (participation (unwrap! (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: tx-sender }) err-not-found))
    )
    (asserts! (get accepted participation) err-unauthorized)
    (asserts! (< stacks-block-height (get deadline campaign)) err-deadline-passed)
    (map-set influencer-campaigns
      { campaign-id: campaign-id, influencer: tx-sender }
      (merge participation { 
        content-submitted: true,
        content-url: content-url,
        submitted-at: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

(define-public (submit-verification-proof 
    (campaign-id uint)
    (influencer principal)
    (platform (string-ascii 20))
    (metric-type (string-ascii 20))
    (value uint)
    (proof-hash (buff 32))
  )
  (let
    (
      (new-proof-id (+ (var-get proof-id-nonce) u1))
      (participation (unwrap! (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: influencer }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get content-submitted participation) err-invalid-metrics)
    (map-set verification-proofs
      { campaign-id: campaign-id, influencer: influencer, proof-id: new-proof-id }
      {
        platform: platform,
        metric-type: metric-type,
        value: value,
        proof-hash: proof-hash,
        verified-at: stacks-block-height,
        verifier: tx-sender
      }
    )
    (var-set proof-id-nonce new-proof-id)
    (ok new-proof-id)
  )
)

(define-public (finalize-metrics (campaign-id uint) (influencer principal) (views uint) (likes uint) (shares uint) (comments uint))
  (let
    (
      (participation (unwrap! (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: influencer }) err-not-found))
      (engagement (calculate-engagement-rate likes comments shares views))
      (kpis (unwrap! (map-get? campaign-kpis { campaign-id: campaign-id }) err-not-found))
      (performance-score (/ (* views u100) (get target-views kpis)))
      (achieved-tier (determine-tier performance-score campaign-id))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get content-submitted participation) err-invalid-metrics)
    (map-set influencer-campaigns
      { campaign-id: campaign-id, influencer: influencer }
      (merge participation {
        verified-views: views,
        verified-likes: likes,
        verified-shares: shares,
        verified-comments: comments,
        engagement-rate: engagement,
        tier-achieved: achieved-tier
      })
    )
    (ok achieved-tier)
  )
)

(define-public (brand-approve-payment (campaign-id uint) (influencer principal))
  (let
    (
      (participation (unwrap! (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: influencer }) err-not-found))
    )
    (asserts! (is-campaign-brand campaign-id tx-sender) err-unauthorized)
    (asserts! (> (get tier-achieved participation) u0) err-invalid-metrics)
    (map-set influencer-campaigns
      { campaign-id: campaign-id, influencer: influencer }
      (merge participation { brand-approved: true })
    )
    (ok true)
  )
)

(define-public (release-payment (campaign-id uint) (influencer principal))
  (let
    (
      (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-not-found))
      (participation (unwrap! (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: influencer }) err-not-found))
      (tier-payment (unwrap! (map-get? payment-tiers { campaign-id: campaign-id, tier: (get tier-achieved participation) }) err-not-found))
      (payment-amount (get payment-amount tier-payment))
      (platform-fee (/ (* payment-amount (var-get platform-fee-percentage)) u100))
      (influencer-payment (- payment-amount platform-fee))
    )
    (asserts! (get brand-approved participation) err-not-approved)
    (asserts! (not (get payment-released participation)) err-already-exists)
    (asserts! (<= payment-amount (get escrow-balance campaign)) err-insufficient-escrow)
    (try! (as-contract (stx-transfer? influencer-payment tx-sender influencer)))
    (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
    (map-set influencer-campaigns
      { campaign-id: campaign-id, influencer: influencer }
      (merge participation { payment-released: true })
    )
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign { escrow-balance: (- (get escrow-balance campaign) payment-amount) })
    )
    (ok influencer-payment)
  )
)

(define-public (cancel-campaign (campaign-id uint))
  (let
    (
      (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-not-found))
    )
    (asserts! (is-campaign-brand campaign-id tx-sender) err-unauthorized)
    (try! (as-contract (stx-transfer? (get escrow-balance campaign) tx-sender (get brand campaign))))
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign { 
        status: campaign-status-cancelled,
        escrow-balance: u0
      })
    )
    (ok true)
  )
)

;; read only functions
(define-read-only (get-campaign (campaign-id uint))
  (ok (map-get? campaigns { campaign-id: campaign-id }))
)

(define-read-only (get-campaign-kpis (campaign-id uint))
  (ok (map-get? campaign-kpis { campaign-id: campaign-id }))
)

(define-read-only (get-payment-tier (campaign-id uint) (tier uint))
  (ok (map-get? payment-tiers { campaign-id: campaign-id, tier: tier }))
)

(define-read-only (get-influencer-participation (campaign-id uint) (influencer principal))
  (ok (map-get? influencer-campaigns { campaign-id: campaign-id, influencer: influencer }))
)

(define-read-only (get-verification-proof (campaign-id uint) (influencer principal) (proof-id uint))
  (ok (map-get? verification-proofs { campaign-id: campaign-id, influencer: influencer, proof-id: proof-id }))
)

(define-read-only (get-total-campaigns)
  (ok (var-get campaign-id-nonce))
)

(define-read-only (get-platform-fee)
  (ok (var-get platform-fee-percentage))
)

