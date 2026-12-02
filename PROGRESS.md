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

---

## 2026-12-01 — Milestone 1: Pure LLVM IR SMP/NUMA Runtime, Platform HALs/Unikernels, ARM64 & x86_64 JIT, and Test Suite

- **ABI & Build updates**:
  - Updated `docs/ABI.md` with `@beam_interp_fallback(ptr %proc)` for JIT-to-interpreter fallback.
  - Updated `Makefile` to drop unused `-mattr=-red-zone` flag on LLVM 23 x86_64 `llc`.
- **SMP/NUMA Runtime (`ir/runtime/`)**:
  - `ir/runtime/numa.ll`: Multi-NUMA topology (1..64 nodes, distance matrix), per-node page pool and slab/message allocators, locality & migration stats.
  - `ir/runtime/process.ll`: Lock-free 65536-slot PID table, NUMA-aware process spawn, deep-copy message send with WAITING->RUNNABLE wakeup, links/monitors, registry.
  - `ir/runtime/scheduler.ll`: Multi-core preemptive reduction-based scheduler (4000 reductions/slice), two-phase NUMA-aware work stealing (intra-NUMA first, remote fallback), timer wheel, `@xbeam_boot` (`XBMB` and raw `FOR1` support).
- **Platform HALs & Bare-Metal Unikernels (`ir/platform/`)**:
  - `ir/platform/host_darwin_arm64/hal.ll`: macOS Apple Silicon host CLI & HAL (`MAP_JIT`, `pthread_jit_write_protect_np`, `sys_icache_invalidate`, pthreads, `--smp`, `--numa`, `--no-jit`).
  - `ir/platform/unikernel_arm64/hal.ll` + `linker.ld`: Bare-metal AArch64 QEMU `virt` + HVF unikernel (EL1 boot, MMU, PL011 UART, DTB NUMA/CPU parser, PSCI SMP `CPU_ON`/`SYSTEM_OFF`, ARM generic timer, JIT icache maintenance).
  - `ir/platform/unikernel_x86_64/hal.ll` + `linker.ld`: Bare-metal x86_64 QEMU `q35` PVH ELF64 unikernel (32->64-bit long mode, 4GB identity paging, COM1 UART, ACPI MADT/SRAT NUMA parser, LAPIC INIT/SIPI SMP trampoline, RDTSC, ACPI poweroff).
- **Native Machine-Code JIT (`ir/jit/`)**:
  - `ir/jit/jit_core.ll`: Runtime arch detection, W^X buffer management, OTP 28 compact term decoder, `--no-jit` toggle, runtime helper bridges.
  - `ir/jit/jit_arm64.ll` & `ir/jit/jit_x86_64.ll`: Pure LLVM IR ARM64 and x86_64 machine-code encoders and BEAM-to-native compilers with inline reduction checks and fast-path small-int arithmetic.
- **Test Suite (`tests/`)**:
  - Erlang/OTP 28 test modules (`t01_arith.erl` .. `t06_jit_bench.erl`, `unikernel_test.erl`) and test runners (`audit.sh`, `run_host_tests.sh`, `run_arm64_tests.sh`, `run_x86_64_tests.sh`).
- **Verified**:
  - `make verify-pure-ir` passed (zero C/C++/Rust/Zig/.s files in `ir/`).
  - All `.ll` modules assembled/verified with LLVM 23 `llvm-as`, `llvm-link`, `opt -passes=verify`, `opt -O2`, and `llc` across all 3 targets.
  - All 3 platform targets booted and passed a 4-CPU / 2-NUMA pure-IR selftest (`CPUS=4 NUMA=2 MAP=0011 SMP_DONE=4 TIME_OK MEM_OK`).
  - ARM64 JIT live-executed `loop_sum(10000, 0)` across 3 reduction slices on Apple M2 (`rc=2 x0=50005000`).
  - All Erlang tests compiled and oracle-verified with OTP 28 `erlc`/`erl`.
