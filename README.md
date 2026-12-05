<div align="center">

# ⚡ xbeam

**A complete Erlang/OTP 28 BEAM Virtual Machine, Multi-Core NUMA Runtime, Native ARM64 & x86_64 JIT Compiler, and Bare-Metal Unikernel — written 100% in pure LLVM IR (`.ll`).**

[![Pure LLVM IR](https://img.shields.io/badge/LLVM_IR_23-100%25_Pure_IR_(64.3k_LOC)-0A66C2?style=flat-square&logo=llvm)](ir/)
[![Platforms](https://img.shields.io/badge/Platforms-macOS_%7C_Linux_%7C_Windows_%7C_Bare--Metal-2EA043?style=flat-square)](#-platform-matrix)
[![OTP 28 Suites](https://img.shields.io/badge/Official_OTP_28_Suites-470%2F470_(73_Suites)-success?style=flat-square)](#-benchmarks--verification)
[![1M Processes](https://img.shields.io/badge/1M_Live_Processes-1.23s_(1.79M_spawns%2Fs)-orange?style=flat-square)](#-benchmarks--verification)
[![JIT Speedup](https://img.shields.io/badge/ARM64_JIT-Up_to_39.07x_Speedup-blueviolet?style=flat-square)](#-benchmarks--verification)
[![License](https://img.shields.io/badge/License-BSD--4--Clause-blue?style=flat-square)](LICENSE)

</div>

---

**xbeam** is a standalone, zero-C / zero-C++ / zero-Rust reimplementation of the Erlang/OTP 28 BEAM ecosystem built end-to-end in **28 hand-crafted LLVM 23 IR (`.ll`) modules (~64,285 lines)** plus 2 linker scripts (`.ld`).

It loads real `.beam` bytecode compiled by stock Erlang/OTP 28 `erlc` and Elixir 1.19 `elixirc`, executes real OTP 28 `stdlib`/`kernel`/`compiler` modules (`gen_server.beam`, `supervisor.beam`, `proc_lib.beam`, `compile.beam`, `releases/28/start.boot`), compiles hot BEAM bytecode directly into native **ARM64** and **x86_64** machine code, scales to **1,000,000+ concurrent live Erlang processes**, clusters over the wire-compatible **OTP 28 Distribution v6** protocol with stock `erl`, serves **RFC 8446 TLS 1.3 HTTPS**, and boots directly on **bare-metal ARM64 (Apple Hypervisor HVF) and x86_64 (QEMU `q35`)** with pure LLVM IR VirtIO-Net, TCP/IP, VirtIO-Blk, and interrupt-driven `wfi`/`hlt` scheduling.

---

## 🏗️ Architecture

```mermaid
flowchart TB
  subgraph Apps["Erlang/OTP 28 & Elixir 1.19 Workloads (.beam)"]
    A1["OTP 28 stdlib / kernel / compiler<br/>(gen_server, supervisor, compile, start.boot)"]
    A2["13 Real-World Ecosystem Apps<br/>(Phoenix, OpenRiak, RabbitMQ, Raft, TLS 1.3, ...)"]
  end

  subgraph Core["Core BEAM VM — ir/core/ (10 target-independent .ll modules)"]
    C1["terms.ll · bignum.ll<br/>OTP 28 64-bit Eterms & Arbitrary-Precision Bignums"]
    C2["loader.ll · interp.ll<br/>IFF/DEFLATE/ETF Loader & 185-Opcode Interpreter"]
    C3["bifs.ll · sys_bifs.ll · ets.ll<br/>Core/OTP BIFs, ETS (B-Search ordered_set), persistent_term"]
    C4["crypto.ll · regex.ll · nif.ll<br/>TLS 1.3 Crypto, NFA Regex, enif_* C-ABI NIF Bridge"]
  end

  subgraph JIT["Native Machine-Code JIT — ir/jit/ (3 .ll modules)"]
    J1["jit_core.ll<br/>W^X Manager, Compact Term Decoder, OSR Stack Deopt"]
    J2["jit_arm64.ll<br/>AArch64 Machine-Code Emitter (Int, FP, Maps, Funs, Try, Recv)"]
    J3["jit_x86_64.ll<br/>x86_64 Machine-Code Emitter (Int, FP, Maps, Funs, Try, Recv)"]
  end

  subgraph Runtime["SMP / NUMA Runtime — ir/runtime/ (3 .ll modules)"]
    R1["numa.ll<br/>Multi-NUMA Topology, 2 MB Slab Arenas & Locality Stats"]
    R2["process.ll<br/>2M-Slot PID Table, Generational Copying GC, ProcBin, Atomics"]
    R3["scheduler.ll<br/>Preemptive Reductions, NUMA Work-Stealing, kqueue/epoll Poller"]
  end

  subgraph HAL["Cross-Platform & Bare-Metal HALs — ir/platform/ (12 .ll + 2 .ld)"]
    H1["macOS ARM64<br/>MAP_JIT, kqueue, POSIX"]
    H2["Linux x86_64 & ARM64<br/>mmap, epoll, getrandom"]
    H3["Windows x86_64<br/>VirtualAlloc, Winsock2, BCrypt"]
    H4["Unikernel ARM64 & x86_64<br/>GICv2/wfi, LAPIC/hlt, VirtIO-Net/Blk, RAMFS"]
  end

  Apps --> Core
  Core <--> JIT
  Core <--> Runtime
  JIT --> HAL
  Runtime --> HAL
```

---

## 📊 Benchmarks & Verification

All targets are verified automatically with `make verify-pure-ir` and `./tests/audit.sh` (confirming **28 `.ll` files / 64,285 lines + 2 `.ld` linker scripts, 0 `.c`/`.h`/`.cpp`/`.rs`/`.zig`/`.s` files**).

| Benchmark / Suite | Result | Details |
|---|---|---|
| **Official OTP 28 Test Suites** (`make test-otp-suites`) | **470 / 470 PASS** (`fail=0`) | **73 unmodified official OTP 28 suites** (46 `erts/emulator/test` + 27 `lib/compiler/test`) |
| **1,000,000 Live Processes** (`make bench-1m`) | **1.23 s total** (`{ok,1000000}`) | **559 ms** spawn (**1.79M procs/s**, **0.56 µs/proc**), **672 ms** for 2M ping/pong msgs (**2.98M msgs/s**), `remote_alloc=0` |
| **ARM64 Native JIT Speedup** (`make test-host`) | **Up to 39.07×** | Pure LLVM IR AArch64 machine-code emitter vs interpreter (`t06_jit_bench`), 24/24 host tests PASS |
| **Linux x86_64 Native JIT** (`make test-linux-docker`) | **11.8× speedup** | Live inside Linux `x86_64` Docker (`287 ms` JIT vs `3,387 ms` interp), 5/5 suites PASS |
| **Linux ARM64 Native JIT** (`make test-linux-docker`) | **20.9× speedup** | Live inside Linux `aarch64` Docker (`37 ms` JIT vs `774 ms` interp), 6/6 suites PASS |
| **Cross-Platform Build Matrix** (`make test-cross-platform`) | **6 / 6 Targets PASS** | Zero unresolved internal symbols across macOS, Linux x86_64/ARM64, Windows, Bare-Metal ARM64/x86_64 |
| **Bare-Metal Unikernels** (`make test-arm64` / `test-x86_64`) | **PASS (SMP + NUMA + JIT)** | 4 CPUs / 2 NUMA nodes, GICv2+`wfi` / LAPIC+`hlt`, VirtIO-Net HTTP `200 OK`, VirtIO-Blk cold-reboot persistence |

### 1,000,000 Concurrent Live Processes: `xbeam` vs Stock Erlang/OTP 28

| Metric (`benchmarks/bench_1m_procs.erl`, 1M live procs + 2M msgs) | **xbeam** (Pure LLVM IR, `--smp 4 --numa 2`) | **Erlang/OTP 28** (`erl +P 2000000`) |
|---|---|---|
| Spawn 1,000,000 live processes | **559 ms** (1.79M procs/s, 0.56 µs/proc) | 217 ms (4.61M procs/s) |
| 2,000,000 ping/pong messages | **672 ms** (2.98M msgs/s) | 376 ms (5.32M msgs/s) |
| Total elapsed | **1,231 ms** | 593 ms |
| Peak RSS | **4,487.8 MiB** (~4.48 KB / live proc) | 2,666.1 MiB (~2.67 KB / live proc) |
| NUMA locality | `nodes=2, remote_alloc=0` (4/4 balanced schedulers) | — |

---

## 🖥️ Platform Matrix

| Platform | Target Triple | Build Target | Verification | Key Capabilities |
|---|---|---|---|---|
| **macOS ARM64** | `arm64-apple-darwin` | `make host` | Live (24/24 + 470 OTP + 13 apps) | `MAP_JIT` W^X, `kqueue`, Darwin sockets, `arc4random_buf`, `dlopen` NIFs, raw TTY |
| **Linux ARM64** | `aarch64-unknown-linux-gnu` | `make linux-arm64` | Live in Docker (6/6 PASS) | `mmap` RWX, `ic ivau`, `epoll`, `getrandom`, POSIX sockets, `dlopen` NIFs, raw TTY |
| **Linux x86_64** | `x86_64-unknown-linux-gnu` | `make linux-x86_64` | Live in Docker (5/5 PASS) | `mmap` RWX, `mfence`, 12B packed `epoll`, `getrandom`, POSIX sockets, raw TTY |
| **Windows x86_64** | `x86_64-pc-windows-msvc` | `make windows-x86_64` | PE/COFF + CI (`ci.yml`) | Win32 `VirtualAlloc`, Winsock2 + `WSAPoll`, `BCryptGenRandom`, `LoadLibraryA`, Console |
| **Bare-Metal ARM64** | `aarch64-unknown-none-elf` | `make unikernel-arm64` | Live on QEMU `virt` + Apple HVF | EL1 MMU, DTB NUMA, PSCI SMP, GICv2 timer IRQ + `wfi`, VirtIO-Net (DHCP/DNS/TCP/UDP), VirtIO-Blk, RAMFS |
| **Bare-Metal x86_64** | `x86_64-unknown-none-elf` | `make unikernel-x86_64` | Live on QEMU `q35` | PVH ELF64, 64-bit paging, ACPI MADT/SRAT NUMA, LAPIC SMP + IDT `0x20` + `hlt`, VirtIO-PCI Net/Blk, RAMFS |

---

## 🚀 Real-World Ecosystem Examples

Every example below compiles with stock OTP 28 `erlc` or Elixir 1.19 `elixirc` and runs **100% natively on `xbeam`** (zero `erl` runtime):

| Example | Language | Target | What It Demonstrates |
|---|---|---|---|
| **[Phoenix Hello Web App](examples/phoenix_hello/)** | Elixir 1.19 | `make test-phoenix` | `Plug.Conn`, `Phoenix.{Router,Controller,Endpoint}`, OTP `:supervisor` + `:gen_server` + `:ets`, 20 concurrent HTTP requests |
| **[OpenRiak KV Store](examples/openriak/)** | Erlang | `make test-openriak` | 16 supervised `gen_server` vnodes, ETS backends, Dynamo `N=3/R=2/W=2` quorum, vector clocks, read-repair, Riak HTTP REST (`:8098`) |
| **[RabbitMQ AMQP Broker](examples/rabbitmq/)** | Erlang | `make test-rabbitmq` | Binary AMQP 0-9-1 wire protocol (`:5672`), `direct`/`fanout`/`topic` (`*`/`#`), `Basic.Consume`/`Ack`/`Nack`, Management HTTP (`:15672`) |
| **[Ra / Khepri Raft](examples/ra_raft/)** | Erlang | `make test-ra-raft` | 3-node Raft consensus, leader election, quorum log replication, leader kill + re-election, on-disk WAL (`file:*` + ETF) recovery |
| **[CouchDB Document DB](examples/couchdb/)** | Erlang | `make test-couchdb` | Append-only `.couch` storage (`:5984`), MVCC `_rev`, `409 Conflict`, `_all_docs`, MapReduce `_view`, cold server-restart recovery |
| **[EMQX MQTT Broker](examples/emqx_mqtt/)** | Erlang | `make test-emqx-mqtt` | Binary MQTT 3.1.1 broker (`:1883`), QoS 0 & 1 + `PUBACK`, `+`/`#` wildcard topic trie, `RETAIN`, 15 parallel IoT clients |
| **[Cowboy WebSockets](examples/cowboy_ws/)** | Erlang | `make test-cowboy-ws` | HTTP/1.1 + RFC 6455 WebSockets (`:8088`), pure LLVM IR SHA-1/Base64 handshake, masked text/binary frames, Ping/Pong, pubsub rooms |
| **[Broadway + Oban](examples/broadway_oban/)** | Elixir 1.19 | `make test-broadway-oban` | GenStage demand-driven pipeline (`Producer` -> 4 `Processors` -> `Batcher`) + Oban delayed/retry/dead-letter job queue |
| **[Membrane Audio DSP](examples/membrane/)** | Elixir 1.19 | `make test-membrane` | 4-stage demand-driven `s16le` PCM pipeline (`ToneSource` -> `GainFilter` -> `MeterFilter` -> `WavSink`) writing a verified RIFF/WAVE `.wav` |
| **[Self-Hosting Compiler](examples/selfhost_compiler/)** | Erlang | `make test-selfhost-compiler` | Runs real OTP 28 `erl_scan`, `erl_parse`, `compile:forms/2`, and `code:load_binary/3` live hot code reload inside `xbeam` |
| **[RFC 8446 TLS 1.3 HTTPS](examples/tls13_https/)** | Erlang | `make test-tls13` | Pure LLVM IR `X25519` ECDH, `Ed25519` DER X.509 cert, `HKDF-SHA256`, `AES-128-GCM` — verified live with OpenSSL 3 strict `TLSv1.3` |
| **[OTP Distribution v6](examples/otp_dist_wire/)** | Erlang | `make test-otp-dist-wire` | Wire-compatible EPMD + MD5 challenge-response handshake & live `rex` RPC between `xbeam` and a real stock OTP 28 `erl` node |
| **[Distributed Erlang & REPL](examples/dist_erlang/)** | Erlang | `make test-dist` / `make test-repl` | 2-node live `xbeam` cluster (cookie auth, remote send/RPC/spawn) + interactive OTP 28 `erl_eval` shell ([`examples/repl/`](examples/repl/)) |

---

## ⚡ Quick Start

### Prerequisites (macOS Apple Silicon)

- **LLVM 23** + **LLD** (`brew install llvm lld`)
- **Erlang/OTP 28** & **Elixir 1.19** (to compile `.erl`/`.ex` tests and examples into `.beam`)
- **QEMU** (`brew install qemu`) for bare-metal ARM64 HVF & x86_64 unikernels

### Build & Run

```sh
# 1. Verify the 100% pure LLVM IR rule (zero C/C++/Rust/Zig/.s in ir/)
make verify-pure-ir

# 2. Build the native macOS ARM64 VM and run the core host suite (24/24)
make host
make test-host

# 3. Run 470/470 unmodified official Erlang/OTP 28 test suites
make test-otp-suites

# 4. Run the 1,000,000 concurrent live processes benchmark (xbeam vs OTP 28 erl)
make bench-1m

# 5. Build & verify all 6 cross-platform targets (macOS, Linux x86_64/ARM64, Windows, Bare-Metal)
make test-cross-platform
make test-linux-docker         # Link & execute LIVE on Linux ARM64 + Linux x86_64 in Docker

# 6. Boot bare-metal unikernels in QEMU (SMP + NUMA + Native JIT + VirtIO-Net/Blk)
make test-arm64                # ARM64 Apple Hypervisor (HVF) unikernel
make test-x86_64               # x86_64 QEMU q35 PVH ELF64 unikernel
make test-unikernel-net        # Live HTTP server inside ARM64 HVF unikernel via VirtIO-Net
make test-unikernel-blk        # Persistent VirtIO-Blk storage surviving cold unikernel reboot

# 7. Run production ecosystem suites & apps
make test-otp                  # Real OTP 28 gen_server, supervisor, ets, persistent_term
make test-roadmap              # Bignums, SHA-256/512, HMAC, AES-CTR/CBC, ETS match-specs, GC
make test-prod-gaps            # UDP, os:cmd/Ports, TLS 1.3 crypto, lock-free atomics/counters
make test-final-tier           # kqueue {active,once|true}, pure-IR NFA regex, ets ordered_set
make test-final-gaps           # Live .dylib C-ABI NIF (enif_*), hibernate/3, memory/statistics
make test-tls13                # End-to-end RFC 8446 TLS 1.3 HTTPS server (OpenSSL 3 verified)
make test-otp-dist-wire        # Wire-compatible OTP 28 Distribution v6 (xbeam <-> stock erl)
make test-phoenix              # Elixir / Phoenix Hello Web App
make test-openriak             # OpenRiak Dynamo KV Store
make test-rabbitmq             # RabbitMQ AMQP 0-9-1 Broker + Management HTTP API
make test-selfhost-compiler    # Real OTP 28 compile:forms/2 + hot code reload inside xbeam
```

---

## 📁 Repository Layout

```text
xbeam/
├── ir/
│   ├── core/          # 10 .ll files: terms, bignum, loader, interp, bifs, sys_bifs, ets, crypto, regex, nif
│   ├── runtime/       #  3 .ll files: numa, process (generational GC, ProcBin, atomics), scheduler (kqueue/epoll)
│   ├── jit/           #  3 .ll files: jit_core, jit_arm64, jit_x86_64
│   └── platform/      # 12 .ll + 2 .ld: macOS ARM64, Linux x86_64/ARM64, Windows x86_64, Unikernel ARM64/x86_64
├── examples/          # 13 real-world Erlang & Elixir applications
├── benchmarks/        # 1,000,000 concurrent live processes benchmark
├── tests/             # Host, OTP 28 CT runner, Docker Linux, and QEMU unikernel test suites
├── docs/ABI.md        # Complete shared LLVM 23 IR ABI specification
├── .github/workflows/ # Multi-OS & Bare-Metal QEMU GitHub Actions CI
├── AGENTS.md          # Project rules & architecture
├── PROGRESS.md        # Chronological milestone & verification log (M0–M23)
└── LICENSE            # BSD 4-Clause License
```

---

## 📄 License

**xbeam** is licensed under the **BSD 4-Clause License** — see [`LICENSE`](LICENSE) for full details.
