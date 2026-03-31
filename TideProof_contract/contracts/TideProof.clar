;; TideProof - Seafood Freshness and Sustainable Fishing Verification
;; Tracks GPS catch data, species ID, and cold-chain timestamps on-chain
;; Ensures traceability from ocean to consumer

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED          (err u100))
(define-constant ERR-BATCH-NOT-FOUND         (err u101))
(define-constant ERR-ALREADY-EXISTS          (err u102))
(define-constant ERR-INVALID-GPS             (err u103))
(define-constant ERR-INVALID-SPECIES         (err u104))
(define-constant ERR-INVALID-WEIGHT          (err u105))
(define-constant ERR-COLD-CHAIN-BROKEN       (err u106))
(define-constant ERR-BATCH-EXPIRED           (err u107))
(define-constant ERR-ALREADY-CERTIFIED       (err u108))
(define-constant ERR-NOT-REGISTERED          (err u109))
(define-constant ERR-INVALID-TEMP            (err u110))
(define-constant ERR-BATCH-FINALIZED         (err u111))
(define-constant ERR-QUOTA-EXCEEDED          (err u112))
(define-constant ERR-INVALID-VESSEL          (err u113))
(define-constant ERR-HANDLER-NOT-FOUND       (err u114))
(define-constant ERR-INVALID-LICENSE         (err u115))

;; Temperature thresholds (in tenths of a degree Celsius, as signed integers)
;; Cold storage must remain at or below 4.0 C = 40 tenths
;; Frozen storage must remain at or below -18.0 C = -180 tenths
(define-constant MAX-COLD-TEMP-TENTHS   40)   ;; 4.0 C
(define-constant MAX-FROZEN-TEMP-TENTHS -180) ;; -18.0 C

;; Freshness window: max blocks before a catch batch is considered expired
;; ~144 blocks per day on Stacks; 7 days = 1008 blocks
(define-constant FRESHNESS-WINDOW-BLOCKS u1008)

;; Storage modes
(define-constant STORAGE-FRESH  u1)
(define-constant STORAGE-COLD   u2)
(define-constant STORAGE-FROZEN u3)

;; Batch statuses
(define-constant STATUS-ACTIVE     u1)
(define-constant STATUS-IN-TRANSIT u2)
(define-constant STATUS-DELIVERED  u3)
(define-constant STATUS-REJECTED   u4)
(define-constant STATUS-CONSUMED   u5)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-batch-id      uint u1)
(define-data-var next-vessel-id     uint u1)
(define-data-var next-handler-id    uint u1)
(define-data-var total-batches      uint u0)
(define-data-var total-weight-kg    uint u0)  ;; cumulative kg tracked

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Registered fishing vessels
(define-map vessels
  { vessel-id: uint }
  {
    owner:          principal,
    vessel-name:    (string-ascii 64),
    license-number: (string-ascii 32),
    home-port:      (string-ascii 64),
    active:         bool,
    registered-at:  uint,         ;; stacks-block-height
    total-catches:  uint,
    total-kg:       uint
  }
)

;; Vessel lookup by owner principal
(define-map vessel-by-owner
  { owner: principal }
  { vessel-id: uint }
)

;; Registered cold-chain handlers (processors, distributors, retailers)
(define-map handlers
  { handler-id: uint }
  {
    owner:        principal,
    handler-name: (string-ascii 64),
    handler-type: (string-ascii 32),   ;; "processor", "distributor", "retailer"
    location:     (string-ascii 128),
    certified:    bool,
    registered-at: uint
  }
)

;; Handler lookup by owner principal
(define-map handler-by-owner
  { owner: principal }
  { handler-id: uint }
)

;; Species registry - admin-managed list of allowed species codes
(define-map species-registry
  { species-code: (string-ascii 16) }
  {
    common-name:     (string-ascii 64),
    scientific-name: (string-ascii 96),
    quota-grams:     uint,
    endangered:      bool,
    active:          bool
  }
)

;; Per-vessel per-species seasonal quota usage (season = block-height / 52416, ~1 year)
(define-map quota-usage
  { vessel-id: uint, species-code: (string-ascii 16), season: uint }
  { used-grams: uint }
)

