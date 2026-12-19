#!/usr/bin/env bash
# SPECTR3 release-protection pipeline (standalone tool).
#
#   keygen   generate a dedicated minisign release-signing keypair (interactive)
#   build    cargo build --release + hardening/path checks + stage artifacts
#   sign     generate SHA256SUMS over staged artifacts and minisign-sign it
#   verify   verify SHA256SUMS checksums and the minisign signature
#   encrypt  age-encrypt the release tarball (credentials kept separate)
#   decrypt  age-decrypt an encrypted release tarball
#   audit    cargo-audit + cargo-deny over the target project's dependencies
#   all      build + sign (does not encrypt)
#
# This tool is published separately from the SPECTR3 application source. It
# operates on a SPECTR3 project directory that you point it at — the project
# source never needs to live in this repo.
#
#   Point it at your project with SPECTR3_PROJECT_DIR, e.g.
#       SPECTR3_PROJECT_DIR=~/projects/spectr3 ./release.sh build
#   (If unset, it auto-detects a sibling/parent project or ~/projects/spectr3.)
#
# The private signing key and the age identity NEVER live in this repo or the
# binary. See KEYS.md for storage, backup, and rotation.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DIST_DIR="$SCRIPT_DIR/dist"                         # generated artifacts (gitignored)
PUBKEY="$SCRIPT_DIR/spectr3-minisign.pub"           # committed, safe to publish
TARGET_TRIPLE="x86_64-unknown-linux-gnu"
BIN_NAME="spectr3"

# Private key path is OUTSIDE this repo by default; override with the env var.
: "${SPECTR3_SIGNING_KEY:=${HOME}/.spectr3-signing/minisign.key}"
: "${SPECTR3_AGE_IDENTITY:=${HOME}/.spectr3-signing/age-identity.txt}"
: "${SPECTR3_AGE_RECIPIENTS:=${SCRIPT_DIR}/age-recipients.txt}"

c_g=$'\e[92m'; c_r=$'\e[91m'; c_y=$'\e[93m'; c_b=$'\e[96m'; c_x=$'\e[0m'
say()  { printf '%s▸ %s%s\n' "$c_b" "$*" "$c_x"; }
ok()   { printf '%s✓ %s%s\n' "$c_g" "$*" "$c_x"; }
warn() { printf '%s⚠ %s%s\n' "$c_y" "$*" "$c_x" >&2; }
die()  { printf '%s✗ %s%s\n' "$c_r" "$*" "$c_x" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "required tool not found: $1"; }

# Resolve the SPECTR3 project directory (where Cargo.toml for the app lives).
resolve_project() {
    local candidates=()
    [ -n "${SPECTR3_PROJECT_DIR:-}" ] && candidates+=("$SPECTR3_PROJECT_DIR")
    candidates+=("$SCRIPT_DIR/.." "$PWD" "$HOME/projects/spectr3")
    local d
    for d in "${candidates[@]}"; do
        if [ -f "$d/Cargo.toml" ] && grep -q '^name *= *"spectr3"' "$d/Cargo.toml" 2>/dev/null; then
            ( cd -- "$d" && pwd ); return 0
        fi
    done
    die "could not find the SPECTR3 project — set SPECTR3_PROJECT_DIR=/path/to/spectr3"
}
PROJECT_DIR="$(resolve_project)"
version() { grep -m1 '^version' "$PROJECT_DIR/Cargo.toml" | sed -E 's/.*"([^"]+)".*/\1/'; }

