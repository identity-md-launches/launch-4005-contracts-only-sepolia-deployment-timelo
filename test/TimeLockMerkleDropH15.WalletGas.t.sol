// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {WalletGas} from "./helpers/WalletGas.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";
import {RejectingReceiver} from "./helpers/SweepReceivers.sol";
import {TimeLockMerkleDropH15} from "../src/TimeLockMerkleDropH15.sol";

/// @dev Receipt logs let the supplied gas helper compare the recipient's work as well.
contract WalletReceiptReceiver {
    uint256 public received;
    uint256 public calls;

    event Receipt(uint256 amount, uint256 totalReceived, uint256 calls);

    receive() external payable {
        received += msg.value;
        ++calls;
        emit Receipt(msg.value, received, calls);
    }
}

contract TimeLockMerkleDropH15WalletGasTest is DropTestBase, WalletGas {
    function test_walletGasSweepToEOAAtExpiry() public {
        _fund(1 wei);
        vm.warp(END);
        uint256 beforeBalance = bob.balance;
        assertSameAtWalletGas(
            OWNER, address(drop), abi.encodeCall(drop.sweepAfterExpiry, (payable(bob)))
        );
        // The supplied helper restores the entire experiment.
        assertEq(address(drop).balance, 1 wei);
        assertEq(bob.balance, beforeBalance);

        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, beforeBalance + 1 wei);
    }

    function test_walletGasSweepRunsRecipientStorageWritesAndLogs() public {
        WalletReceiptReceiver receiver = new WalletReceiptReceiver();
        vm.warp(END);
        _fund(3 ether);
        bytes memory data = abi.encodeCall(drop.sweepAfterExpiry, (payable(address(receiver))));

        assertSameAtWalletGas(OWNER, address(drop), data);
        assertEq(receiver.calls(), 0);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.received(), 3 ether);
        assertEq(receiver.calls(), 1);

        // Exercise nonzero-to-nonzero recipient storage as well as its first receipt.
        _fund(2 ether);
        assertSameAtWalletGas(OWNER, address(drop), data);
        assertEq(receiver.calls(), 1);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.received(), 5 ether);
        assertEq(receiver.calls(), 2);
        assertEq(address(receiver).balance, 5 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_walletGasSweepWithEmptyBalance() public {
        RejectingReceiver receiver = new RejectingReceiver();
        vm.warp(END);
        assertSameAtWalletGas(
            OWNER,
            address(drop),
            abi.encodeCall(drop.sweepAfterExpiry, (payable(address(receiver))))
        );
        assertEq(address(drop).balance, 0);
        assertEq(address(receiver).balance, 0);
    }

    function test_walletGasSweepAfterRecipientFailure() public {
        RejectingReceiver rejector = new RejectingReceiver();
        WalletReceiptReceiver receiver = new WalletReceiptReceiver();
        _fund(1 ether);
        vm.warp(END);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH15.NativeTransferFailed.selector);
        drop.sweepAfterExpiry(payable(address(rejector)));

        assertSameAtWalletGas(
            OWNER,
            address(drop),
            abi.encodeCall(drop.sweepAfterExpiry, (payable(address(receiver))))
        );
        assertEq(address(drop).balance, 1 ether);
        assertEq(receiver.calls(), 0);
    }

    function test_walletGasClaimsInNewAndExistingBitmapWords() public {
        vm.warp(START);
        assertSameAtWalletGas(
            alice, address(drop), abi.encodeCall(drop.claim, (255, LEAF_A, _acceptedProof()))
        );
        _assertUnclaimed(255);
        _claim(255, alice);

        assertSameAtWalletGas(
            bob, address(drop), abi.encodeCall(drop.claim, (254, LEAF_A, _acceptedProof()))
        );
        assertSameAtWalletGas(
            bob, address(drop), abi.encodeCall(drop.claim, (256, LEAF_A, _acceptedProof()))
        );
        _assertRecord(255, alice, uint64(START));
        _assertUnclaimed(254);
        _assertUnclaimed(256);
    }
}
