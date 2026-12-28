// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { TimeLockMerkleDropH03 } from "../src/TimeLockMerkleDropH03.sol";
import { SyntheticTreeBase } from "./helpers/SyntheticTreeBase.sol";

contract RefusingRecipient {
    receive() external payable {
        revert("refused");
    }
}

contract HalfReturningRecipient {
    receive() external payable {
        (bool success,) = msg.sender.call{ value: msg.value / 2 }("");
        require(success, "return failed");
    }
}

/// @dev Runs the drop from before unlock to after expiry with honest and hostile callers. Each action works
///      out the one allowed outcome from its own record of what happened and checks the exact error.
contract LifecycleHandler is Test {
    uint256 private constant UNLOCK = 1_798_660_800;
    uint256 private constant EXPIRY = 1_798_747_200;
    address private constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct Entry {
        address claimant;
        bytes32 leaf;
        uint64 claimedAt;
    }

    TimeLockMerkleDropH03 public immutable drop;
    address payable public immutable plain;
    address payable public immutable refusing;
    address payable public immutable halfReturning;

    uint256[] private _indices;
    bytes32[] private _leaves;
    bytes32[][] private _proofs;
    mapping(uint256 index => Entry entry) private _entries;

    uint256 public now_;
    uint256 public etherIn;
    uint256 public claims;
    uint256 public claimsWhenExpired;
    bool public sawExpiry;

    uint256 public earlyClaims;
    uint256 public lateClaims;
    uint256 public repeatedClaims;
    uint256 public badProofs;
    uint256 public rootClaims;
    uint256 public earlySweeps;
    uint256 public strangerSweeps;
    uint256 public refusedSweeps;
    uint256 public sweeps;

    constructor(
        TimeLockMerkleDropH03 drop_,
        uint256[] memory indices_,
        bytes32[] memory leaves_,
        bytes32[][] memory proofs_
    ) {
        drop = drop_;
        _indices = indices_;
        _leaves = leaves_;
        for (uint256 i; i < proofs_.length; ++i) {
            _proofs.push(proofs_[i]);
        }
        plain = payable(makeAddr("plain recipient"));
        refusing = payable(address(new RefusingRecipient()));
        halfReturning = payable(address(new HalfReturningRecipient()));
        now_ = block.timestamp;
    }

    function universe() external view returns (uint256) {
        return _indices.length;
    }

    function entryAt(uint256 i) external view returns (uint256 index, Entry memory entry) {
        index = _indices[i];
        entry = _entries[index];
    }

    /// @dev Steps by a second, by hours, or to either side of the next boundary. Never backwards.
    function advance(uint256 kind, uint256 delta) external {
        uint256 boundary = now_ < UNLOCK ? UNLOCK : EXPIRY;
        kind %= 4;
        if (kind == 0) now_ += 1;
        else if (kind == 1) now_ += bound(delta, 0, 6 hours);
        else if (kind == 2 && now_ < boundary) now_ = boundary - 1;
        else if (kind == 3 && now_ < boundary) now_ = boundary;
        vm.warp(now_);
        if (now_ >= EXPIRY && !sawExpiry) {
            sawExpiry = true;
            claimsWhenExpired = claims;
        }
    }

    function claim(uint256 which, uint256 callerSeed) external {
        which %= _indices.length;
        uint256 index = _indices[which];
        address caller = _actor(callerSeed);
        bytes4 expected;
        if (now_ < UNLOCK) {
            expected = TimeLockMerkleDropH03.NotYetUnlocked.selector;
            ++earlyClaims;
        } else if (now_ >= EXPIRY) {
            expected = TimeLockMerkleDropH03.DropExpired.selector;
            ++lateClaims;
        } else if (_entries[index].claimant != address(0)) {
            expected = TimeLockMerkleDropH03.AlreadyClaimed.selector;
            ++repeatedClaims;
        } else {
            _entries[index] = Entry(caller, _leaves[which], uint64(now_));
            ++claims;
        }
        _claim(caller, index, _leaves[which], _proofs[which], expected);
    }

    function claimWithBadProof(uint256 which, uint256 callerSeed, uint256 element, uint8 bit) external {
        which %= _indices.length;
        uint256 index = _indices[which];
        bytes32[] memory proof = _proofs[which];
        proof[element % proof.length] ^= bytes32(uint256(1) << bit);
        bytes4 expected = TimeLockMerkleDropH03.InvalidProof.selector;
        if (now_ < UNLOCK) {
            expected = TimeLockMerkleDropH03.NotYetUnlocked.selector;
        } else if (now_ >= EXPIRY) {
            expected = TimeLockMerkleDropH03.DropExpired.selector;
        } else if (_entries[index].claimant != address(0)) {
            expected = TimeLockMerkleDropH03.AlreadyClaimed.selector;
        } else {
            ++badProofs;
        }
        _claim(_actor(callerSeed), index, _leaves[which], proof, expected);
    }

    /// @dev Anyone can read the root, and the library accepts it as a leaf with no proof. claim must not.
    function claimWithRootAndNoProof(uint256 which, uint256 callerSeed) external {
        uint256 index = _indices[which % _indices.length];
        bytes4 expected = TimeLockMerkleDropH03.InvalidProof.selector;
        if (now_ < UNLOCK) {
            expected = TimeLockMerkleDropH03.NotYetUnlocked.selector;
        } else if (now_ >= EXPIRY) {
            expected = TimeLockMerkleDropH03.DropExpired.selector;
        } else if (_entries[index].claimant != address(0)) {
            expected = TimeLockMerkleDropH03.AlreadyClaimed.selector;
        } else {
            ++rootClaims;
        }
        _claim(_actor(callerSeed), index, drop.MERKLE_ROOT(), new bytes32[](0), expected);
    }

    function donate(uint256 amount, uint256 callerSeed) external {
        amount = bound(amount, 0, 100 ether);
        address caller = _actor(callerSeed);
        vm.deal(caller, amount);
        vm.prank(caller);
        (bool success,) = address(drop).call{ value: amount }("");
        assertTrue(success, "donation refused");
        etherIn += amount;
    }

    function sweep(uint256 recipientSeed) external {
        address payable[3] memory recipients = [plain, refusing, halfReturning];
        address payable to = recipients[recipientSeed % 3];
        uint256 held = address(drop).balance;
        uint256 had = to.balance;
        vm.prank(OWNER);
        (bool success, bytes memory result) =
            address(drop).call(abi.encodeCall(TimeLockMerkleDropH03.sweepAfterExpiry, (to)));
        if (now_ < EXPIRY || to == refusing) {
            assertFalse(success, "sweep should have reverted");
            bytes4 expected = TimeLockMerkleDropH03.SweepFailed.selector;
            if (now_ < EXPIRY) {
                expected = TimeLockMerkleDropH03.NotYetExpired.selector;
                ++earlySweeps;
            } else {
                ++refusedSweeps;
            }
            assertEq(result, abi.encodeWithSelector(expected));
            assertEq(address(drop).balance, held, "refused sweep moved ETH");
        } else {
            assertTrue(success, "owner sweep reverted");
            uint256 kept = to == halfReturning ? held / 2 : 0;
            assertEq(address(drop).balance, kept, "sweep left ETH behind");
            assertEq(to.balance, had + held - kept, "recipient was not paid in full");
            ++sweeps;
        }
    }

    function sweepAsStranger(uint256 callerSeed) external {
        address caller = _actor(callerSeed);
        uint256 held = address(drop).balance;
        vm.prank(caller);
        (bool success, bytes memory result) =
            address(drop).call(abi.encodeCall(TimeLockMerkleDropH03.sweepAfterExpiry, (payable(caller))));
        assertFalse(success, "stranger swept");
        assertEq(result, abi.encodeWithSelector(TimeLockMerkleDropH03.Unauthorized.selector, caller));
        assertEq(address(drop).balance, held);
        ++strangerSweeps;
    }

    function _claim(address caller, uint256 index, bytes32 leaf, bytes32[] memory proof, bytes4 expected)
        private
    {
        uint256 held = address(drop).balance;
        vm.prank(caller);
        (bool success, bytes memory result) =
            address(drop).call(abi.encodeCall(TimeLockMerkleDropH03.claim, (index, leaf, proof)));
        assertEq(success, expected == bytes4(0), "claim outcome");
        assertEq(result, expected == bytes4(0) ? bytes("") : abi.encodeWithSelector(expected), "claim error");
        assertEq(address(drop).balance, held, "claim moved ETH");
    }

    function _actor(uint256 seed) private pure returns (address) {
        return address(uint160(0xA0000 + seed % 5));
    }
}

