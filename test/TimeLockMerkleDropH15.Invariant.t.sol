// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {DropTestBase} from "./helpers/DropTestBase.sol";
import {DropInvariantHandler} from "./helpers/DropInvariantHandler.sol";
import {ReenteringOwnerReceiver} from "./helpers/SweepReceivers.sol";

abstract contract DropInvariantTestBase is DropTestBase {
    DropInvariantHandler internal handler;

    function setUp() public virtual override {
        super.setUp();
        vm.warp(_initialTime());
        (bytes32[] memory leaves, bytes32[][] memory proofs) = _syntheticMembers();
        handler = new DropInvariantHandler(drop, _horizon(), _syntheticRoot(), leaves, proofs);
        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = handler.advanceTime.selector;
        selectors[1] = handler.deposit.selector;
        selectors[2] = handler.forceDeposit.selector;
        selectors[3] = handler.claim.selector;
        selectors[4] = handler.sweepAsOwner.selector;
        selectors[5] = handler.sweepAsNonOwner.selector;
        selectors[6] = handler.sweepToAcceptingRecipient.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    function _initialTime() internal pure virtual returns (uint256);
    function _horizon() internal pure virtual returns (uint256);

    function invariant_ethIsConservedAndNoActorGainsFromClaims() public view {
        assertEq(address(drop).balance + handler.totalOut(), handler.totalIn(), "ETH conservation");
        assertEq(handler.payee().balance, handler.paid(handler.payee()));
        assertEq(address(handler.receiver()).balance, handler.paid(address(handler.receiver())));
        assertEq(OWNER.balance, handler.initialOwnerBalance() + handler.paid(OWNER));
        assertEq(address(handler.rejector()).balance, 0);
        assertEq(
            handler.totalOut(),
            handler.paid(handler.payee()) + handler.paid(address(handler.receiver()))
                + handler.paid(OWNER)
        );
        for (uint256 i; i < 3; ++i) {
            address actor = handler.actors(i);
            assertEq(
                actor.balance, handler.INITIAL_FUNDS() - handler.donated(actor), "donor ledger"
            );
        }
        assertEq(handler.receiver().received(), handler.paid(address(handler.receiver())));
        assertEq(handler.receiver().calls(), handler.receiverCallbacks());
        assertEq(ReenteringOwnerReceiver(payable(OWNER)).callbacks(), handler.ownerCallbacks());
    }

    function invariant_bitmapAndRecordsMatchFirstSuccessfulClaim() public view {
        uint256 count;
        for (uint256 i; i < handler.indexCount(); ++i) {
            uint256 index = handler.indices(i);
            (bool claimed, address actor, uint64 time, bytes32 expectedLeaf) =
                handler.expectedClaims(index);
            (address actualActor, bytes32 leaf, uint64 actualTime) = drop.claimRecord(index);
            assertEq(drop.isClaimed(index), claimed, "claimed flag differs from history");
            assertEq(actualActor, actor, "first claimant changed");
            assertEq(actualTime, time, "first timestamp changed");
            assertEq(leaf, expectedLeaf, "claim leaf differs from history");
            if (claimed) {
                ++count;
                assertGe(time, START);
                assertLt(time, END);
            }
        }
        assertEq(count, handler.successfulClaims());
    }

    function invariant_actionOutcomesAndFixedWindowRemainCorrect() public view {
        assertEq(handler.violation(), bytes32(0), "unexpected action result (sticky failure)");
        assertEq(block.timestamp, handler.clock());
        assertEq(drop.isWindowOpen(), handler.clock() >= START && handler.clock() < END);
        if (handler.expired()) {
            assertFalse(drop.isWindowOpen(), "expired window reopened");
            assertGe(handler.clock(), END);
        }
        assertEq(drop.DROP_HOUR(), 15);
        assertEq(drop.UNLOCK_AT(), START);
        assertEq(drop.EXPIRES_AT(), END);
        assertEq(drop.MERKLE_ROOT(), _syntheticRoot());
        assertEq(drop.owner(), OWNER);
        assertEq(drop.symbol(), "TLMD15");
        assertEq(drop.totalSupply(), 0);
        assertTrue(drop.verifyLeaf(LEAF_A, _acceptedProof()));
        assertFalse(drop.verifyLeaf(LEAF_A ^ bytes32(uint256(1)), _acceptedProof()));
    }
}

/// @dev Covers the monotone lifecycle, including deposits and retries after expiry.
/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 96
contract TimeLockMerkleDropH15LifecycleInvariantTest is DropInvariantTestBase {
    function _initialTime() internal pure override returns (uint256) {
        return START - 1;
    }

    function _horizon() internal pure override returns (uint256) {
        return END + 3 days;
    }

    /// @dev Deterministic witness that the handler actually reaches each important path.
    function test_handlerExercisesClaimsDepositsFailuresAndRepeatedSweeps() public {
        handler.deposit(0, 2 ether);
        handler.forceDeposit(1, 1 wei);
        handler.claim(12, 0, 0); // Not yet unlocked.
        handler.sweepAsOwner(0); // Not expired.
        handler.advanceTime(1);
        handler.claim(12, 0, 1); // Invalid leaf.
        handler.claim(12, 0, 2); // Wrong sibling.
        handler.claim(12, 0, 3); // Public root with an empty proof.
        handler.claim(12, 0, 0); // Index 255, first claim.
        handler.claim(12, 1, 0); // Duplicate from another actor.
        handler.claim(13, 2, 4); // Index 256, adjacent bitmap word, another leaf.
        handler.sweepAsNonOwner(0, 0);
        invariant_bitmapAndRecordsMatchFirstSuccessfulClaim();

        for (uint256 i; i < 4; ++i) {
            handler.advanceTime(6 hours);
        }
        handler.claim(0, 1, 0); // Expired, index remains empty.
        handler.sweepAsOwner(4); // Zero address.
        handler.sweepAsOwner(5); // Vault itself.
        handler.sweepAsOwner(2); // Rejecting receiver, nonzero balance.
        handler.sweepAsNonOwner(0, 0);
        handler.sweepAsOwner(3); // Authorized reentrant recipient.
        handler.sweepAsOwner(2); // Empty sweep does not call rejecting receiver.
        handler.deposit(2, 1 ether);
        handler.sweepToAcceptingRecipient(1); // Storage-writing recipient.
        handler.forceDeposit(0, 1 wei);
        handler.sweepToAcceptingRecipient(0); // EOA recipient.

        assertEq(handler.deposits(), 2);
        assertEq(handler.forcedDeposits(), 2);
        assertEq(handler.successfulClaims(), 2);
        assertEq(handler.rejectedClaims(), 6);
        assertEq(handler.successfulSweeps(), 4);
        assertEq(handler.rejectedSweeps(), 6);
        assertEq(handler.ownerCallbacks(), 1);
        assertEq(handler.receiverCallbacks(), 1);
        invariant_ethIsConservedAndNoActorGainsFromClaims();
        invariant_bitmapAndRecordsMatchFirstSuccessfulClaim();
        invariant_actionOutcomesAndFixedWindowRemainCorrect();
    }
}

/// @dev Keep the claim window open for dense bitmap collisions and repeated-claim attempts.
/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 96
contract TimeLockMerkleDropH15OpenWindowInvariantTest is DropInvariantTestBase {
    function _initialTime() internal pure override returns (uint256) {
        return START;
    }

    function _horizon() internal pure override returns (uint256) {
        return END - 1;
    }
}
