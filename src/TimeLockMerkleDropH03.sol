// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { MerkleProof } from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title Hour 03 — Telegraph Key: Dot, Dash, and Pairwise Distinct Signals
/// @notice A fixed-window claim recorder for cee.wtf's Secret Santa (#simsanta).
/// @dev This is not a token or a payout distributor. The supplied leaf is verified verbatim;
///      neither the caller nor the index is derived from it. See README.md for these semantics.
contract TimeLockMerkleDropH03 is ReentrancyGuard {
    uint8 public constant DROP_HOUR = 3;
    uint256 public constant UNLOCK_AT = 1_798_660_800;
    uint256 public constant EXPIRES_AT = 1_798_747_200;
    bytes32 public constant MERKLE_ROOT = 0x9c378e0f6ea13323832f25efa09a44f24ff102f248d421af6697ce35d272e8f1;

    /// @notice The launch's fixed owner. Its only privilege is sweeping ETH after expiry.
    /// @dev Independent of the deploying factory, caller and transaction origin. Not transferable.
    address public constant owner = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    error NotYetUnlocked();
    error DropExpired();
    error AlreadyClaimed();
    error InvalidProof();
    error Unauthorized(address caller);
    error NotYetExpired();
    error InvalidRecipient();
    error SweepFailed();

    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );
    event SweptAfterExpiry(address indexed to, uint256 amount);

    struct ClaimRecord {
        address claimant;
        uint64 claimedAt;
        bytes32 leaf;
    }

    // Each word records 256 independent indices, including the full uint256 index range.
    mapping(uint256 word => uint256 bits) private _claimedBitmap;
    mapping(uint256 index => ClaimRecord record) private _claimRecords;

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized(msg.sender);
        _;
    }

    /// @notice Zero arguments, zero deployment value, and no timestamp-dependent checks.
    constructor() { }

    /// @notice Optional ETH donations have no effect on claim eligibility or any entitlement.
    receive() external payable { }

    function symbol() external pure returns (string memory) {
        return "TLMD03";
    }

    function totalSupply() external pure returns (uint256) {
        return 0;
    }

    function isWindowOpen() public view returns (bool) {
        return block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT;
    }

    function isClaimed(uint256 index) public view returns (bool) {
        return (_claimedBitmap[index >> 8] & (uint256(1) << (index & 255))) != 0;
    }

    /// @notice Unclaimed indices return (address(0), bytes32(0), 0).
    function claimRecord(uint256 index)
        external
        view
        returns (address claimant, bytes32 leaf, uint64 claimedAt)
    {
        ClaimRecord storage record = _claimRecords[index];
        return (record.claimant, record.leaf, record.claimedAt);
    }

    /// @notice Proof validity is independent of the window and of previously claimed indices.
    function verifyLeaf(bytes32 leaf, bytes32[] calldata proof) external pure returns (bool) {
        return MerkleProof.verify(proof, MERKLE_ROOT, leaf);
    }

    /// @notice Records msg.sender against an unused index during the half-open claim window.
    /// @dev Error precedence is time, duplicate index, then proof (an empty proof is always invalid).
    ///      No external calls or payments.
    function claim(uint256 index, bytes32 leaf, bytes32[] calldata proof) external {
        if (block.timestamp < UNLOCK_AT) revert NotYetUnlocked();
        if (block.timestamp >= EXPIRES_AT) revert DropExpired();
        if (isClaimed(index)) revert AlreadyClaimed();
        // An empty proof would reduce verification to `leaf == MERKLE_ROOT`, a public constant, letting
        // anyone record any index without knowing a leaf. A claim must show membership with a non-empty
        // proof. verifyLeaf() keeps the bare library semantics, as specified.
        if (proof.length == 0) revert InvalidProof();
        if (!MerkleProof.verify(proof, MERKLE_ROOT, leaf)) revert InvalidProof();

        // The fixed claim window is wholly within uint64, so this conversion cannot truncate.
        uint64 claimedAt = uint64(block.timestamp);
        _claimedBitmap[index >> 8] |= uint256(1) << (index & 255);
        _claimRecords[index] = ClaimRecord({ claimant: msg.sender, claimedAt: claimedAt, leaf: leaf });

        emit DropClaimed(DROP_HOUR, index, msg.sender, leaf, claimedAt);
    }

    /// @notice Sends all optional native ETH to the owner's chosen recipient at or after expiry.
    /// @dev Zero/self recipients are rejected. A failed transfer reverts atomically; the owner can retry.
    function sweepAfterExpiry(address payable to) external nonReentrant onlyOwner {
        if (block.timestamp < EXPIRES_AT) revert NotYetExpired();
        if (to == address(0) || to == address(this)) revert InvalidRecipient();

        uint256 amount = address(this).balance;
        emit SweptAfterExpiry(to, amount);
        (bool success,) = to.call{ value: amount }("");
        if (!success) revert SweepFailed();
    }
}
