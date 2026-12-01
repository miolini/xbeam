# xbeam Progress Log

> Every git commit MUST be preceded by an update to this file recording what was completed and verified.

---

## 2026-12-01 — Milestone 0: Architecture, ABI & Build Foundation

- Initialized git repository on branch `main` with `.gitignore`.
- Downloaded Erlang/OTP 28 (`maint-28`) reference sources (`erts/emulator/beam`, `lib/compiler`) into `reference/otp/` (gitignored).
- Authored [`docs/ABI.md`](docs/ABI.md) specifying:
  - LLVM 23 target triples and data layouts for `arm64-apple-darwin`, `aarch64-unknown-none-elf`, and `x86_64-unknown-none-elf`.
  - Exact OTP 28 64-bit tagged `Eterm` layout (primary, immed1, immed2, header tags, and pre-interned atom indices).
  - Exact LLVM IR struct layouts and field indices for `%struct.Process`, `%struct.Message`, `%struct.Scheduler`, `%struct.NumaNode`, `%struct.Module`, `%struct.Export`, `%struct.Import`, and `%struct.JitBuffer`.
  - Cross-module signatures for Platform HAL, Core VM, SMP/NUMA Runtime, and JIT Compiler.
  - ARM64 and x86_64 JIT calling conventions and W^X discipline.
- Authored [`AGENTS.md`](AGENTS.md), [`README.md`](README.md), [`Makefile`](Makefile) (with `host`, `unikernel-arm64`, `unikernel-x86_64`, `test-host`, `test-arm64`, `test-x86_64`, `verify-pure-ir`, and verified QEMU HVF/q35 NUMA flags), and [`scripts/pack_bundle.py`](scripts/pack_bundle.py) for embedding `XBMB` `.beam` bundles as pure LLVM IR.
- Verified:
  - `make verify-pure-ir` passes.
  - `scripts/pack_bundle.py` output assembles cleanly with LLVM 23.1.4 `llvm-as` (both empty and populated bundles).
  - Host toolchain verified: Homebrew LLVM 23.1.4, Erlang/OTP 28.