;; Core catch batch records
(define-map catch-batches
  { batch-id: uint }
  {
    vessel-id:      uint,
    species-code:   (string-ascii 16),
    catch-weight-g: uint,              ;; weight in grams
    ;; GPS data stored as integer micro-degrees (degrees * 1,000,000)
    ;; Latitude: -90000000 to 90000000, Longitude: -180000000 to 180000000
    gps-lat:        int,
    gps-lon:        int,
    depth-meters:   uint,
    catch-block:    uint,              ;; stacks-block-height at time of catch
    storage-mode:   uint,             ;; STORAGE-FRESH / COLD / FROZEN
    status:         uint,             ;; STATUS-* constants
    current-holder: principal,        ;; who holds the batch right now
    certified:      bool,
    rejected-reason: (optional (string-ascii 128))
  }
)

;; Cold-chain checkpoints - recorded by handlers along the supply chain
(define-map cold-chain-log
  { batch-id: uint, checkpoint-index: uint }
  {
    handler-id:     uint,
    temp-tenths:    int,              ;; temperature in tenths of a degree C
    storage-mode:   uint,
    location:       (string-ascii 128),
    block-recorded: uint,
    notes:          (string-ascii 256)
  }
)

;; Track how many checkpoints each batch has
(define-map batch-checkpoint-count
  { batch-id: uint }
  { count: uint }
)

;; Sustainability certifications issued per batch
(define-map certifications
  { batch-id: uint }
  {
    certifier:  principal,
    standard:   (string-ascii 64),  ;; e.g. "MSC", "ASC", "Friend-of-the-Sea"
    cert-code:  (string-ascii 32),
    issued-at:  uint,
    expires-at: uint,
    notes:      (string-ascii 256)
  }
)

;; Consumer scan / verification log
(define-map scan-log
  { batch-id: uint, scan-index: uint }
  {
    scanner:    principal,
    scanned-at: uint,
    location:   (string-ascii 128)
  }
)

(define-map batch-scan-count
  { batch-id: uint }
  { count: uint }
)

;; Authorized certifiers (set by contract owner)
(define-map authorized-certifiers
  { certifier: principal }
  { active: bool, name: (string-ascii 64) }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-authorized-certifier (who principal))
  (match (map-get? authorized-certifiers { certifier: who })
    entry (get active entry)
    false
  )
)

(define-private (get-current-season)
  ;; ~52416 blocks per year (~144 blocks/day * 364 days)
  (/ stacks-block-height u52416)
)

(define-private (validate-gps (lat int) (lon int))
  (and
    (>= lat -90000000)
    (<= lat  90000000)
    (>= lon -180000000)
    (<= lon  180000000)
  )
)

(define-private (temp-ok-for-mode (temp-tenths int) (mode uint))
  (if (is-eq mode STORAGE-COLD)
    (<= temp-tenths MAX-COLD-TEMP-TENTHS)
    (if (is-eq mode STORAGE-FROZEN)
      (<= temp-tenths MAX-FROZEN-TEMP-TENTHS)
      ;; STORAGE-FRESH - no strict temp constraint enforced here
      true
    )
  )
)

(define-private (batch-is-fresh (catch-block uint))
  (<= (- stacks-block-height catch-block) FRESHNESS-WINDOW-BLOCKS)
)

(define-private (get-vessel-id-for-sender)
  (map-get? vessel-by-owner { owner: tx-sender })
)

(define-private (get-handler-id-for-sender)
  (map-get? handler-by-owner { owner: tx-sender })
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

;; Add or update a species in the registry
(define-public (register-species
    (species-code    (string-ascii 16))
    (common-name     (string-ascii 64))
    (scientific-name (string-ascii 96))
    (quota-grams     uint)
    (endangered      bool)
  )
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> (len species-code) u0) ERR-INVALID-SPECIES)
    (map-set species-registry
      { species-code: species-code }
      {
        common-name:     common-name,
        scientific-name: scientific-name,
        quota-grams:     quota-grams,
        endangered:      endangered,
        active:          true
      }
    )
    (ok true)
  )
)

;; Deactivate a species (e.g. new fishing ban)
(define-public (deactivate-species (species-code (string-ascii 16)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? species-registry { species-code: species-code })
      entry
        (begin
          (map-set species-registry
            { species-code: species-code }
            (merge entry { active: false })
          )
          (ok true)
        )
      ERR-INVALID-SPECIES
    )
  )
)

