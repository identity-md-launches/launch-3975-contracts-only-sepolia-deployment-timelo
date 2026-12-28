// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { TimeLockMerkleDropH03 } from "../src/TimeLockMerkleDropH03.sol";
import { DropTestBase } from "./helpers/DropTestBase.sol";

/// @notice Regression for review finding cd8eb53b: claim() must not accept the public MERKLE_ROOT as a
///         leaf with an empty proof. Runs against the unmodified shipped contract and the real root.
contract RootAsLeafRegressionTest is DropTestBase {
    address internal constant STRANGER = address(0xBAD);

    function test_shippedRootWithEmptyProofIsRejectedAtEveryWindowBoundary() public {
        uint256[3] memory times = [UNLOCK, UNLOCK + 12 hours, EXPIRY - 1];
        uint256[5] memory indices = [uint256(0), 3, 255, 256, type(uint256).max];
        for (uint256 t; t < times.length; ++t) {
            vm.warp(times[t]);
            for (uint256 i; i < indices.length; ++i) {
                vm.prank(STRANGER);
                vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
                shipped.claim(indices[i], ROOT, _emptyProof());
                assertFalse(shipped.isClaimed(indices[i]));
                (address claimant, bytes32 leaf, uint64 claimedAt) = shipped.claimRecord(indices[i]);
                assertEq(claimant, address(0));
                assertEq(leaf, bytes32(0));
                assertEq(claimedAt, 0);
            }
        }
    }

    function testFuzz_shippedEmptyProofNeverClaims(uint256 index, bytes32 leaf, address caller, uint256 time)
        public
    {
        vm.warp(bound(time, UNLOCK, EXPIRY - 1));
        vm.recordLogs();
        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        shipped.claim(index, leaf, _emptyProof());
        assertEq(vm.getRecordedLogs().length, 0);
        assertFalse(shipped.isClaimed(index));

        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        shipped.claim(index, ROOT, _emptyProof());
        assertFalse(shipped.isClaimed(index));
    }

    /// @dev verifyLeaf is specified as the bare MerkleProof.verify call, so it keeps the library's
    ///      root-equals-leaf result for an empty proof. Only claim() applies the non-empty gate.
    function test_verifyLeafKeepsBareLibrarySemantics() public view {
        assertTrue(shipped.verifyLeaf(ROOT, _emptyProof()));
        assertFalse(shipped.verifyLeaf(bytes32(0), _emptyProof()));
    }

    /// @dev Time and duplicate checks still come first: the empty-proof gate does not change precedence.
    function test_emptyProofGateKeepsErrorPrecedence() public {
        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH03.NotYetUnlocked.selector);
        shipped.claim(0, ROOT, _emptyProof());
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH03.DropExpired.selector);
        shipped.claim(0, ROOT, _emptyProof());

        vm.warp(UNLOCK);
        _claimAs(alice, 9);
        vm.expectRevert(TimeLockMerkleDropH03.AlreadyClaimed.selector);
        drop.claim(9, _treeRoot(), _emptyProof());
    }

    /// @dev On the synthetic-root copy: a stranger cannot squat an index with the public root, and the
    ///      member who holds a genuine proof claims that same index afterwards.
    function test_strangerCannotSquatIndexBeforeMember() public {
        vm.warp(UNLOCK);
        vm.prank(STRANGER);
        vm.expectRevert(TimeLockMerkleDropH03.InvalidProof.selector);
        drop.claim(0, _treeRoot(), _emptyProof());
        _assertUnclaimed(0);

        _claimAs(alice, 0);
        _assertRecord(0, alice, _treeLeaf(0), uint64(UNLOCK));
    }

    /// @dev The fixture differs from the shipped runtime only in the root literal(s).
    function test_fixtureIsShippedRuntimeWithOnlyRootReplaced() public view {
        bytes memory shippedCode = address(shipped).code;
        (bytes memory expected, uint256 count) = _replaceWord(shippedCode, ROOT, _treeRoot());
        assertEq(count, rootLiteralsPatched);
        assertEq(keccak256(address(drop).code), keccak256(expected));
        assertEq(address(drop).code.length, shippedCode.length);
    }
}
