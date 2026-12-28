// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title Hour 15 — Thirty Binary Slots for Twenty-Six Morse Letters
/// @notice A non-token claim recorder for the cee.wtf #simsanta time-lock drop.
/// @dev Leaves are supplied verbatim: the proof does not bind an index or caller.
///      Claims record participation only; they never transfer ETH or mint tokens.
contract TimeLockMerkleDropH15 is ReentrancyGuard {
    uint8 public constant DROP_HOUR = 15;
    uint256 public constant UNLOCK_AT = 1_798_704_000;
    uint256 public constant EXPIRES_AT = 1_798_790_400;
    bytes32 public constant MERKLE_ROOT =
        0x2480f0db2c27316ba2779093adaf1c2b8e693f75b4a95f2af80003274d6525a2;

    // The launch's named owner, independent of the deploying factory or transaction origin.
    address private constant SWEEP_OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct ClaimRecord {
        address claimant;
        uint64 claimedAt;
        bytes32 leaf;
    }

    mapping(uint256 wordIndex => uint256 word) private _claimedBitmap;
    mapping(uint256 index => ClaimRecord record) private _claimRecords;

    error NotYetUnlocked();
    error DropExpired();
    error AlreadyClaimed();
    error InvalidProof();
    error Unauthorized();
    error NotYetExpired();
    error InvalidRecipient();
    error NativeTransferFailed();

    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );
    event SweptAfterExpiry(address indexed to, uint256 amount);

    modifier onlyOwner() {
        if (msg.sender != SWEEP_OWNER) revert Unauthorized();
        _;
    }

    /// @notice Takes no arguments and has no timestamp-dependent deployment checks.
    constructor() {}

    /// @notice Accepts optional native ETH. Sending ETH creates no claim or refund entitlement.
    receive() external payable {}

    function symbol() external pure returns (string memory) {
        return "TLMD15";
    }

    function totalSupply() external pure returns (uint256) {
        return 0;
    }

    /// @notice The fixed owner can only sweep native ETH after expiry.
    function owner() external pure returns (address) {
        return SWEEP_OWNER;
    }

    function isWindowOpen() external view returns (bool) {
        return block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT;
    }

    function isClaimed(uint256 index) public view returns (bool) {
        return (_claimedBitmap[index >> 8] & (uint256(1) << (index & 255))) != 0;
    }

    /// @notice Unclaimed indices return the default empty record; use isClaimed for status.
    function claimRecord(uint256 index)
        external
        view
        returns (address claimant, bytes32 leaf, uint64 claimedAt)
    {
        ClaimRecord storage record = _claimRecords[index];
        return (record.claimant, record.leaf, record.claimedAt);
    }

    /// @notice Verifies a raw leaf using OpenZeppelin sorted-pair Merkle proofs at any time.
    /// @dev An empty proof is valid exactly when leaf equals MERKLE_ROOT.
    function verifyLeaf(bytes32 leaf, bytes32[] calldata proof) external pure returns (bool) {
        return MerkleProof.verify(proof, MERKLE_ROOT, leaf);
    }

    /// @notice Records the caller once per index during [UNLOCK_AT, EXPIRES_AT).
    /// @dev Checks are intentionally ordered: start, expiry, duplicate index, proof.
    ///      An empty proof is always rejected here: with no siblings, MerkleProof.verify
    ///      only accepts the public MERKLE_ROOT itself, which proves membership of nothing.
    ///      A valid leaf can be reused at different indices; indices have no upper bound.
    function claim(uint256 index, bytes32 leaf, bytes32[] calldata proof) external {
        if (block.timestamp < UNLOCK_AT) revert NotYetUnlocked();
        if (block.timestamp >= EXPIRES_AT) revert DropExpired();
        if (isClaimed(index)) revert AlreadyClaimed();
        if (proof.length == 0 || !MerkleProof.verify(proof, MERKLE_ROOT, leaf)) {
            revert InvalidProof();
        }

        _claimedBitmap[index >> 8] |= uint256(1) << (index & 255);
        // The expiry check bounds this cast to values below EXPIRES_AT (< 2**64).
        uint64 claimedAt = uint64(block.timestamp);
        _claimRecords[index] = ClaimRecord(msg.sender, claimedAt, leaf);

        emit DropClaimed(DROP_HOUR, index, msg.sender, leaf, claimedAt);
    }

    /// @notice Sends all optional ETH to a nonzero recipient, only at or after expiry.
    /// @dev Ownership is fixed. Failed sends revert atomically and can be retried.
    ///      An empty balance emits a zero-amount event without calling the recipient.
    function sweepAfterExpiry(address payable to) external nonReentrant onlyOwner {
        if (block.timestamp < EXPIRES_AT) revert NotYetExpired();
        if (to == address(0) || to == address(this)) revert InvalidRecipient();

        uint256 amount = address(this).balance;
        emit SweptAfterExpiry(to, amount);

        if (amount != 0) {
            (bool success,) = to.call{value: amount}("");
            if (!success) revert NativeTransferFailed();
        }
    }
}