;; Authorize a certifier
(define-public (authorize-certifier (certifier principal) (name (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set authorized-certifiers
      { certifier: certifier }
      { active: true, name: name }
    )
    (ok true)
  )
)

;; Revoke a certifier
(define-public (revoke-certifier (certifier principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? authorized-certifiers { certifier: certifier })
      entry
        (begin
          (map-set authorized-certifiers
            { certifier: certifier }
            (merge entry { active: false })
          )
          (ok true)
        )
      ERR-NOT-AUTHORIZED
    )
  )
)

;; ============================================================
;; VESSEL REGISTRATION
;; ============================================================

(define-public (register-vessel
    (vessel-name    (string-ascii 64))
    (license-number (string-ascii 32))
    (home-port      (string-ascii 64))
  )
  (let (
    (vessel-id (var-get next-vessel-id))
  )
    (asserts! (is-none (map-get? vessel-by-owner { owner: tx-sender })) ERR-ALREADY-EXISTS)
    (asserts! (> (len vessel-name) u0)    ERR-INVALID-VESSEL)
    (asserts! (> (len license-number) u0) ERR-INVALID-LICENSE)
    (map-set vessels
      { vessel-id: vessel-id }
      {
        owner:          tx-sender,
        vessel-name:    vessel-name,
        license-number: license-number,
        home-port:      home-port,
        active:         true,
        registered-at:  stacks-block-height,
        total-catches:  u0,
        total-kg:       u0
      }
    )
    (map-set vessel-by-owner { owner: tx-sender } { vessel-id: vessel-id })
    (var-set next-vessel-id (+ vessel-id u1))
    (ok vessel-id)
  )
)

;; ============================================================
;; HANDLER REGISTRATION
;; ============================================================

(define-public (register-handler
    (handler-name (string-ascii 64))
    (handler-type (string-ascii 32))
    (location     (string-ascii 128))
  )
  (let (
    (handler-id (var-get next-handler-id))
  )
    (asserts! (is-none (map-get? handler-by-owner { owner: tx-sender })) ERR-ALREADY-EXISTS)
    (asserts! (> (len handler-name) u0) ERR-HANDLER-NOT-FOUND)
    (map-set handlers
      { handler-id: handler-id }
      {
        owner:         tx-sender,
        handler-name:  handler-name,
        handler-type:  handler-type,
        location:      location,
        certified:     false,
        registered-at: stacks-block-height
      }
    )
    (map-set handler-by-owner { owner: tx-sender } { handler-id: handler-id })
    (var-set next-handler-id (+ handler-id u1))
    (ok handler-id)
  )
)

;; Contract owner can certify a handler
(define-public (certify-handler (handler-id uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? handlers { handler-id: handler-id })
      entry
        (begin
          (map-set handlers
            { handler-id: handler-id }
            (merge entry { certified: true })
          )
          (ok true)
        )
      ERR-HANDLER-NOT-FOUND
    )
  )
)

;; ============================================================
;; CATCH BATCH RECORDING
;; ============================================================

