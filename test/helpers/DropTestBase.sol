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

    // Synthetic four-leaf sorted-pair tree used only by local tests. The brief supplies
    // the Hour 15 root but no leaf/proof dataset, so no real non-empty proof exists here.
    bytes32 internal constant LEAF_A = keccak256("local fixture A");
    bytes32 internal constant LEAF_B = keccak256("local fixture B");
    bytes32 internal constant LEAF_C = keccak256("local fixture C");
    bytes32 internal constant LEAF_D = keccak256("local fixture D");

    /// @dev Production deployment, unmodified, with the brief's MERKLE_ROOT.
    TimeLockMerkleDropH15 internal production;
    /// @dev Production runtime bytecode with only the 32-byte root constant replaced
    ///      by the synthetic tree's root, so claims can use real non-empty proofs.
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
        production = new TimeLockMerkleDropH15();
        drop = new TimeLockMerkleDropH15();
        vm.etch(address(drop), _patchRoot(address(drop).code, ROOT, _syntheticRoot()));
        alice = makeAddr("alice");
        bob = makeAddr("bob");
    }

    function _pair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }

    function _syntheticRoot() internal pure returns (bytes32) {
        return _pair(_pair(LEAF_A, LEAF_B), _pair(LEAF_C, LEAF_D));
    }

    /// @dev Accepted pair for the patched instance: LEAF_A with proof [LEAF_B, hash(C,D)].
    function _acceptedProof() internal pure returns (bytes32[] memory proof) {
        proof = new bytes32[](2);
        proof[0] = LEAF_B;
        proof[1] = _pair(LEAF_C, LEAF_D);
    }

    /// @dev Every member of the synthetic tree with its own genuine two-sibling proof.
    function _syntheticMembers()
        internal
        pure
        returns (bytes32[] memory leaves, bytes32[][] memory proofs)
    {
        leaves = new bytes32[](4);
        (leaves[0], leaves[1], leaves[2], leaves[3]) = (LEAF_A, LEAF_B, LEAF_C, LEAF_D);
        proofs = new bytes32[][](4);
        for (uint256 i; i < 4; ++i) {
            proofs[i] = new bytes32[](2);
            proofs[i][0] = leaves[i ^ 1];
            proofs[i][1] = i < 2 ? _pair(LEAF_C, LEAF_D) : _pair(LEAF_A, LEAF_B);
        }
    }

    function _emptyProof() internal pure returns (bytes32[] memory) {
        return new bytes32[](0);
    }

    /// @dev Replaces every occurrence of `from` in `code` with `to`; requires at least one.
    function _patchRoot(bytes memory code, bytes32 from, bytes32 to)
        internal
        pure
        returns (bytes memory)
    {
        uint256 replaced;
        for (uint256 i; i + 32 <= code.length; ++i) {
            bytes32 word;
            assembly {
                word := mload(add(add(code, 32), i))
            }
            if (word == from) {
                assembly {
                    mstore(add(add(code, 32), i), to)
                }
                ++replaced;
                i += 31;
            }
        }
        require(replaced != 0, "root constant not found in runtime");
        return code;
    }

    function _claim(uint256 index, address claimant) internal {
        vm.prank(claimant);
        drop.claim(index, LEAF_A, _acceptedProof());
    }

    function _assertRecord(uint256 index, address claimant, uint64 time) internal view {
        (address storedClaimant, bytes32 storedLeaf, uint64 storedTime) = drop.claimRecord(index);
        assertTrue(drop.isClaimed(index));
        assertEq(storedClaimant, claimant);
        assertEq(storedLeaf, LEAF_A);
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
