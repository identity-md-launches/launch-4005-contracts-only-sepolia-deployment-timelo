// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Vm} from "forge-std/Vm.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";
import {TimeLockMerkleDropH15} from "../src/TimeLockMerkleDropH15.sol";

contract TimeLockMerkleDropH15Test is DropTestBase {
    function test_fixedParametersAndNonTokenMetadata() public view {
        assertEq(drop.DROP_HOUR(), 15);
        assertEq(drop.UNLOCK_AT(), START);
        assertEq(drop.EXPIRES_AT(), END);
        assertEq(drop.EXPIRES_AT() - drop.UNLOCK_AT(), 86_400);
        assertEq(production.MERKLE_ROOT(), ROOT);
        assertEq(drop.MERKLE_ROOT(), _syntheticRoot());
        assertEq(address(drop).code.length, address(production).code.length);
        assertEq(drop.symbol(), "TLMD15");
        assertEq(drop.totalSupply(), 0);
        assertEq(drop.owner(), OWNER);
        assertNotEq(drop.owner(), address(this));
    }

    function test_constructorWorksAtEveryTimeBoundary() public {
        uint256[7] memory timestamps =
            [uint256(0), START - 1, START, END - 1, END, END + 1, type(uint256).max];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            TimeLockMerkleDropH15 deployed = new TimeLockMerkleDropH15();
            assertEq(deployed.owner(), OWNER);
            assertEq(deployed.MERKLE_ROOT(), ROOT);
            assertEq(deployed.isWindowOpen(), timestamps[i] >= START && timestamps[i] < END);
        }
    }

    function test_constructorOwnerIsIndependentOfFactoryAndOrigin() public {
        vm.prank(alice, bob);
        TimeLockMerkleDropH15 deployed = new TimeLockMerkleDropH15();
        assertEq(deployed.owner(), OWNER);
        assertNotEq(deployed.owner(), alice);
        assertNotEq(deployed.owner(), bob);
    }

    function test_unclaimedRecordsAreEmptyAtExtremeIndices() public view {
        _assertUnclaimed(0);
        _assertUnclaimed(255);
        _assertUnclaimed(256);
        _assertUnclaimed(type(uint256).max);
    }

    function test_windowBoundaries() public {
        vm.warp(START - 1);
        assertFalse(drop.isWindowOpen());
        vm.warp(START);
        assertTrue(drop.isWindowOpen());
        vm.warp(END - 1);
        assertTrue(drop.isWindowOpen());
        vm.warp(END);
        assertFalse(drop.isWindowOpen());
        vm.warp(type(uint256).max);
        assertFalse(drop.isWindowOpen());
    }

    function test_claimOneSecondBeforeUnlockReverts() public {
        vm.warp(START - 1);
        vm.expectRevert(TimeLockMerkleDropH15.NotYetUnlocked.selector);
        drop.claim(15, LEAF_A, _acceptedProof());
        _assertUnclaimed(15);
    }

    function test_claimAtUnlockStoresRecordAndEmitsExactEvent() public {
        vm.warp(START);
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(15, 15, alice, LEAF_A, uint64(START));
        _claim(15, alice);
        _assertRecord(15, alice, uint64(START));
        assertEq(drop.totalSupply(), 0);
    }

    function test_claimOneSecondBeforeExpirySucceeds() public {
        vm.warp(END - 1);
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(15, 26, bob, LEAF_A, uint64(END - 1));
        _claim(26, bob);
        _assertRecord(26, bob, uint64(END - 1));
    }

    function test_claimAtExpiryReverts() public {
        vm.warp(END);
        vm.expectRevert(TimeLockMerkleDropH15.DropExpired.selector);
        drop.claim(15, LEAF_A, _acceptedProof());
        _assertUnclaimed(15);
    }

    function test_duplicateIndexRevertsForSameAndDifferentCallers() public {
        vm.warp(START);
        _claim(15, alice);
        vm.warp(START + 1);

        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH15.AlreadyClaimed.selector);
        drop.claim(15, LEAF_A, _acceptedProof());
        vm.prank(bob);
        vm.expectRevert(TimeLockMerkleDropH15.AlreadyClaimed.selector);
        drop.claim(15, LEAF_A, _acceptedProof());
        _assertRecord(15, alice, uint64(START));
    }

    function test_invalidProofDoesNotConsumeIndexOrEmitEvent() public {
        vm.warp(START);
        bytes32[] memory proof = new bytes32[](1);
        proof[0] = bytes32(uint256(1));
        vm.recordLogs();
        vm.expectRevert(TimeLockMerkleDropH15.InvalidProof.selector);
        drop.claim(15, LEAF_A, proof);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 0);
        _assertUnclaimed(15);

        _claim(15, alice);
        _assertRecord(15, alice, uint64(START));
    }

    function test_claimErrorsFollowRequiredPrecedence() public {
        bytes32[] memory proof = _acceptedProof();
        vm.warp(START);
        _claim(15, alice);

        // Duplicate wins over invalid proof while the window is open.
        vm.expectRevert(TimeLockMerkleDropH15.AlreadyClaimed.selector);
        drop.claim(15, bytes32(0), proof);

        // Rewinding only in the test proves the first check precedes all later checks.
        vm.warp(START - 1);
        vm.expectRevert(TimeLockMerkleDropH15.NotYetUnlocked.selector);
        drop.claim(15, bytes32(0), proof);

        vm.warp(END);
        vm.expectRevert(TimeLockMerkleDropH15.DropExpired.selector);
        drop.claim(15, bytes32(0), proof);
        _assertRecord(15, alice, uint64(START));
    }

    function test_bitmapBoundaryIndicesRemainIndependent() public {
        vm.warp(START);
        uint256[9] memory indices = [uint256(0), 1, 254, 255, 256, 257, 511, 512, type(uint256).max];
        for (uint256 i; i < indices.length; ++i) {
            _assertUnclaimed(indices[i]);
            _claim(indices[i], alice);
            for (uint256 j; j <= i; ++j) {
                _assertRecord(indices[j], alice, uint64(START));
            }
        }
        _assertUnclaimed(2);
        _assertUnclaimed(253);
        _assertUnclaimed(258);
        _assertUnclaimed(510);
        _assertUnclaimed(513);
        _assertUnclaimed(type(uint256).max - 1);
    }

    function test_bitmapCanFillAnEntireWordWithoutAffectingNextWord() public {
        vm.warp(START);
        for (uint256 i; i < 256; ++i) {
            _claim(i, alice);
        }
        for (uint256 i; i < 256; ++i) {
            _assertRecord(i, alice, uint64(START));
        }
        _assertUnclaimed(256);
        _claim(256, bob);
        _assertRecord(255, alice, uint64(START));
        _assertRecord(256, bob, uint64(START));
    }

    function test_rawLeafCanBeRecordedAtDifferentUnboundedIndices() public {
        vm.warp(START);
        _claim(0, alice);
        _claim(30, bob);
        _claim(type(uint256).max, bob);
        _assertRecord(0, alice, uint64(START));
        _assertRecord(30, bob, uint64(START));
        _assertRecord(type(uint256).max, bob, uint64(START));
    }

    function test_verifyLeafIsTimeAndClaimIndependent() public {
        assertTrue(drop.verifyLeaf(LEAF_A, _acceptedProof()));
        assertFalse(drop.verifyLeaf(bytes32(0), _acceptedProof()));
        assertTrue(production.verifyLeaf(ROOT, _emptyProof()));
        vm.warp(START);
        _claim(15, alice);
        assertTrue(drop.verifyLeaf(LEAF_A, _acceptedProof()));
        vm.warp(END);
        assertTrue(drop.verifyLeaf(LEAF_A, _acceptedProof()));
        _assertRecord(15, alice, uint64(START));
    }

    function test_receiveEtherCreatesNoClaimAndClaimTransfersNoValue() public {
        _fund(3 ether);
        _assertUnclaimed(15);
        vm.warp(START);
        uint256 claimantBalance = bob.balance;
        _claim(15, bob);
        assertEq(address(drop).balance, 3 ether);
        assertEq(bob.balance, claimantBalance);
        assertEq(drop.totalSupply(), 0);
    }

    function test_claimRejectsEther() public {
        vm.warp(START);
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool success,) = address(drop).call{value: 1 ether}(
            abi.encodeCall(drop.claim, (15, LEAF_A, _acceptedProof()))
        );
        assertFalse(success);
        assertEq(address(drop).balance, 0);
        _assertUnclaimed(15);
    }

    function test_noTokenPauseUpgradeOrOwnershipMutationEntrypoints() public {
        bytes[8] memory calls = [
            abi.encodeWithSignature("transfer(address,uint256)", alice, 1),
            abi.encodeWithSignature("approve(address,uint256)", alice, 1),
            abi.encodeWithSignature("mint(address,uint256)", alice, 1),
            abi.encodeWithSignature("pause()"),
            abi.encodeWithSignature("unpause()"),
            abi.encodeWithSignature("upgradeTo(address)", alice),
            abi.encodeWithSignature("transferOwnership(address)", alice),
            abi.encodeWithSignature("renounceOwnership()")
        ];
        for (uint256 i; i < calls.length; ++i) {
            vm.prank(OWNER);
            (bool success,) = address(drop).call(calls[i]);
            assertFalse(success);
        }
        assertEq(drop.owner(), OWNER);
    }

    function testFuzz_windowMatchesDefinition(uint256 timestamp) public {
        vm.warp(timestamp);
        assertEq(drop.isWindowOpen(), timestamp >= START && timestamp < END);
    }

    function testFuzz_constructorNeverChecksTimestamp(uint256 timestamp) public {
        vm.warp(timestamp);
        TimeLockMerkleDropH15 deployed = new TimeLockMerkleDropH15();
        assertEq(deployed.owner(), OWNER);
        assertEq(deployed.EXPIRES_AT(), END);
    }

    function testFuzz_claimRecordsAnyIndexDuringWindow(
        uint256 index,
        address claimant,
        uint256 timeSeed
    ) public {
        uint256 timestamp = bound(timeSeed, START, END - 1);
        vm.warp(timestamp);
        _claim(index, claimant);
        _assertRecord(index, claimant, uint64(timestamp));
        assertEq(drop.totalSupply(), 0);

        vm.expectRevert(TimeLockMerkleDropH15.AlreadyClaimed.selector);
        drop.claim(index, LEAF_A, _acceptedProof());
    }

    function testFuzz_bitmapClaimsDoNotChangeOtherBits(uint256 index, uint256 other) public {
        vm.assume(index != other);
        vm.warp(START);
        _claim(index, alice);
        _assertUnclaimed(other);
        _assertUnclaimed(index ^ 1);
        _claim(other, bob);
        _assertRecord(index, alice, uint64(START));
        _assertRecord(other, bob, uint64(START));
    }

    function testFuzz_claimBeforeUnlockReverts(uint256 index, uint256 timeSeed) public {
        vm.warp(bound(timeSeed, 0, START - 1));
        vm.expectRevert(TimeLockMerkleDropH15.NotYetUnlocked.selector);
        drop.claim(index, LEAF_A, _acceptedProof());
        _assertUnclaimed(index);
    }

    function testFuzz_claimAtOrAfterExpiryReverts(uint256 index, uint256 timeSeed) public {
        vm.warp(bound(timeSeed, END, type(uint256).max));
        vm.expectRevert(TimeLockMerkleDropH15.DropExpired.selector);
        drop.claim(index, LEAF_A, _acceptedProof());
        _assertUnclaimed(index);
    }

    function testFuzz_anyLeafWithEmptyProofReverts(uint256 index, bytes32 leaf) public {
        vm.warp(START);
        vm.expectRevert(TimeLockMerkleDropH15.InvalidProof.selector);
        drop.claim(index, leaf, _emptyProof());
        _assertUnclaimed(index);
    }

    function test_publicRootAsLeafWithEmptyProofIsRejectedByClaim() public {
        // verifyLeaf keeps the brief's literal MerkleProof.verify semantics...
        assertTrue(production.verifyLeaf(ROOT, _emptyProof()));
        assertTrue(drop.verifyLeaf(_syntheticRoot(), _emptyProof()));
        // ...but claim() refuses the empty proof, so public data alone cannot claim.
        uint256[2] memory times = [START, END - 1];
        for (uint256 t; t < times.length; ++t) {
            vm.warp(times[t]);
            for (uint256 i; i < 30; ++i) {
                vm.prank(alice);
                vm.expectRevert(TimeLockMerkleDropH15.InvalidProof.selector);
                production.claim(i, ROOT, _emptyProof());
                vm.prank(alice);
                vm.expectRevert(TimeLockMerkleDropH15.InvalidProof.selector);
                drop.claim(i, _syntheticRoot(), _emptyProof());
                assertFalse(production.isClaimed(i));
                assertFalse(drop.isClaimed(i));
            }
        }
    }

    function test_everyLeafOfSyntheticTreeClaimsWithItsProof() public {
        vm.warp(START);
        bytes32[4] memory leaves = [LEAF_A, LEAF_B, LEAF_C, LEAF_D];
        bytes32 ab = _pair(LEAF_A, LEAF_B);
        bytes32 cd = _pair(LEAF_C, LEAF_D);
        bytes32[2][4] memory proofs = [[LEAF_B, cd], [LEAF_A, cd], [LEAF_D, ab], [LEAF_C, ab]];
        for (uint256 i; i < 4; ++i) {
            bytes32[] memory proof = new bytes32[](2);
            proof[0] = proofs[i][0];
            proof[1] = proofs[i][1];
            vm.prank(bob);
            drop.claim(i, leaves[i], proof);
            (address claimant, bytes32 leaf, uint64 claimedAt) = drop.claimRecord(i);
            assertEq(claimant, bob);
            assertEq(leaf, leaves[i]);
            assertEq(claimedAt, uint64(START));
        }
        // A wrong sibling fails.
        bytes32[] memory bad = new bytes32[](2);
        bad[0] = LEAF_C;
        bad[1] = cd;
        vm.expectRevert(TimeLockMerkleDropH15.InvalidProof.selector);
        drop.claim(9, LEAF_A, bad);
    }

    /// @dev The instance the claim tests use is the shipped runtime apart from its root.
    function test_syntheticRootInstanceIsProductionRuntimeExceptRoot() public view {
        assertNotEq(address(drop).codehash, address(production).codehash);
        bytes memory restored = _patchRoot(address(drop).code, _syntheticRoot(), ROOT);
        assertEq(keccak256(restored), address(production).codehash);
    }

    /// @dev Proof length is not fixed by the brief: every non-empty depth must be claimable.
    function testFuzz_claimAcceptsGenuineProofOfAnyDepthAndRejectsWrongSibling(
        bytes32 leaf,
        bytes32 siblingSeed,
        uint256 depthSeed,
        uint256 corruptSeed,
        uint256 timeSeed
    ) public {
        bytes32[] memory proof = new bytes32[](bound(depthSeed, 1, 16));
        bytes32 root = leaf;
        for (uint256 i; i < proof.length; ++i) {
            proof[i] = keccak256(abi.encode(siblingSeed, i));
            root = _pair(root, proof[i]);
        }
        vm.etch(address(drop), _patchRoot(address(production).code, ROOT, root));
        uint256 timestamp = bound(timeSeed, START, END - 1);
        vm.warp(timestamp);

        uint256 corrupt = bound(corruptSeed, 0, proof.length - 1);
        proof[corrupt] ^= bytes32(uint256(1));
        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH15.InvalidProof.selector);
        drop.claim(15, leaf, proof);
        _assertUnclaimed(15);

        proof[corrupt] ^= bytes32(uint256(1));
        assertTrue(drop.verifyLeaf(leaf, proof));
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(15, 15, alice, leaf, uint64(timestamp));
        vm.prank(alice);
        drop.claim(15, leaf, proof);
        (address claimant, bytes32 storedLeaf, uint64 claimedAt) = drop.claimRecord(15);
        assertTrue(drop.isClaimed(15));
        assertEq(claimant, alice);
        assertEq(storedLeaf, leaf);
        assertEq(claimedAt, uint64(timestamp));
    }
}
