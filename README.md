# RoyaltyStream

> A trustless royalty payment directory on the Stacks blockchain — payments are held in escrow and only released when real-world usage metrics are independently verified.

---

## Overview

**RoyaltyStream** is a Clarity smart contract that brings accountability to royalty payments. Instead of paying creators upfront (and hoping usage reports are honest) or paying after the fact (and hoping the platform follows through), RoyaltyStream locks the payment on-chain the moment the obligation is created — and releases it only when a trusted verifier confirms that the agreed usage threshold was actually met.

This makes it useful for music streaming royalties, content licensing, API usage fees, game asset royalties, or any scenario where payment should be contingent on provable usage.

---

## How It Works

Three roles interact with the contract:

| Role | Description |
|---|---|
| **Depositor** | The party that owes the royalty (e.g. a streaming platform). Locks STX into escrow. |
| **Creator** | The rights holder who earns the royalty. Withdraws funds once usage is confirmed. |
| **Verifier** | A trusted oracle address approved by the contract owner. Reports actual usage metrics. |

### Lifecycle of a Royalty Entry

```
1. Depositor calls deposit-royalty()
   → STX is transferred to contract escrow
   → A royalty entry is created with a usage threshold

2. Verifier calls submit-usage()
   → Reports the actual usage count on-chain
   → Entry is marked verified; threshold met/not-met is recorded

3a. If usage threshold MET → Creator calls claim-royalty()
    → STX is released to the creator

3b. If usage threshold NOT MET → Depositor calls reclaim-royalty()
    → STX is refunded to the depositor
```

---

## Contract Reference

### Public Functions

#### `deposit-royalty`
Locks a royalty payment in escrow. Called by the depositor.

```clarity
(deposit-royalty
  (creator      principal)     ;; address of the rights holder
  (amount       uint)          ;; payment amount in micro-STX (1 STX = 1,000,000 µSTX)
  (usage-metric uint)          ;; minimum usage count required to unlock payment
  (description  (string-utf8 256)) ;; human-readable label, e.g. "Q1 2025 stream royalty"
)
;; Returns: (ok uint) — the new royalty ID
```

#### `submit-usage`
Called by an approved verifier to record the actual usage count. If `actual-usage >= usage-metric`, the entry is marked verified and the creator can claim. Otherwise, the depositor can reclaim.

```clarity
(submit-usage
  (royalty-id   uint)   ;; ID of the royalty entry
  (actual-usage uint)   ;; reported usage count
)
;; Returns: (ok true)
```

#### `claim-royalty`
Called by the creator to withdraw funds once their entry is verified and the usage threshold is met.

```clarity
(claim-royalty (royalty-id uint))
;; Returns: (ok true)
```

#### `reclaim-royalty`
Called by the depositor to recover funds when the entry is verified but the usage threshold was NOT met.

```clarity
(reclaim-royalty (royalty-id uint))
;; Returns: (ok true)
```

#### `add-verifier` *(owner only)*
Whitelists a principal as a trusted verifier.

```clarity
(add-verifier (addr principal))
```

#### `remove-verifier` *(owner only)*
Revokes a verifier's trusted status.

```clarity
(remove-verifier (addr principal))
```

---

### Read-Only Functions

| Function | Description |
|---|---|
| `(get-royalty royalty-id)` | Returns the full royalty entry map or `none` |
| `(get-verifier-status addr)` | Returns `true` if the address is an active verifier |
| `(get-next-id)` | Returns the next available royalty ID (also the total count) |
| `(is-usage-met royalty-id)` | Returns `true` if the usage threshold has been reached |

---

### Error Codes

