// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { TimeLockMerkleDropH03 } from "../src/TimeLockMerkleDropH03.sol";
import { DropTestBase, DeploymentFactory } from "./helpers/DropTestBase.sol";

contract TimeLockMerkleDropH03Test is DropTestBase {
    function test_metadataAndExactConstants() public view {
        assertEq(drop.symbol(), "TLMD03");
        assertEq(drop.totalSupply(), 0);
        assertEq(drop.DROP_HOUR(), 3);
        assertEq(drop.UNLOCK_AT(), UNLOCK);
        assertEq(drop.EXPIRES_AT(), EXPIRY);
        assertEq(drop.EXPIRES_AT() - drop.UNLOCK_AT(), 86_400);
        assertEq(shipped.MERKLE_ROOT(), ROOT);
        assertEq(shipped.symbol(), "TLMD03");
        assertEq(shipped.owner(), OWNER);
        assertEq(drop.owner(), OWNER);
        _assertUnclaimed(0);
        _assertUnclaimed(type(uint256).max);
    }

    function test_constructorNeverDependsOnTimestampOrFactory() public {
        DeploymentFactory factory = new DeploymentFactory();
        uint256[7] memory timestamps =
            [uint256(0), UNLOCK - 1, UNLOCK, EXPIRY - 1, EXPIRY, EXPIRY + 1, type(uint256).max];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            vm.prank(alice, bob);
            TimeLockMerkleDropH03 deployed = factory.deploy(bytes32(i));
            assertGt(address(deployed).code.length, 0);
            assertEq(deployed.owner(), OWNER);
            assertFalse(deployed.isClaimed(0));
        }
    }

    function testFuzz_constructorAtAnyTimestamp(uint256 timestamp, bytes32 salt) public {
        vm.warp(timestamp);
        DeploymentFactory factory = new DeploymentFactory();
        TimeLockMerkleDropH03 deployed = factory.deploy(salt);
        assertEq(deployed.owner(), OWNER);
        assertEq(deployed.MERKLE_ROOT(), ROOT);
        assertEq(deployed.isWindowOpen(), timestamp >= UNLOCK && timestamp < EXPIRY);
    }

    function test_windowBoundaries() public {
        vm.warp(UNLOCK - 1);
        assertFalse(drop.isWindowOpen());
        vm.warp(UNLOCK);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY - 1);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY);
        assertFalse(drop.isWindowOpen());
    }

    function testFuzz_windowMatchesHalfOpenInterval(uint256 timestamp) public {
        vm.warp(timestamp);
        assertEq(drop.isWindowOpen(), timestamp >= UNLOCK && timestamp < EXPIRY);
    }

    function test_claimRevertsAtUnlockMinusOne() public {
        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH03.NotYetUnlocked.selector);
        _claimAs(alice, 3);
        _assertUnclaimed(3);
    }

    function test_claimSucceedsAtUnlockAndEmitsExactEvent() public {
        vm.warp(UNLOCK);
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(3, 255, alice, _leafFor(255), uint64(UNLOCK));
        _claimAs(alice, 255);
        assertTrue(drop.isClaimed(255));
        _assertRecord(255, alice, _leafFor(255), uint64(UNLOCK));
    }

    function test_claimSucceedsAtExpiryMinusOne() public {
        vm.warp(EXPIRY - 1);
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(3, 256, bob, _leafFor(256), uint64(EXPIRY - 1));
        _claimAs(bob, 256);
        assertTrue(drop.isClaimed(256));
        _assertRecord(256, bob, _leafFor(256), uint64(EXPIRY - 1));
    }

    function test_claimRevertsAtExpiry() public {
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH03.DropExpired.selector);
        _claimAs(alice, 3);
        _assertUnclaimed(3);
    }

    function testFuzz_validClaimAnywhereInWindow(uint256 index, uint256 timestamp, address claimant) public {
        vm.assume(claimant != address(0));
        timestamp = bound(timestamp, UNLOCK, EXPIRY - 1);
        vm.warp(timestamp);
        _claimAs(claimant, index);
        assertTrue(drop.isClaimed(index));
        _assertRecord(index, claimant, _leafFor(index), uint64(timestamp));
        assertEq(drop.totalSupply(), 0);
        _assertUnclaimed(index ^ 1);
    }

    function testFuzz_claimBeforeUnlock(uint256 timestamp, uint256 index) public {
        vm.warp(bound(timestamp, 0, UNLOCK - 1));
        vm.expectRevert(TimeLockMerkleDropH03.NotYetUnlocked.selector);
        _claimAs(alice, index);
        _assertUnclaimed(index);
    }

    function testFuzz_claimAfterExpiry(uint256 timestamp, uint256 index) public {
        vm.warp(bound(timestamp, EXPIRY, type(uint256).max));
        vm.expectRevert(TimeLockMerkleDropH03.DropExpired.selector);
        _claimAs(alice, index);
        _assertUnclaimed(index);
    }

    function test_duplicateRejectedEvenFromAnotherCaller() public {
        vm.warp(UNLOCK);
        _claimAs(alice, 7);
        vm.warp(UNLOCK + 10);
        vm.expectRevert(TimeLockMerkleDropH03.AlreadyClaimed.selector);
        _claimAs(bob, 7);
        _assertRecord(7, alice, _leafFor(7), uint64(UNLOCK));
    }

    function test_errorPrecedenceTimeThenDuplicateThenProof() public {
        vm.warp(UNLOCK);
        _claimAs(alice, 7);
        vm.expectRevert(TimeLockMerkleDropH03.AlreadyClaimed.selector);
        drop.claim(7, bytes32(0), _emptyProof());

        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH03.NotYetUnlocked.selector);
        drop.claim(7, bytes32(0), _emptyProof());

        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH03.DropExpired.selector);
        drop.claim(7, bytes32(0), _emptyProof());
        _assertRecord(7, alice, _leafFor(7), uint64(UNLOCK));
    }

    function test_invalidProofLeavesNoRecordBitmapOrEvent() public {
        vm.warp(UNLOCK);
        vm.recordLogs();
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(7, bytes32(0), _emptyProof());
        assertEq(vm.getRecordedLogs().length, 0);
        _assertUnclaimed(7);
        _claimAs(alice, 7);
        assertTrue(drop.isClaimed(7));
    }

    function test_nonemptyInvalidProofIsRejected() public {
        vm.warp(UNLOCK);
        bytes32[] memory proof = _proofFor(1);
        proof[0] = keccak256("explicitly synthetic invalid proof sibling");
        assertFalse(drop.verifyLeaf(_leafFor(1), proof));
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(1, _leafFor(1), proof);
        _assertUnclaimed(1);

        // A genuine leaf paired with another leaf's proof is rejected too.
        assertFalse(drop.verifyLeaf(_leafFor(1), _proofFor(2)));
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(1, _leafFor(1), _proofFor(2));
        _assertUnclaimed(1);
    }

    function testFuzz_emptyProofIsRejectedForEveryLeaf(bytes32 leaf, uint256 index) public {
        vm.warp(UNLOCK);
        // verifyLeaf keeps the bare library semantics: with no proof it only accepts the root itself.
        assertEq(drop.verifyLeaf(leaf, _emptyProof()), leaf == _treeRoot());
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(index, leaf, _emptyProof());
        _assertUnclaimed(index);

        // The root itself, the one value an empty proof verifies, is refused by claim().
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(index, _treeRoot(), _emptyProof());
        _assertUnclaimed(index);
    }

    function testFuzz_wrongProofRejected(bytes32 leaf, bytes32 sibling, uint256 index) public {
        vm.assume(
            leaf != _treeLeaf(0) && leaf != _treeLeaf(1) && leaf != _treeLeaf(2) && leaf != _treeLeaf(3)
        );
        vm.assume(leaf != _treeNode(0) && leaf != _treeNode(1));
        vm.warp(UNLOCK);
        bytes32[] memory proof = _proofFor(index);
        assertFalse(drop.verifyLeaf(leaf, proof));
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(index, leaf, proof);

        proof = new bytes32[](1);
        proof[0] = sibling;
        vm.assume(!drop.verifyLeaf(leaf, proof));
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(index, leaf, proof);
        _assertUnclaimed(index);
    }

    function test_everySyntheticLeafVerifiesAndClaims() public {
        vm.warp(UNLOCK);
        for (uint256 i; i < 4; ++i) {
            assertTrue(drop.verifyLeaf(_treeLeaf(i), _proofFor(i)));
            _claimAs(alice, i);
            _assertRecord(i, alice, _treeLeaf(i), uint64(UNLOCK));
        }
    }

    function test_verificationDoesNotDependOnTimeOrClaimStatus() public {
        assertTrue(drop.verifyLeaf(_leafFor(3), _proofFor(3)));
        vm.warp(UNLOCK);
        _claimAs(alice, 3);
        assertTrue(drop.verifyLeaf(_leafFor(3), _proofFor(3)));
        vm.warp(EXPIRY);
        assertTrue(drop.verifyLeaf(_leafFor(3), _proofFor(3)));
        assertFalse(drop.verifyLeaf(bytes32(0), _proofFor(3)));
        _assertRecord(3, alice, _leafFor(3), uint64(UNLOCK));
    }

    function test_bitmapWordBoundariesAndMaximumIndex() public {
        vm.warp(UNLOCK);
        uint256[9] memory indices = [uint256(0), 1, 254, 255, 256, 257, 511, 512, type(uint256).max];
        for (uint256 i; i < indices.length; ++i) {
            _assertUnclaimed(indices[i]);
            _claimAs(alice, indices[i]);
        }
        for (uint256 i; i < indices.length; ++i) {
            assertTrue(drop.isClaimed(indices[i]));
            _assertRecord(indices[i], alice, _leafFor(indices[i]), uint64(UNLOCK));
        }
        _assertUnclaimed(253);
        _assertUnclaimed(258);
        _assertUnclaimed(510);
        _assertUnclaimed(513);
        _assertUnclaimed(type(uint256).max - 1);
    }

    function test_all256BitsCanBeClaimedIndependently() public {
        vm.warp(UNLOCK);
        for (uint256 i; i < 256; ++i) {
            _assertUnclaimed(i);
            _claimAs(alice, i);
        }
        for (uint256 i; i < 256; ++i) {
            assertTrue(drop.isClaimed(i));
        }
        _assertUnclaimed(256);
    }

    function testFuzz_bitmapDoesNotClobberOtherBits(uint256 index, uint8 bit) public {
        vm.warp(UNLOCK);
        uint256 other = (index & ~uint256(255)) | uint256(bit);
        vm.assume(other != index);
        _claimAs(alice, index);
        _assertUnclaimed(other);
        _claimAs(bob, other);
        assertTrue(drop.isClaimed(index));
        assertTrue(drop.isClaimed(other));
        _assertRecord(index, alice, _leafFor(index), uint64(UNLOCK));
        _assertRecord(other, bob, _leafFor(other), uint64(UNLOCK));
    }

    /// @dev Documents the specified interface: the leaf is verified as supplied and is bound to neither
    ///      the caller nor the index (see README "Claim semantics"). Entitlement is checked off chain.
    function test_suppliedLeafIsNotBoundToCallerOrIndex() public {
        vm.warp(UNLOCK);
        vm.prank(alice);
        drop.claim(3, _treeLeaf(0), _proofFor(0));
        vm.prank(bob);
        drop.claim(1000, _treeLeaf(0), _proofFor(0));
        _assertRecord(3, alice, _treeLeaf(0), uint64(UNLOCK));
        _assertRecord(1000, bob, _treeLeaf(0), uint64(UNLOCK));
    }

    function test_claimHasNoPaymentOrTokenEffect() public {
        vm.deal(address(drop), 2 ether);
        vm.deal(alice, 1 ether);
        vm.warp(UNLOCK);
        _claimAs(alice, 3);
        assertEq(address(drop).balance, 2 ether);
        assertEq(alice.balance, 1 ether);
        assertEq(drop.totalSupply(), 0);

        vm.prank(alice);
        (bool success,) = address(drop).call{ value: 1 wei }(
            abi.encodeCall(TimeLockMerkleDropH03.claim, (4, _leafFor(4), _proofFor(4)))
        );
        assertFalse(success, "claim must be nonpayable");
        _assertUnclaimed(4);
    }

    function test_noTokenPauseUpgradeOrOwnershipMutators() public {
        bytes[7] memory calls = [
            abi.encodeWithSignature("transfer(address,uint256)", alice, 1),
            abi.encodeWithSignature("approve(address,uint256)", alice, 1),
            abi.encodeWithSignature("mint(address,uint256)", alice, 1),
            abi.encodeWithSignature("pause()"),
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
}