;; Record a new catch batch - called by a registered vessel owner
(define-public (record-catch
    (species-code   (string-ascii 16))
    (catch-weight-g uint)
    (gps-lat        int)
    (gps-lon        int)
    (depth-meters   uint)
    (storage-mode   uint)
  )
  (let (
    (batch-id   (var-get next-batch-id))
    (vessel-ref (get-vessel-id-for-sender))
  )
    ;; Vessel must be registered
    (asserts! (is-some vessel-ref) ERR-NOT-REGISTERED)
    (let (
      (vessel-id (get vessel-id (unwrap-panic vessel-ref)))
      (vessel    (unwrap! (map-get? vessels { vessel-id: vessel-id }) ERR-NOT-REGISTERED))
      (species   (unwrap! (map-get? species-registry { species-code: species-code }) ERR-INVALID-SPECIES))
      (season    (get-current-season))
    )
      ;; Validations
      (asserts! (get active vessel)            ERR-NOT-AUTHORIZED)
      (asserts! (get active species)           ERR-INVALID-SPECIES)
      (asserts! (validate-gps gps-lat gps-lon) ERR-INVALID-GPS)
      (asserts! (> catch-weight-g u0)          ERR-INVALID-WEIGHT)
      (asserts!
        (or (is-eq storage-mode STORAGE-FRESH)
            (is-eq storage-mode STORAGE-COLD)
            (is-eq storage-mode STORAGE-FROZEN))
        ERR-INVALID-TEMP
      )

      ;; Quota check
      (let (
        (quota-key   { vessel-id: vessel-id, species-code: species-code, season: season })
        (quota-limit (get quota-grams species))
        (quota-rec   (default-to { used-grams: u0 } (map-get? quota-usage quota-key)))
        (used-so-far (get used-grams quota-rec))
        (new-used    (+ used-so-far catch-weight-g))
      )
        (asserts! (<= new-used quota-limit) ERR-QUOTA-EXCEEDED)

        ;; Update quota usage
        (map-set quota-usage quota-key { used-grams: new-used })

        ;; Write the batch record
        (map-set catch-batches
          { batch-id: batch-id }
          {
            vessel-id:       vessel-id,
            species-code:    species-code,
            catch-weight-g:  catch-weight-g,
            gps-lat:         gps-lat,
            gps-lon:         gps-lon,
            depth-meters:    depth-meters,
            catch-block:     stacks-block-height,
            storage-mode:    storage-mode,
            status:          STATUS-ACTIVE,
            current-holder:  tx-sender,
            certified:       false,
            rejected-reason: none
          }
        )
        (map-set batch-checkpoint-count { batch-id: batch-id } { count: u0 })
        (map-set batch-scan-count       { batch-id: batch-id } { count: u0 })

        ;; Update vessel stats
        (map-set vessels
          { vessel-id: vessel-id }
          (merge vessel {
            total-catches: (+ (get total-catches vessel) u1),
            total-kg:      (+ (get total-kg vessel) (/ catch-weight-g u1000))
          })
        )

        ;; Update global stats
        (var-set next-batch-id   (+ batch-id u1))
        (var-set total-batches   (+ (var-get total-batches) u1))
        (var-set total-weight-kg (+ (var-get total-weight-kg) (/ catch-weight-g u1000)))

        (ok batch-id)
      )
    )
  )
)

;; ============================================================
;; COLD-CHAIN CHECKPOINTS
;; ============================================================

