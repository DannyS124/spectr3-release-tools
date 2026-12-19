# spectr3-release-tools

A small, dependency-light release-protection pipeline for building, signing,
verifying, and optionally encrypting a release of the SPECTR3 binary.

This repository contains **only the release tooling** — no application source.
Point it at your SPECTR3 project directory and it drives the release.

## What it does

- **Hardened, reproducible-ish build** — builds `--release` with the project's
  hardening flags and sanitizes embedded source paths (no `$HOME` leaks).
- **Integrity + authenticity** — generates a `SHA256SUMS` manifest and signs it
  with [minisign](https://jedisct1.github.io/minisign/); anyone can verify with
  the published public key.
- **Encrypted distribution (optional)** — [age](https://age-encryption.org/)
  encryption of the release tarball, with the decryption credential kept
  separate from the archive.
- **Dependency audit (optional)** — `cargo-audit` + `cargo-deny`.

It deliberately contains **no** anti-debugging, VM/sandbox detection, security
-tool evasion, or process hiding.

## Requirements

| Tool | Used for |
|---|---|
| `cargo`, `rustc` | building |
| `minisign` | manifest signing / verification |
| `age` | optional encrypted distribution |
| `zstd`, `tar`, `sha256sum` | packaging / checksums |
| `checksec` *(optional)* | hardening report |
| `cargo-audit`, `cargo-deny` *(optional)* | dependency audit |

On Arch/CachyOS:

```sh
sudo pacman -S --needed minisign age cargo-audit cargo-deny
```

## Usage

Point the tool at your project (defaults to `~/projects/spectr3`; override with
`SPECTR3_PROJECT_DIR`):

```sh
# one-time: create your signing keypair (you set the password)
./release.sh keygen

# build + checksum + sign, then verify
SPECTR3_PROJECT_DIR=~/projects/spectr3 ./release.sh all
./release.sh verify

# optional: encrypt the tarball for distribution, and audit deps
./release.sh encrypt
./release.sh audit
```

Run `./release.sh --help` for all subcommands.

## Keys & secrets

The private signing key, the age identity, and any passphrase live **outside**
this repository and are never committed — see [KEYS.md](KEYS.md) for storage,
backup, and rotation. Only the **public** verification key
(`spectr3-minisign.pub`) belongs in this repo.

## Verifying a release

```sh
minisign -Vm SHA256SUMS -p spectr3-minisign.pub
sha256sum --strict -c SHA256SUMS
```

## Honest limitations

See [PROTECTION.md](PROTECTION.md). In short: stripping and path sanitization
remove metadata and raise the cost of casual inspection, but **do not prevent
Ghidra, IDA, or Binary Ninja from disassembling or decompiling the binary**.
The signatures protect integrity and authenticity, not confidentiality of the
compiled logic.

## License

[MIT](LICENSE).