# --- keygen ----------------------------------------------------------------
cmd_keygen() {
    need minisign
    [ -f "$SPECTR3_SIGNING_KEY" ] && die "key already exists: $SPECTR3_SIGNING_KEY (rotate per KEYS.md instead of overwriting)"
    mkdir -p "$(dirname -- "$SPECTR3_SIGNING_KEY")"; chmod 700 "$(dirname -- "$SPECTR3_SIGNING_KEY")"
    say "Generating a password-protected minisign keypair."
    say "SECRET key → $SPECTR3_SIGNING_KEY  (never commit)"
    say "PUBLIC key → $PUBKEY  (safe to publish/commit)"
    minisign -G -s "$SPECTR3_SIGNING_KEY" -p "$PUBKEY"
    chmod 600 "$SPECTR3_SIGNING_KEY"
    ok "Keypair created. Back up the secret key now (see KEYS.md)."
}

# --- build -----------------------------------------------------------------
cmd_build() {
    need cargo; need sha256sum; need tar; need zstd
    local ver; ver="$(version)"

    # Authoritative release rustflags. The first four MIRROR the project's
    # .cargo/config.toml hardening; the two --remap-path-prefix entries sanitize
    # embedded source paths (trim-paths is not stabilized in this toolchain).
    # Broad rule first, specific last: rustc applies the LAST matching remap.
    local rf="-C relocation-model=pic -C link-arg=-Wl,-z,relro,-z,now"
    rf="$rf -C link-arg=-Wl,-z,noexecstack -C force-frame-pointers=yes"
    rf="$rf --remap-path-prefix=${HOME}=/build --remap-path-prefix=${HOME}/.cargo=/cargo"

    say "Building $BIN_NAME v$ver from $PROJECT_DIR (hardened, paths sanitized)"
    ( cd "$PROJECT_DIR" && RUSTFLAGS="$rf" cargo build --release )
    local built="$PROJECT_DIR/target/release/$BIN_NAME"
    [ -x "$built" ] || die "build produced no binary at $built"

    say "Verifying hardening + path hygiene"
    if command -v checksec >/dev/null 2>&1; then
        checksec file "$built" 2>/dev/null | grep -qi 'Full RELRO' || warn "RELRO is not Full"
    else
        warn "checksec not installed — skipping mitigation report"
    fi
    if strings -a "$built" | grep -Eq "$HOME|/home/|\.cargo/registry/src"; then
        strings -a "$built" | grep -E "$HOME|/home/|\.cargo/registry/src" | sort -u >&2
        die "binary leaks absolute/home paths — build via this script so remaps apply"
    fi
    ok "no absolute/home paths embedded"

    local stage="$DIST_DIR/$ver"
    rm -rf "$stage"; mkdir -p "$stage"
    install -m755 "$built" "$stage/$BIN_NAME"

    local extra=()
    for f in LICENSE README.md; do [ -f "$PROJECT_DIR/$f" ] && { cp "$PROJECT_DIR/$f" "$stage/"; extra+=("$f"); }; done

    local tarball="$stage/${BIN_NAME}-${ver}-${TARGET_TRIPLE}.tar.zst"
    tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='UTC 2020-01-01' \
        -C "$stage" -cf - "$BIN_NAME" "${extra[@]}" | zstd -19 -q -o "$tarball" -f
    ok "staged artifacts in $stage"
    ls -lh "$stage"
}

# --- sign ------------------------------------------------------------------
cmd_sign() {
    need minisign; need sha256sum
    local ver; ver="$(version)"; local stage="$DIST_DIR/$ver"
    [ -d "$stage" ] || die "nothing staged — run: $0 build"
    [ -f "$SPECTR3_SIGNING_KEY" ] || die "no signing key at $SPECTR3_SIGNING_KEY — run: $0 keygen"

    say "Generating SHA256SUMS over release artifacts"
    ( cd "$stage" && sha256sum -- * 2>/dev/null | grep -v 'SHA256SUMS' > SHA256SUMS )
    cat "$stage/SHA256SUMS"

    say "Signing the manifest with minisign (you will be prompted for the key password)"
    minisign -S -s "$SPECTR3_SIGNING_KEY" -m "$stage/SHA256SUMS" \
        -t "spectr3 $ver release manifest; signed $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    [ -f "$PUBKEY" ] && cp "$PUBKEY" "$stage/" || warn "public key $PUBKEY not found to copy"
    local sig; sig="$(ls "$stage"/SHA256SUMS.minisig* 2>/dev/null | head -1)"
    ok "signed: ${sig:-$stage/SHA256SUMS.minisig}"
}

