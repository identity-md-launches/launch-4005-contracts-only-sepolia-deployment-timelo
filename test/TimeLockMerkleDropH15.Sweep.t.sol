// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";
import {
    RejectingReceiver,
    StorageWritingReceiver,
    ReenteringOwnerReceiver
} from "./helpers/SweepReceivers.sol";
import {TimeLockMerkleDropH15} from "../src/TimeLockMerkleDropH15.sol";

contract TimeLockMerkleDropH15SweepTest is DropTestBase {
    function test_sweepBeforeUnlockAndDuringWindowRevertsEvenForOwner() public {
        _fund(1 ether);
        uint256[4] memory timestamps = [uint256(0), START - 1, START, END - 1];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            vm.prank(OWNER);
            vm.expectRevert(TimeLockMerkleDropH15.NotYetExpired.selector);
            drop.sweepAfterExpiry(payable(bob));
            assertEq(address(drop).balance, 1 ether);
        }
    }

    function test_sweepAtExactExpiryTransfersFullBalanceAndEmitsEvent() public {
        _fund(3 ether);
        vm.warp(END);
        uint256 beforeBalance = bob.balance;
        vm.expectEmit(true, false, false, true, address(drop));
        emit SweptAfterExpiry(bob, 3 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, beforeBalance + 3 ether);
    }

    function test_onlyOwnerCanSweepBeforeAtAndAfterExpiry() public {
        _fund(2 ether);
        uint256[3] memory timestamps = [START, END, END + 1];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            vm.prank(alice);
            vm.expectRevert(TimeLockMerkleDropH15.Unauthorized.selector);
            drop.sweepAfterExpiry(payable(alice));
            assertEq(address(drop).balance, 2 ether);
        }
    }

    function test_ownerOriginDoesNotAuthorizeAnotherCaller() public {
        _fund(1 ether);
        vm.warp(END);
        vm.prank(alice, OWNER);
        vm.expectRevert(TimeLockMerkleDropH15.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 1 ether);
    }

    function test_zeroAndSelfRecipientRevertWithoutLosingFunds() public {
        _fund(1 ether);
        vm.warp(END);
        vm.startPrank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH15.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.expectRevert(TimeLockMerkleDropH15.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(drop)));
        vm.stopPrank();
        assertEq(address(drop).balance, 1 ether);
    }

    function test_failedRecipientRevertsAndOwnerCanRetry() public {
        RejectingReceiver rejector = new RejectingReceiver();
        _fund(2 ether);
        vm.warp(END);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH15.NativeTransferFailed.selector);
        drop.sweepAfterExpiry(payable(address(rejector)));
        assertEq(address(drop).balance, 2 ether);
        assertEq(address(rejector).balance, 0);

        uint256 beforeBalance = bob.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, beforeBalance + 2 ether);
    }

    function test_contractRecipientReceivesEnoughGasToWriteStorage() public {
        StorageWritingReceiver receiver = new StorageWritingReceiver();
        _fund(1 ether);
        vm.warp(END);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.received(), 1 ether);
        assertEq(receiver.calls(), 1);
        assertEq(address(receiver).balance, 1 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_emptySweepSucceedsWithoutCallingRecipient() public {
        RejectingReceiver rejector = new RejectingReceiver();
        vm.warp(END);
        vm.expectCall(address(rejector), 0, bytes(""), uint64(0));
        vm.expectEmit(true, false, false, true, address(drop));
        emit SweptAfterExpiry(address(rejector), 0);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(rejector)));
        assertEq(address(drop).balance, 0);
    }

    function test_newDepositsAfterExpiryCanBeSweptAgain() public {
        vm.warp(END + 1);
        uint256 beforeBalance = bob.balance;
        _fund(1 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        _fund(2 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, beforeBalance + 3 ether);
    }

    function test_sweepDoesNotChangeExistingClaimRecords() public {
        _fund(1 ether);
        vm.warp(START);
        _claim(15, alice);
        vm.warp(END);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        _assertRecord(15, alice, uint64(START));
        assertEq(drop.totalSupply(), 0);
        assertFalse(drop.isWindowOpen());
    }

    function test_reentrantSweepIsBlockedEvenForAuthorizedOwner() public {
        _fund(2 ether);
        ReenteringOwnerReceiver implementation = new ReenteringOwnerReceiver(drop);
        vm.etch(OWNER, address(implementation).code);
        ReenteringOwnerReceiver receiver = ReenteringOwnerReceiver(payable(OWNER));
        vm.warp(END);
        uint256 beforeBalance = OWNER.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(OWNER));
        assertFalse(receiver.nestedCallSucceeded());
        assertEq(receiver.nestedError(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertEq(receiver.callbacks(), 1);
        assertEq(OWNER.balance, beforeBalance + 2 ether);
        assertEq(address(drop).balance, 0);

        // The successful outer call resets the guard for later sweeps.
        _fund(1 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
    }

    function testFuzz_ownerCannotSweepBeforeExpiry(uint256 timeSeed, uint96 amount) public {
        _fund(amount);
        vm.warp(bound(timeSeed, 0, END - 1));
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH15.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, amount);
    }

    function testFuzz_sweepConservesAllEthAtOrAfterExpiry(uint256 timeSeed, uint96 amount) public {
        _fund(amount);
        vm.warp(bound(timeSeed, END, type(uint256).max));
        uint256 beforeBalance = bob.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, beforeBalance + amount);
    }

    function testFuzz_nonOwnerCannotSweep(address caller, uint96 amount) public {
        vm.assume(caller != OWNER);
        _fund(amount);
        vm.warp(END);
        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH15.Unauthorized.selector);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, amount);
    }

    function testFuzz_failedSweepPreservesBalance(uint96 amount) public {
        vm.assume(amount != 0);
        RejectingReceiver rejector = new RejectingReceiver();
        _fund(amount);
        vm.warp(END);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH15.NativeTransferFailed.selector);
        drop.sweepAfterExpiry(payable(address(rejector)));
        assertEq(address(drop).balance, amount);
    }
}
