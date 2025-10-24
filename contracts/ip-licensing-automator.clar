;; IP Licensing Automator Contract
;; Manages intellectual property registration, licensing, and royalty distribution

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-IP-NOT-FOUND (err u101))
(define-constant ERR-LICENSE-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-REGISTERED (err u103))
(define-constant ERR-INVALID-AMOUNT (err u104))
(define-constant ERR-INVALID-DURATION (err u105))
(define-constant ERR-LICENSE-EXPIRED (err u106))
(define-constant ERR-UNAUTHORIZED-USE (err u107))
(define-constant ERR-PAYMENT-FAILED (err u108))
(define-constant ERR-INVALID-ROYALTY (err u109))

;; IP Type constants
(define-constant IP-TYPE-PATENT u1)
(define-constant IP-TYPE-COPYRIGHT u2)
(define-constant IP-TYPE-TRADEMARK u3)
(define-constant IP-TYPE-TRADE-SECRET u4)

;; License Status
(define-constant LICENSE-ACTIVE u1)
(define-constant LICENSE-EXPIRED u2)
(define-constant LICENSE-REVOKED u3)

;; Data Variables
(define-data-var ip-nonce uint u0)
(define-data-var license-nonce uint u0)
(define-data-var usage-nonce uint u0)
(define-data-var total-ips-registered uint u0)
(define-data-var total-licenses-issued uint u0)
(define-data-var total-royalties-paid uint u0)

;; Data Maps
(define-map intellectual-properties
    uint
    {
        owner: principal,
        ip-type: uint,
        title: (string-ascii 100),
        description: (string-utf8 500),
        registration-block: uint,
        is-active: bool,
        license-price: uint,
        royalty-rate: uint, ;; basis points
        total-licenses: uint,
        total-revenue: uint
    }
)

(define-map licenses
    uint
    {
        ip-id: uint,
        licensee: principal,
        licensor: principal,
        issue-block: uint,
        expiry-block: uint,
        license-fee: uint,
        status: uint,
        usage-count: uint,
        royalties-paid: uint,
        is-exclusive: bool
    }
)

(define-map usage-records
    uint
    {
        license-id: uint,
        ip-id: uint,
        user: principal,
        usage-block: uint,
        usage-description: (string-utf8 200),
        royalty-amount: uint
    }
)

(define-map owner-ips
    principal
    (list 100 uint)
)

(define-map licensee-licenses
    principal
    (list 50 uint)
)

(define-map ip-licenses
    uint
    (list 100 uint)
)

(define-map ip-hash-registry
    (buff 32)
    uint
)

;; Private Functions
(define-private (is-ip-owner (ip-id uint) (user principal))
    (match (map-get? intellectual-properties ip-id)
        ip (is-eq (get owner ip) user)
        false
    )
)

(define-private (is-license-holder (license-id uint) (user principal))
    (match (map-get? licenses license-id)
        license (is-eq (get licensee license) user)
        false
    )
)

(define-private (calculate-royalty (usage-amount uint) (royalty-rate uint))
    (/ (* usage-amount royalty-rate) u10000)
)

;; Read-only Functions
(define-read-only (get-ip (ip-id uint))
    (ok (map-get? intellectual-properties ip-id))
)

(define-read-only (get-license (license-id uint))
    (ok (map-get? licenses license-id))
)

(define-read-only (get-usage-record (usage-id uint))
    (ok (map-get? usage-records usage-id))
)

(define-read-only (get-owner-ips (owner principal))
    (ok (default-to (list) (map-get? owner-ips owner)))
)

(define-read-only (get-licensee-licenses (licensee principal))
    (ok (default-to (list) (map-get? licensee-licenses licensee)))
)

(define-read-only (get-ip-licenses (ip-id uint))
    (ok (default-to (list) (map-get? ip-licenses ip-id)))
)

(define-read-only (check-ip-exists (ip-hash (buff 32)))
    (ok (is-some (map-get? ip-hash-registry ip-hash)))
)

