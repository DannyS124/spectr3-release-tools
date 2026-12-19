<img width="1280" height="854" alt="Screenshot_20261218_200909" src="https://github.com/user-attachments/assets/0911979b-0336-45a2-a929-0a552ffd7314" />
# spectr3-release-tools

A small, dependency-light release-protection pipeline for building, signing,
verifying, and optionally encrypting a release of the SPECTR3 binary.

SPECTR3 is **proprietary, closed-source software distributed as a signed binary
only** (see [LICENSE](LICENSE)). This repository holds the release/verification
tooling and the public signing key — **not** the application source. End users
download the prebuilt, signed binary from the
[Releases](../../releases) page and verify it with the key here. Building from
source requires the private source tree, which is not published.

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

## Download & run (users)

1. Go to the [Releases](../../releases) page and download, for the version you want:
   the `spectr3` binary (or the `.tar.zst`), `SHA256SUMS`, and `SHA256SUMS.minisig2`.
2. Verify them (next section). **Only run the binary if verification passes.**
3. `chmod +x spectr3 && ./spectr3 --help`

Use of the binary is governed by the proprietary [LICENSE](LICENSE):
authorized testing only, no redistribution, no reverse engineering.

## Verifying a download (for users)

Every SPECTR3 release ships a `SHA256SUMS` manifest and a minisign signature of
it (`SHA256SUMS.minisig` / `.minisig2`). Put those next to the files you
downloaded, then run both checks:

```sh
# 1. AUTHENTICITY — is this really from the author?
#    Using the key string directly (no key file needed):
minisign -Vm SHA256SUMS -P U0ws8qHKQLwcrQbzKSEXAHQw//SlDzetBOLpiPYfXA0UeX1mALW7tplJ

#    …or using the key file shipped in this repo:
minisign -Vm SHA256SUMS -p spectr3-minisign.pub

# 2. INTEGRITY — do the files match their listed hashes?
sha256sum --strict -c SHA256SUMS
```

Both must succeed. If either fails, **do not trust the binary.**

SPECTR3's public signing key (`spectr3-minisign.pub`, key ID `AD1CBC40CAA1F22C`):

```
untrusted comment: minisign2 public key AD1CBC40CAA1F22C
U0ws8qHKQLwcrQbzKSEXAHQw//SlDzetBOLpiPYfXA0UeX1mALW7tplJ
```

> Requires minisign 0.13 or newer — minisign 0.12 and earlier cannot verify
> signatures made with this key.

## Honest limitations

See [PROTECTION.md](PROTECTION.md). In short: stripping and path sanitization
remove metadata and raise the cost of casual inspection, but **do not prevent
Ghidra, IDA, or Binary Ninja from disassembling or decompiling the binary**.
The signatures protect integrity and authenticity, not confidentiality of the
compiled logic.

## License

**Proprietary — all rights reserved.** See [LICENSE](LICENSE). SPECTR3 is
closed-source; redistribution, modification, and reverse engineering are not
permitted. The license files in this repo (scripts, docs) exist so you can
*verify* an official release — they do not grant any rights to the SPECTR3
application itself.
