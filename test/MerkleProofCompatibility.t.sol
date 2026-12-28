// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";

/// @notice Functional compatibility checks for the pinned OpenZeppelin verifier.
/// @dev Synthetic tree tests do not represent the original Hour 15 puzzle dataset.
contract MerkleProofCompatibilityTest is DropTestBase {
    function test_nonemptyProofsForSyntheticFourLeafTree() public pure {
        bytes32 a = keccak256("local fixture A");
        bytes32 b = keccak256("local fixture B");
        bytes32 c = keccak256("local fixture C");
        bytes32 d = keccak256("local fixture D");
        bytes32 ab = _pair(a, b);
        bytes32 cd = _pair(c, d);
        bytes32 syntheticRoot = _pair(ab, cd);
        bytes32[] memory proof = new bytes32[](2);

        proof[0] = b;
        proof[1] = cd;
        assertTrue(MerkleProof.verify(proof, syntheticRoot, a));
        proof[0] = a;
        assertTrue(MerkleProof.verify(proof, syntheticRoot, b));
        proof[0] = d;
        proof[1] = ab;
        assertTrue(MerkleProof.verify(proof, syntheticRoot, c));
        proof[0] = c;
        assertTrue(MerkleProof.verify(proof, syntheticRoot, d));

        proof[0] = bytes32(0);
        assertFalse(MerkleProof.verify(proof, syntheticRoot, d));
        proof[0] = ab;
        proof[1] = c;
        assertFalse(MerkleProof.verify(proof, syntheticRoot, d));
    }

    function testFuzz_productionVerifierMatchesSortedPairReference(
        bytes32 leaf,
        bytes32[] memory proof
    ) public view {
        bytes32 result = leaf;
        for (uint256 i; i < proof.length; ++i) {
            result = _pair(result, proof[i]);
        }
        assertEq(drop.verifyLeaf(leaf, proof), result == ROOT);
    }

    function _pair(bytes32 a, bytes32 b) private pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }
}