(define-read-only (get-contract-stats)
    (ok {
        total-ips: (var-get total-ips-registered),
        total-licenses: (var-get total-licenses-issued),
        total-royalties: (var-get total-royalties-paid),
        next-ip-id: (var-get ip-nonce),
        next-license-id: (var-get license-nonce)
    })
)

(define-read-only (verify-license-validity (license-id uint))
    (match (map-get? licenses license-id)
        license 
            (ok {
                is-valid: (and 
                    (is-eq (get status license) LICENSE-ACTIVE)
                    (< stacks-block-height (get expiry-block license))
                ),
                license-info: license
            })
        ERR-LICENSE-NOT-FOUND
    )
)

;; Public Functions
(define-public (register-ip
    (ip-type uint)
    (title (string-ascii 100))
    (description (string-utf8 500))
    (license-price uint)
    (royalty-rate uint)
    (ip-hash (buff 32))
)
    (let
        (
            (ip-id (var-get ip-nonce))
        )
        (asserts! (<= royalty-rate u10000) ERR-INVALID-ROYALTY)
        (asserts! (is-none (map-get? ip-hash-registry ip-hash)) ERR-ALREADY-REGISTERED)
        
        (map-set intellectual-properties ip-id {
            owner: tx-sender,
            ip-type: ip-type,
            title: title,
            description: description,
            registration-block: stacks-block-height,
            is-active: true,
            license-price: license-price,
            royalty-rate: royalty-rate,
            total-licenses: u0,
            total-revenue: u0
        })
        
        (map-set ip-hash-registry ip-hash ip-id)
        
        (map-set owner-ips tx-sender
            (unwrap-panic (as-max-len?
                (append (default-to (list) (map-get? owner-ips tx-sender)) ip-id)
                u100
            ))
        )
        
        (var-set ip-nonce (+ ip-id u1))
        (var-set total-ips-registered (+ (var-get total-ips-registered) u1))
        
        (ok ip-id)
    )
)

(define-public (issue-license
    (ip-id uint)
    (licensee principal)
    (duration-blocks uint)
    (is-exclusive bool)
)
    (let
        (
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
            (license-id (var-get license-nonce))
            (license-fee (get license-price ip))
        )
        (asserts! (get is-active ip) ERR-IP-NOT-FOUND)
        (asserts! (> duration-blocks u0) ERR-INVALID-DURATION)
        
        (map-set licenses license-id {
            ip-id: ip-id,
            licensee: licensee,
            licensor: (get owner ip),
            issue-block: stacks-block-height,
            expiry-block: (+ stacks-block-height duration-blocks),
            license-fee: license-fee,
            status: LICENSE-ACTIVE,
            usage-count: u0,
            royalties-paid: u0,
            is-exclusive: is-exclusive
        })
        
        (map-set licensee-licenses licensee
            (unwrap-panic (as-max-len?
                (append (default-to (list) (map-get? licensee-licenses licensee)) license-id)
                u50
            ))
        )
        
        (map-set ip-licenses ip-id
            (unwrap-panic (as-max-len?
                (append (default-to (list) (map-get? ip-licenses ip-id)) license-id)
                u100
            ))
        )
        
        (map-set intellectual-properties ip-id (merge ip {
            total-licenses: (+ (get total-licenses ip) u1),
            total-revenue: (+ (get total-revenue ip) license-fee)
        }))
        
        (var-set license-nonce (+ license-id u1))
        (var-set total-licenses-issued (+ (var-get total-licenses-issued) u1))
        
        (ok license-id)
    )
)

