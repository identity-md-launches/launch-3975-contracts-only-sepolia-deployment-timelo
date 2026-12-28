// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { DropTestBase } from "./DropTestBase.sol";

/// @dev The organizer's leaves were never published, so no nonempty proof against the real root exists to
///      test with. This installs the shipped runtime with only its 32-byte root constant replaced by the
///      root of a tree built here, so real multi-level proofs run through the shipped bytecode.
///      Nothing here claims to be a member of the organizer's dataset.
abstract contract SyntheticTreeBase is DropTestBase {
    /// @dev Swaps the root constant in `drop`'s code. Storage, address and all other bytes stay as deployed.
    function _installRoot(bytes32 newRoot) internal {
        bytes memory code = address(drop).code;
        uint256 replaced;
        for (uint256 i; i + 32 <= code.length; ++i) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 32), i))
            }
            if (word == ROOT) {
                assembly ("memory-safe") {
                    mstore(add(add(code, 32), i), newRoot)
                }
                ++replaced;
            }
        }
        require(replaced != 0, "root constant not found in runtime");
        vm.etch(address(drop), code);
        assertEq(drop.MERKLE_ROOT(), newRoot, "synthetic root not installed");
    }

    function _leafFor(uint256 index, address account) internal pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode("synthetic test leaf", index, account))));
    }

    /// @dev Written out here rather than borrowed from the library under test.
    function _pair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return uint256(a) < uint256(b) ? keccak256(abi.encodePacked(a, b)) : keccak256(abi.encodePacked(b, a));
    }

    function _parents(bytes32[] memory layer) private pure returns (bytes32[] memory next) {
        next = new bytes32[]((layer.length + 1) / 2);
        for (uint256 i; i < next.length; ++i) {
            // An unpaired last node moves up unchanged.
            next[i] = 2 * i + 1 < layer.length ? _pair(layer[2 * i], layer[2 * i + 1]) : layer[2 * i];
        }
    }

    function _rootOf(bytes32[] memory layer) internal pure returns (bytes32) {
        while (layer.length > 1) layer = _parents(layer);
        return layer[0];
    }

    function _proofOf(bytes32[] memory layer, uint256 position)
        internal
        pure
        returns (bytes32[] memory proof)
    {
        bytes32[] memory siblings = new bytes32[](256);
        uint256 length;
        while (layer.length > 1) {
            uint256 sibling = position ^ 1;
            if (sibling < layer.length) siblings[length++] = layer[sibling];
            layer = _parents(layer);
            position /= 2;
        }
        proof = new bytes32[](length);
        for (uint256 i; i < length; ++i) {
            proof[i] = siblings[i];
        }
    }

    function _resized(bytes32[] memory proof, uint256 length) internal pure returns (bytes32[] memory out) {
        out = new bytes32[](length);
        for (uint256 i; i < length && i < proof.length; ++i) {
            out[i] = proof[i];
        }
    }
}
