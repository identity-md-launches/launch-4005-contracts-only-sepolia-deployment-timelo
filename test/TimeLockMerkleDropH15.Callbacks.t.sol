// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {DropTestBase} from "./helpers/DropTestBase.sol";
import {TimeLockMerkleDropH15} from "../src/TimeLockMerkleDropH15.sol";

contract RefundingSweepReceiver {
    address payable private immutable vault;
    uint256 private immutable refund;
    bool private immutable rejectAfterRefund;
    uint256 public calls;

    constructor(address payable vault_, uint256 refund_, bool reject_) {
        vault = vault_;
        refund = refund_;
        rejectAfterRefund = reject_;
    }

    receive() external payable {
        ++calls;
        (bool ok,) = vault.call{value: refund}("");
        require(ok, "refund failed");
        require(!rejectAfterRefund, "reject after refund");
    }
}

contract ClaimingSweepReceiver {
    TimeLockMerkleDropH15 private immutable vault;
    bytes32 private leaf;
    bytes32[] private proof;
    bool public claimSucceeded;
    bytes public claimError;

    constructor(TimeLockMerkleDropH15 vault_, bytes32 leaf_, bytes32[] memory proof_) {
        vault = vault_;
        leaf = leaf_;
        proof = proof_;
    }

    receive() external payable {
        (claimSucceeded, claimError) =
            address(vault).call(abi.encodeCall(vault.claim, (256, leaf, proof)));
    }
}

contract TimeLockMerkleDropH15CallbacksTest is DropTestBase {
    function test_returnedWeiCanBeSweptAgain() public {
        _checkRefund(1, 1);
    }

    function testFuzz_sweepAccountsForEthReturnedDuringCallback(
        uint96 amountSeed,
        uint96 refundSeed
    ) public {
        uint256 amount = bound(amountSeed, 1, type(uint96).max);
        _checkRefund(amount, bound(refundSeed, 0, amount));
    }

    function _checkRefund(uint256 amount, uint256 refund) internal {
        RefundingSweepReceiver receiver =
            new RefundingSweepReceiver(payable(address(drop)), refund, false);
        _fund(amount);
        vm.warp(START);
        _claim(255, alice);
        vm.warp(END);
        vm.expectEmit(true, false, false, true, address(drop));
        emit SweptAfterExpiry(address(receiver), amount);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));

        assertEq(receiver.calls(), 1);
        assertEq(address(receiver).balance, amount - refund);
        assertEq(address(drop).balance, refund);
        _assertRecord(255, alice, uint64(START));
        uint256 beforeBalance = bob.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, beforeBalance + refund);
        _assertRecord(255, alice, uint64(START));
    }

    function test_receiverRevertRollsBackRefundAndReceiverState() public {
        RefundingSweepReceiver receiver =
            new RefundingSweepReceiver(payable(address(drop)), 1 ether, true);
        _fund(2 ether);
        vm.warp(END);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH15.NativeTransferFailed.selector);
        drop.sweepAfterExpiry(payable(address(receiver)));

        assertEq(receiver.calls(), 0);
        assertEq(address(receiver).balance, 0);
        assertEq(address(drop).balance, 2 ether);
        uint256 beforeBalance = bob.balance;
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, beforeBalance + 2 ether);
    }

    function test_sweepCallbackCannotCreateClaimAtExpiry() public {
        ClaimingSweepReceiver receiver = new ClaimingSweepReceiver(drop, LEAF_A, _acceptedProof());
        _fund(1 ether);
        vm.warp(END);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));

        assertFalse(receiver.claimSucceeded());
        assertEq(
            receiver.claimError(),
            abi.encodeWithSelector(TimeLockMerkleDropH15.DropExpired.selector)
        );
        _assertUnclaimed(256);
        assertEq(address(drop).balance, 0);
        assertEq(address(receiver).balance, 1 ether);
    }
}
