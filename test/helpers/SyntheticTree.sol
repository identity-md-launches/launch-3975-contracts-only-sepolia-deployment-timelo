// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice An explicitly synthetic four-leaf Merkle tree in OpenZeppelin's sorted-pair keccak encoding.
/// @dev The organizer's leaf dataset behind MERKLE_ROOT was not supplied, so successful claims are tested
///      against the shipped runtime with only its 32-byte root literal replaced by this tree's root
///      (see DropTestBase). Nothing here is a member of the real tree.
abstract contract SyntheticTree {
    function _treeLeaf(uint256 i) internal pure returns (bytes32) {
        return keccak256(abi.encode("TLMD03 synthetic test leaf", i % 4));
    }

    function _hashPair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }

    /// @dev pair 0 = H(L0, L1), pair 1 = H(L2, L3).
    function _treeNode(uint256 pair) internal pure returns (bytes32) {
        uint256 first = (pair % 2) * 2;
        return _hashPair(_treeLeaf(first), _treeLeaf(first + 1));
    }

    function _treeRoot() internal pure returns (bytes32) {
        return _hashPair(_treeNode(0), _treeNode(1));
    }

    /// @dev The leaf a test uses for a given claim index (indices cycle through the four leaves).
    function _leafFor(uint256 index) internal pure returns (bytes32) {
        return _treeLeaf(index % 4);
    }

    function _proofFor(uint256 index) internal pure returns (bytes32[] memory proof) {
        uint256 i = index % 4;
        proof = new bytes32[](2);
        proof[0] = _treeLeaf(i ^ 1);
        proof[1] = _treeNode((i >> 1) ^ 1);
    }
}
