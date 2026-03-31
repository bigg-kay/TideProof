# TideProof

## Seafood Freshness and Sustainable Fishing Verification on Stacks

TideProof is a Clarity smart contract deployed on the Stacks blockchain that brings full traceability to the seafood supply chain. From the moment a catch is recorded at sea through cold-chain handling, sustainability certification, and final consumer verification, every event is written immutably on-chain. The contract enforces GPS validation, species quota limits, temperature compliance, freshness windows, and custody transfers so that any participant — fisher, processor, distributor, retailer, or consumer — can verify the provenance and integrity of a seafood batch.

---

## Table of Contents

- [Features](#features)
- [Architecture Overview](#architecture-overview)
- [Data Structures](#data-structures)
- [Constants and Configuration](#constants-and-configuration)
- [Contract Functions](#contract-functions)
  - [Admin Functions](#admin-functions)
  - [Vessel Registration](#vessel-registration)
  - [Handler Registration](#handler-registration)
  - [Catch Batch Recording](#catch-batch-recording)
  - [Cold-Chain Checkpoints](#cold-chain-checkpoints)
  - [Batch Transfers and Status Updates](#batch-transfers-and-status-updates)
  - [Sustainability Certification](#sustainability-certification)
  - [Consumer Verification](#consumer-verification)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [License](#license)

---

## Features

- **GPS catch recording** — Latitude and longitude stored as integer micro-degrees with range validation. Each batch records exact catch location, depth, and Stacks block height at time of capture.
- **Species registry** — Admin-managed species list with common name, scientific name, per-season quota (in grams), and endangered status flags.
- **Seasonal quota enforcement** — Per-vessel, per-species quota tracked each season (approximately one year of Stacks blocks). Catches that would exceed the limit are rejected on-chain.
- **Cold-chain checkpoints** — Registered handlers record temperature readings, storage mode, and location at every handoff point. Temperature compliance is validated against strict thresholds at write time.
- **Storage mode validation** — Three modes are supported: fresh, cold (max 4.0 C), and frozen (max -18.0 C). Checkpoints that violate temperature bounds for the declared mode are rejected.
- **Freshness window** — Batches are valid for approximately seven days (1008 Stacks blocks). Certifications cannot be issued to expired batches.
- **Custody transfers** — Batches move through the supply chain via explicit on-chain transfers. Only the current holder may transfer, deliver, consume, or reject a batch.
- **Sustainability certifications** — Authorized certifiers (e.g. MSC, ASC, Friend of the Sea) can issue time-limited certifications to active batches. Certification validity is checked in real time.
- **Consumer scan log** — Any principal can scan a batch by ID (e.g. via QR code at point of sale) and the scan event is recorded with block height and location.
- **Full provenance query** — A single read-only call returns a complete traceability summary including catch coordinates, storage mode, status, certification validity, freshness status, checkpoint count, and scan count.
- **Platform statistics** — Global counters track total batches, cumulative weight, vessel count, and handler count.

---

## Architecture Overview

```
Contract Owner
    |
    +-- registers species, authorizes certifiers, certifies handlers
    
Vessel Owner (Fisher)
    |
    +-- register-vessel
    +-- record-catch  -->  Catch Batch (batch-id)
                                |
                                +-- Cold-Chain Handlers
                                |       |
                                |       +-- register-handler
                                |       +-- record-checkpoint (temp, location)
                                |       +-- transfer-batch
                                |       +-- mark-delivered
                                |
                                +-- Authorized Certifier
                                |       |
                                |       +-- issue-certification
                                |
                                +-- Consumer
                                        |
                                        +-- scan-batch
                                        +-- get-provenance
```

---

## Data Structures

### vessels

Stores registered fishing vessels.

| Field | Type | Description |
|---|---|---|
| owner | principal | Stacks address of the vessel owner |
| vessel-name | string-ascii 64 | Human-readable vessel name |
| license-number | string-ascii 32 | Fishing license number |
| home-port | string-ascii 64 | Port of registration |
| active | bool | Whether the vessel may record catches |
| registered-at | uint | Block height at registration |
| total-catches | uint | Cumulative catch batches recorded |
| total-kg | uint | Cumulative kilograms landed |

### handlers

Stores registered cold-chain participants (processors, distributors, retailers).

| Field | Type | Description |
|---|---|---|
| owner | principal | Stacks address of the handler |
| handler-name | string-ascii 64 | Business or entity name |
| handler-type | string-ascii 32 | "processor", "distributor", or "retailer" |
| location | string-ascii 128 | Physical location description |
| certified | bool | Whether the contract owner has certified this handler |
| registered-at | uint | Block height at registration |

### species-registry

Admin-managed list of permitted catch species.

| Field | Type | Description |
|---|---|---|
| common-name | string-ascii 64 | Common species name |
| scientific-name | string-ascii 96 | Binomial nomenclature |
| quota-grams | uint | Per-vessel seasonal quota in grams |
| endangered | bool | Species endangered flag |
| active | bool | Whether new catches of this species are permitted |

### catch-batches

Core record for each landed seafood batch.

| Field | Type | Description |
|---|---|---|
| vessel-id | uint | ID of the vessel that made the catch |
| species-code | string-ascii 16 | Species identifier key |
| catch-weight-g | uint | Weight in grams |
| gps-lat | int | Latitude in micro-degrees (degrees * 1,000,000) |
| gps-lon | int | Longitude in micro-degrees (degrees * 1,000,000) |
| depth-meters | uint | Fishing depth in meters |
| catch-block | uint | Stacks block height at time of catch |
| storage-mode | uint | 1 = fresh, 2 = cold, 3 = frozen |
| status | uint | 1 = active, 2 = in-transit, 3 = delivered, 4 = rejected, 5 = consumed |
| current-holder | principal | Principal currently holding custody |
| certified | bool | Whether a sustainability cert has been issued |
| rejected-reason | optional string-ascii 128 | Reason for rejection if applicable |

### cold-chain-log

Indexed by batch ID and checkpoint index.

| Field | Type | Description |
|---|---|---|
| handler-id | uint | Handler who recorded the checkpoint |
| temp-tenths | int | Temperature in tenths of a degree C (e.g. 35 = 3.5 C) |
| storage-mode | uint | Storage mode at this checkpoint |
| location | string-ascii 128 | Location of the checkpoint |
| block-recorded | uint | Block height when checkpoint was written |
| notes | string-ascii 256 | Free-text handler notes |

### certifications

One record per batch, issued by an authorized certifier.

| Field | Type | Description |
|---|---|---|
| certifier | principal | Address of the certifying body |
| standard | string-ascii 64 | Certification standard (e.g. "MSC") |
| cert-code | string-ascii 32 | Certificate reference code |
| issued-at | uint | Block height of issuance |
| expires-at | uint | Block height of expiry |
| notes | string-ascii 256 | Additional certification notes |

---

## Constants and Configuration

| Constant | Value | Meaning |
|---|---|---|
| MAX-COLD-TEMP-TENTHS | 40 | Maximum temperature for cold storage: 4.0 C |
| MAX-FROZEN-TEMP-TENTHS | -180 | Maximum temperature for frozen storage: -18.0 C |
| FRESHNESS-WINDOW-BLOCKS | 1008 | ~7 days at 144 blocks/day |
| STORAGE-FRESH | u1 | Fresh storage mode |
| STORAGE-COLD | u2 | Refrigerated storage mode |
| STORAGE-FROZEN | u3 | Frozen storage mode |
| STATUS-ACTIVE | u1 | Batch recorded, held by vessel |
| STATUS-IN-TRANSIT | u2 | Batch transferred to a handler |
| STATUS-DELIVERED | u3 | Receiving handler confirmed delivery |
| STATUS-REJECTED | u4 | Batch failed quality or compliance check |
| STATUS-CONSUMED | u5 | Batch sold or consumed, final state |

**GPS encoding:** Coordinates are stored as signed integers in micro-degrees. Multiply decimal degrees by 1,000,000 before submitting. Valid ranges are -90,000,000 to 90,000,000 for latitude and -180,000,000 to 180,000,000 for longitude.

**Temperature encoding:** Temperatures are stored in tenths of a degree Celsius as signed integers. For example, 3.5 C is submitted as `35` and -18.0 C is submitted as `-180`.

**Season calculation:** A season is `stacks-block-height / 52416`, which approximates one calendar year at 144 blocks per day.

---

## Contract Functions

### Admin Functions

#### register-species

```
(register-species (species-code (string-ascii 16)) (common-name (string-ascii 64)) (scientific-name (string-ascii 96)) (quota-grams uint) (endangered bool))
```

Adds or updates a species in the registry. Only the contract owner may call this function. The `species-code` must be a non-empty string and serves as the unique lookup key. Setting `quota-grams` to a very large value effectively removes the quota constraint. The new entry is set to `active: true`.

Returns: `(ok true)`

---

#### deactivate-species

```
(deactivate-species (species-code (string-ascii 16)))
```

Sets a species to inactive, preventing any new catches from being recorded for it. Useful for implementing fishing bans. Existing batches are unaffected. Only the contract owner may call this function.

Returns: `(ok true)`

---

#### authorize-certifier

```
(authorize-certifier (certifier principal) (name (string-ascii 64)))
```

Grants a principal the right to issue sustainability certifications. Only the contract owner may call this function. The `name` field is informational and identifies the certifying organization.

Returns: `(ok true)`

---

#### revoke-certifier

```
(revoke-certifier (certifier principal))
```

Removes certification authority from a principal. The certifier entry must already exist. Certifications already issued by this principal remain valid on-chain. Only the contract owner may call this function.

Returns: `(ok true)`

---

#### certify-handler

```
(certify-handler (handler-id uint))
```

Marks a registered cold-chain handler as certified. This is an informational flag and does not block uncertified handlers from recording checkpoints in the current version. Only the contract owner may call this function.

Returns: `(ok true)`

---

### Vessel Registration

#### register-vessel

```
(register-vessel (vessel-name (string-ascii 64)) (license-number (string-ascii 32)) (home-port (string-ascii 64)))
```

Registers the calling principal as a vessel owner. Each principal may register at most one vessel. Both `vessel-name` and `license-number` must be non-empty. Returns the newly assigned vessel ID.

Returns: `(ok uint)` where the uint is the new vessel ID.

---

### Handler Registration

#### register-handler

```
(register-handler (handler-name (string-ascii 64)) (handler-type (string-ascii 32)) (location (string-ascii 128)))
```

Registers the calling principal as a cold-chain handler. Each principal may register at most one handler. The `handler-type` should be one of "processor", "distributor", or "retailer" though any non-empty string is accepted. Returns the newly assigned handler ID.

Returns: `(ok uint)` where the uint is the new handler ID.

---

### Catch Batch Recording

#### record-catch

```
(record-catch (species-code (string-ascii 16)) (catch-weight-g uint) (gps-lat int) (gps-lon int) (depth-meters uint) (storage-mode uint))
```

Records a new seafood catch batch. The calling principal must be a registered vessel owner with an active vessel. The species must exist in the registry and be active. GPS coordinates are validated against their legal ranges. The catch weight in grams is added to the vessel's seasonal quota usage for the species, and the call fails if the new total would exceed the configured quota.

On success, a new entry is written to `catch-batches` with `STATUS-ACTIVE` and the calling principal as `current-holder`. Vessel statistics and global platform statistics are updated.

Parameters:
- `species-code` — Must match a registered, active species.
- `catch-weight-g` — Weight of the catch in grams, must be greater than zero.
- `gps-lat` — Latitude in micro-degrees (-90000000 to 90000000).
- `gps-lon` — Longitude in micro-degrees (-180000000 to 180000000).
- `depth-meters` — Fishing depth, zero or greater.
- `storage-mode` — Must be u1 (fresh), u2 (cold), or u3 (frozen).

Returns: `(ok uint)` where the uint is the new batch ID.

---

### Cold-Chain Checkpoints

#### record-checkpoint

```
(record-checkpoint (batch-id uint) (temp-tenths int) (storage-mode uint) (location (string-ascii 128)) (notes (string-ascii 256)))
```

Records a cold-chain checkpoint for an existing batch. The calling principal must be a registered handler. The batch must have status `STATUS-ACTIVE` or `STATUS-IN-TRANSIT`. The temperature must satisfy the threshold for the declared storage mode — cold storage requires `temp-tenths <= 40` (4.0 C) and frozen storage requires `temp-tenths <= -180` (-18.0 C). Calls that violate temperature bounds return `ERR-COLD-CHAIN-BROKEN`.

Checkpoints are indexed sequentially per batch. The call returns the index of the checkpoint that was just written.

Parameters:
- `batch-id` — ID of the batch being logged.
- `temp-tenths` — Temperature in tenths of a degree C (e.g. -185 = -18.5 C).
- `storage-mode` — Storage mode at this checkpoint (u1, u2, or u3).
- `location` — Free-text location description.
- `notes` — Free-text handler notes, up to 256 characters.

Returns: `(ok uint)` where the uint is the checkpoint index.

---

### Batch Transfers and Status Updates

#### transfer-batch

```
(transfer-batch (batch-id uint) (new-holder principal))
```

Transfers custody of a batch to another principal. Only the current holder may call this function. The batch must be in `STATUS-ACTIVE` or `STATUS-IN-TRANSIT`. After transfer the batch status becomes `STATUS-IN-TRANSIT` and `current-holder` is updated to `new-holder`.

Returns: `(ok true)`

---

#### mark-delivered

```
(mark-delivered (batch-id uint))
```

Confirms that the current holder has received a batch that was in transit. Only the current holder may call this function. The batch must be in `STATUS-IN-TRANSIT`. After this call the status becomes `STATUS-DELIVERED`.

Returns: `(ok true)`

---

#### mark-consumed

```
(mark-consumed (batch-id uint))
```

Records that a batch has been sold or consumed, placing it in its terminal state. Only the current holder may call this function. The batch must be in `STATUS-DELIVERED`. After this call the status becomes `STATUS-CONSUMED` and no further status transitions are possible.

Returns: `(ok true)`

---

#### reject-batch

```
(reject-batch (batch-id uint) (reason (string-ascii 128)))
```

Marks a batch as rejected and records the reason. Only the current holder may call this function. The batch may be in `STATUS-ACTIVE`, `STATUS-IN-TRANSIT`, or `STATUS-DELIVERED`. After rejection the status becomes `STATUS-REJECTED` and the reason is stored in `rejected-reason`. Rejected batches cannot be transferred or certified.

Returns: `(ok true)`

---

### Sustainability Certification

#### issue-certification

```
(issue-certification (batch-id uint) (standard (string-ascii 64)) (cert-code (string-ascii 32)) (valid-blocks uint) (notes (string-ascii 256)))
```

Issues a sustainability certification for a batch. The calling principal must be an authorized certifier. The batch must not already be certified, must not be in a terminal status (`STATUS-REJECTED` or `STATUS-CONSUMED`), and must be within the freshness window (less than 1008 blocks since the catch block).

The certification expires at `stacks-block-height + valid-blocks`. After issuance the batch's `certified` field is set to `true`.

Parameters:
- `batch-id` — Target batch.
- `standard` — Certification standard name (e.g. "MSC", "ASC", "Friend-of-the-Sea").
- `cert-code` — Reference or certificate number issued by the certifying body.
- `valid-blocks` — Number of blocks from now until the certification expires.
- `notes` — Supporting notes, up to 256 characters.

Returns: `(ok true)`

---

### Consumer Verification

#### scan-batch

```
(scan-batch (batch-id uint) (location (string-ascii 128)))
```

Records a consumer scan event for a batch. Any principal may call this function. The batch must exist. A scan record is written with the caller's principal, the current block height, and the provided location. Scan events are indexed sequentially per batch.

This function is intended for end-consumer QR code verification and does not require any prior registration.

Returns: `(ok uint)` where the uint is the scan index.

---

### Read-Only Functions

#### get-batch

```
(get-batch (batch-id uint))
```

Returns the full `catch-batches` record for the given batch ID, or `none` if not found.

---

#### get-species

```
(get-species (species-code (string-ascii 16)))
```

Returns the species registry entry for the given species code, or `none` if not found.

---

#### get-vessel

```
(get-vessel (vessel-id uint))
```

Returns the vessel record for the given vessel ID, or `none` if not found.

---

#### get-vessel-for-owner

```
(get-vessel-for-owner (owner principal))
```

Looks up the vessel associated with the given principal and returns its full record, or `none` if the principal has not registered a vessel.

---

#### get-handler

```
(get-handler (handler-id uint))
```

Returns the handler record for the given handler ID, or `none` if not found.

---

#### get-handler-for-owner

```
(get-handler-for-owner (owner principal))
```

Looks up the handler associated with the given principal and returns its full record, or `none` if the principal has not registered a handler.

---

#### get-checkpoint

```
(get-checkpoint (batch-id uint) (checkpoint-index uint))
```

Returns a specific cold-chain checkpoint by batch ID and index, or `none` if not found.

---

#### get-checkpoint-count

```
(get-checkpoint-count (batch-id uint))
```

Returns `{ count: uint }` representing the total number of checkpoints recorded for the batch. Returns `{ count: u0 }` if the batch has no checkpoints or does not exist.

---

#### get-certification

```
(get-certification (batch-id uint))
```

Returns the certification record for the batch, or `none` if no certification has been issued.

---

#### is-certification-valid

```
(is-certification-valid (batch-id uint))
```

Returns `true` if a certification exists for the batch and the current block height is at or before its expiry block. Returns `false` otherwise.

---

#### get-scan

```
(get-scan (batch-id uint) (scan-index uint))
```

Returns a specific scan log entry by batch ID and scan index, or `none` if not found.

---

#### get-scan-count

```
(get-scan-count (batch-id uint))
```

Returns `{ count: uint }` representing the total number of consumer scans recorded for the batch.

---

#### is-batch-fresh

```
(is-batch-fresh (batch-id uint))
```

Returns `true` if the batch exists and fewer than 1008 blocks have passed since its `catch-block`. Returns `false` if the batch does not exist or the freshness window has elapsed.

---

#### get-quota-usage

```
(get-quota-usage (vessel-id uint) (species-code (string-ascii 16)))
```

Returns `{ used-grams: uint }` showing how many grams the vessel has landed for the species in the current season. Returns `{ used-grams: u0 }` if no catches have been recorded yet.

---

#### get-remaining-quota

```
(get-remaining-quota (vessel-id uint) (species-code (string-ascii 16)))
```

Returns `(some uint)` with the number of grams remaining in the vessel's quota for the species this season. Returns `(some u0)` if the quota is exhausted. Returns `none` if the species code does not exist in the registry.

---

#### get-provenance

```
(get-provenance (batch-id uint))
```

Returns a comprehensive provenance summary tuple containing:

| Field | Type | Description |
|---|---|---|
| batch-id | uint | Batch identifier |
| species-code | string-ascii 16 | Species caught |
| catch-weight-g | uint | Weight in grams |
| gps-lat | int | Catch latitude in micro-degrees |
| gps-lon | int | Catch longitude in micro-degrees |
| catch-block | uint | Block height at time of catch |
| storage-mode | uint | Initial storage mode |
| status | uint | Current batch status |
| current-holder | principal | Current custodian |
| certified | bool | Whether a cert has been issued |
| cert-valid | bool | Whether the cert is currently valid |
| still-fresh | bool | Whether within the 7-day freshness window |
| checkpoint-count | uint | Number of cold-chain checkpoints |
| scan-count | uint | Number of consumer scans |

Returns `none` if the batch does not exist.

---

#### get-platform-stats

```
(get-platform-stats)
```

Returns a tuple of global platform statistics:

| Field | Description |
|---|---|
| total-batches | Total catch batches ever recorded |
| total-weight-kg | Cumulative weight in kilograms |
| next-batch-id | Next batch ID that will be assigned |
| total-vessels | Number of registered vessels |
| total-handlers | Number of registered handlers |
| current-block | Current Stacks block height |
| current-season | Current season index |

---

#### is-certifier

```
(is-certifier (who principal))
```

Returns `true` if the given principal is an active authorized certifier, `false` otherwise.

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| u100 | ERR-NOT-AUTHORIZED | Caller lacks permission for the operation |
| u101 | ERR-BATCH-NOT-FOUND | No batch exists with the given ID |
| u102 | ERR-ALREADY-EXISTS | A vessel or handler is already registered for this principal |
| u103 | ERR-INVALID-GPS | GPS coordinates are outside valid ranges |
| u104 | ERR-INVALID-SPECIES | Species code not found or species is inactive |
| u105 | ERR-INVALID-WEIGHT | Catch weight is zero |
| u106 | ERR-COLD-CHAIN-BROKEN | Temperature exceeds the maximum for the declared storage mode |
| u107 | ERR-BATCH-EXPIRED | Batch is outside the freshness window |
| u108 | ERR-ALREADY-CERTIFIED | Batch has already received a certification |
| u109 | ERR-NOT-REGISTERED | Caller is not registered as a vessel owner or handler |
| u110 | ERR-INVALID-TEMP | Storage mode is not a valid value (u1, u2, or u3) |
| u111 | ERR-BATCH-FINALIZED | Operation not permitted on a batch in its current status |
| u112 | ERR-QUOTA-EXCEEDED | Catch would exceed the vessel's seasonal quota for the species |
| u113 | ERR-INVALID-VESSEL | Vessel name is empty |
| u114 | ERR-HANDLER-NOT-FOUND | No handler exists with the given ID |
| u115 | ERR-INVALID-LICENSE | License number is empty |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for integration tests)
- [Git](https://git-scm.com/)

### Install Clarinet

On macOS using Homebrew:

```sh
brew install clarinet
```

Using the installer script on Linux or macOS:

```sh
curl -sL https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
mv clarinet /usr/local/bin/
```

On Windows, download the MSI installer from the [Clarinet releases page](https://github.com/hirosystems/clarinet/releases).

Verify the installation:

```sh
clarinet --version
```

### Clone the Repository

```sh
git clone https://github.com/your-org/tideproof.git
cd tideproof
```

### Project Structure

```
tideproof/
├── Clarinet.toml
├── contracts/
│   └── tideproof.clar
├── tests/
│   └── tideproof.test.ts
└── settings/
    ├── Devnet.toml
    └── Testnet.toml
```

### Initialize a New Clarinet Project (if starting from scratch)

```sh
clarinet new tideproof
cd tideproof
clarinet contract new tideproof
```

Copy the contract source into `contracts/tideproof.clar`.

### Check Contract Syntax

```sh
clarinet check
```

This validates the Clarity syntax and reports any errors before deployment.

---

## Testing

### Run All Tests

```sh
clarinet test
```

### Open the Clarinet Console (REPL)

The console lets you call contract functions interactively against a simulated chain.

```sh
clarinet console
```

Example REPL session:

```clarity
;; Register a species as the contract owner
(contract-call? .tideproof register-species "COD-ATL" "Atlantic Cod" "Gadus morhua" u50000000 false)

;; Register a vessel
(contract-call? .tideproof register-vessel "Sea Harvest I" "LIC-2024-001" "Halifax")

;; Record a catch (GPS: 44.6N, 63.5W as micro-degrees, 40m depth, cold storage)
(contract-call? .tideproof record-catch "COD-ATL" u5000000 44600000 -63500000 u40 u2)

;; Read back the batch
(contract-call? .tideproof get-provenance u1)
```

### Run Integration Tests

If TypeScript tests are provided:

```sh
npm install
clarinet test --watch
```

---

## Deployment

### Deploy to Devnet (Local)

Clarinet ships with a built-in local Devnet that simulates the Stacks blockchain.

```sh
clarinet integrate
```

This starts a local Bitcoin and Stacks node, mines blocks automatically, and deploys all contracts listed in `Clarinet.toml`. The deployer address is the first wallet defined in `settings/Devnet.toml`.

To inspect the deployed contract in the Devnet console:

```sh
clarinet console --devnet
```

### Deploy to Testnet

1. Obtain testnet STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Add your deployer private key to `settings/Testnet.toml`:

```toml
[network]
name = "testnet"

[accounts.deployer]
mnemonic = "your twenty-four word mnemonic phrase here"
```

3. Deploy using Clarinet:

```sh
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

4. Confirm deployment on the [Stacks Testnet Explorer](https://explorer.hiro.so/?chain=testnet) by searching for your deployer address.

### Deploy to Mainnet

1. Ensure your deployer wallet holds sufficient STX for the deployment transaction fee.

2. Generate a mainnet deployment plan:

```sh
clarinet deployments generate --mainnet
```

3. Review the generated plan in `deployments/default.mainnet-plan.yaml` and verify all contract names and configuration are correct.

4. Apply the deployment:

```sh
clarinet deployments apply --mainnet
```

5. Confirm the contract on the [Stacks Mainnet Explorer](https://explorer.hiro.so/).

### Post-Deployment Setup

After deploying, the contract owner must perform initial setup before any catches can be recorded:

```sh
# 1. Register at least one species
clarinet console
(contract-call? .tideproof register-species "COD-ATL" "Atlantic Cod" "Gadus morhua" u100000000 false)

# 2. Authorize sustainability certifiers
(contract-call? .tideproof authorize-certifier 'SP2CERTIFIERADDRESS "Marine Stewardship Council")

# 3. Certify handlers after they register themselves
(contract-call? .tideproof certify-handler u1)
```

### Clarinet.toml Configuration

Ensure the contract is referenced correctly:

```toml
[project]
name = "tideproof"

[contracts.tideproof]
path = "contracts/tideproof.clar"
clarity_version = 2
epoch = "2.5"
```

---

## License

MIT License. See `LICENSE` for details.