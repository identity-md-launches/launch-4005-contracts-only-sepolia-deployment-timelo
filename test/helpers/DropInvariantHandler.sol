// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {TimeLockMerkleDropH15} from "../../src/TimeLockMerkleDropH15.sol";
import {
    RejectingReceiver,
    StorageWritingReceiver,
    ReenteringOwnerReceiver
} from "./SweepReceivers.sol";

/// @dev Test-only forced ETH transfer; the application never executes SELFDESTRUCT.
contract ForcedDropDonation {
    constructor(address payable recipient) payable {
        selfdestruct(recipient);
    }
}

/// @notice An independent ledger and first-claim model for random transaction sequences.
/// @dev Only the seven selected action methods are fuzz targets. Expected failures are
/// checked as return data. Unexpected outcomes set a sticky flag rather than reverting
/// the handler, so the runner cannot discard a failed property as an ordinary revert.
contract DropInvariantHandler is Test {
    uint256 public constant START = 1_798_704_000;
    uint256 public constant END = 1_798_790_400;
    uint256 public constant INITIAL_FUNDS = type(uint96).max;
    address public constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct ExpectedClaim {
        bool claimed;
        address claimant;
        uint64 claimedAt;
        bytes32 leaf;
    }

    TimeLockMerkleDropH15 public immutable drop;
    uint256 public immutable horizon;
    address public immutable payee;
    uint256 public immutable initialOwnerBalance;
    StorageWritingReceiver public immutable receiver;
    RejectingReceiver public immutable rejector;

    /// @dev Root and genuine (leaf, non-empty proof) pairs of the tree `drop` was built for.
    bytes32 public immutable treeRoot;
    bytes32[] private memberLeaves;
    bytes32[][] private memberProofs;

    address[3] public actors;
    uint256[] public indices;
    mapping(uint256 => ExpectedClaim) public expectedClaims;
    mapping(address => uint256) public donated;
    mapping(address => uint256) public paid;
    uint256 public totalIn;
    uint256 public totalOut;
    uint256 public clock;
    bool public expired;
    bytes32 public violation;

    uint256 public deposits;
    uint256 public forcedDeposits;
    uint256 public successfulClaims;
    uint256 public rejectedClaims;
    uint256 public successfulSweeps;
    uint256 public rejectedSweeps;
    uint256 public receiverCallbacks;
    uint256 public ownerCallbacks;

    constructor(
        TimeLockMerkleDropH15 drop_,
        uint256 horizon_,
        bytes32 treeRoot_,
        bytes32[] memory leaves,
        bytes32[][] memory proofs
    ) {
        drop = drop_;
        treeRoot = treeRoot_;
        for (uint256 i; i < leaves.length; ++i) {
            memberLeaves.push(leaves[i]);
            memberProofs.push(proofs[i]);
        }
        horizon = horizon_;
        clock = block.timestamp;
        payee = makeAddr("invariant sweep recipient");
        receiver = new StorageWritingReceiver();
        rejector = new RejectingReceiver();
        actors[0] = makeAddr("invariant claimant A");
        actors[1] = makeAddr("invariant claimant B");
        actors[2] = makeAddr("invariant claimant C");
        for (uint256 i; i < actors.length; ++i) {
            vm.deal(actors[i], INITIAL_FUNDS);
        }

        // Local callback code at the real fixed owner tests the guard with an
        // authorized nested caller. No production ownership/storage is changed.
        ReenteringOwnerReceiver callback = new ReenteringOwnerReceiver(drop_);
        vm.etch(OWNER, address(callback).code);
        initialOwnerBalance = OWNER.balance;

        uint256[24] memory tracked = [
            uint256(0),
            1,
            2,
            15,
            25,
            26,
            29,
            30,
            31,
            127,
            128,
            254,
            255,
            256,
            257,
            511,
            512,
            767,
            768,
            uint256(type(uint128).max),
            uint256(type(uint128).max) + 1,
            type(uint256).max - 256,
            type(uint256).max - 1,
            type(uint256).max
        ];
        for (uint256 i; i < tracked.length; ++i) {
            indices.push(tracked[i]);
        }
    }

    function advanceTime(uint256 seed) external {
        uint256 step = bound(seed, 0, 6 hours);
        if (step > horizon - clock) step = horizon - clock;
        clock += step;
        vm.warp(clock);
        if (clock >= END) expired = true;
    }

    function deposit(uint256 actorSeed, uint256 amountSeed) external {
        address actor = actors[actorSeed % actors.length];
        uint256 amount = bound(amountSeed, 0, INITIAL_FUNDS - donated[actor]);
        uint256 beforeBalance = address(drop).balance;
        vm.prank(actor);
        (bool ok,) = address(drop).call{value: amount}("");
        _check(ok, "deposit reverted");
        if (!ok) return;
        donated[actor] += amount;
        totalIn += amount;
        ++deposits;
        _check(address(drop).balance == beforeBalance + amount, "deposit balance");
    }

    function forceDeposit(uint256 actorSeed, uint256 amountSeed) external {
        address actor = actors[actorSeed % actors.length];
        uint256 amount = bound(amountSeed, 0, INITIAL_FUNDS - donated[actor]);
        uint256 beforeBalance = address(drop).balance;
        vm.prank(actor);
        new ForcedDropDonation{value: amount}(payable(address(drop)));
        donated[actor] += amount;
        totalIn += amount;
        ++forcedDeposits;
        _check(address(drop).balance == beforeBalance + amount, "forced deposit balance");
    }

    /// @dev Mode 0 claims as a tree member with its non-empty proof. The others must be
    /// rejected: 1 is a wrong leaf, 2 a wrong sibling, 3 the public root with no proof.
    function claim(uint256 indexSeed, uint256 actorSeed, uint8 proofSeed) external {
        uint256 index = indices[indexSeed % indices.length];
        address actor = actors[actorSeed % actors.length];
        uint256 proofMode = proofSeed % 4;
        uint256 member = (proofSeed / 4) % memberLeaves.length;
        bytes32 leaf = memberLeaves[member];
        bytes32[] memory proof = memberProofs[member];
        if (proofMode == 1) leaf ^= bytes32(uint256(1));
        if (proofMode == 2) proof[0] ^= bytes32(uint256(1));
        if (proofMode == 3) (leaf, proof) = (treeRoot, new bytes32[](0));
        ExpectedClaim memory previous = expectedClaims[index];

        bytes4 expectedError;
        if (clock < START) expectedError = TimeLockMerkleDropH15.NotYetUnlocked.selector;
        else if (clock >= END) expectedError = TimeLockMerkleDropH15.DropExpired.selector;
        else if (previous.claimed) expectedError = TimeLockMerkleDropH15.AlreadyClaimed.selector;
        else if (proofMode != 0) expectedError = TimeLockMerkleDropH15.InvalidProof.selector;

        uint256 beforeVault = address(drop).balance;
        uint256 beforeActor = actor.balance;
        vm.prank(actor);
        (bool ok, bytes memory result) =
            address(drop).call(abi.encodeCall(drop.claim, (index, leaf, proof)));
        _check(
            address(drop).balance == beforeVault && actor.balance == beforeActor,
            "claim transferred value"
        );
        if (expectedError != bytes4(0)) {
            _expectFailure(ok, result, expectedError);
            ++rejectedClaims;
        } else {
            _check(ok && result.length == 0, "valid claim failed");
            if (ok) {
                expectedClaims[index] = ExpectedClaim(true, actor, uint64(clock), leaf);
                ++successfulClaims;
            }
        }
    }

    function sweepAsOwner(uint256 recipientSeed) external {
        _sweep(OWNER, recipientSeed);
    }

    function sweepAsNonOwner(uint256 actorSeed, uint256 recipientSeed) external {
        _sweep(actors[actorSeed % actors.length], recipientSeed);
    }

    /// @dev A separate action makes retries and deposits after an empty sweep common.
    function sweepToAcceptingRecipient(uint256 recipientSeed) external {
        _sweep(OWNER, recipientSeed % 2);
    }

    function _sweep(address caller, uint256 recipientSeed) private {
        uint256 mode = recipientSeed % 6;
        address to;
        if (mode == 0) to = payee;
        else if (mode == 1) to = address(receiver);
        else if (mode == 2) to = address(rejector);
        else if (mode == 3) to = OWNER;
        else if (mode == 4) to = address(0); // Deliberate invalid input, not a configured recipient.
        else to = address(drop);

        // The model's amount comes from input/output history, not the implementation's balance.
        uint256 amount = totalIn - totalOut;
        bytes4 expectedError;
        if (caller != OWNER) {
            expectedError = TimeLockMerkleDropH15.Unauthorized.selector;
        } else if (clock < END) {
            expectedError = TimeLockMerkleDropH15.NotYetExpired.selector;
        } else if (mode >= 4) {
            expectedError = TimeLockMerkleDropH15.InvalidRecipient.selector;
        } else if (mode == 2 && amount != 0) {
            expectedError = TimeLockMerkleDropH15.NativeTransferFailed.selector;
        }

        uint256 beforeVault = address(drop).balance;
        uint256 beforeRecipient = to.balance;
        vm.prank(caller);
        (bool ok, bytes memory result) =
            address(drop).call(abi.encodeCall(drop.sweepAfterExpiry, (payable(to))));
        if (expectedError != bytes4(0)) {
            _expectFailure(ok, result, expectedError);
            _check(address(drop).balance == beforeVault, "failed sweep lost ETH");
            _check(to.balance == beforeRecipient, "failed sweep paid out");
            ++rejectedSweeps;
        } else {
            _check(ok && result.length == 0, "valid sweep failed");
            if (!ok) return;
            totalOut += amount;
            paid[to] += amount;
            ++successfulSweeps;
            _check(address(drop).balance == 0, "sweep left ETH");
            _check(to.balance == beforeRecipient + amount, "sweep recipient amount");
            if (amount != 0 && mode == 1) ++receiverCallbacks;
            if (amount != 0 && mode == 3) {
                ++ownerCallbacks;
                ReenteringOwnerReceiver callback = ReenteringOwnerReceiver(payable(OWNER));
                _check(!callback.nestedCallSucceeded(), "reentrant sweep succeeded");
                _check(
                    callback.nestedError() == ReentrancyGuard.ReentrancyGuardReentrantCall.selector,
                    "wrong reentrancy error"
                );
            }
        }
    }

    function _expectFailure(bool ok, bytes memory result, bytes4 expectedError) private {
        _check(!ok, "invalid call succeeded");
        _check(
            keccak256(result) == keccak256(abi.encodeWithSelector(expectedError)),
            "wrong revert data"
        );
    }

    function _check(bool condition, bytes32 reason) private {
        if (!condition && violation == bytes32(0)) violation = reason;
    }

    function indexCount() external view returns (uint256) {
        return indices.length;
    }
}