| Code | Constant | Meaning |
|---|---|---|
| `u100` | `ERR-NOT-OWNER` | Caller is not the contract owner |
| `u101` | `ERR-NOT-FOUND` | Royalty ID does not exist |
| `u102` | `ERR-ALREADY-EXISTS` | Entry already registered |
| `u103` | `ERR-ALREADY-VERIFIED` | Usage has already been submitted for this entry |
| `u104` | `ERR-NOT-VERIFIED` | Entry is not verified or threshold not met |
| `u105` | `ERR-ALREADY-CLAIMED` | Payment has already been claimed or reclaimed |
| `u106` | `ERR-ZERO-AMOUNT` | Amount or usage metric cannot be zero |
| `u107` | `ERR-UNAUTHORIZED` | Caller is not the expected role for this action |
| `u108` | `ERR-INSUFFICIENT-BAL` | Reserved for balance-related errors |

---

## Data Model

Each royalty entry stored in the `royalties` map contains:

```
{
  creator       → principal   — who receives the royalty
  depositor     → principal   — who deposited the funds
  amount        → uint        — escrow amount in micro-STX
  usage-metric  → uint        — minimum usage count to unlock
  actual-usage  → uint        — usage count reported by verifier
  verified      → bool        — true after verifier submits
  claimed       → bool        — true after payout or refund
  description   → string      — label for the royalty
}
```

---

## Setup & Deployment

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) — Stacks smart contract development tool
- [Stacks CLI](https://docs.stacks.co) or [Leather Wallet](https://leather.io) for mainnet deployment

### Local Development

```bash
# Install Clarinet
brew install clarinet   # macOS
# or follow https://github.com/hirosystems/clarinet#installation

# Create a new Clarinet project
clarinet new royalty-stream
cd royalty-stream

# Copy the contract
cp royalty-stream.clar contracts/royalty-stream.clar

# Check for syntax errors
clarinet check

# Run the REPL
clarinet console
```

### Testing in the REPL

```clarity
;; Deploy sets CONTRACT-OWNER to your address automatically

;; Add a verifier
(contract-call? .royalty-stream add-verifier 'ST2VERIFIERADDRESS...)

;; Deposit a royalty (1 STX = 1000000 micro-STX)
(contract-call? .royalty-stream deposit-royalty
  'ST2CREATORADDRESS...
  u1000000
  u500
  u"Q1 2025 streaming royalty"
)

;; Submit usage as the verifier
(contract-call? .royalty-stream submit-usage u1 u620)

;; Creator claims payment
(contract-call? .royalty-stream claim-royalty u1)

;; Check entry state
(contract-call? .royalty-stream get-royalty u1)
```

### Mainnet / Testnet Deployment

```bash
# Deploy to testnet
clarinet deployments apply --testnet

# Or use the Stacks CLI
stx deploy_contract royalty-stream.clar royalty-stream 200 0 <private-key> -t
```

---

## Security Considerations

- **Escrow integrity** — STX is held by the contract address itself via `as-contract`, so no single wallet can unilaterally withdraw funds.
- **Verifier trust** — The security of threshold enforcement depends on the integrity of whitelisted verifiers. For production use, consider a multi-sig verifier setup or a decentralised oracle network.
- **No re-entrancy risk** — Clarity is not Turing-complete and does not allow dynamic dispatch or re-entrancy by design.
- **One-time verification** — Once usage is submitted for an entry, it cannot be overwritten (`ERR-ALREADY-VERIFIED`), preventing manipulation after the fact.
- **Immutable contract owner** — `CONTRACT-OWNER` is set at deploy time from `tx-sender` and cannot be changed. Plan your deployer address accordingly.

---

## Use Cases

- **Music streaming** — A DSP locks per-quarter royalties; an independent audit oracle reports stream counts at quarter-end.
- **Content licensing** — A publisher deposits royalties for an article; a read-count oracle verifies page views before the author is paid.
- **Game asset fees** — A game studio deposits usage fees for a licensed asset; an in-game event oracle reports usage before the asset creator is paid.
- **API usage billing** — A SaaS platform pre-pays API royalties; a metering oracle confirms call counts at billing cycle close.

---

## Contributing

Pull requests are welcome. For significant changes, please open an issue first to discuss the proposed change. Make sure all Clarinet checks pass before submitting.