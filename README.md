# xbeam

A standalone **Erlang/OTP 28 BEAM Virtual Machine**, **SMP/NUMA multi-scheduler runtime**, **native ARM64 & x86_64 JIT compiler**, and **bare-metal ARM64 & x86_64 unikernel** — implemented **100% in pure LLVM IR (`.ll`) assembly**.

## Key Features

- **Pure LLVM IR end-to-end**: Zero C, C++, or Rust implementation files. Verified via `make verify-pure-ir`.
- **OTP 28 BEAM Compatible**: Loads real `.beam` files compiled by Erlang/OTP 28 `erlc`, using OTP 28's 64-bit tagged term representation.
- **Native JIT Compilers**: Pure LLVM IR machine-code emitters targeting both **ARM64** (Apple Silicon W^X `MAP_JIT` & bare-metal AArch64) and **x86_64** (bare-metal).
- **SMP + NUMA Runtime**: Multi-scheduler preemption, per-process heaps with generational copying GC, lock-safe mailboxes, and NUMA-aware work-stealing.
- **Three Targets**:
  - `make host` — Native macOS ARM64 executable
  - `make unikernel-arm64` — Bare-metal AArch64 ELF unikernel (bootable on `qemu-system-aarch64 -machine virt`)
  - `make unikernel-x86_64` — Bare-metal x86_64 ELF unikernel (bootable on `qemu-system-x86_64`)

## Quick Start

```sh
# Verify pure LLVM IR rule
make verify-pure-ir

# Build & test on macOS arm64 host
make host
make test-host

# Build & test bare-metal ARM64 unikernel in QEMU
make unikernel-arm64
make test-arm64

# Build & test bare-metal x86_64 unikernel in QEMU
make unikernel-x86_64
make test-x86_64
```

## Documentation

- [`docs/ABI.md`](docs/ABI.md) — Shared LLVM IR types, term tags, struct layouts, HAL & JIT ABIs
- [`AGENTS.md`](AGENTS.md) — Project rules and directory structure
- [`PROGRESS.md`](PROGRESS.md) — Chronological implementation and verification log
