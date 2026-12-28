# Validation results

Completed against the final formatted Solidity sources and the compiler pinned in `foundry.toml`.

| Check | Result |
| --- | --- |
| `forge build` | PASS, Solidity `0.8.24+commit.e11b9ed9` |
| `forge test`, required seed below | PASS, 39 reported checks, 0 failures, 0 skipped |
| `forge fmt --check` | PASS |
| `python3 scripts/export_build.py --check` | PASS, all five deployment exports match the build |
| Vendored dependency fingerprints | PASS, 33 ordinary source/license files |
| Constructor ABI | Zero inputs, nonpayable |
| Creation/runtime bytecode size | 2,367 / 2,334 bytes |
| Library linking / runtime patching | None required |
| Pinned deployment-floor forbidden-opcode scan | PASS on exported runtime |
| Parameter encoding | Owner and root round trips checked; UTC dates match both timestamps |
| Event and record ABI | Indexed hour/index/claimant and `(address, bytes32, uint64)` record output verified |

Command used for the tests:

```sh
FOUNDRY_FUZZ_SEED=0xd21e02d198890dca20606c8527fa8d6f96a60cba9078595fad277ef0f734b5d0 forge test
```

Foundry reports 24 claim/deployment checks, 14 funding/sweep checks, and one grouped invariant check containing three properties. Ten fuzz tests each run 512 cases. The invariant campaign completed 128 sequences, 8,192 handler calls, and zero unexpected reverts. Its three properties are permanent claim records, conservation of optional ETH, and unchanged policy/supply. Successful and rejecting paths are exercised in randomized call sequences.

The final build's Foundry lint warnings concern timestamp comparisons, the bounded timestamp cast, the guarded ETH transfer, and a claim-event reentrancy heuristic. Their applicability is discussed in [SECURITY.md](SECURITY.md). Compiler/build success does not imply a warning-free independent audit.

The launch-service protected probes were read as task inputs. Their separate owner-check base and real launch environment were not provided, so this report does not claim their execution. Local tests independently exercise CREATE2 deployment with fixed ownership, constructor timestamp independence, application behavior, and the same runtime opcode/size policy.

Not performed: actual deployment, signing, explorer verification, Slither/Mythril, independent adversarial review, or validation of a nonempty proof from the organizer's original tree. The original leaf dataset and proof fixtures were not supplied. Deployment identifiers remain null in the handoff. No external result or missing input was fabricated.