# --- verify ----------------------------------------------------------------
cmd_verify() {
    need minisign; need sha256sum
    local ver; ver="${1:-$(version)}"; local stage="$DIST_DIR/$ver"
    [ -d "$stage" ] || die "no staged release for v$ver at $stage"
    local pub="$PUBKEY"; [ -f "$pub" ] || pub="$stage/$(basename "$PUBKEY")"
    [ -f "$pub" ] || die "no public key found to verify with"

    say "Verifying minisign signature on the manifest"
    minisign -Vm "$stage/SHA256SUMS" -p "$pub"
    say "Verifying artifact checksums"
    ( cd "$stage" && sha256sum --strict -c SHA256SUMS )
    ok "release v$ver is intact and authentic"
}

# --- encrypt / decrypt (Phase 4) -------------------------------------------
cmd_encrypt() {
    need age
    local ver; ver="$(version)"; local stage="$DIST_DIR/$ver"
    local tarball; tarball="$(ls "$stage"/${BIN_NAME}-${ver}-*.tar.zst 2>/dev/null | head -1)" || true
    [ -n "$tarball" ] || die "no release tarball in $stage — run build first"
    local out="${tarball}.age"
    if [ -f "$SPECTR3_AGE_RECIPIENTS" ]; then
        say "Encrypting to recipients in $SPECTR3_AGE_RECIPIENTS"
        age -R "$SPECTR3_AGE_RECIPIENTS" -o "$out" "$tarball"
    else
        warn "no recipients file ($SPECTR3_AGE_RECIPIENTS) — using passphrase mode"
        say "Store the passphrase in your password manager, NOT with the archive (KEYS.md)."
        age -p -o "$out" "$tarball"
    fi
    ok "encrypted → $out  (decryption credential is NOT in this file)"
}
cmd_decrypt() {
    need age
    local in="${1:-}"; [ -n "$in" ] || die "usage: $0 decrypt <file.tar.zst.age>"
    [ -f "$in" ] || die "no such file: $in"
    local out="${in%.age}"
    if [ -f "$SPECTR3_AGE_IDENTITY" ]; then age -d -i "$SPECTR3_AGE_IDENTITY" -o "$out" "$in"
    else warn "no age identity at $SPECTR3_AGE_IDENTITY — trying passphrase mode"; age -d -o "$out" "$in"; fi
    ok "decrypted → $out"
}

# --- audit (dependency advisories + policy) --------------------------------
cmd_audit() {
    say "Auditing dependencies of $PROJECT_DIR"
    if command -v cargo-audit >/dev/null 2>&1; then ( cd "$PROJECT_DIR" && cargo audit ); else warn "cargo-audit not installed"; fi
    if command -v cargo-deny >/dev/null 2>&1; then ( cd "$PROJECT_DIR" && cargo deny --config "$SCRIPT_DIR/deny.toml" check licenses advisories bans sources ); else warn "cargo-deny not installed"; fi
}

usage() { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; }

main() {
    local cmd="${1:-}"; shift || true
    case "$cmd" in
        keygen)  cmd_keygen  "$@" ;;
        build)   cmd_build   "$@" ;;
        sign)    cmd_sign    "$@" ;;
        verify)  cmd_verify  "$@" ;;
        encrypt) cmd_encrypt "$@" ;;
        decrypt) cmd_decrypt "$@" ;;
        audit)   cmd_audit   "$@" ;;
        all)     cmd_build; cmd_sign ;;
        ""|-h|--help|help) usage ;;
        *) die "unknown command: $cmd (try --help)" ;;
    esac
}
main "$@"