(define-public (track-usage
    (license-id uint)
    (usage-description (string-utf8 200))
    (usage-value uint)
)
    (let
        (
            (license (unwrap! (map-get? licenses license-id) ERR-LICENSE-NOT-FOUND))
            (ip-id (get ip-id license))
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
            (usage-id (var-get usage-nonce))
            (royalty-amount (calculate-royalty usage-value (get royalty-rate ip)))
        )
        (asserts! (is-license-holder license-id tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status license) LICENSE-ACTIVE) ERR-LICENSE-EXPIRED)
        (asserts! (< stacks-block-height (get expiry-block license)) ERR-LICENSE-EXPIRED)
        
        (map-set usage-records usage-id {
            license-id: license-id,
            ip-id: ip-id,
            user: tx-sender,
            usage-block: stacks-block-height,
            usage-description: usage-description,
            royalty-amount: royalty-amount
        })
        
        (map-set licenses license-id (merge license {
            usage-count: (+ (get usage-count license) u1),
            royalties-paid: (+ (get royalties-paid license) royalty-amount)
        }))
        
        (map-set intellectual-properties ip-id (merge ip {
            total-revenue: (+ (get total-revenue ip) royalty-amount)
        }))
        
        (var-set usage-nonce (+ usage-id u1))
        (var-set total-royalties-paid (+ (var-get total-royalties-paid) royalty-amount))
        
        (ok usage-id)
    )
)

(define-public (process-royalty-payment
    (license-id uint)
    (payment-amount uint)
)
    (let
        (
            (license (unwrap! (map-get? licenses license-id) ERR-LICENSE-NOT-FOUND))
            (ip-id (get ip-id license))
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
        )
        (asserts! (is-license-holder license-id tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (> payment-amount u0) ERR-INVALID-AMOUNT)
        
        (map-set licenses license-id (merge license {
            royalties-paid: (+ (get royalties-paid license) payment-amount)
        }))
        
        (map-set intellectual-properties ip-id (merge ip {
            total-revenue: (+ (get total-revenue ip) payment-amount)
        }))
        
        (var-set total-royalties-paid (+ (var-get total-royalties-paid) payment-amount))
        
        (ok true)
    )
)

(define-public (revoke-license (license-id uint))
    (let
        (
            (license (unwrap! (map-get? licenses license-id) ERR-LICENSE-NOT-FOUND))
            (ip-id (get ip-id license))
        )
        (asserts! (or 
            (is-eq tx-sender (get licensor license))
            (is-eq tx-sender CONTRACT-OWNER)
        ) ERR-NOT-AUTHORIZED)
        
        (map-set licenses license-id (merge license {
            status: LICENSE-REVOKED
        }))
        
        (ok true)
    )
)

(define-public (update-license-price (ip-id uint) (new-price uint))
    (let
        (
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
        )
        (asserts! (is-ip-owner ip-id tx-sender) ERR-NOT-AUTHORIZED)
        
        (map-set intellectual-properties ip-id (merge ip {
            license-price: new-price
        }))
        
        (ok true)
    )
)

(define-public (update-royalty-rate (ip-id uint) (new-rate uint))
    (let
        (
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
        )
        (asserts! (is-ip-owner ip-id tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-rate u10000) ERR-INVALID-ROYALTY)
        
        (map-set intellectual-properties ip-id (merge ip {
            royalty-rate: new-rate
        }))
        
        (ok true)
    )
)

(define-public (transfer-ip-ownership (ip-id uint) (new-owner principal))
    (let
        (
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
        )
        (asserts! (is-ip-owner ip-id tx-sender) ERR-NOT-AUTHORIZED)
        
        (map-set intellectual-properties ip-id (merge ip {
            owner: new-owner
        }))
        
        (map-set owner-ips new-owner
            (unwrap-panic (as-max-len?
                (append (default-to (list) (map-get? owner-ips new-owner)) ip-id)
                u100
            ))
        )
        
        (ok true)
    )
)

(define-public (deactivate-ip (ip-id uint))
    (let
        (
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
        )
        (asserts! (is-ip-owner ip-id tx-sender) ERR-NOT-AUTHORIZED)
        
        (map-set intellectual-properties ip-id (merge ip {
            is-active: false
        }))
        
        (ok true)
    )
)

(define-public (prevent-unauthorized-use (ip-id uint) (alleged-user principal))
    (let
        (
            (ip (unwrap! (map-get? intellectual-properties ip-id) ERR-IP-NOT-FOUND))
        )
        (asserts! (or 
            (is-ip-owner ip-id tx-sender)
            (is-eq tx-sender CONTRACT-OWNER)
        ) ERR-NOT-AUTHORIZED)
        
        (ok true)
    )
)

;; title: ip-licensing-automator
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

