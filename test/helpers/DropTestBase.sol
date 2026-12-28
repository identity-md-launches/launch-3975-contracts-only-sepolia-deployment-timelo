// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { TimeLockMerkleDropH03 } from "../../src/TimeLockMerkleDropH03.sol";

abstract contract DropTestBase is Test {
    uint256 internal constant UNLOCK = 1_798_660_800;
    uint256 internal constant EXPIRY = 1_798_747_200;
    bytes32 internal constant ROOT = 0x9c378e0f6ea13323832f25efa09a44f24ff102f248d421af6697ce35d272e8f1;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH03 internal drop;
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
        vm.warp(UNLOCK - 1000);
        drop = new TimeLockMerkleDropH03();
        alice = makeAddr("test alice");
        bob = makeAddr("test bob");
    }

    function _emptyProof() internal pure returns (bytes32[] memory) {
        return new bytes32[](0);
    }

    // This is the documented root/empty-proof case accepted by the exact requested verifier.
    // It is not a fabricated member of the organizer's undisclosed leaf dataset.
    function _claimAs(address claimant, uint256 index) internal {
        vm.prank(claimant);
        drop.claim(index, ROOT, _emptyProof());
    }

    function _assertRecord(uint256 index, address expectedClaimant, bytes32 expectedLeaf, uint64 expectedTime)
        internal
        view
    {
        (address claimant, bytes32 leaf, uint64 claimedAt) = drop.claimRecord(index);
        assertEq(claimant, expectedClaimant, "record claimant");
        assertEq(leaf, expectedLeaf, "record leaf");
        assertEq(claimedAt, expectedTime, "record timestamp");
    }

    function _assertUnclaimed(uint256 index) internal view {
        assertFalse(drop.isClaimed(index));
        _assertRecord(index, address(0), bytes32(0), 0);
    }
}

contract DeploymentFactory {
    function deploy(bytes32 salt) external returns (TimeLockMerkleDropH03) {
        return new TimeLockMerkleDropH03{ salt: salt }();
    }
}
