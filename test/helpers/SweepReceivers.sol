// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH15} from "../../src/TimeLockMerkleDropH15.sol";

contract RejectingReceiver {
    receive() external payable {
        revert("receiver refuses ETH");
    }
}

contract StorageWritingReceiver {
    uint256 public received;
    uint256 public calls;

    receive() external payable {
        received += msg.value;
        ++calls;
    }
}

/// @dev Installed only in a local test at the fixed owner's address. This permits
///      an authorized nested call, so the test exercises the guard, not onlyOwner.
contract ReenteringOwnerReceiver {
    TimeLockMerkleDropH15 private immutable _drop;
    bool public nestedCallSucceeded;
    bytes4 public nestedError;
    uint256 public callbacks;

    constructor(TimeLockMerkleDropH15 drop_) {
        _drop = drop_;
    }

    receive() external payable {
        ++callbacks;
        (bool success, bytes memory result) =
            address(_drop).call(abi.encodeCall(_drop.sweepAfterExpiry, (payable(address(this)))));
        nestedCallSucceeded = success;
        if (result.length >= 4) nestedError = bytes4(result);
    }
}
