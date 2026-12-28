# Vendored dependencies

All dependencies are ordinary source files in this repository. No install, submodule,
package manager, RPC endpoint, or network access is needed for builds and tests once
Foundry and Solidity 0.8.24 are installed.

| Dependency | Pin | Included files | Upstream |
| --- | --- | --- | --- |
| OpenZeppelin Contracts | v5.0.2 | `MerkleProof.sol`, `ReentrancyGuard.sol`, MIT license | https://github.com/OpenZeppelin/openzeppelin-contracts/tree/v5.0.2 |
| forge-std | v1.9.7 | Complete `src/`, Apache-2.0 and MIT licenses | https://github.com/foundry-rs/forge-std/tree/v1.9.7 |

The OpenZeppelin files are unmodified and have no imports. Only their internal
library functions are used; deployment needs no external library addresses.
The forge-std files are unmodified and used only by tests.

`lib/SHA256SUMS` records every vendored file. From the repository root, verify with:

```sh
sha256sum -c lib/SHA256SUMS
```

The upstream forge-std v1.9.7 tar archive downloaded from
`https://codeload.github.com/foundry-rs/forge-std/tar.gz/refs/tags/v1.9.7` had SHA-256
`45157353ab49eab01d294565866731e599b32401757229689ee459aa26b7ee94`.

`foundry.toml` sets `[fmt] ignore = ["lib/**"]` so `forge fmt` never rewrites these
files; run the checksum check above after any formatting pass.