/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 100
contract DropLifecycleInvariantTest is SyntheticTreeBase {
    LifecycleHandler private handler;

    function setUp() public override {
        super.setUp();
        uint256[] memory indices = new uint256[](8);
        // Both ends of the range, both sides of bitmap word boundaries, and bits 128 apart in one word.
        (indices[0], indices[1], indices[2], indices[3]) = (0, 127, 255, 256);
        (indices[4], indices[5], indices[6], indices[7]) = (257, 511, 1 << 255, type(uint256).max);
        bytes32[] memory leaves = new bytes32[](8);
        for (uint256 i; i < 8; ++i) {
            leaves[i] = _leafFor(indices[i], alice);
        }
        bytes32[][] memory proofs = new bytes32[][](8);
        for (uint256 i; i < 8; ++i) {
            proofs[i] = _proofOf(leaves, i);
        }
        _installRoot(_rootOf(leaves));
        vm.warp(UNLOCK - 2);
        handler = new LifecycleHandler(drop, indices, leaves, proofs);

        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = LifecycleHandler.advance.selector;
        selectors[1] = LifecycleHandler.claim.selector;
        selectors[2] = LifecycleHandler.claimWithBadProof.selector;
        selectors[3] = LifecycleHandler.donate.selector;
        selectors[4] = LifecycleHandler.sweep.selector;
        selectors[5] = LifecycleHandler.sweepAsStranger.selector;
        selectors[6] = LifecycleHandler.claimWithRootAndNoProof.selector;
        targetSelector(FuzzSelector({ addr: address(handler), selectors: selectors }));
        targetContract(address(handler));
    }

    /// @notice All ETH ever sent in is in the drop or with a recipient the owner chose.
    function invariant_etherIsConserved() public view {
        assertEq(
            address(drop).balance + handler.plain().balance + handler.halfReturning().balance,
            handler.etherIn()
        );
        assertEq(handler.refusing().balance, 0);
    }

    function invariant_noEtherLeavesBeforeExpiry() public view {
        if (handler.now_() < EXPIRY) assertEq(address(drop).balance, handler.etherIn());
    }

    /// @notice The bitmap and the records agree with each other and with what the callers actually did.
    function invariant_recordsAreExactlyTheAcceptedClaims() public view {
        uint256 claimed;
        for (uint256 i; i < handler.universe(); ++i) {
            (uint256 index, LifecycleHandler.Entry memory entry) = handler.entryAt(i);
            _assertRecord(index, entry.claimant, entry.leaf, entry.claimedAt);
            assertEq(drop.isClaimed(index), entry.claimant != address(0));
            if (drop.isClaimed(index)) {
                ++claimed;
                assertGe(entry.claimedAt, UNLOCK);
                assertLt(entry.claimedAt, EXPIRY);
            }
        }
        assertEq(claimed, handler.claims());
        // Neighbours that nobody ever claimed.
        _assertUnclaimed(2);
        _assertUnclaimed(254);
        _assertUnclaimed(512);
        _assertUnclaimed(type(uint256).max - 1);
    }

    function invariant_theWindowNeverReopens() public view {
        if (!handler.sawExpiry()) return;
        assertFalse(drop.isWindowOpen());
        assertEq(handler.claims(), handler.claimsWhenExpired());
    }

    /// @notice Shows the handler reaches every outcome, so the invariants above are not vacuous.
    function test_handlerReachesEveryOutcome() public {
        handler.donate(5 ether, 0);
        handler.claim(0, 0);
        handler.sweep(0);
        handler.advance(3, 0);
        handler.claimWithBadProof(0, 1, 1, 7);
        handler.claimWithRootAndNoProof(0, 1);
        handler.claim(0, 0);
        handler.claim(0, 1);
        handler.advance(2, 0);
        handler.claim(7, 2);
        handler.advance(3, 0);
        handler.claim(1, 0);
        handler.sweepAsStranger(3);
        handler.sweep(1);
        handler.sweep(2);
        handler.sweep(0);

        assertEq(handler.claims(), 2);
        assertEq(handler.earlyClaims(), 1);
        assertEq(handler.lateClaims(), 1);
        assertEq(handler.repeatedClaims(), 1);
        assertEq(handler.badProofs(), 1);
        assertEq(handler.rootClaims(), 1);
        assertEq(handler.earlySweeps(), 1);
        assertEq(handler.strangerSweeps(), 1);
        assertEq(handler.refusedSweeps(), 1);
        assertEq(handler.sweeps(), 2);
        _assertRecord(0, address(0xA0000), _leafFor(0, alice), uint64(UNLOCK));
        _assertRecord(
            type(uint256).max, address(0xA0002), _leafFor(type(uint256).max, alice), uint64(EXPIRY - 1)
        );
        invariant_etherIsConserved();
        invariant_recordsAreExactlyTheAcceptedClaims();
        invariant_theWindowNeverReopens();
    }
}
