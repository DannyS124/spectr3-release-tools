# SPECTR3 — Binary Protection: options, tradeoffs, and honest limits

This describes what the SPECTR3 release build does and does **not** do to
resist modification and casual reverse engineering, and why. It is deliberately
conservative: the brief forbids anti-debugging, VM/sandbox detection,
security-tool evasion, and process hiding, and none of those are present.

## What is in effect

| Measure | Status | Effect |
|---|---|---|
| Symbol stripping | `strip = "symbols"` | Removes function/variable symbol names from the binary. |
| Debug info | `debug = false` | No DWARF debug info shipped. |
| Path sanitization | `--remap-path-prefix` (applied by `release.sh`) | Removes embedded `$HOME`/registry source paths from panic strings. |
| LTO + single codegen unit | `lto="fat"`, `codegen-units=1` | Cross-module inlining collapses the call graph, which incidentally makes static reading harder. |
| `panic = "abort"` | enabled | No unwinding tables/landing pads tied to source, smaller surface. |
| Full RELRO, NX, PIE, no RPATH/RUNPATH | linker flags | Exploit-mitigation hardening of the tool itself (it parses hostile network input). |
| Integrity verification | minisign-signed `SHA256SUMS` | Detects any post-release modification of the artifact. |

## What was considered and rejected (and why)

- **Heavy code obfuscation (control-flow flattening, string/opaque-predicate
  passes).** Mature, maintained options for stable Rust are limited. LLVM
  obfuscator forks (e.g. OLLVM-derived) are typically pinned to old LLVM
  versions and would mean abandoning the current toolchain and its security
  fixes — a net loss. Rust-level string obfuscation crates (e.g. `obfstr`)
  only hide literals from a naive `strings` dump; they do not meaningfully
  impede a decompiler. We do **not** adopt these: the compatibility and
  maintenance cost outweighs the marginal, easily-defeated benefit.
- **Anti-debugging / VM detection / tool evasion / process hiding.** Explicitly
  out of scope and intentionally absent. They harm legitimate users (AV false
  positives, broken debugging of your own tool) far more than they slow an
  analyst.

## String hygiene actually done
- `release.sh` builds with `--remap-path-prefix=$HOME=/build` and
  `--remap-path-prefix=$HOME/.cargo=/cargo`, which removes the one real leak (a
  `$HOME/.cargo/...` panic-location path from a dependency). The stable Cargo
  `trim-paths` profile option is not available in this toolchain, so the remap
  is applied via `RUSTFLAGS` at release-build time instead.
- The `by D34DR007` banner/attribution strings are intentional branding and are
  **kept**. Remove them only if you want an unbranded build.

## Honest reverse-engineering limitations

**Obfuscation and stripping do not prevent Ghidra, IDA Pro, or Binary Ninja
from disassembling and decompiling the machine code.** A determined analyst
with these tools can and will recover the program's logic. What the measures
above achieve is narrower and realistic:

- They remove convenience metadata (symbols, source paths, debug info), so an
  analyst must reconstruct names and structure by hand.
- They raise the time/effort cost of *casual* inspection.
- The signature + checksum detect tampering; they do **not** prevent reading or
  copying the binary.

In short: these steps protect **integrity and authenticity** of what you ship,
and add friction to casual analysis. They are not, and are not claimed to be, a
barrier to skilled static or dynamic analysis.
