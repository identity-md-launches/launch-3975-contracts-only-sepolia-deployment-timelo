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

The vendored files are the selected upstream files passed through `forge fmt` (whitespace/layout only), so their bytes differ from upstream. `dependencies.sha256` records SHA-256 of the committed files, which `sha256sum -c dependencies.sha256` checks. `dependencies.upstream.sha256` records the hashes of the original upstream bytes for provenance; a reviewer can compare those files with these after removing whitespace (the independent reviewer did so for `MerkleProof.sol` and `Base.sol`; this author could not re-download upstream from the build sandbox). `python3 scripts/export_build.py --check` checks these fingerprints before validating the deployment exports. The download archive and upstream tests are not part of the deliverable.

Solidity 0.8.24 is a toolchain requirement, pinned by version in `foundry.toml`. No compiler executable is bundled, and no compiler path or external compiler is configured. The verifier supplies the pinned compiler.
