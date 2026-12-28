# Implementation review

This is the implementation author's review of the delivered code and tests, not an independent audit. The pinned eth-security adapter/reference informed the review. No Slither or Mythril run or independent reviewer result is claimed.

## Access and immutable policy

The only privileged selector is `sweepAfterExpiry(address)`. Authorization compares `msg.sender` to the launch owner's constant address. Deployment through CREATE2, an arbitrary factory, and arbitrary transaction senders cannot alter that authority. Unit tests also show that setting the transaction origin to the owner does not authorize another caller.

There is no ownership handover, initialization, delegatecall, pause, upgrade or policy setter. Constructors do not call other contracts or inspect time. `scripts/export_build.py` checks the ABI surface, linking, code-size limits and the pinned floor's forbidden-opcode scan.

## Claims and time

Claims check the time interval before duplicate status and proof validity. Exact opening and closing edges, later timestamps including the full uint256 range, and error precedence are covered. The timestamp stored as uint64 is bounded above by the fixed expiry before casting.

Bitmap writes OR one shifted bit into a word. Tests cover every bit of a word, adjacent word boundaries, random indices and the maximum index. Record packing places address and uint64 in one slot with the leaf in another. No external call occurs during a claim.

**Integration limitation required by the supplied interface:** a verified digest is not tied to caller or index, and a leaf is not consumed, so one published (leaf, proof) can be used at several unused indices and a pending claim can be copied or front-run. These behaviors are documented in the README and demonstrated by functional tests. Root-as-leaf with an empty proof, which the bare library check accepts, is refused by `claim()` (empty proof reverts `InvalidProof()`), so a caller with no leaf cannot record anything; `verifyLeaf()` keeps the bare library semantics as specified. The organizer's tree must have at least two leaves. Consequently the registry does not establish exclusive recipient entitlement or distinctness of signals. This review does not certify the organizer's unpublished leaf tree. A recipient-bound claim format would require a separately agreed specification change; this implementation preserves the requested one.

The consensus timestamp controls availability. No timer job, oracle or off-chain clock can override it, and deployment after expiry is permitted but provides no claim opportunity.

## Native ETH

ETH receipts are optional donations and are not liabilities to claimants. The only outgoing call is the owner's guarded, post-expiry sweep. The event is emitted before the transfer and is rolled back on failure. No caller-supplied code is delegated to, no unchecked transfer result is ignored, and no gas stipend restricts contract recipients.

Adversarial tests install a receiving contract at the fixed owner address in the isolated test VM. Its reentrant call passes authorization but is rejected by OpenZeppelin's guard. Tests cover both caught reentry and failure propagated by the recipient, then successful retry. The ordinary rejecting-recipient test verifies balance preservation. Sequence invariants compare actual native balances to independently accumulated deposits and sweeps.

## Build diagnostics and scope

Foundry's built-in lints flag intentional timestamp comparisons and the uint64 timestamp cast. The fixed time bounds are the reason these constructs are safe for this specification. Its static reentrancy heuristics also report the ETH call and the claim event; the guarded sweep has adversarial coverage, while the claim path has no external interaction. These diagnostic warnings are not represented as a clean third-party security scan.

No live chain state, deployed address, factory transaction, explorer verification or original nonempty proof fixture was checked. The separate launch service must run its protected probes with real launch inputs, verify source/runtime and publish deployment evidence. Independent adversarial review is outstanding before release. Nothing in this document fabricates a deployment, dataset, audit result, or recipient entitlement.
