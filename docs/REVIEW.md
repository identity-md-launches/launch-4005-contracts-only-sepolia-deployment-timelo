# Local implementation review

This is a review of the implementation by its builder, not an independent audit.
The supplied protected checks and pinned eth-security reference were read as
background data. No on-chain transaction or external account was used.

## Findings and preserved semantics

The raw leaf is deliberately not bound to an index or caller. The OpenZeppelin
verifier accepts root-as-leaf with an empty proof; revision 2 (review finding
22002fa1) makes `claim()` reject every empty proof with `InvalidProof`, so the
public root alone no longer passes the Merkle gate. `verifyLeaf()` keeps the
literal verifier semantics. Internal nodes as leaves, proof replay at other
indices and front-running remain, as the brief's raw-leaf API specifies; the
README documents them and the requirement that the tree has at least two leaves.

The fixed owner is exactly the supplied launch owner. It has no ownership
mutation, pause, upgrade, mint, root-update, or claim-editing entrypoint. It can
only sweep optional native ETH after expiry. No deployer privilege is retained.

## Checks and evidence

| Area | Evidence |
| --- | --- |
| Constructor independence | Unit and fuzz deployments from timestamp zero through `uint256.max`; no timestamp conditions, external calls, or constructor arguments |
| Factory compatibility | CREATE2 deployment rehearsal on chain ID 11155111; predicted address matches; factory cannot sweep |
| Time rules | Warps at start minus one, start, expiry minus one, expiry, and arbitrary earlier/later times |
| Error precedence | Time gates precede duplicate detection, which precedes proof validation |
| Packed bitmap | Whole 256-bit word filled; adjacent words, extreme indices, and arbitrary distinct pairs checked |
| Record integrity | Exact claimant, leaf, timestamp, and all indexed event fields checked; invalid proof leaves state empty; duplicates cannot overwrite |
| Verification compatibility | Independent sorted-pair reference compared with production verification; separate synthetic nonempty proof examples |
| Value conservation | Claims leave ETH untouched; fuzzed successful sweeps transfer the entire balance; rejected transfers preserve funds |
| Recipient behavior | Storage-writing recipient succeeds; rejecting recipient reverts atomically; retry and empty-balance behavior checked |
| Reentrancy | Local test installs a callback implementation at the owner address, so the nested sweep is authorized; it fails with `ReentrancyGuardReentrantCall()` and the outer sweep completes |
| Privilege minimization | Non-owner and owner-origin calls rejected; unsupported token/admin selectors revert; ownership remains fixed |
| Launch limits | Init/runtime size limits and the supplied floor's executable-opcode walk rehearsed locally |
| Reproducibility | Compiler version, EVM target, optimizer, and metadata hash pinned; source dependencies vendored with checksums |

Timestamp comparisons are intentional requirements for this application, not a
randomness source. The `uint64` timestamp cast is safe because a successful claim
has `block.timestamp < 1798790400`. The sweep's external call is guarded, has no
pending claim-accounting effects, checks success, and reverts atomically on
failure. Claim paths make no external calls. Compiler lint messages about these
patterns must be interpreted against those checks.

## Scope of local verification

Local verification uses Forge build, unit/fuzz tests with the assignment's seed,
format checking, and vendored-file checksums. The tests do not read environment
variables or depend on external chain state. No Slither, Mythril, or independent
audit result is claimed.

Recorded result (revision 2): **47 tests passed in four suites**, fuzz tests at
512 runs each with seed
`0xcce7d4782ac088d771d88f76179bd0c1cf8abeb4ec9b3f96044f1c2faab8d0a3`.
`forge build`, `forge fmt --check`, and all 33 vendored-file checksums passed
(revision 2 restored 22 vendored files that had been reformatted byte-for-byte
from the pinned upstream releases; `foundry.toml` now excludes `lib/` from
`forge fmt`). The compiled application has 2,361 bytes of init code and 2,328
bytes of runtime, with no external link references.

Local build/test invocations selected the official Solidity 0.8.24 binary from a
temporary scratch directory because installation into the default compiler cache
was unavailable. Its SHA-256 was checked against the official solc-bin release
index. No compiler binary or path override is part of the deliverable;
`foundry.toml` retains the numeric `0.8.24` pin.

The supplied deployment floor uses Solidity 0.8.26 and launch-provided environment
fixtures. Its owner test imports an `OwnerChecks.sol` file not included among the
inputs. These protected tests are not modified or imported into the deliverable.
The local deployment tests reproduce the relevant size/opcode and owner/factory
checks with the requested Solidity 0.8.24; they do not claim execution of the
external launch harness.

The original puzzle's nonempty proofs were not supplied. No test reconstructs
them; the production root is unchanged. Claim-path tests etch the production
runtime with only the root constant swapped for a synthetic tree's root, so they
exercise the shipped code with real non-empty proofs. Native ETH deposits are optional and do not
represent claim rewards or refundable balances.
