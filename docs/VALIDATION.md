# Validation results

Completed against the final formatted Solidity sources and the compiler pinned in `foundry.toml`.

| Check | Result |
| --- | --- |
| `forge build` | PASS, Solidity `0.8.24+commit.e11b9ed9` |
| `forge test`, required seed below | PASS, 47 tests in 4 suites, 0 failures, 0 skipped (48 in 5 with the scratch copy of the review proof) |
| `forge fmt --check` | PASS |
| `python3 scripts/export_build.py --check` | PASS, all five deployment exports match the build |
| Vendored dependency fingerprints (`sha256sum -c dependencies.sha256`) | PASS, 33 ordinary source/license files (hashes of the committed, fmt-formatted files; upstream hashes in `dependencies.upstream.sha256`) |
| Constructor ABI | Zero inputs, nonpayable |
| Creation/runtime bytecode size | 2,400 / 2,367 bytes |
| Library linking / runtime patching | None required |
| Pinned deployment-floor forbidden-opcode scan | PASS on exported runtime |
| Parameter encoding | Owner and root round trips checked; UTC dates match both timestamps |
| Event and record ABI | Indexed hour/index/claimant and `(address, bytes32, uint64)` record output verified |

Command used for the tests:

```sh
FOUNDRY_FUZZ_SEED=0xd21e02d198890dca20606c8527fa8d6f96a60cba9078595fad277ef0f734b5d0 forge test
```

Foundry reports 26 claim/deployment tests, 6 root-as-leaf regression tests, 14 funding/sweep tests, and one grouped invariant check containing three properties. Twelve fuzz tests each run 512 cases. Successful claims use genuine two-element proofs of an explicitly synthetic four-leaf tree, on the shipped runtime with only its root literal replaced; the empty-proof refusal is tested on the unmodified contract with the real root. The review proof for finding cd8eb53b (`Proof_cd8eb53b4394.t.sol`) was run from a scratch copy and passes. The invariant campaign completed 128 sequences, 8,192 handler calls, and zero unexpected reverts. Its three properties are permanent claim records, conservation of optional ETH, and unchanged policy/supply. Successful and rejecting paths are exercised in randomized call sequences.

The final build's Foundry lint warnings concern timestamp comparisons, the bounded timestamp cast, the guarded ETH transfer, and a claim-event reentrancy heuristic. Their applicability is discussed in [SECURITY.md](SECURITY.md). Compiler/build success does not imply a warning-free independent audit.

The launch-service protected probes were read as task inputs. Their separate owner-check base and real launch environment were not provided, so this report does not claim their execution. Local tests independently exercise CREATE2 deployment with fixed ownership, constructor timestamp independence, application behavior, and the same runtime opcode/size policy.

Not performed: actual deployment, signing, explorer verification, Slither/Mythril, independent adversarial review, or validation of a nonempty proof from the organizer's original tree. The original leaf dataset and proof fixtures were not supplied. Upstream dependency bytes could not be re-downloaded from the build sandbox (proxy refused), so the whitespace-only equivalence of the vendored files with upstream was not re-checked by the author. Deployment identifiers remain null in the handoff. No external result or missing input was fabricated.
