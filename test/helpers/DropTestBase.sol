// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH15} from "../../src/TimeLockMerkleDropH15.sol";

abstract contract DropTestBase is Test {
    uint256 internal constant START = 1_798_704_000;
    uint256 internal constant END = 1_798_790_400;
    bytes32 internal constant ROOT =
        0x2480f0db2c27316ba2779093adaf1c2b8e693f75b4a95f2af80003274d6525a2;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH15 internal drop;
    address internal alice;
    address internal bob;

    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );
    event SweptAfterExpiry(address indexed to, uint256 amount);

    function setUp() public virtual {
        vm.warp(START - 100);
        drop = new TimeLockMerkleDropH15();
        alice = makeAddr("alice");
        bob = makeAddr("bob");
    }

    /// @dev The brief supplies a root, but no original leaf/proof dataset.
    ///      OpenZeppelin accepts root-as-leaf with an empty proof. This exercises
    ///      the unmodified production contract; it is not an original puzzle proof.
    function _acceptedProof() internal pure returns (bytes32[] memory) {
        return new bytes32[](0);
    }

    function _claim(uint256 index, address claimant) internal {
        vm.prank(claimant);
        drop.claim(index, ROOT, _acceptedProof());
    }

    function _assertRecord(uint256 index, address claimant, uint64 time) internal view {
        (address storedClaimant, bytes32 storedLeaf, uint64 storedTime) = drop.claimRecord(index);
        assertTrue(drop.isClaimed(index));
        assertEq(storedClaimant, claimant);
        assertEq(storedLeaf, ROOT);
        assertEq(storedTime, time);
    }

    function _assertUnclaimed(uint256 index) internal view {
        (address claimant, bytes32 leaf, uint64 claimedAt) = drop.claimRecord(index);
        assertFalse(drop.isClaimed(index));
        assertEq(claimant, address(0));
        assertEq(leaf, bytes32(0));
        assertEq(claimedAt, 0);
    }

    function _fund(uint256 amount) internal {
        vm.deal(alice, amount);
        vm.prank(alice);
        (bool success,) = address(drop).call{value: amount}("");
        assertTrue(success);
    }
}
