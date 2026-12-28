// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { TimeLockMerkleDropH03 } from "../src/TimeLockMerkleDropH03.sol";
import { DropTestBase } from "./helpers/DropTestBase.sol";
import { WalletGas } from "./helpers/WalletGas.sol";

/// @dev Does storage work and emits on receipt, so a short gas allowance would show.
contract BusyReceiver {
    mapping(uint256 => uint256) public written;

    event Busy(uint256 amount);

    receive() external payable {
        for (uint256 i; i < 10; ++i) {
            written[i] = msg.value + 1;
        }
        emit Busy(msg.value);
    }
}

/// @dev Returns half of what it is sent, and tries to claim, while the sweep is still running.
contract BouncingReceiver {
    bytes public claimResult;
    bool public claimSucceeded;

    receive() external payable {
        TimeLockMerkleDropH03 drop = TimeLockMerkleDropH03(payable(msg.sender));
        (claimSucceeded, claimResult) = msg.sender
            .call(abi.encodeCall(TimeLockMerkleDropH03.claim, (9, drop.MERKLE_ROOT(), new bytes32[](0))));
        (bool success,) = msg.sender.call{ value: msg.value / 2 }("");
        require(success, "drop refused ETH mid-sweep");
    }
}

/// @dev Installed at the owner's address to sweep more than once inside a single transaction.
contract BatchingOwner {
    function sweepTwice(TimeLockMerkleDropH03 drop, address payable first, address payable second)
        external
        payable
    {
        drop.sweepAfterExpiry(first);
        (bool success,) = address(drop).call{ value: msg.value }("");
        require(success, "refill failed");
        drop.sweepAfterExpiry(second);
    }
}

/// @dev Its creation pushes ETH into `target` without running any of the target's code.
contract ForceEther {
    constructor(address payable target) payable {
        selfdestruct(target);
    }
}

contract StipendSender {
    function send(address payable to) external payable {
        to.transfer(msg.value);
    }
}

contract SweepEdgesTest is DropTestBase, WalletGas {
    function _sweepCall(address to) private pure returns (bytes memory) {
        return abi.encodeCall(TimeLockMerkleDropH03.sweepAfterExpiry, (payable(to)));
    }

    function test_sweepToAnUnusedAddressDoesTheSameAtAWalletsGas() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweepCall(alice));
    }

    function test_sweepToABusyContractDoesTheSameAtAWalletsGas() public {
        BusyReceiver receiver = new BusyReceiver();
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweepCall(address(receiver)));
    }

    function test_sweepOfNothingDoesTheSameAtAWalletsGas() public {
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweepCall(alice));
    }

    /// @notice At any gas limit the sweep moves everything or reverts with nothing moved.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_sweepIsAllOrNothingAtAnyGasLimit(uint256 gasLimit) public {
        BusyReceiver receiver = new BusyReceiver();
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        gasLimit = bound(gasLimit, 0, 400_000);
        vm.prank(OWNER);
        (bool success,) = address(drop).call{ gas: gasLimit }(_sweepCall(address(receiver)));
        assertEq(address(receiver).balance, success ? 1 ether : 0);
        assertEq(address(drop).balance, success ? 0 : 1 ether);
        assertEq(receiver.written(9), success ? 1 ether + 1 : 0);

        // Whichever happened, the guard is released.
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 0);
    }

    function test_etherReturnedMidSweepStaysAndClaimingThereIsExpired() public {
        BouncingReceiver bouncer = new BouncingReceiver();
        vm.deal(address(drop), 2 ether);
        vm.warp(EXPIRY);
        vm.expectEmit(address(drop));
        emit SweptAfterExpiry(address(bouncer), 2 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(bouncer)));
        assertEq(address(drop).balance, 1 ether);
        assertEq(address(bouncer).balance, 1 ether);
        assertFalse(bouncer.claimSucceeded());
        assertEq(bouncer.claimResult(), abi.encodeWithSelector(TimeLockMerkleDropH03.DropExpired.selector));
        _assertUnclaimed(9);

        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(alice.balance, 1 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_guardIsReleasedWithinOneTransaction() public {
        vm.etch(OWNER, address(new BatchingOwner()).code);
        vm.deal(address(drop), 3 ether);
        vm.deal(address(this), 1 ether);
        vm.warp(EXPIRY);
        BatchingOwner(OWNER).sweepTwice{ value: 1 ether }(drop, payable(alice), payable(bob));
        assertEq(alice.balance, 3 ether);
        assertEq(bob.balance, 1 ether);
        assertEq(address(drop).balance, 0);
    }

    function test_forcedEtherChangesNothingAndIsSwept() public {
        vm.deal(address(this), 1 ether);
        new ForceEther{ value: 1 ether }(payable(address(drop)));
        assertEq(address(drop).balance, 1 ether);
        assertEq(drop.totalSupply(), 0);
        _assertUnclaimed(0);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(alice.balance, 1 ether);
    }

    function test_donationFitsTheTransferStipend() public {
        StipendSender sender = new StipendSender();
        vm.deal(address(this), 1 ether);
        sender.send{ value: 1 ether }(payable(address(drop)));
        assertEq(address(drop).balance, 1 ether);
    }

    function test_etherSentWithDataOrToAnyFunctionIsRefused() public {
        bytes[5] memory calls = [
            bytes(hex"00"),
            bytes(hex"deadbeef"),
            _sweepCall(alice),
            abi.encodeCall(TimeLockMerkleDropH03.symbol, ()),
            abi.encodeCall(TimeLockMerkleDropH03.isWindowOpen, ())
        ];
        vm.deal(OWNER, 1 ether);
        vm.warp(EXPIRY);
        for (uint256 i; i < calls.length; ++i) {
            vm.prank(OWNER);
            (bool success,) = address(drop).call{ value: 1 }(calls[i]);
            assertFalse(success);
        }
        assertEq(address(drop).balance, 0);
        assertEq(OWNER.balance, 1 ether);
    }

    /// @notice A stranger learns only that they are not the owner; the owner meets time before recipient.
    function test_sweepRefusesInTheOrderCallerTimeRecipient() public {
        bytes memory unauthorized = abi.encodeWithSelector(TimeLockMerkleDropH03.Unauthorized.selector, bob);
        vm.warp(EXPIRY - 1);
        vm.expectRevert(unauthorized);
        vm.prank(bob);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.expectRevert(TimeLockMerkleDropH03.NotYetExpired.selector);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.warp(EXPIRY);
        vm.expectRevert(unauthorized);
        vm.prank(bob);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.expectRevert(TimeLockMerkleDropH03.InvalidRecipient.selector);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(0)));
    }

    function test_deployerGetsNoSweepRight() public {
        vm.prank(alice);
        TimeLockMerkleDropH03 fresh = new TimeLockMerkleDropH03();
        vm.warp(EXPIRY);
        vm.expectRevert(abi.encodeWithSelector(TimeLockMerkleDropH03.Unauthorized.selector, alice));
        vm.prank(alice);
        fresh.sweepAfterExpiry(payable(alice));
    }

    function test_deploymentRefusesEther() public {
        bytes memory code = type(TimeLockMerkleDropH03).creationCode;
        vm.deal(address(this), 1);
        address withEther;
        address without;
        assembly ("memory-safe") {
            withEther := create(1, add(code, 32), mload(code))
            without := create(0, add(code, 32), mload(code))
        }
        assertEq(withEther, address(0));
        assertGt(without.code.length, 0);
    }
}