;; Record a cold-chain checkpoint - called by a registered handler
(define-public (record-checkpoint
    (batch-id     uint)
    (temp-tenths  int)
    (storage-mode uint)
    (location     (string-ascii 128))
    (notes        (string-ascii 256))
  )
  (let (
    (handler-ref (get-handler-id-for-sender))
  )
    (asserts! (is-some handler-ref) ERR-NOT-REGISTERED)
    (let (
      (handler-id   (get handler-id (unwrap-panic handler-ref)))
      (handler      (unwrap! (map-get? handlers { handler-id: handler-id }) ERR-HANDLER-NOT-FOUND))
      (batch        (unwrap! (map-get? catch-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
      (cp-count-rec (default-to { count: u0 } (map-get? batch-checkpoint-count { batch-id: batch-id })))
      (cp-index     (get count cp-count-rec))
    )
      ;; Batch must still be active or in transit
      (asserts!
        (or (is-eq (get status batch) STATUS-ACTIVE)
            (is-eq (get status batch) STATUS-IN-TRANSIT))
        ERR-BATCH-FINALIZED
      )

      ;; Temperature must be valid for the declared storage mode
      (asserts!
        (or (is-eq storage-mode STORAGE-FRESH)
            (is-eq storage-mode STORAGE-COLD)
            (is-eq storage-mode STORAGE-FROZEN))
        ERR-INVALID-TEMP
      )
      (asserts! (temp-ok-for-mode temp-tenths storage-mode) ERR-COLD-CHAIN-BROKEN)

      ;; Write checkpoint
      (map-set cold-chain-log
        { batch-id: batch-id, checkpoint-index: cp-index }
        {
          handler-id:     handler-id,
          temp-tenths:    temp-tenths,
          storage-mode:   storage-mode,
          location:       location,
          block-recorded: stacks-block-height,
          notes:          notes
        }
      )
      (map-set batch-checkpoint-count { batch-id: batch-id } { count: (+ cp-index u1) })

      (ok cp-index)
    )
  )
)

;; ============================================================
;; BATCH TRANSFER / STATUS UPDATES
;; ============================================================

;; Transfer custody of a batch to another principal (vessel owner or handler)
(define-public (transfer-batch (batch-id uint) (new-holder principal))
  (let (
    (batch (unwrap! (map-get? catch-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get current-holder batch)) ERR-NOT-AUTHORIZED)
    (asserts!
      (or (is-eq (get status batch) STATUS-ACTIVE)
          (is-eq (get status batch) STATUS-IN-TRANSIT))
      ERR-BATCH-FINALIZED
    )
    (map-set catch-batches
      { batch-id: batch-id }
      (merge batch {
        current-holder: new-holder,
        status:         STATUS-IN-TRANSIT
      })
    )
    (ok true)
  )
)

;; Mark a batch as delivered (called by the receiving handler)
(define-public (mark-delivered (batch-id uint))
  (let (
    (batch (unwrap! (map-get? catch-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get current-holder batch)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status batch) STATUS-IN-TRANSIT) ERR-BATCH-FINALIZED)
    (map-set catch-batches
      { batch-id: batch-id }
      (merge batch { status: STATUS-DELIVERED })
    )
    (ok true)
  )
)

;; Mark a batch as consumed / sold (final state)
(define-public (mark-consumed (batch-id uint))
  (let (
    (batch (unwrap! (map-get? catch-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get current-holder batch)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status batch) STATUS-DELIVERED) ERR-BATCH-FINALIZED)
    (map-set catch-batches
      { batch-id: batch-id }
      (merge batch { status: STATUS-CONSUMED })
    )
    (ok true)
  )
)

;; Reject a batch (e.g. failed quality check)
(define-public (reject-batch (batch-id uint) (reason (string-ascii 128)))
  (let (
    (batch (unwrap! (map-get? catch-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get current-holder batch)) ERR-NOT-AUTHORIZED)
    (asserts!
      (or (is-eq (get status batch) STATUS-ACTIVE)
          (is-eq (get status batch) STATUS-IN-TRANSIT)
          (is-eq (get status batch) STATUS-DELIVERED))
      ERR-BATCH-FINALIZED
    )
    (map-set catch-batches
      { batch-id: batch-id }
      (merge batch {
        status:          STATUS-REJECTED,
        rejected-reason: (some reason)
      })
    )
    (ok true)
  )
)

;; ============================================================
;; SUSTAINABILITY CERTIFICATION
;; ============================================================

;; Issue a sustainability certification for a batch
(define-public (issue-certification
    (batch-id     uint)
    (standard     (string-ascii 64))
    (cert-code    (string-ascii 32))
    (valid-blocks uint)
    (notes        (string-ascii 256))
  )
  (begin
    (asserts! (is-authorized-certifier tx-sender) ERR-NOT-AUTHORIZED)
    (let (
      (batch (unwrap! (map-get? catch-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    )
      (asserts! (not (get certified batch)) ERR-ALREADY-CERTIFIED)
      (asserts!
        (or (is-eq (get status batch) STATUS-ACTIVE)
            (is-eq (get status batch) STATUS-IN-TRANSIT)
            (is-eq (get status batch) STATUS-DELIVERED))
        ERR-BATCH-FINALIZED
      )
      ;; Verify the batch is still within freshness window
      (asserts! (batch-is-fresh (get catch-block batch)) ERR-BATCH-EXPIRED)

      (map-set certifications
        { batch-id: batch-id }
        {
          certifier:  tx-sender,
          standard:   standard,
          cert-code:  cert-code,
          issued-at:  stacks-block-height,
          expires-at: (+ stacks-block-height valid-blocks),
          notes:      notes
        }
      )
      (map-set catch-batches
        { batch-id: batch-id }
        (merge batch { certified: true })
      )
      (ok true)
    )
  )
)

;; ============================================================
;; CONSUMER VERIFICATION / SCANNING
;; ============================================================

;; Any principal can scan / verify a batch (e.g. consumer scanning a QR code)
(define-public (scan-batch (batch-id uint) (location (string-ascii 128)))
  (let (
    (batch    (unwrap! (map-get? catch-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    (scan-rec (default-to { count: u0 } (map-get? batch-scan-count { batch-id: batch-id })))
    (scan-idx (get count scan-rec))
  )
    (map-set scan-log
      { batch-id: batch-id, scan-index: scan-idx }
      {
        scanner:    tx-sender,
        scanned-at: stacks-block-height,
        location:   location
      }
    )
    (map-set batch-scan-count { batch-id: batch-id } { count: (+ scan-idx u1) })
    (ok scan-idx)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Get full batch details
(define-read-only (get-batch (batch-id uint))
  (map-get? catch-batches { batch-id: batch-id })
)

;; Get species info
(define-read-only (get-species (species-code (string-ascii 16)))
  (map-get? species-registry { species-code: species-code })
)

;; Get vessel info by ID
(define-read-only (get-vessel (vessel-id uint))
  (map-get? vessels { vessel-id: vessel-id })
)

;; Get vessel info for a given owner
(define-read-only (get-vessel-for-owner (owner principal))
  (match (map-get? vessel-by-owner { owner: owner })
    ref (map-get? vessels { vessel-id: (get vessel-id ref) })
    none
  )
)

;; Get handler info by ID
(define-read-only (get-handler (handler-id uint))
  (map-get? handlers { handler-id: handler-id })
)

;; Get handler info for a given owner
(define-read-only (get-handler-for-owner (owner principal))
  (match (map-get? handler-by-owner { owner: owner })
    ref (map-get? handlers { handler-id: (get handler-id ref) })
    none
  )
)

;; Get a specific cold-chain checkpoint
(define-read-only (get-checkpoint (batch-id uint) (checkpoint-index uint))
  (map-get? cold-chain-log { batch-id: batch-id, checkpoint-index: checkpoint-index })
)

;; Get total number of checkpoints for a batch
(define-read-only (get-checkpoint-count (batch-id uint))
  (default-to { count: u0 } (map-get? batch-checkpoint-count { batch-id: batch-id }))
)

;; Get sustainability certification for a batch
(define-read-only (get-certification (batch-id uint))
  (map-get? certifications { batch-id: batch-id })
)

;; Check if a batch certification is currently valid
(define-read-only (is-certification-valid (batch-id uint))
  (match (map-get? certifications { batch-id: batch-id })
    cert (<= stacks-block-height (get expires-at cert))
    false
  )
)

;; Get a consumer scan record
(define-read-only (get-scan (batch-id uint) (scan-index uint))
  (map-get? scan-log { batch-id: batch-id, scan-index: scan-index })
)

;; Get total scan count for a batch
(define-read-only (get-scan-count (batch-id uint))
  (default-to { count: u0 } (map-get? batch-scan-count { batch-id: batch-id }))
)

;; Check if a batch is still within its freshness window
(define-read-only (is-batch-fresh (batch-id uint))
  (match (map-get? catch-batches { batch-id: batch-id })
    batch (batch-is-fresh (get catch-block batch))
    false
  )
)

;; Get current quota usage for a vessel + species + current season
(define-read-only (get-quota-usage (vessel-id uint) (species-code (string-ascii 16)))
  (let (
    (season (get-current-season))
  )
    (default-to
      { used-grams: u0 }
      (map-get? quota-usage { vessel-id: vessel-id, species-code: species-code, season: season })
    )
  )
)

;; Get remaining quota for a vessel + species this season
(define-read-only (get-remaining-quota (vessel-id uint) (species-code (string-ascii 16)))
  (match (map-get? species-registry { species-code: species-code })
    species
      (let (
        (limit (get quota-grams species))
        (used  (get used-grams (get-quota-usage vessel-id species-code)))
      )
        (if (>= limit used)
          (some (- limit used))
          (some u0)
        )
      )
    none
  )
)

;; Full provenance summary for a batch - returns key traceability fields
(define-read-only (get-provenance (batch-id uint))
  (match (map-get? catch-batches { batch-id: batch-id })
    batch
      (some {
        batch-id:         batch-id,
        species-code:     (get species-code batch),
        catch-weight-g:   (get catch-weight-g batch),
        gps-lat:          (get gps-lat batch),
        gps-lon:          (get gps-lon batch),
        catch-block:      (get catch-block batch),
        storage-mode:     (get storage-mode batch),
        status:           (get status batch),
        current-holder:   (get current-holder batch),
        certified:        (get certified batch),
        cert-valid:       (is-certification-valid batch-id),
        still-fresh:      (batch-is-fresh (get catch-block batch)),
        checkpoint-count: (get count (get-checkpoint-count batch-id)),
        scan-count:       (get count (get-scan-count batch-id))
      })
    none
  )
)

;; Get global platform stats
(define-read-only (get-platform-stats)
  {
    total-batches:   (var-get total-batches),
    total-weight-kg: (var-get total-weight-kg),
    next-batch-id:   (var-get next-batch-id),
    total-vessels:   (- (var-get next-vessel-id) u1),
    total-handlers:  (- (var-get next-handler-id) u1),
    current-block:   stacks-block-height,
    current-season:  (get-current-season)
  }
)

;; Check whether a principal is an authorized certifier
(define-read-only (is-certifier (who principal))
  (is-authorized-certifier who)
)
