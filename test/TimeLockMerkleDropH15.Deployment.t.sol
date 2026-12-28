// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {DropTestBase} from "./helpers/DropTestBase.sol";
import {TimeLockMerkleDropH15} from "../src/TimeLockMerkleDropH15.sol";

contract DropFactoryProbe {
    function deploy(bytes32 salt) external returns (TimeLockMerkleDropH15) {
        return new TimeLockMerkleDropH15{salt: salt}();
    }

    function attemptSweep(TimeLockMerkleDropH15 drop, address payable to) external {
        drop.sweepAfterExpiry(to);
    }
}

contract TimeLockMerkleDropH15DeploymentTest is DropTestBase {
    function test_create2DeploymentOnSepoliaHasNoArgumentsOrFactoryPrivileges() public {
        vm.chainId(11_155_111);
        vm.warp(END);
        DropFactoryProbe factory = new DropFactoryProbe();
        bytes32 salt = keccak256("local deployment rehearsal");
        bytes32 predicted = keccak256(
            abi.encodePacked(
                bytes1(0xff),
                address(factory),
                salt,
                keccak256(type(TimeLockMerkleDropH15).creationCode)
            )
        );

        TimeLockMerkleDropH15 deployed = factory.deploy(salt);
        assertEq(address(deployed), address(uint160(uint256(predicted))));
        assertEq(deployed.owner(), OWNER);
        assertFalse(deployed.isWindowOpen());
        assertEq(deployed.MERKLE_ROOT(), ROOT);

        vm.expectRevert(TimeLockMerkleDropH15.Unauthorized.selector);
        factory.attemptSweep(deployed, payable(bob));
    }

    /// @dev Mirrors the supplied floor's executable-opcode walk, under the
    ///      application's explicitly requested compiler version (0.8.24).
    function test_runtimeFitsDeploymentLimitsAndHasNoEscapeOpcodes() public view {
        bytes memory code = address(production).code;
        assertGt(code.length, 0);
        assertLe(code.length, 24_576);
        assertLe(type(TimeLockMerkleDropH15).creationCode.length, 49_152);
        bool reachable = true;
        for (uint256 i; i < code.length; ++i) {
            uint8 op = uint8(code[i]);
            if (op == 0x5b) reachable = true;
            if (op >= 0x60 && op <= 0x7f) {
                i += op - 0x5f;
                continue;
            }
            if (reachable) {
                assertTrue(op != 0xf4 && op != 0xf2 && op != 0xff, "forbidden opcode");
            }
            if (op == 0x00 || op == 0x56 || op == 0xf3 || op == 0xfd || op == 0xfe || op == 0xff) {
                reachable = false;
            }
        }
    }
}
