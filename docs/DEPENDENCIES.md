# Vendored dependencies

The repository includes ordinary source files and licenses, not submodules. Builds use the root `remappings.txt`. The dependencies below are sufficient offline; no package manager runs during build or tests.

| Dependency | Pinned release | Included files | Purpose |
| --- | --- | --- | --- |
| OpenZeppelin Contracts | `v5.0.2` | `contracts/utils/cryptography/MerkleProof.sol`, `contracts/utils/ReentrancyGuard.sol`, `LICENSE` | Production verification and sweep reentrancy guard |
| forge-std | `v1.9.7` | Upstream `src/`, `LICENSE-MIT`, `LICENSE-APACHE` | Foundry tests only |

Sources:

- [OpenZeppelin MerkleProof, v5.0.2](https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v5.0.2/contracts/utils/cryptography/MerkleProof.sol)
- [OpenZeppelin ReentrancyGuard, v5.0.2](https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v5.0.2/contracts/utils/ReentrancyGuard.sol)
- [OpenZeppelin license](https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v5.0.2/LICENSE)
- [forge-std v1.9.7 source archive](https://codeload.github.com/foundry-rs/forge-std/tar.gz/refs/tags/v1.9.7)

The selected upstream files are unmodified. `dependencies.sha256` records SHA-256 for each vendored file. `python3 scripts/export_build.py --check` checks these fingerprints before validating the deployment exports. The download archive and upstream tests are not part of the deliverable.

Solidity 0.8.24 is a toolchain requirement, pinned by version in `foundry.toml`. No compiler executable is bundled, and no compiler path or external compiler is configured. The verifier supplies the pinned compiler.
