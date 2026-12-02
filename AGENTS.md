# AGENTS.md — xbeam Project Rules & Architecture

## Mandatory Project Rules

1. **Pure LLVM IR Implementation**:
   The entire BEAM VM, SMP/NUMA runtime, JIT compiler (ARM64 + x86_64), and unikernel/host HALs
   **MUST be written in pure LLVM IR (`.ll`) assembly end to end**.
   - **Allowed**: `.ll` files, linker scripts (`.ld`), `Makefile`, shell/Python test & build scripts in `scripts/` and `tests/`, Erlang `.erl` test programs in `tests/`.
   - **Forbidden**: C (`.c`, `.h`), C++ (`.cpp`, `.cc`), Rust (`.rs`), Zig, or hand-written `.s`/`.S` source files for VM, runtime, JIT, or unikernel logic. (Inline `asm` inside `.ll` is allowed only for low-level CPU/MMIO/syscall instructions in `ir/platform/`.)
   - Run `make verify-pure-ir` to enforce this rule automatically.

2. **PROGRESS.md Before Every Git Commit**:
   Before **every** `git commit`, update `PROGRESS.md` with what was completed and how it was verified.

3. **Shared ABI Contract**:
   All `.ll` files MUST strictly adhere to [`docs/ABI.md`](docs/ABI.md):
   - LLVM 23 opaque pointers (`ptr`) only.
   - Target-independent `.ll` files (`ir/core/`, `ir/runtime/`, `ir/jit/`) must omit `target triple` and `target datalayout`.
   - Exact struct field indices and function signatures from `docs/ABI.md`.

## Directory Layout

- `ir/core/` — BEAM `.beam` IFF loader, atom table, tagged terms, heap/GC, bytecode interpreter, BIFs
- `ir/runtime/` — SMP multi-scheduler, NUMA-aware memory & work-stealing, process table, mailboxes, boot
- `ir/jit/` — Pure LLVM IR machine-code JIT compilers for ARM64 (`jit_arm64.ll`) and x86_64 (`jit_x86_64.ll`)
- `ir/platform/host_darwin_arm64/` — macOS Apple Silicon host HAL (Darwin syscalls/libc, `MAP_JIT`, `kqueue`, pthreads)
- `ir/platform/host_linux_x86_64/` — Linux x86_64 host HAL (Linux `mmap`, `epoll`, `getrandom`, POSIX sockets/pthreads)
- `ir/platform/host_linux_arm64/` — Linux ARM64 host HAL (Linux `mmap`, `epoll`, `ic ivau`, `getrandom`, POSIX sockets/pthreads)
- `ir/platform/host_windows_x86_64/` — Windows x86_64 host HAL (Win32 `VirtualAlloc`, Winsock2, `BCryptGenRandom`, `CreateThread`)
- `ir/platform/unikernel_arm64/` — Bare-metal AArch64 QEMU `virt` unikernel boot + PL011 UART + PSCI SMP + VirtIO-Net/Blk + RAMFS + linker script
- `ir/platform/unikernel_x86_64/` — Bare-metal x86_64 QEMU `pc`/`q35` unikernel boot + COM1 UART + APIC/SMP + VirtIO-Net/Blk + RAMFS + linker script
- `docs/ABI.md` — Shared LLVM IR ABI specification
- `tests/` — Erlang `.erl` test modules (compiled with `erlc` from OTP 28) and test harnesses
- `scripts/` — Build/verification helper scripts
- `reference/otp/` — Local sparse checkout of Erlang/OTP 28 (`maint-28`) for reference (gitignored)

## Host Toolchain

- LLVM 23.1.4: `/opt/homebrew/opt/llvm/bin/{clang,llc,opt,llvm-as,llvm-link}` and `/opt/homebrew/bin/ld.lld`
- QEMU: `/opt/homebrew/bin/{qemu-system-aarch64,qemu-system-x86_64}`
- Reference Erlang/OTP 28: `/Users/mio/.asdf/shims/{erl,erlc}`
