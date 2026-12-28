# TimeLockMerkleDropH15

Contracts-only Sepolia application for cee.wtf's Secret Santa (`#simsanta`),
**Hour 15 — Thirty Binary Slots for Twenty-Six Morse Letters**.

This is a non-token, time-locked Merkle claim recorder. It records who first
claims an index during the fixed window. Claims mint nothing, distribute no ETH,
and charge no protocol fee. `symbol()` is `TLMD15`; `totalSupply()` is always `0`.
Ordinary network gas costs still apply.

## Deployment parameters

| Parameter | Value |
| --- | --- |
| Chain | Sepolia, chain ID `11155111` |
| Contract | `src/TimeLockMerkleDropH15.sol:TimeLockMerkleDropH15` |
| Constructor arguments | None |
| Constructor value | `0` ETH; constructor is nonpayable |
| Solidity | Exactly `0.8.24` |
| EVM target | `shanghai` |
| Optimizer | Enabled, 200 runs; no IR pipeline |
| Bytecode metadata hash | `none` |
| `DROP_HOUR` | `15` (`uint8`) |
| `UNLOCK_AT` | `1798704000` — `2026-12-31T08:00:00Z` |
| `EXPIRES_AT` | `1798790400` — `2027-01-01T08:00:00Z` |
| Window length | Exactly `86400` seconds |
| `MERKLE_ROOT` | `0x2480f0db2c27316ba2779093adaf1c2b8e693f75b4a95f2af80003274d6525a2` |
| Fixed sweep owner | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` |

All launch values are baked into the bytecode. The named launch owner is used
directly so that deploying through a factory grants no authority to the factory
or transaction origin. Ownership cannot be transferred or renounced.

The constructor has no timestamp checks, arguments, initializer, external calls,
or chain-state dependencies. It also deploys successfully after expiry; in that
case the claim window has already closed and cannot be reopened. There are no
proxies, upgrades, pauses, token contracts, pools, linked libraries, or root/time
setters. The only deployed application is `TimeLockMerkleDropH15`.

The task's explicit Solidity 0.8.24 requirement takes precedence over the generic
0.8.26 background example. `foundry.toml` pins 0.8.24 by version.

## Claim behavior

`claim(uint256 index, bytes32 leaf, bytes32[] proof)` checks these conditions in
this exact order:

1. Before `UNLOCK_AT`: revert `NotYetUnlocked()`.
2. At or after `EXPIRES_AT`: revert `DropExpired()`.
3. If the index is already used: revert `AlreadyClaimed()`.
4. If OpenZeppelin `MerkleProof.verify(proof, MERKLE_ROOT, leaf)` is false:
   revert `InvalidProof()`.

A successful claim sets one bit in a packed bitmap (256 indices per word), saves
the caller, raw leaf, and `uint64(block.timestamp)`, and emits:

```solidity
event DropClaimed(
    uint8 indexed dropHour,
    uint256 indexed index,
    address indexed claimant,
    bytes32 leaf,
    uint64 claimedAt
);
```

The timestamp conversion is bounded by the expiry check. Claims make no external
calls and reject attached ETH. Records remain readable after expiry and sweeps.

| Read method | Meaning |
| --- | --- |
| `isWindowOpen()` | `UNLOCK_AT <= block.timestamp < EXPIRES_AT` |
| `isClaimed(index)` | Whether that index has been consumed |
| `claimRecord(index)` | `(address claimant, bytes32 leaf, uint64 claimedAt)` |
| `verifyLeaf(leaf, proof)` | Raw Merkle verification, independent of time and claim status |
| `owner()` | Fixed post-expiry sweep authority |

Unclaimed records return default zero fields. These are empty storage values, not
configured addresses or claim recipients; use `isClaimed` to distinguish state.

### Raw-leaf semantics and assumptions

The requested API verifies the supplied `bytes32` verbatim. It does **not** derive
the leaf from the index or caller, restrict the index to 30 slots, or consume a
leaf globally. Therefore a valid proof is reusable at different indices, any
caller can submit it, and transaction ordering decides who records a given index.
The title does not add an index-range rule to the specified API.

OpenZeppelin's `MerkleProof.verify` accepts an empty proof when
`leaf == MERKLE_ROOT`, and `MERKLE_ROOT` is public. `claim()` therefore rejects
any empty proof with `InvalidProof`, so public data alone cannot claim a slot.
`verifyLeaf()` keeps the literal `MerkleProof.verify(proof, MERKLE_ROOT, leaf)`
semantics and still returns `true` for `(MERKLE_ROOT, [])`; it is a view only.

**Organizer requirement:** the Hour 15 tree must have at least two leaves. A
one-leaf tree's only valid proof is empty, so such a drop would be unclaimable.

Remaining limits, unchanged from the brief's API: an internal node of the tree
is accepted as a leaf with a shortened non-empty proof, a published (leaf, proof)
can be replayed at other indices by anyone, and a pending claim can be
front-run. The contract does not enforce a private allowlist, puzzle completion,
or address-specific entitlement; consumers must not infer those from a
`DropClaimed` event. Closing these requires hashing or binding the leaf in the
contract, which depends on an organizer leaf encoding the brief does not give.

Only the fixed root was supplied, not the original puzzle leaves, tree encoding,
or proof dataset. Success tests therefore run the production runtime bytecode
with only its 32-byte root constant replaced (via `vm.etch`) by the root of a
synthetic four-leaf sorted-pair tree, and claim with real two-element proofs.
Separate tests run the unmodified deployment to check its constants and that
root-as-leaf with an empty proof is refused. Synthetic proofs are not original
Hour 15 proofs; original dataset validation remains the organizer's
responsibility.

## Optional native ETH and owner responsibility

Anyone may send native ETH using the empty-calldata `receive()` function at any
time. Deposits create no claim, payout, or refund entitlement. No funding is
required for claims to work. There is no protocol token or token-rescue function;
do not send ERC-20 or NFT assets to this address.

`sweepAfterExpiry(address payable to)` is the owner's only privileged action. It
is protected by OpenZeppelin `ReentrancyGuard` and checks `msg.sender`, never
`tx.origin`. Before expiry it reverts `NotYetExpired()`. At exact expiry and
later, the owner may send the entire native balance to any nonzero recipient
other than the vault itself. Invalid destinations revert `InvalidRecipient()`;
unauthorized callers revert `Unauthorized()`.

Successful sweeps emit `SweptAfterExpiry(to, amount)`. A failed recipient call
reverts with `NativeTransferFailed()`, rolling back the event and transfer so the
owner can retry another destination. An empty balance succeeds with a zero-amount
event and no recipient call. Deposits received after a sweep can be swept again.

The owner must retain control of the fixed address and choose the recipient when
sweeping. Losing that authority leaves optional ETH locked. The owner cannot
change the root, window, bitmap, recorded claimants, or any protocol economics.
No owner configuration transaction is needed after deployment.

## Build and test

Install Foundry and the pinned Solidity compiler before running offline. All
project dependencies are vendored as ordinary files; see
[dependency versions, licenses, and checksums](lib/DEPENDENCIES.md).

```sh
forge build
FOUNDRY_FUZZ_SEED=0xcce7d4782ac088d771d88f76179bd0c1cf8abeb4ec9b3f96044f1c2faab8d0a3 forge test
forge fmt --check
sha256sum -c lib/SHA256SUMS
```

The default fuzz count is 512 runs per fuzz test. Tests need no RPC, fork, wallet,
environment reads, FFI, or filesystem permissions. They use fresh deployments
and isolated cheatcode state, and may run in parallel. Tests cover exact window
boundaries, error precedence, full bitmap words and extreme indices, event data,
failed-proof rollback, constructor timestamps, factory ownership, runtime limits,
ETH conservation, recipient failures, and an authorized reentrancy callback.

## Deployment handoff and after launch

The launch service deploys the single compiled application with no constructor
arguments and zero ETH, then supplies its confirmed address. This repository
does not broadcast transactions or supply a launch manifest.

Before deployment, the organizer should verify the owner and constants, review
the raw-leaf semantics above, and validate any original puzzle dataset against
the immutable root. An independent security review remains a release step;
[the local review notes](docs/REVIEW.md) describe the checks performed here.

After launch, the deployment operator should verify the source and compiled
runtime on Sepolia and publish the actual contract address. The organizer should
confirm the getters, distribute any intended original proofs and leaf-encoding
instructions, and communicate the UTC window. The owner may sweep optional ETH
at or after `2027-01-01T08:00:00Z`. There are no setters, initializers, ongoing
keepers, or protocol configuration tasks.
