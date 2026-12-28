# Independent test additions

These tests exercise the existing `src/TimeLockMerkleDropH15.sol` without changing
its source, constructor, constants, or storage. Existing unit/fuzz tests remain in
place, including all four exact claim-window boundaries, duplicate claims,
arbitrary uint256 indices, deployment at arbitrary timestamps, and sweep gates.

## Property selection

The five supplied Pashov discovery perspectives were applied locally. The
properties below follow the assignment's guarantees or exact value conservation;
they do not introduce an allowlist, a 30-index cap, or token/share economics.

| Perspective | Property and source location | Coverage |
| --- | --- | --- |
| Conservation | Native ETH deposited equals the vault balance plus completed payouts; claims move no value (`src/TimeLockMerkleDropH15.sol:57`, `:101`, `:120`). | Independent deposit/payout ledger, donor balances, recipient balances and callbacks, ordinary and forced deposits. |
| State transitions | First successful claim fixes claimant, leaf and timestamp; rejected calls do not consume indices; expiry never reopens with increasing time (`:72`, `:76`, `:81`, `:101`). | Boolean model independent of bitmap arithmetic, exact error checks, 24 indices across low/high bitmap word boundaries. |
| Round trips and narrowing | Repeated deposit/sweep cycles conserve every wei; a successful claim's timestamp fits uint64 because it precedes expiry (`:111`, `:120`). | Lifecycle campaign, repeated sweeps, one-wei round trip, fuzzed callback refunds. There are no share conversions or rounding rules to impose. |
| Adversarial sequences | Unauthorized/premature sweeps fail; receiver failure is atomic and retryable; an authorized recursive sweep is rejected (`:48`, `:120`). | Caller/recipient matrix, rejecting receiver, owner callback, retry after revert, refund followed by revert, claim attempted from a sweep callback. |
| Protocol-specific rules | Metadata, root, owner, and time constants stay fixed; supply stays zero (`:12`, `:59`, `:63`, `:68`, `:92`). | Invariant checks after random calls, with existing constructor/interface tests retained. |

## Invariant harness

`TimeLockMerkleDropH15.Invariant.t.sol` runs three invariants in each of two
campaigns, each configured inline for 256 runs and 96 actions per run:

- Lifecycle: starts one second before unlock and permits monotone time advances
  through expiry and up to three days afterward.
- Open window: starts at unlock and caps time at expiry minus one, keeping
  successful claims and duplicate attempts reachable throughout long sequences.

The seven handler actions send ETH, force-send ETH, claim (as any of four tree
members with a genuine proof, or with a wrong leaf, a wrong sibling, or the
public root and an empty proof), advance time, or sweep with different callers/recipients. Three funded
actors spend only their original balances; the harness does not replenish them
or overwrite the vault's balance. Amounts are bounded by the independent donor
ledger, and time advances by at most six hours per action. There are no discarded
inputs from `vm.assume` in the new tests.

Expected reverts are checked using the full returned error bytes. Unexpected
outcomes set a sticky failure flag checked by an invariant instead of reverting
the handler. First-claim records and native-ETH ledgers are modeled from inputs
and successful actions, not copied from the implementation's getters. A
deterministic handler test checks the action counters and reaches success,
failure, retry, forced donation, and authorized-reentrancy paths explicitly.

The test-only forced-transfer constructor uses SELFDESTRUCT to send native ETH
without calling `receive()`. It is not an application contract. Callback code is
installed locally at the existing owner address solely to exercise an authorized
recursive sweep; this does not claim that the actual owner's account has code.

## Wallet gas and callback tests

`helpers/WalletGas.sol` is the supplied helper, copied with only its Solidity
pragma adjusted to 0.8.24. It searches for the least successful call gas and
compares return data and logs against execution with gas to spare, restoring the
initial state after each trial. Tests cover funded sweeps to EOAs and a receiver
that writes storage and emits a receipt, an empty sweep, retry after a rejected
transfer, and claims in fresh/existing bitmap words.

Callback tests independently check that ETH voluntarily returned during a sweep
remains available for a later sweep, that a revert rolls back both the return
transfer and recipient storage, and that a sweep callback cannot claim after
expiry. The refund amount is fuzzed from zero to the entire transferred balance.

## Scope and execution

No original Hour 15 leaf/proof dataset was supplied, so no test shows a claim
against the real root succeeding. Every successful claim runs the production
runtime with only its 32-byte root constant replaced by a synthetic tree's root,
and uses a genuine non-empty proof; a test restores the constant and checks that
the code hash equals production's. Proof depths 1 to 16 are fuzzed, each with a
wrong-sibling rejection. The unmodified deployment is used for the root constant,
bytecode limits, and rejection of the public root with an empty proof. These tests
do not establish puzzle completion or address-specific entitlement.

All dependencies are already vendored. No RPC, fork, network, FFI, environment
mutation, or new dependency is required. Run:

```sh
forge build --out test/scratch/out --cache-path test/scratch/cache
FOUNDRY_FUZZ_SEED=0xcce7d4782ac088d771d88f76179bd0c1cf8abeb4ec9b3f96044f1c2faab8d0a3 forge test --out test/scratch/out --cache-path test/scratch/cache
```

The scratch paths only keep local build artifacts within the permitted test
directory. Submitted tests do not import or depend on anything in scratch.
