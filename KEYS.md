# SPECTR3 — Signing & Encryption Key Handling

This document covers the **minisign** release-signing key (Phase 2) and the
**age** distribution-encryption key (Phase 4): where they live, how to back
them up, and how to rotate them.

> **Golden rule:** the private signing key, the age identity, and any
> encryption passphrase are **never** committed to the repository, embedded in
> the binary, or stored next to the artifacts they protect. Only the *public*
> minisign key (`spectr3-minisign.pub`) and the *public* age
> recipients file are safe to commit.

---

## 1. Minisign signing key (release integrity)

### Storage
- **Secret key (private):** `~/.spectr3-signing/minisign.key`
  - Directory mode `700`, file mode `600`.
  - Password-protected at creation (`minisign -G` prompts for a password).
  - Override the path with `SPECTR3_SIGNING_KEY=/path/to/key`.
- **Public key (publishable):** `spectr3-minisign.pub` — committed so
  anyone can verify a release.

### Create the keypair
```sh
./release.sh keygen
```
This writes the secret key outside the repo and the public key into this repo
as `spectr3-minisign.pub`.

### Back up the secret key
Make **at least two** offline copies immediately after `keygen`:

1. Copy `~/.spectr3-signing/minisign.key` to encrypted offline media
   (e.g. the SSD backup you already use for your SSH tag-signing key).
2. Record the key **password** separately, in a password manager — never in the
   same place as the key file.

The secret key file alone is useless without its password; both are required to
sign. Losing either means you must **rotate** (below).

### Rotate the signing key
Rotate on suspected compromise, on a scheduled interval, or when staff change.

1. Generate a new keypair to a new path:
   ```sh
   SPECTR3_SIGNING_KEY=~/.spectr3-signing/minisign-$(date +%Y%m%d).key \
     ./release.sh keygen
   ```
2. Commit the new `spectr3-minisign.pub` and tag the commit
   (`git tag -s`). Announce the new key fingerprint in the release notes.
3. Keep the **old public key** published so previously-signed releases still
   verify. Mark it clearly as retired/superseded.
4. Destroy the old secret key material only after you are certain no future
   release needs it.

### Verify a release (any user)
```sh
./release.sh verify            # current version in Cargo.toml
./release.sh verify 0.3.0      # a specific version
```
or manually:
```sh
minisign -Vm SHA256SUMS -p spectr3-minisign.pub
sha256sum --strict -c SHA256SUMS
```

---

## 2. Age encryption key (encrypted distribution — Phase 4)

Encryption at rest protects the artifact **in transit/storage**. It does
**not** protect the program once it is decrypted and run — see
`PROTECTION.md`.

### Two modes

**a) Recipient (public-key) mode — recommended for a team.**
- Each recipient runs `age-keygen -o ~/.spectr3-signing/age-identity.txt`;
  the first line of the output is their **public** recipient string
  (`age1...`).
- Collect every recipient's public string into
  `age-recipients.txt` (one per line). This file is **public** and may
  be committed.
- Private identities (`age-identity.txt`) are per-user secrets — back them up
  like the minisign key; never commit them.

**b) Passphrase mode — quick, single-operator.**
- `release.sh encrypt` falls back to this if no recipients file exists.
- The passphrase is the decryption credential. Store it in a password manager,
  **separate** from the `.age` archive. Anyone with both the archive and the
  passphrase can decrypt.

### Encrypt / decrypt
```sh
./release.sh encrypt                         # encrypts the staged tarball
./release.sh decrypt path/to/file.tar.zst.age
```
Environment overrides: `SPECTR3_AGE_RECIPIENTS`, `SPECTR3_AGE_IDENTITY`.

### Back up & rotate the age key
- Back up `age-identity.txt` to the same encrypted offline media as above.
- To rotate: generate a new identity, replace your line in
  `age-recipients.txt`, and re-encrypt any archives that must stay readable.
  Old archives remain decryptable only by the old identity — retain it offline
  until those archives are retired.

---

## 3. Quick checklist before publishing a release
- [ ] `release.sh build` succeeds; no absolute/home paths in the binary.
- [ ] `release.sh sign` produced `SHA256SUMS` + `SHA256SUMS.minisig`.
- [ ] `release.sh verify` passes on a clean checkout.
- [ ] Public key committed; secret key **not** in `git status`.
- [ ] (Optional) `release.sh encrypt`; passphrase/identity stored separately.
