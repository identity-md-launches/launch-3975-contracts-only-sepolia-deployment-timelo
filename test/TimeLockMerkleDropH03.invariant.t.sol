// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { StdInvariant } from "forge-std/StdInvariant.sol";
import { TimeLockMerkleDropH03 } from "../src/TimeLockMerkleDropH03.sol";
import { DropTestBase } from "./helpers/DropTestBase.sol";
import { SyntheticTree } from "./helpers/SyntheticTree.sol";

contract DropHandler is Test, SyntheticTree {
    TimeLockMerkleDropH03 private immutable _drop;
    address private immutable _owner;
    address payable public immutable recipient;
    uint256 private immutable _expiry;
    uint256 private immutable _unlock;

    mapping(uint256 => bool) public expectedClaimed;
    mapping(uint256 => address) public expectedClaimant;
    mapping(uint256 => uint64) public expectedTimestamp;
    uint256[] public indices;
    uint256 public deposited;
    uint256 public swept;

    constructor(TimeLockMerkleDropH03 drop_, address payable recipient_) {
        _drop = drop_;
        _owner = drop_.owner();
        _expiry = drop_.EXPIRES_AT();
        _unlock = drop_.UNLOCK_AT();
        recipient = recipient_;
    }

    function advanceTime(uint32 delta) external {
        uint256 next = block.timestamp + bound(uint256(delta), 0, 3600);
        vm.warp(next > _expiry + 1 days ? _expiry + 1 days : next);
    }

    function recordClaim(uint256 index, address caller) external {
        // A small universe creates duplicates and dense bitmap words in random sequences.
        index %= 1024;
        if (caller == address(0)) caller = address(this);
        if (block.timestamp < _unlock) {
            vm.expectRevert(TimeLockMerkleDropH03.NotYetUnlocked.selector);
        } else if (block.timestamp >= _expiry) {
            vm.expectRevert(TimeLockMerkleDropH03.DropExpired.selector);
        } else if (expectedClaimed[index]) {
            vm.expectRevert(TimeLockMerkleDropH03.AlreadyClaimed.selector);
        } else {
            expectedClaimed[index] = true;
            expectedClaimant[index] = caller;
            expectedTimestamp[index] = uint64(block.timestamp);
            indices.push(index);
        }
        vm.prank(caller);
        _drop.claim(index, _leafFor(index), _proofFor(index));
    }

    function donate(uint96 amount) external {
        amount = uint96(bound(uint256(amount), 0, 10 ether));
        vm.deal(address(this), amount);
        (bool success,) = address(_drop).call{ value: amount }("");
        assertTrue(success);
        deposited += amount;
    }

    function sweep() external {
        vm.prank(_owner);
        if (block.timestamp < _expiry) {
            vm.expectRevert(TimeLockMerkleDropH03.NotYetExpired.selector);
        } else {
            swept += address(_drop).balance;
        }
        _drop.sweepAfterExpiry(recipient);
    }

    function claimCount() external view returns (uint256) {
        return indices.length;
    }
}

contract TimeLockMerkleDropH03InvariantTest is StdInvariant, DropTestBase {
    DropHandler private handler;

    function setUp() public override {
        super.setUp();
        // Start near expiry so random sequences exercise both successful claims and sweeps.
        vm.warp(EXPIRY - 6 hours);
        handler = new DropHandler(drop, payable(bob));
        bytes4[] memory selectors = new bytes4[](4);
        selectors[0] = DropHandler.advanceTime.selector;
        selectors[1] = DropHandler.recordClaim.selector;
        selectors[2] = DropHandler.donate.selector;
        selectors[3] = DropHandler.sweep.selector;
        targetSelector(FuzzSelector({ addr: address(handler), selectors: selectors }));
        targetContract(address(handler));
    }

    function invariant_nativeBalanceIsExactlyDonationsMinusSweeps() public view {
        assertEq(address(drop).balance, handler.deposited() - handler.swept());
        assertEq(bob.balance, handler.swept());
    }

    function invariant_claimsArePermanentAndRetainOriginalRecord() public view {
        uint256 count = handler.claimCount();
        for (uint256 i; i < count; ++i) {
            uint256 index = handler.indices(i);
            assertTrue(drop.isClaimed(index));
            _assertRecord(
                index, handler.expectedClaimant(index), _leafFor(index), handler.expectedTimestamp(index)
            );
            assertGe(handler.expectedTimestamp(index), UNLOCK);
            assertLt(handler.expectedTimestamp(index), EXPIRY);
            assertEq(drop.isClaimed(index ^ 1), handler.expectedClaimed(index ^ 1));
        }
    }

    function invariant_policyAndSupplyRemainFixed() public view {
        assertEq(drop.owner(), OWNER);
        assertEq(drop.totalSupply(), 0);
        assertEq(drop.DROP_HOUR(), 3);
        assertEq(drop.MERKLE_ROOT(), _treeRoot());
        assertEq(shipped.MERKLE_ROOT(), ROOT);
        assertEq(drop.UNLOCK_AT(), UNLOCK);
        assertEq(drop.EXPIRES_AT(), EXPIRY);
        assertEq(drop.isWindowOpen(), block.timestamp >= UNLOCK && block.timestamp < EXPIRY);
    }
}
