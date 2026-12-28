// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { TimeLockMerkleDropH03 } from "../src/TimeLockMerkleDropH03.sol";
import { SyntheticTreeBase } from "./helpers/SyntheticTreeBase.sol";
import { WalletGas } from "./helpers/WalletGas.sol";

/// @notice Claims through real multi-level Merkle proofs. See SyntheticTreeBase for how the root is set.
contract MerkleProofClaimsTest is SyntheticTreeBase, WalletGas {
    function _tree(uint256 size, bytes32 salt) private pure returns (bytes32[] memory leaves) {
        leaves = new bytes32[](size);
        for (uint256 i; i < size; ++i) {
            leaves[i] = _leafFor(i, address(uint160(uint256(keccak256(abi.encode(salt, i))))));
        }
    }

    function _expectInvalid(uint256 index, bytes32 leaf, bytes32[] memory proof) private {
        assertFalse(drop.verifyLeaf(leaf, proof), "verifyLeaf accepted a bad proof");
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        vm.prank(alice);
        drop.claim(index, leaf, proof);
        _assertUnclaimed(index);
    }

    /// forge-config: default.fuzz.runs = 256
    function testFuzz_everyLeafOfAnyTreeCanBeClaimedOnce(uint256 size, bytes32 salt, uint256 at) public {
        size = bound(size, 2, 33);
        at = bound(at, UNLOCK, EXPIRY - 1);
        bytes32[] memory leaves = _tree(size, salt);
        _installRoot(_rootOf(leaves));
        vm.warp(at);
        for (uint256 i; i < size; ++i) {
            address claimant = address(uint160(0x10000 + i));
            bytes32[] memory proof = _proofOf(leaves, i);
            assertGt(proof.length, 0);
            assertTrue(drop.verifyLeaf(leaves[i], proof));

            vm.expectEmit(address(drop));
            emit DropClaimed(3, i, claimant, leaves[i], uint64(at));
            vm.prank(claimant);
            drop.claim(i, leaves[i], proof);

            vm.expectRevert(TimeLockMerkleDropH03.AlreadyClaimed.selector);
            vm.prank(claimant);
            drop.claim(i, leaves[i], proof);
        }
        // Each record keeps its own leaf, not the last one written.
        for (uint256 i; i < size; ++i) {
            assertTrue(drop.isClaimed(i));
            _assertRecord(i, address(uint160(0x10000 + i)), leaves[i], uint64(at));
        }
        _assertUnclaimed(size);
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_anyTamperedProofIsRejected(uint256 size, uint256 position, uint256 element, uint8 bit)
        public
    {
        size = bound(size, 2, 33);
        position = bound(position, 0, size - 1);
        bytes32[] memory leaves = _tree(size, bytes32(size));
        _installRoot(_rootOf(leaves));
        vm.warp(UNLOCK);
        bytes32 leaf = leaves[position];
        bytes32[] memory proof = _proofOf(leaves, position);
        element = bound(element, 0, proof.length - 1);
        bytes32 flip = bytes32(uint256(1) << bit);

        _expectInvalid(position, leaf ^ flip, proof);
        proof[element] ^= flip;
        _expectInvalid(position, leaf, proof);
        proof[element] ^= flip;
        _expectInvalid(position, leaf, _resized(proof, proof.length - 1));
        _expectInvalid(position, leaf, _resized(proof, proof.length + 1));
        _expectInvalid(position, leaf, _resized(proof, 0));
        // verifyLeaf is the bare library call and accepts the root itself; claim must not.
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        vm.prank(alice);
        drop.claim(position, _rootOf(leaves), new bytes32[](0));
        _assertUnclaimed(position);

        // The untouched proof still works, so each rejection above was for the change made to it.
        vm.prank(alice);
        drop.claim(position, leaf, proof);
        _assertRecord(position, alice, leaf, uint64(UNLOCK));
    }

    function test_siblingOrderAndAnotherLeafsProofMatter() public {
        bytes32[] memory leaves = _tree(8, "order");
        _installRoot(_rootOf(leaves));
        vm.warp(UNLOCK);
        bytes32[] memory proof = _proofOf(leaves, 5);
        assertEq(proof.length, 3);
        (proof[0], proof[2]) = (proof[2], proof[0]);
        _expectInvalid(5, leaves[5], proof);
        _expectInvalid(5, leaves[5], _proofOf(leaves, 4));
        _expectInvalid(5, bytes32(0), _proofOf(leaves, 5));
        _expectInvalid(5, leaves[5], new bytes32[](300));
    }

    function test_validNonemptyProofStillObeysTheWindow() public {
        bytes32[] memory leaves = _tree(4, "window");
        _installRoot(_rootOf(leaves));
        bytes32[] memory proof = _proofOf(leaves, 2);

        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH03.NotYetUnlocked.selector);
        drop.claim(2, leaves[2], proof);
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH03.DropExpired.selector);
        drop.claim(2, leaves[2], proof);
        _assertUnclaimed(2);

        vm.warp(EXPIRY - 1);
        vm.prank(bob);
        drop.claim(2, leaves[2], proof);
        _assertRecord(2, bob, leaves[2], uint64(EXPIRY - 1));
    }

    function test_proofsForAnotherTreeFailAgainstTheShippedRoot() public {
        _installRoot(ROOT);
        assertEq(address(drop).code, address(shipped).code);
        bytes32[] memory leaves = _tree(8, "foreign");
        vm.warp(UNLOCK);
        for (uint256 i; i < leaves.length; ++i) {
            _expectInvalid(i, leaves[i], _proofOf(leaves, i));
        }
    }

    function test_calldataWithAProofShorterThanItsLengthIsRejected() public {
        vm.warp(UNLOCK);
        // Declares a one-element proof and leaves the element out.
        bytes memory data =
            abi.encodePacked(TimeLockMerkleDropH03.claim.selector, uint256(1), ROOT, uint256(96), uint256(1));
        (bool success,) = address(drop).call(data);
        assertFalse(success);
        _assertUnclaimed(1);
    }

    /// @dev "Packed bitmap": indices in one 256-wide group share a slot and the next group does not.
    ///      Reads which slots are written, not where the contract keeps them.
    function test_claimsShareOneBitmapSlotPer256Indices() public {
        vm.warp(UNLOCK);
        bytes32[] memory first = _slotsWrittenBy(0);
        bytes32[] memory sameWord = _slotsWrittenBy(255);
        bytes32[] memory nextWord = _slotsWrittenBy(256);
        assertEq(first.length, 3, "one bitmap word and a two-slot record");
        assertEq(_common(first, sameWord), 1);
        assertEq(_common(first, nextWord), 0);
        assertEq(_common(sameWord, nextWord), 0);
    }

    function test_claimDoesTheSameAtAWalletsGas() public {
        bytes32[] memory leaves = _tree(33, "gas");
        _installRoot(_rootOf(leaves));
        vm.warp(UNLOCK);
        assertSameAtWalletGas(
            alice,
            address(drop),
            abi.encodeCall(TimeLockMerkleDropH03.claim, (7, leaves[7], _proofOf(leaves, 7)))
        );
    }

    function _slotsWrittenBy(uint256 index) private returns (bytes32[] memory writes) {
        vm.record();
        _claimAs(alice, index);
        (, writes) = vm.accesses(address(drop));
    }

    function _common(bytes32[] memory a, bytes32[] memory b) private pure returns (uint256 count) {
        for (uint256 i; i < a.length; ++i) {
            for (uint256 j; j < b.length; ++j) {
                if (a[i] == b[j]) ++count;
            }
        }
    }
}
