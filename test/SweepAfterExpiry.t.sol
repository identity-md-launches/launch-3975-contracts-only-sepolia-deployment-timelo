// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { TimeLockMerkleDropH03 } from "../src/TimeLockMerkleDropH03.sol";
import { DropTestBase } from "./helpers/DropTestBase.sol";

contract RejectingReceiver {
    receive() external payable {
        revert("test receiver refuses ETH");
    }
}

contract RecordingReceiver {
    uint256 public received;
    uint256 public calls;

    receive() external payable {
        received += msg.value;
        ++calls;
    }
}

/// @dev Test-only code installed at the fixed owner so reentry really passes authorization.
contract ReenteringOwner {
    TimeLockMerkleDropH03 private immutable _drop;
    bool private immutable _bubbleFailure;
    bool public attempted;
    bool public nestedSuccess;
    bytes public nestedResult;

    constructor(TimeLockMerkleDropH03 drop_, bool bubbleFailure_) {
        _drop = drop_;
        _bubbleFailure = bubbleFailure_;
    }

    receive() external payable {
        attempted = true;
        (bool success, bytes memory result) = address(_drop)
            .call(abi.encodeCall(TimeLockMerkleDropH03.sweepAfterExpiry, (payable(address(this)))));
        nestedSuccess = success;
        nestedResult = result;
        if (_bubbleFailure && !success) revert("nested call refused");
    }
}

contract SweepAfterExpiryTest is DropTestBase {
    function test_optionalNativeFundingAcceptedBeforeDuringAndAfterWindow() public {
        vm.deal(alice, 3 ether);
        uint256[3] memory timestamps = [UNLOCK - 1, UNLOCK, EXPIRY];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            vm.prank(alice);
            (bool success,) = address(drop).call{ value: 1 ether }("");
            assertTrue(success);
        }
        assertEq(address(drop).balance, 3 ether);
        assertEq(drop.totalSupply(), 0);
        _assertUnclaimed(0);
    }

    function test_ownerCannotSweepAtExpiryMinusOne() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY - 1);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH03.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 1 ether);
        assertEq(alice.balance, 0);
    }

    function testFuzz_ownerCannotSweepBeforeExpiry(uint256 timestamp, uint96 amount) public {
        vm.deal(address(drop), amount);
        vm.warp(bound(timestamp, 0, EXPIRY - 1));
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH03.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, amount);
    }

    function test_ownerSweepsFullBalanceExactlyAtExpiry() public {
        vm.deal(address(drop), 2 ether);
        vm.deal(alice, 3 ether);
        vm.warp(EXPIRY);
        vm.expectEmit(true, false, false, true, address(drop));
        emit SweptAfterExpiry(alice, 2 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 0);
        assertEq(alice.balance, 5 ether);
    }

    function testFuzz_ownerSweepsAfterExpiry(uint256 timestamp, uint96 amount) public {
        vm.deal(address(drop), amount);
        vm.warp(bound(timestamp, EXPIRY, type(uint256).max));
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 0);
        assertEq(alice.balance, amount);
    }

    function testFuzz_nonOwnerCannotSweep(address caller, uint256 timestamp) public {
        vm.assume(caller != OWNER);
        vm.deal(address(drop), 1 ether);
        vm.warp(timestamp);
        vm.prank(caller);
        vm.expectRevert(abi.encodeWithSelector(TimeLockMerkleDropH03.Unauthorized.selector, caller));
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 1 ether);
        assertEq(bob.balance, 0);
    }

    function test_ownerTransactionOriginDoesNotAuthorizeAnotherSender() public {
        vm.warp(EXPIRY);
        vm.prank(alice, OWNER);
        vm.expectRevert(abi.encodeWithSelector(TimeLockMerkleDropH03.Unauthorized.selector, alice));
        drop.sweepAfterExpiry(payable(alice));
    }

    function test_invalidRecipientsAreRejectedWithoutLosingFunds() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.startPrank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH03.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.expectRevert(TimeLockMerkleDropH03.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(drop)));
        vm.stopPrank();
        assertEq(address(drop).balance, 1 ether);
    }

    function test_revertingReceiverPreservesBalanceAndOwnerCanRetry() public {
        RejectingReceiver rejecting = new RejectingReceiver();
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH03.SweepFailed.selector);
        drop.sweepAfterExpiry(payable(address(rejecting)));
        assertEq(address(drop).balance, 1 ether);
        assertEq(address(rejecting).balance, 0);

        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(alice.balance, 1 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_contractReceiverHasEnoughGasForStorageWrites() public {
        RecordingReceiver receiver = new RecordingReceiver();
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.received(), 1 ether);
        assertEq(receiver.calls(), 1);
    }

    function test_zeroBalanceSweepAndLaterDonationCanBeSwept() public {
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(alice.balance, 0);

        vm.deal(bob, 1 ether);
        vm.prank(bob);
        (bool success,) = address(drop).call{ value: 1 ether }("");
        assertTrue(success);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(alice.balance, 1 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_authorizedReentryHitsReentrancyGuard() public {
        ReenteringOwner implementation = new ReenteringOwner(drop, false);
        vm.etch(OWNER, address(implementation).code);
        vm.deal(OWNER, 0);
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(OWNER));

        ReenteringOwner receiver = ReenteringOwner(payable(OWNER));
        assertTrue(receiver.attempted());
        assertFalse(receiver.nestedSuccess());
        assertEq(
            receiver.nestedResult(),
            abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        assertEq(OWNER.balance, 1 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_bubbledReentryRevertsEntireSweepAndGuardRecovers() public {
        ReenteringOwner implementation = new ReenteringOwner(drop, true);
        vm.etch(OWNER, address(implementation).code);
        vm.deal(OWNER, 0);
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH03.SweepFailed.selector);
        drop.sweepAfterExpiry(payable(OWNER));
        assertEq(address(drop).balance, 1 ether);
        assertEq(OWNER.balance, 0);

        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 0);
        assertEq(alice.balance, 1 ether);
    }

    function test_sweepPreservesHistoricalClaims() public {
        vm.warp(UNLOCK);
        _claimAs(alice, 3);
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertTrue(drop.isClaimed(3));
        _assertRecord(3, alice, _leafFor(3), uint64(UNLOCK));
        assertEq(drop.totalSupply(), 0);
        assertFalse(drop.isWindowOpen());
    }
}
