# TimeLockMerkleDropH03

Contracts-only implementation of **Hour 03 — Telegraph Key: Dot, Dash, and Pairwise Distinct Signals**, for cee.wtf's Secret Santa (#simsanta) hourly drop. The application records claims; it does not mint tokens, distribute prizes, or pay claimants. Protocol fees and total supply are zero. Transactions still require network gas.

## Fixed deployment parameters

| Parameter | Value |
| --- | --- |
| Application | `src/TimeLockMerkleDropH03.sol:TimeLockMerkleDropH03` |
| Target network | Sepolia, chain ID `11155111` |
| Constructor arguments / deployment ETH | None / `0` wei |
| Compiler | Solidity `0.8.24`, exact pragma and Foundry pin |
| EVM / optimizer / metadata hash | Shanghai / enabled, 200 runs / `none` |
| Symbol / total supply | `TLMD03` / `0` |
| Drop hour | `3` |
| Unlock | `1798660800` — `2026-12-30T20:00:00Z`, inclusive |
| Expiry | `1798747200` — `2026-12-31T20:00:00Z`, exclusive for claims |
| Window length | Exactly `86400` seconds |
| Merkle root | `0x9c378e0f6ea13323832f25efa09a44f24ff102f248d421af6697ce35d272e8f1` |
| Fixed sweep owner | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` |

The named launch owner is baked into the zero-argument contract. Neither a deploying factory nor a transaction origin acquires authority. There is no ownership transfer or renunciation interface. The constructor makes no external calls and performs no timestamp checks: deploying before, during, or after the window succeeds, including at the maximum `uint256` timestamp in tests. A late deployment cannot reopen the window.

The task explicitly requests Solidity 0.8.24, so that version takes precedence over the background's 0.8.26 examples. The supplied protected deployment probes themselves use 0.8.26 and launch-service inputs; they are separate from this project's 0.8.24 application build. No protected files were modified or copied into the delivered test suite.

## Claim behavior and assumptions

`claim(index, leaf, proof)` is nonpayable. It checks, in this order:

1. `block.timestamp < UNLOCK_AT`: `NotYetUnlocked()`.
2. `block.timestamp >= EXPIRES_AT`: `DropExpired()`.
3. Already-used index: `AlreadyClaimed()`.
4. Empty `proof`, or failed OpenZeppelin `MerkleProof.verify(proof, MERKLE_ROOT, leaf)`: `InvalidProof()`.

A successful call sets the index's bit, saves the caller, leaf and `uint64` timestamp, and emits `DropClaimed(uint8 indexed dropHour, uint256 indexed index, address indexed claimant, bytes32 leaf, uint64 claimedAt)`. The fixed window makes the timestamp cast lossless. The bitmap stores 256 indices per word and supports the entire `uint256` index range. Failed calls leave records and bits unchanged.

`claimRecord(index)` returns `(claimant, leaf, claimedAt)`; an unused index returns `(address(0), bytes32(0), 0)`. `verifyLeaf` is a pure proof check: it does not enforce the window or consult claim history. `isWindowOpen` reports the exact half-open interval above. Records remain readable forever.

**The requested API verifies a caller-supplied digest verbatim. It does not derive the leaf from `index` or `msg.sender`, enforce distinct leaf values, or enforce an organizer's index assignment.** A valid proof can therefore be used at multiple unused indices, and anyone submitting it can become that index's recorded claimant. Publicly disclosed proofs can be copied or front-run. The owner cannot correct or delete a record.

**Empty proofs are refused by `claim()`.** With an empty proof, `MerkleProof.verify` reduces to `leaf == MERKLE_ROOT`, and the root is a public constant, so the bare check would let anyone record any index without knowing a leaf (review finding cd8eb53b). `claim()` therefore reverts `InvalidProof()` on an empty proof before verifying. `verifyLeaf()` stays the bare library call the brief specifies, so `verifyLeaf(MERKLE_ROOT, [])` still returns `true`; it is a view and records nothing. Consequence for the organizer: the tree must have at least two leaves (in a one-leaf tree the leaf equals the root and no proof is non-empty, so nobody could claim). The organizer should confirm this before launch.

Successful claims are tested on the shipped runtime with only its 32-byte root literal replaced (via `vm.etch`) by the root of an explicitly synthetic four-leaf tree in OpenZeppelin's sorted-pair keccak encoding (`test/helpers/SyntheticTree.sol`). The fixture test checks the patched code differs from the shipped code only in that literal. The rejection of root-with-empty-proof runs against the unmodified contract and the real root (`test/RootAsLeafRegression.t.sol`). No member of the organizer's dataset is invented. No leaf hashing or caller binding has been added: the brief fixes the leaf as a caller-supplied `bytes32`, and the organizer's encoding is unknown, so a guessed binding would make every genuine proof fail against an immutable root. Downstream prize allocation must not treat a recorded claim alone as evidence of a particular recipient's entitlement: accept a record only when its `leaf` is the organizer's leaf for that claimant.

**Missing input:** the organizer's original leaf dataset, encoding convention, and real nonempty proof fixtures were not supplied. Their consistency with the root has not been verified. This does not block implementing or testing the specified interface. No leaf dataset, proof fixture, deployment address, or transaction was fabricated. The root is fixed and cannot later be replaced.

## ETH and administrative powers

The contract may receive optional native ETH through `receive()` at any time. Deposits create no claim entitlement, share, refund balance or payout obligation. Claiming never sends ETH or charges a fee.

The owner's only administrative action is `sweepAfterExpiry(address payable to)`. It uses OpenZeppelin `ReentrancyGuard` and requires `block.timestamp >= EXPIRES_AT`. It transfers the full current native balance to the chosen recipient and emits `SweptAfterExpiry(to, amount)`. Zero and self recipients revert. Failed transfers revert both the transfer and event; the owner can retry with a different recipient. A zero-balance sweep is allowed. ETH arriving later may be swept again.

No ERC-20/ERC-721 recovery, pause, upgrade, mint, fee setter, root setter, time setter, ownership mutation, proxy, or initializer exists. Unsupported assets sent here may be unrecoverable. The fixed owner must retain control of its address to recover optional ETH after expiry; there is no replacement-key mechanism. The owner cannot sweep early or affect claim eligibility.

## Build and verification

All Solidity dependencies are vendored as ordinary source files in `lib/`, with licenses and [provenance](docs/DEPENDENCIES.md). No network, package install, environment-reading test, fork, FFI, filesystem cheatcode permission, or submodule is needed to compile and test once Foundry and the pinned compiler are available.

```sh
forge build
FOUNDRY_FUZZ_SEED=0xd21e02d198890dca20606c8527fa8d6f96a60cba9078595fad277ef0f734b5d0 forge test
forge fmt --check
python3 scripts/export_build.py --check
```

The default fuzz count is 512 per fuzz test. Stateful invariants run 128 sequences of 64 calls with unexpected reverts treated as failures. Tests cover boundary timestamps, constructor independence, error precedence, events and records, bitmap isolation and maximum index, genuine and invalid proofs on a synthetic tree, refusal of the public root with an empty proof, nonpayable claims, funding, sweep permissions and timing, recipient rejection/retry, and reentry by a caller that actually has owner authority. Invariants track permanent records and native-balance conservation across claims, time advancement, deposits and sweeps.

See [VALIDATION.md](docs/VALIDATION.md) for the recorded results and [SECURITY.md](docs/SECURITY.md) for review scope and remaining responsibilities. Tests do not constitute an independent audit.

## Deployment handoff and after launch

Only `TimeLockMerkleDropH03` is an application to deploy. Test helpers and vendored libraries are not deployment targets. All library calls are inlined; there are no linking or initialization transactions.

`deployment/` includes the ABI, creation bytecode, runtime bytecode, machine-readable [parameters](deployment/parameters.json), and [build fingerprints](deployment/build-info.json). Rebuild exports with:

```sh
forge build
python3 scripts/export_build.py
```

These are build outputs for the authorized launch service. No deployment, broadcast, signing, wallet access, factory call, or explorer verification was performed in this assignment. `deploymentAddress` and `deploymentTransactionHash` are explicitly `null`; the confirmed values belong to the launch service's deployment record. `launch.json` belongs to the later manifest step, not to this build.

The launch service must deploy the creation bytecode on Sepolia with zero arguments and zero ETH, verify the deployed runtime against the handoff, check the constant getters and fixed owner, publish the confirmed address and transaction, and verify source with the exact compiler/settings. Nothing needs configuring or initializing after launch. Deployment before unlock is an operational responsibility, not a constructor restriction.

The organizer must publish and independently check the intended dataset/proofs, explain the unbound-leaf semantics before users rely on records, and provide any separate recipient/entitlement validation its event requires. Obtain independent adversarial review before release, particularly before inviting ETH deposits. The supplied launch probes and owner checks remain the launch service's responsibility and require its factory/deployment inputs. The owner may sweep optional ETH once expiry is reached using the exported ABI and a wallet it controls.
